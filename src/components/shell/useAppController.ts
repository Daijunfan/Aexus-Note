import { useCallback, useEffect, useEffectEvent, useRef, useState } from 'react';
import { useShallow } from 'zustand/react/shallow';
import { isTauri } from '@tauri-apps/api/core';
import { fetchEntityPreviews, request } from '../../api';
import type { NoteVisibilityInvalidation } from '../../api';
import { openSettingsWindow, setSettingsImportFolder } from '../../api/settings-window';
import { useNotePassword } from '../notes/useNotePassword';
import { flushWorkspaceChanges, registerWorkspaceFlush, useWorkspaceStore, withWorkspaceWriteBarrier } from '../../store';
import { flushNoteEditorDrafts } from '../../store/workspace';
import type { WorkspaceSection } from '../../types';
import type { NodeFlowOrigin, WorkspaceNavigationContext, WorkspaceNavigationTarget } from '../../store';
import { useNoteSession } from '../notes/useNoteSession';
import { usePreferences } from './usePreferences';
import { useShellCommands } from './useShellCommands';
import { useIdleLock } from './useIdleLock';
import { useNativeAuthentication } from './useNativeAuthentication';
import { useMainWindowNavigation } from './useMainWindowNavigation';
import { useWelcomeTour } from './useWelcomeTour';
import { useNoteActions } from './useNoteActions';
import { ensureQuickNote, useQuickNoteLauncher } from './useQuickNoteLauncher';
import { useInitialNoteSelection } from './useInitialNoteSelection';
import type { ShellCommand } from './useShellCommands';
import type { EditorCommandName } from '../editor/types';
import { assignEditorCommandHandlers } from './commandMaps';
import { makeRichText } from '../editor/model';
import { createStudioPageInit } from '../workspace/studioPageCatalog';
import { requestNewNoteFocus } from '../editor/NoteEditor';
import { backupWorkspace, exportAllNotes, importNoteFiles, importNoteFolderSummary, importNotePath } from '../common/files';
import { isTextInput, message, record, text } from '../common/models';
import { isEnglishDocument } from '../common/useLanguage';
import type { NoteActionTarget } from '../common/models';

export interface CreationDestination { folderId?: string; parent?: { kind: 'notes' | 'notion'; id: string } | null; }
export interface SidebarFilter { attachmentKind?: string | null; trashKind?: 'notes' | 'notion' | null; }
const studioSections = ['pages', 'pad', 'map'] as const;
type StudioSection = (typeof studioSections)[number];

// Pages shares one history namespace with database and folder destinations.
async function historyTargetDeleted({ section, id }: WorkspaceNavigationTarget) {
  const kind = section === 'notes' || section === 'tags' || section === 'smart-folders' ? 'note'
    : section === 'pages' ? 'page' : section === 'pad' || section === 'map' ? section : null;
  if (!id || !kind) return false;
  const { items } = await fetchEntityPreviews([{ kind, id }]);
  if (!items[0]?.deleted) return false;
  if (section !== 'pages') return true;
  const [folders, databases] = await Promise.all([
    request<{ id: string }[]>('folder.list'), request<{ id: string }[]>('workspace.database.list'),
  ]);
  return !folders.some(item => item.id === id) && !databases.some(item => item.id === id);
}

export function useAppController() {
  // Commands read focus and IME state at dispatch time. Their updates must
  // not invalidate the mounted editors and canvases in the main window.
  const state = useWorkspaceStore(useShallow((s) => ({
    section: s.section, selectedId: s.selectedId, selectedBySection: s.selectedBySection, revision: s.revision,
    activeTarget: s.activeTarget, navigationHistory: s.navigationHistory, historyIndex: s.historyIndex,
    canNavigateBack: s.canNavigateBack, canNavigateForward: s.canNavigateForward,
    focusMode: s.focusMode, sidebarVisible: s.sidebarVisible, sidebarWidth: s.sidebarWidth,
    inspectorVisible: s.inspectorVisible, isGlobalSearchOpen: s.isGlobalSearchOpen,
    setSection: s.setSection, select: s.select, refresh: s.refresh, navigateTo: s.navigateTo,
    openNoteFromNodeFlow: s.openNoteFromNodeFlow, forgetEntity: s.forgetEntity,
    setFocusMode: s.setFocusMode, setSidebarVisible: s.setSidebarVisible, setSidebarWidth: s.setSidebarWidth,
    setInspectorVisible: s.setInspectorVisible, setGlobalSearchOpen: s.setGlobalSearchOpen,
  })));
  useEffect(() => {
    const invalidate = (event: Event) => useWorkspaceStore.getState().redactNodeFlowReturn((event as CustomEvent<NoteVisibilityInvalidation>).detail?.noteIds);
    window.addEventListener('aexus:note-visibility-invalidated', invalidate);
    return () => window.removeEventListener('aexus:note-visibility-invalidated', invalidate);
  }, []);
  const preferences = usePreferences();
  const authentication = useNativeAuthentication();
  const previousSection = useRef<WorkspaceSection>('notes');
  if (state.section !== 'settings' && state.section !== 'templates') previousSection.current = state.section;
  const section = state.section === 'settings' || state.section === 'templates' ? previousSection.current : state.section;
  const selectedId = state.section === section ? state.selectedId : state.selectedBySection[section];
  const notesActive = section === 'notes' || section === 'tags' || section === 'smart-folders';
  const lastNotesSection = useRef<'notes' | 'tags' | 'smart-folders'>('notes');
  if (notesActive) lastNotesSection.current = section;
  const sessionNoteId = notesActive ? selectedId : state.selectedBySection[lastNotesSection.current];
  const [preferredViewMode, setViewMode] = useState<'list' | 'gallery'>('list');
  const viewMode = state.focusMode ? 'list' : preferredViewMode;
  const [settingsOpen, setSettingsOpen] = useState(false), [templatesOpen, setTemplatesOpen] = useState(false), [shortcutsOpen, setShortcutsOpen] = useState(false);
  const [filter, replaceFilter] = useState<SidebarFilter>({});
  const [attachmentQuery, setAttachmentQuery] = useState('');
  const setFilter = useCallback((patch: SidebarFilter) => {
    replaceFilter(previous => {
      const next = { ...previous, ...patch };
      return previous.attachmentKind === next.attachmentKind && previous.trashKind === next.trashKind ? previous : next;
    });
  }, []);
  const [notice, setNotice] = useState<{ text: string; error: boolean } | null>(null);
  const storeGeneration = useRef(0);
  const initializedStudios = useRef(new Set<StudioSection>());
  const [deleting, setDeleting] = useState<{ id: string; title: string; permanent?: boolean; updatedAt?: number } | null>(null);
  const deletingNoteRef = useRef<string | null>(null);
  const [restoreOpen, setRestoreOpen] = useState(false);
  const [visibleNoteIds, publishVisibleIds] = useState<string[] | undefined>(undefined);
  const setVisibleNoteIds = useCallback((next: string[] | undefined) => {
    publishVisibleIds(previous => previous === next || (previous && next && previous.length === next.length
      && previous.every((id, i) => id === next[i])) ? previous : next);
  }, []);
  const [searchFolderId, setSearchFolderId] = useState<string | undefined>(undefined);
  const destination = useRef<CreationDestination>({});
  const onError = useCallback((value: string) => setNotice({ text: value, error: true }), []);
  const notify = useCallback((value: string) => setNotice({ text: value, error: false }), []);
  const dismissNotice = useCallback(() => setNotice(null), []);
  useEffect(() => {
    const onToast = (event: Event) => {
      const detail = (event as CustomEvent<{ message?: string; error?: boolean }>).detail;
      if (detail?.message) setNotice({ text: detail.message, error: detail.error === true });
    };
    window.addEventListener('aexus:toast', onToast);
    return () => window.removeEventListener('aexus:toast', onToast);
  }, []);
  // Lightweight SQLite WAL PRAGMA data_version sync so external CLI writes reflect in the UI automatically.
  // Both Tauri and rpc_bridge.py (rpc-stdio) hold a persistent SQLite connection, so PRAGMA data_version
  // increments exclusively on external-process writes without triggering spurious refreshes on own-UI autosaves.
  useEffect(() => {
    let active = true;
    let inFlight = false;
    let lastDataVersion: number | null = null;
    const poll = () => {
      if (!active || inFlight || document.visibilityState !== 'visible' || useWorkspaceStore.getState().isComposing) return;
      inFlight = true;
      void request<{ dataVersion?: number }>('status', { lightweight: true })
        .then((res) => {
          if (!active || !res) return;
          const v = typeof res.dataVersion === 'number' ? res.dataVersion : null;
          if (v === null) return;
          if (lastDataVersion !== null && v !== lastDataVersion) {
            useWorkspaceStore.getState().refresh();
          }
          lastDataVersion = v;
        })
        .catch(() => undefined)
        .finally(() => { inFlight = false; });
    };
    poll();
    const timer = window.setInterval(poll, 1500);
    const onWake = () => { if (document.visibilityState === 'visible') poll(); };
    window.addEventListener('focus', onWake);
    document.addEventListener('visibilitychange', onWake);
    return () => {
      active = false;
      window.clearInterval(timer);
      window.removeEventListener('focus', onWake);
      document.removeEventListener('visibilitychange', onWake);
    };
  }, []);
  const setCreationDestination = useCallback((value: CreationDestination) => {
    const folderChanged = destination.current.folderId !== value.folderId;
    destination.current = value;
    if (folderChanged && isTauri()) void setSettingsImportFolder(value.folderId).catch((failure: unknown) => onError(message(failure)));
  }, [onError]);
  const openSettings = () => {
    if (!isTauri()) { setSettingsOpen(true); return; }
    const title = isEnglishDocument() ? 'Settings' : '设置';
    return setSettingsImportFolder(destination.current.folderId).then(() => openSettingsWindow(title))
      .catch((failure: unknown) => onError(message(failure)));
  };
  const session = useNoteSession(sessionNoteId, state.revision, state.refresh, notesActive);
  const [padActionNote, setPadActionNote] = useState<NoteActionTarget | null>(null);
  const [mapActionNote, setMapActionNote] = useState<NoteActionTarget | null>(null);
  const sceneActionNote = notesActive ? (session.note?.id === selectedId ? session.note : null)
    : section === 'pad' ? padActionNote : section === 'map' ? mapActionNote : null;
  const { password, setPassword, submitPassword, master, openMasterPassword, unlock } = useNotePassword({
    recoverAccess: session.recoverAccess,
    auth: authentication.status, useBiometrics: preferences.value.useBiometricsForLockedNotes, refresh: state.refresh, onError,
  });
  const welcome = useWelcomeTour(preferences.value, preferences.loaded, preferences.update, onError);
  const welcomeOpen = welcome.open, setWelcomeOpen = welcome.setOpen;
  const noteActions = useNoteActions(sceneActionNote, { onChanged: state.refresh, onOpen: (target, id) => state.navigateTo(target, id), onNotice: notify });
  const { exportActive, openWindow } = noteActions;
  const openQuickNote = useQuickNoteLauncher(preferences.value, state.refresh);
  useIdleLock(preferences.value.autoLockMinutes, onError);
  const { flush, hasPending } = session;
  useEffect(() => registerWorkspaceFlush(() => {
    if (!hasPending()) return;
    return flush().then((ok) => {
      if (!ok) {
        const english = isEnglishDocument();
        throw new Error(english ? 'Your note has not been saved yet. Resolve the save error and retry.' : '笔记尚未保存。请修复保存错误后重试。');
      }
    });
  }), [flush, hasPending]);
  const beforeMutation = useCallback(async () => { await flushWorkspaceChanges(); }, []);
  const retireReplacedWorkspace = useCallback(() => {
    lastNotesSection.current = 'notes';
    setVisibleNoteIds(undefined); setViewMode('list'); setCreationDestination({});
    setSearchFolderId(undefined); replaceFilter({}); setAttachmentQuery(''); setTemplatesOpen(false);
    storeGeneration.current += 1;
    pendingSectionSwitch.current = null;
    initializedStudios.current.clear();
    setDeleting(null); setRestoreOpen(false); setPadActionNote(null); setMapActionNote(null);
  }, [setCreationDestination]);
  useInitialNoteSelection(retireReplacedWorkspace, onError);
  useEffect(() => {
    if (!notice) return;
    const timer = setTimeout(() => setNotice(null), notice.error ? 6000 : 2200); return () => clearTimeout(timer);
  }, [notice]);
  useEffect(() => {
    if (typeof preferences.value.sidebarWidth === 'number') state.setSidebarWidth(preferences.value.sidebarWidth);
  }, [preferences.value.sidebarWidth, state.setSidebarWidth]);
  const initializeStudios = async (sections: readonly StudioSection[]) => {
    const pending = sections.filter(section => !initializedStudios.current.has(section));
    if (!pending.length) return;
    const generation = storeGeneration.current;
    const result = record(await request('studio.bootstrap', {
      sections: pending, language: preferences.value.language, systemLocale: navigator.language,
    }));
    if (generation !== storeGeneration.current) return;
    const current = useWorkspaceStore.getState();
    const defaults: Partial<Record<StudioSection, string>> = {};
    for (const section of pending) {
      initializedStudios.current.add(section);
      const id = text(record(result[section]).id);
      if (!current.selectedBySection[section] && id) defaults[section] = id;
    }
    if (Object.keys(defaults).length) useWorkspaceStore.setState({ selectedBySection: { ...current.selectedBySection, ...defaults } });
    if (pending.some(section => record(result[section]).created === true)) current.refresh();
  };
  const sectionIntent = useRef(0);
  const pendingSectionSwitch = useRef<(() => boolean) | null>(null);
  const navigate = (nextSection: WorkspaceSection, id?: string | null, openEditor = false, context?: WorkspaceNavigationContext, canCommit?: () => boolean) => {
    const generation = storeGeneration.current;
    const intent = ++sectionIntent.current;
    const valid = () => storeGeneration.current === generation && sectionIntent.current === intent && (!canCommit || canCommit());
    return withWorkspaceWriteBarrier(() => {
      if (!valid()) return;
      const commit = () => {
        if (!valid()) return;
        if (openEditor) setViewMode('list');
        if (nextSection === 'attachments' && id) setAttachmentQuery('');
        useWorkspaceStore.getState().navigateTo(nextSection, id, context);
      };
      if (nextSection === 'pages' && !id && !initializedStudios.current.has('pages')) {
        return initializeStudios(['pages']).then(commit);
      }
      commit();
    });
  };
  const openEntity = async (id: string, kind = 'notes', subId?: string) => {
    const generation = storeGeneration.current;
    const intent = ++sectionIntent.current;
    const origin = useWorkspaceStore.getState();
    const originSection = origin.section;
    const originSelectedId = origin.selectedId;
    const stillValid = () => storeGeneration.current === generation && sectionIntent.current === intent;
    const sameSection = () => stillValid() && useWorkspaceStore.getState().section === originSection;
    if (kind === 'none') {
      await withWorkspaceWriteBarrier(() => {
        if (!sameSection() || useWorkspaceStore.getState().selectedId !== originSelectedId) return;
        useWorkspaceStore.getState().navigateTo(originSection, null);
      });
      return;
    }
    const normalized = ({ note: 'notes', page: 'notion', blockPage: 'notion', workspaceDatabase: 'database', workspaceItem: 'item', drawioDiagram: 'drawio', canvas: 'drawio', diagram: 'drawio', xmind: 'map', topologyMap: 'map', topology: 'map', mindMap: 'map', mindmap: 'map', mindMapNode: 'map' } as Record<string, string>)[kind] ?? kind;
    let targetId = id || null;
    if (normalized === 'database' && !targetId) {
      const databases = await request<Array<{ id: string; parentPageId?: string | null }>>('workspace.database.list');
      if (!stillValid()) return;
      const ids = new Set(databases.map(database => database.id));
      const recent = useWorkspaceStore.getState().navigationHistory.slice().reverse().find(entry =>
        entry.section === 'pages' && entry.id !== null && ids.has(entry.id));
      targetId = recent?.id ?? databases.find(database => !database.parentPageId)?.id ?? databases[0]?.id ?? null;
    }
    if (normalized === 'item') {
      const item = record(await request('workspace.item.get', { id }));
      if (!stillValid()) return;
      targetId = text(item.databaseId);
      if (!targetId) throw new Error(isEnglishDocument() ? 'The database item is missing its parent database.' : '数据库记录缺少所属数据库。');
    }
    const target: WorkspaceSection = ['notion', 'folder', 'database', 'item'].includes(normalized) ? 'pages'
      : normalized === 'drawio' || normalized === 'pad' ? 'pad' : normalized === 'map' ? 'map'
      : normalized === 'attachment' ? 'attachments' : notesActive ? section : 'notes';
    const separator = subId?.indexOf(':') ?? -1;
    const pageId = target === 'pad' && separator >= 0 ? subId?.slice(0, separator) || undefined : undefined;
    const childId = target === 'pad' && separator >= 0 ? subId?.slice(separator + 1) || undefined : subId;
    await withWorkspaceWriteBarrier(() => {
      if (!sameSection()) return;
      const commit = () => {
        if (!sameSection()) return;
        if (normalized === 'notes') setViewMode('list');
        if (target === 'attachments' && targetId) setAttachmentQuery('');
        useWorkspaceStore.getState().navigateTo(target, targetId, { subId: normalized === 'item' ? id : subId, pageId });
      };
      if (target === 'pages' && !targetId && !initializedStudios.current.has('pages')) {
        return initializeStudios(['pages']).then(commit);
      }
      commit();
    });
    if (!stillValid()) return;
    const live = useWorkspaceStore.getState();
    if (live.section !== target || live.selectedId !== targetId) return;
    if (target === 'map' && subId) {
      live.setPendingMapFocus({ mapId: targetId, nodeId: subId });
    }
    requestAnimationFrame(() => {
      if (!stillValid() || useWorkspaceStore.getState().section !== target || useWorkspaceStore.getState().selectedId !== targetId) return;
      if (target === 'map' && subId) window.dispatchEvent(new CustomEvent('aexus:focus-map-node', { detail: { mapId: targetId, nodeId: subId } }));
      if (normalized === 'folder') window.dispatchEvent(new CustomEvent('aexus:folder-home', { detail: { folderId: id } }));
      if (normalized === 'database' && !subId) window.dispatchEvent(new CustomEvent('aexus:open-database', { detail: { databaseId: targetId } }));
      if (target === 'pad' && subId) window.dispatchEvent(new CustomEvent('aexus:locate-pad', { detail: { diagramId: id, pageId, cellId: childId } }));
      if (normalized === 'notes' && subId) window.dispatchEvent(new CustomEvent('aexus:editor-scroll', { detail: { noteId: id, paragraphId: subId } }));
    });
  };
  const onOpen = (id: string, kind = 'notes', subId?: string) => { void openEntity(id, kind, subId).catch((failure: unknown) => onError(message(failure))); };
  const openMapNode = useEffectEvent((event: Event) => {
    const { mapId, nodeId } = (event as CustomEvent<{ mapId: string; nodeId: string }>).detail;
    event.preventDefault();
    onOpen(mapId, 'map', nodeId);
  });
  useEffect(() => {
    window.addEventListener('aexus:open-map-node', openMapNode);
    return () => window.removeEventListener('aexus:open-map-node', openMapNode);
  }, []);
  const openNote = (id: string) => { void navigate('notes', id, true).catch((failure: unknown) => onError(message(failure))); };
  const openNoteFromNodeFlow = (id: string, origin?: NodeFlowOrigin) => {
    if (!origin) { openNote(id); return; }
    const generation = storeGeneration.current;
    const intent = ++sectionIntent.current;
    void withWorkspaceWriteBarrier(() => {
      if (generation !== storeGeneration.current || intent !== sectionIntent.current) return;
      setViewMode('list');
      state.openNoteFromNodeFlow(id, origin);
      if (origin.elementId) requestAnimationFrame(() => {
        const current = useWorkspaceStore.getState().activeTarget;
        if (generation !== storeGeneration.current || intent !== sectionIntent.current || current.section !== 'notes' || current.id !== id || current.subId !== origin.elementId) return;
        window.dispatchEvent(new CustomEvent('aexus:editor-scroll', { detail: { noteId: id, paragraphId: origin.elementId } }));
      });
    }).catch((failure: unknown) => onError(message(failure)));
  };
  const openAttachmentNote = (id: string, current?: () => boolean) => {
    const generation = storeGeneration.current;
    const intent = ++sectionIntent.current;
    void withWorkspaceWriteBarrier(() => {
      if (generation !== storeGeneration.current || intent !== sectionIntent.current || current?.() === false) return;
      setViewMode('list');
      useWorkspaceStore.getState().navigateTo('notes', id);
    }).catch((failure: unknown) => { if (generation === storeGeneration.current && intent === sectionIntent.current && current?.() !== false) onError(message(failure)); });
  };
  const reserveSectionIntent = useCallback(() => {
    const generation = storeGeneration.current;
    const intent = ++sectionIntent.current;
    return () => generation === storeGeneration.current && intent === sectionIntent.current;
  }, []);
  const changeSection = (next: WorkspaceSection, options?: { canCommit?: () => boolean; onCommit?: () => void; intentGuard?: () => boolean }) => {
    if (next === 'settings') { void openSettings(); return; }
    if (next === 'templates') { setTemplatesOpen(true); return; }
    const generation = storeGeneration.current;
    const intentGuard = options?.intentGuard ?? (() => {
      const intent = ++sectionIntent.current;
      return () => generation === storeGeneration.current && intent === sectionIntent.current;
    })();
    if (!intentGuard()) return;
    pendingSectionSwitch.current = intentGuard;
    const allowed = () => generation === storeGeneration.current
      && intentGuard()
      && options?.canCommit?.() !== false;
    void withWorkspaceWriteBarrier(() => {
      if (!allowed()) return;
      const commit = () => {
        if (!allowed()) return;
        if (pendingSectionSwitch.current === intentGuard) pendingSectionSwitch.current = null;
        const current = useWorkspaceStore.getState();
        current.setSidebarVisible(true); current.setFocusMode(false); current.navigateTo(next);
        options?.onCommit?.();
      };
      if ((next === 'pages' || next === 'pad' || next === 'map') && !initializedStudios.current.has(next)) {
        return initializeStudios([next]).then(commit);
      }
      commit();
    }).catch((failure: unknown) => { if (allowed()) onError(message(failure)); })
      .finally(() => { if (pendingSectionSwitch.current === intentGuard) pendingSectionSwitch.current = null; });
  };
  const selectRail = (next: WorkspaceSection) => {
    const same = next === section || (next === 'notes' && section === 'pages');
    if (same && !state.focusMode) {
      if (pendingSectionSwitch.current?.()) {
        sectionIntent.current += 1;
        pendingSectionSwitch.current = null;
        return;
      }
      toggleSidebar();
    } else changeSection(next);
  };
  const create = async (kind: 'notes' | 'pages' | 'pad' | 'map') => {
    await withWorkspaceWriteBarrier(async () => {
      let entity: Record<string, unknown>;
      if (kind === 'notes' || kind === 'pages') {
        const init = kind === 'pages'
          ? { kind: 'notion', ...createStudioPageInit('markdown', !isEnglishDocument()) }
          : { kind: 'notes', document: { schemaVersion: 1, segments: [makeRichText('', preferences.value.newNoteStartsWith)] } };
        entity = record(await request('tree.create', { ...destination.current, ...init }));
      } else if (kind === 'pad') {
        entity = record(await request('canvas.create', { autoBindNewNodes: false, syncEdgesToNoteLinks: false }));
      } else entity = record(await request('topology.create', {}));
      const id = text(entity.id);
      if (!id) throw new Error(isEnglishDocument() ? 'The creation response is missing a valid ID.' : '创建响应缺少有效 ID。');
      if (kind === 'notes') requestNewNoteFocus(id);
      setViewMode('list'); useWorkspaceStore.getState().navigateTo(kind, id); state.refresh();
    });
  };
  const run = (operation: () => Promise<unknown>) => { void operation().catch((failure: unknown) => onError(message(failure))); };
  const openSearch = (currentFolder = false) => {
    const generation = storeGeneration.current;
    run(async () => {
      if (initializedStudios.current.size < studioSections.length) {
        await initializeStudios(studioSections);
      }
      if (generation !== storeGeneration.current) return;
      setShortcutsOpen(false);
      setSearchFolderId(currentFolder ? destination.current.folderId : undefined);
      state.setGlobalSearchOpen(true);
    });
  };
  const toggleSearch = () => {
    if (useWorkspaceStore.getState().isGlobalSearchOpen) state.setGlobalSearchOpen(false);
    else openSearch();
  };
  const stepHistory = (step: -1 | 1) => {
    const generation = storeGeneration.current;
    const intent = ++sectionIntent.current;
    return withWorkspaceWriteBarrier(async () => {
      while (generation === storeGeneration.current && intent === sectionIntent.current) {
        const current = useWorkspaceStore.getState();
        const target = current.navigationHistory[current.historyIndex + step];
        if (!target) return;
        const deleted = await historyTargetDeleted(target);
        const live = useWorkspaceStore.getState();
        if (generation !== storeGeneration.current || intent !== sectionIntent.current
          || live.navigationHistory[live.historyIndex + step] !== target) return;
        if (deleted && target.id) {
          live.forgetEntity(target.id, target.section);
          continue;
        }
        if (target.id && ['notes', 'tags', 'smart-folders'].includes(target.section)) setViewMode('list');
        if (step < 0) live.navigateBack();
        else live.navigateForward();
        return;
      }
    });
  };
  const goBack = () => stepHistory(-1);
  const goForward = () => stepHistory(1);
  const preferredViewModeRef = useRef(preferredViewMode);
  preferredViewModeRef.current = preferredViewMode;
  const exitFocusOrRun = (applySync: () => void) => {
    flushNoteEditorDrafts();
    if (useWorkspaceStore.getState().focusMode && preferredViewModeRef.current === 'gallery') {
      return withWorkspaceWriteBarrier(applySync);
    }
    applySync();
    return undefined;
  };
  const toggleSidebar = () => {
    const task = exitFocusOrRun(() => useWorkspaceStore.getState().toggleSidebar());
    if (task) void run(() => task);
  };
  const toggleFocus = () => {
    const task = exitFocusOrRun(() => useWorkspaceStore.getState().setFocusMode(!useWorkspaceStore.getState().focusMode));
    if (task) void run(() => task);
  };
  const changeView = (mode: 'list' | 'gallery') => run(async () => {
    await withWorkspaceWriteBarrier(() => { setViewMode(mode); state.setFocusMode(false); if (!notesActive) state.navigateTo('notes'); });
  });
  const selectTag = (tag: string) => run(async () => {
    const generation = storeGeneration.current;
    await navigate('tags', session.note?.id, true);
    if (storeGeneration.current !== generation) return;
    state.setSidebarVisible(true); state.setFocusMode(false);
    requestAnimationFrame(() => {
      if (storeGeneration.current === generation) window.dispatchEvent(new CustomEvent('aexus:select-tag', { detail: { tag } }));
    });
  });
  const command = (name: EditorCommandName, value?: unknown): boolean => {
    if (!notesActive || !session.note || viewMode !== 'list') return false;
    const note = session.note;
    if ((note.isLocked && !note.isUnlocked) || (note.isDeleted && name !== 'find')) return false;
    window.dispatchEvent(new CustomEvent('aexus:editor-command', { detail: { noteId: note.id, command: name, value } }));
    return true;
  };
  const mutateNote = async (operation: string, payload: Record<string, unknown> = {}) => {
    const id = session.note?.id;
    if (!id) return;
    await withWorkspaceWriteBarrier(async () => { await request(operation, { id, ...payload }); state.refresh(); });
  };
  const duplicate = async () => {
    const note = sceneActionNote;
    if (!note || note.isDeleted || note.isLocked || note.isRedacted) return false;
    await withWorkspaceWriteBarrier(async () => {
      const result = record(await request('tree.duplicate', { id: note.id, kind: 'notes' }));
      state.refresh(); state.navigateTo('notes', text(result.id));
    });
  };
  const closeModalSection = () => { if (state.section === 'settings' || state.section === 'templates') state.setSection(previousSection.current); };
  // Settings and the File menu both own a write barrier around these imports.
  const importFiles = () => {
    const generation = storeGeneration.current;
    return importNoteFiles(destination.current.folderId, (lastId) => {
      if (generation === storeGeneration.current) state.navigateTo('notes', lastId);
    });
  };
  const importFolder = importNoteFolderSummary;
  const createFolder = async (smart: boolean) => {
    const generation = storeGeneration.current;
    const target = smart ? 'tags' : 'notes';
    await withWorkspaceWriteBarrier(() => {
      if (storeGeneration.current !== generation) return;
      state.navigateTo(target); state.setSidebarVisible(true); state.setFocusMode(false);
      requestAnimationFrame(() => {
        if (storeGeneration.current === generation && useWorkspaceStore.getState().section === target) {
          window.dispatchEvent(new Event(smart ? 'aexus:create-smart-folder' : 'aexus:create-folder'));
        }
      });
    });
  };
  const createInCurrentSection = () => {
    const current = useWorkspaceStore.getState().section;
    return create(current === 'pad' ? 'pad' : current === 'map' ? 'map' : 'notes');
  };
  const handlers: Record<string, ShellCommand> = {
    'file.newNote': createInCurrentSection, 'file.newPage': () => create('pages'), 'file.newQuickNote': openQuickNote, 'window.quickNote': openQuickNote,
    'file.newFolder': () => createFolder(false), 'file.newSmartFolder': () => createFolder(true),
    'file.fromTemplate': () => setTemplatesOpen(true), 'app.settings': openSettings,
    'file.quickOpen': toggleSearch, 'edit.searchNotes': () => openSearch(true), 'edit.searchEverything': toggleSearch,
    'edit.link': () => {
      const active = document.activeElement;
      if (!state.isGlobalSearchOpen && active instanceof HTMLElement && active.closest('.ax-note-editor')
        && isTextInput(active) && window.getSelection()?.isCollapsed === false && command('link')) return;
      toggleSearch();
    },
    'file.delete': async () => {
      const current = useWorkspaceStore.getState();
      if (!notesActive || current.section !== section || !session.note || session.note.isDeleted
        || current.selectedId !== session.note.id || isTextInput(document.activeElement)) return false;
      const targetId = session.note.id;
      if (deletingNoteRef.current === targetId) return true;
      const expectedUpdatedAt = typeof session.note.updatedAt === 'number' && Number.isFinite(session.note.updatedAt)
        ? session.note.updatedAt
        : undefined;
      deletingNoteRef.current = targetId;
      try {
        await withWorkspaceWriteBarrier(async () => {
          await request('note.delete', { id: targetId, ...(expectedUpdatedAt !== undefined ? { expectedUpdatedAt } : {}) });
          state.forgetEntity(targetId);
          state.refresh();
        });
        notify(isEnglishDocument() ? 'Moved to Recently Deleted' : '已移至最近删除');
      } finally {
        if (deletingNoteRef.current === targetId) deletingNoteRef.current = null;
      }
    },
    'file.duplicate': duplicate,
    'file.closeLocked': noteActions.closeLockedNotes,
    'file.import': async () => {
      try {
        const ids = await withWorkspaceWriteBarrier(importFiles);
        if (ids.length) notify(isEnglishDocument()
          ? `Imported ${ids.length} note${ids.length === 1 ? '' : 's'}` : `已导入 ${ids.length} 篇笔记`);
      } finally { state.refresh(); }
    },
    'file.importFolder': async () => {
      const summary = await withWorkspaceWriteBarrier(importFolder);
      if (summary) { state.refresh(); notify(summary); }
    },
    'file.exportAll': async () => { await withWorkspaceWriteBarrier(async () => { if (await exportAllNotes()) notify(isEnglishDocument() ? 'Notes exported' : '笔记已导出'); }); },
    'file.export': () => exportActive('markdown'), 'file.exportText': () => exportActive('text'), 'file.exportHtml': () => exportActive('html'), 'file.exportRtf': () => exportActive('rtf'),
    'file.backup': async () => { await withWorkspaceWriteBarrier(async () => { if (await backupWorkspace(false)) notify(isEnglishDocument() ? 'Backup created' : '备份已创建'); }); },
    'file.restore': () => { setRestoreOpen(true); },
    'file.print': noteActions.printCurrent,
    'file.exportPdf': noteActions.exportPdf,
    'file.openInWindow': async () => { if (!sceneActionNote) return false; await openWindow(sceneActionNote.id); },
    'view.list': () => changeView('list'), 'view.gallery': () => changeView('gallery'),
    'view.notes': () => changeSection('notes'), 'view.pages': () => changeSection('pages'), 'view.pad': () => changeSection('pad'), 'view.map': () => changeSection('map'),
    'view.tags': () => changeSection('tags'), 'view.attachments': () => changeSection('attachments'), 'view.sidebarAttachments': () => changeSection('attachments'), 'view.trash': () => changeSection('trash'),
    'view.sidebar': () => exitFocusOrRun(() => { useWorkspaceStore.getState().toggleSidebar(); }),
    'view.inspector': () => {
      const currentSection = useWorkspaceStore.getState().section;
      if (currentSection === 'notes' || currentSection === 'tags' || currentSection === 'smart-folders') {
        useWorkspaceStore.getState().toggleInspector();
      }
    },
    'view.focus': () => exitFocusOrRun(() => { useWorkspaceStore.getState().setFocusMode(!useWorkspaceStore.getState().focusMode); }),
    'view.back': goBack, 'view.forward': goForward,
    'view.zoomIn': () => preferences.zoom(1), 'view.zoomOut': () => preferences.zoom(-1), 'view.actualSize': () => preferences.zoom(0),
    'help.shortcuts': () => { state.setGlobalSearchOpen(false); setShortcutsOpen(open => !open); },
    'help.welcome': () => { state.setGlobalSearchOpen(false); setShortcutsOpen(false); setWelcomeOpen(true); },
    'help.loadShowcase': async () => { await withWorkspaceWriteBarrier(async () => { const result = record(await request('help.loadShowcase', { language: preferences.value.language, systemLocale: navigator.language })); const id = text(result.targetNoteId) || text(result.noteId) || text(result.id); if (id) { setViewMode('list'); state.navigateTo('notes', id); } state.refresh(); }); },
    'view.language.system': () => preferences.update({ language: 'system' }), 'view.language.zhHans': () => preferences.update({ language: 'zhHans' }), 'view.language.en': () => preferences.update({ language: 'en' }),
  };
  assignEditorCommandHandlers(handlers, command, { swallowUnhandledUndoRedo: true });
  useShellCommands(handlers, onError);
  useMainWindowNavigation({
    onOpen: openEntity, onSelectTag: selectTag, onError,
    onFile: (path) => {
      const generation = storeGeneration.current;
      return withWorkspaceWriteBarrier(async () => {
        if (generation !== storeGeneration.current) return;
        const current = useWorkspaceStore.getState();
        const folderId = destination.current.folderId;
        if (/\.drawio$/i.test(path)) {
          const english = isEnglishDocument();
          const title = path.split(/[\\/]/).at(-1)?.slice(0, -7) || (english ? 'Imported Node Flow' : '导入的节点流图');
          const diagram = record(await request('canvas.import', {
            path, title, folderId, icon: 'square.and.arrow.down', accentHex: '#F08705',
            autoBindNewNodes: false, syncEdgesToNoteLinks: true,
          }));
          if (generation !== storeGeneration.current) return;
          const id = text(diagram.id);
          if (!id) throw new Error(english ? 'The import did not return a diagram ID.' : '导入响应缺少画板 ID。');
          current.setSidebarVisible(true); current.setFocusMode(false);
          current.navigateTo('pad', id);
          notify(english ? `Imported “${title}”` : `已导入“${title}”`);
        } else {
          const id = await importNotePath(path, folderId);
          if (generation !== storeGeneration.current) return;
          setViewMode('list'); current.navigateTo('notes', id);
        }
        current.refresh();
      });
    },
    onNew: createInCurrentSection,
    onOpenPassword: openMasterPassword,
    onQuickNote: () => withWorkspaceWriteBarrier(async () => {
      const id = await ensureQuickNote(preferences.value, state.refresh);
      if (id) {
        setViewMode('list');
        useWorkspaceStore.getState().navigateTo('notes', id, { noteScope: 'quick' });
      }
    }),
  });
  return { state, preferences, authentication, unlock, submitPassword, master, openMasterPassword, welcome, welcomeOpen, setWelcomeOpen, section, selectedId, sessionNoteId, notesActive, viewMode, setViewMode, session, notice, setNotice, onError, notify, dismissNotice, run, navigate, onOpen, openEntity, openNote, openNoteFromNodeFlow, openAttachmentNote, reserveSectionIntent, changeSection, selectRail, create, command, mutateNote, duplicate, noteActions, exportActive, openWindow, beforeMutation,
    importFiles, importFolder, sceneActionNote, setPadActionNote, setMapActionNote,
    settingsOpen: !isTauri() && (settingsOpen || state.section === 'settings'), openSettings, closeSettings: () => { setSettingsOpen(false); closeModalSection(); },
    templatesOpen: templatesOpen || state.section === 'templates', openTemplates: () => setTemplatesOpen(true), closeTemplates: () => { setTemplatesOpen(false); closeModalSection(); },
    openSearch, toggleSearch, searchFolderId, goBack, goForward, toggleSidebar, toggleFocus, changeView, selectTag, shortcutsOpen, setShortcutsOpen, password, setPassword, deleting, setDeleting, filter, setFilter, visibleNoteIds, setVisibleNoteIds, restoreOpen, setRestoreOpen,
    restoreBackup: async () => { await withWorkspaceWriteBarrier(async () => { if (await backupWorkspace(true)) notify(isEnglishDocument() ? 'Workspace restored' : '工作区已恢复'); }); },
    getTemplateFolderId: async () => { const catalog = record(await request('catalog.snapshot', { projection: 'sidebar' })); const current = useWorkspaceStore.getState(); const folders = Array.isArray(catalog.folders) ? catalog.folders : []; const pageFolder = current.section === 'pages' && folders.some((folder) => text(record(folder).id) === current.selectedId) ? current.selectedId : null; return pageFolder || destination.current.folderId || text(catalog.defaultFolderId) || undefined; },
    setCreationDestination, attachmentQuery, setAttachmentQuery };
}
