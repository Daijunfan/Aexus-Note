import { lazy, Suspense, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import type { CSSProperties } from 'react';
import { CircleAlert, CircleCheck, X } from 'lucide-react';
import { resolveSidebarMetrics } from './styles/theme';
import { dispatchWorkspaceCommand, nodeFlowDisplayLabel, registerWorkspaceCommand, resolveInspectorMode, useWorkspaceStore, WORKSPACE_LAYOUT } from './store';
import Sidebar, { ActivityRail } from './components/sidebar';
import type { LibraryData } from './components/sidebar/model';
import { useSidebarProjection } from './components/sidebar/useSidebarProjection';
import NoteInspector from './components/inspector';
import GalleryView from './components/notes/GalleryView';
import { NotePane } from './components/notes/NotePane';
import { AttachmentView } from './components/notes/AttachmentView';
import { TrashView } from './components/notes/TrashView';
import { TemplatesDialog } from './components/notes/TemplatesDialog';
import { PasswordDialog } from './components/notes/PasswordDialog';
import { ConfirmDialog } from './components/common/Dialog';
import { formatForDisplay } from './components/common/formulaDisplay';
import { useLanguage } from './components/common/useLanguage';
import { items, message, record, text } from './components/common/models';
import { checkForAppUpdate, request } from './api';
import type { AppUpdateInfo } from './api';
import { isTauri } from '@tauri-apps/api/core';
import { GlobalSearch } from './components/shell/GlobalSearch';
import { SettingsPanel } from './components/shell/SettingsPanel';
import { ShortcutDialog } from './components/shell/ShortcutDialog';
import { Toolbar } from './components/shell/Toolbar';
import { WelcomeDialog } from './components/shell/WelcomeDialog';
import { useAppController } from './components/shell/useAppController';
import { usePanelPresence } from './components/shell/usePanelPresence';
import { useMoreActions } from './components/shell/useMoreActions';
import { NoteDeleteDialog } from './components/notes/NoteDeleteDialog';
import { getNoteWindowId, getQuickNoteWindowId } from './api/note-output';
import { NoteWindowScene } from './components/shell/NoteWindowScene';
import './components/common/common.css';
import './components/shell/shell.css';
import './components/notes/notes.css';

const PadWorkspace = lazy(() => import('./components/pad'));
const MapWorkspace = lazy(() => import('./components/map'));
const PagesWorkspace = lazy(() => import('./components/workspace'));
const AiSidebar = lazy(() => import('./components/ai/AiSidebar').then((mod) => ({ default: mod.AiSidebar })));
export default function App() {
  const quickId = getQuickNoteWindowId();
  const sceneId = quickId || getNoteWindowId();
  return sceneId ? <NoteWindowScene key={sceneId} sceneId={sceneId} quick={!!quickId} /> : <WorkspaceApp />;
}

const emptyLibrary: LibraryData = { entries: [], folders: [], notes: [], defaultFolderId: null };
const AI_SIDEBAR_WIDTH_KEY = 'aexus:ai-sidebar-width';
const AI_SIDEBAR_MIN = 320;
const AI_SIDEBAR_MAX = 640;
const AI_SIDEBAR_DEFAULT = 390;

function readInitialAiWidth(): number {
  try {
    const raw = Number(window.localStorage.getItem(AI_SIDEBAR_WIDTH_KEY));
    if (Number.isFinite(raw) && raw >= AI_SIDEBAR_MIN && raw <= AI_SIDEBAR_MAX) return Math.round(raw);
  } catch {
    // Ignore storage errors.
  }
  return AI_SIDEBAR_DEFAULT;
}

function WorkspaceApp() {
  const app = useAppController();
  const t = useLanguage();
  const { state, preferences, section, selectedId, session } = app;
  const [library, setLibrary] = useState(emptyLibrary);
  const [searchQuery, setSearchQuery] = useState('');
  const [notesDestination, setNotesDestination] = useState('');
  const [noteSearch, setNoteSearch] = useState<Set<string> | null>(null);
  const searchIsCurrent = useSidebarProjection(() => setNoteSearch(null));
  const activeQuery = searchQuery.trim();
  useEffect(() => {
    if (!activeQuery) { setNoteSearch(null); return; }
    let active = true;
    const timer = window.setTimeout(() => {
      void request('search', { scope: 'notes', projection: 'ids', query: activeQuery }).then(value => {
        if (!active || !searchIsCurrent()) return;
        const ids = items(record(value).results).map(result => text(record(result).id)).filter(Boolean);
        setNoteSearch(new Set(ids));
      }).catch(failure => { if (active && searchIsCurrent()) { setNoteSearch(new Set()); app.onError(message(failure)); } });
    }, 90);
    return () => { active = false; window.clearTimeout(timer); };
  }, [activeQuery, state.revision, searchIsCurrent, app.onError]);
  // Keep previous matching IDs visible while the debounced query is in flight to avoid empty-state flicker.
  const noteSearchIds = activeQuery ? noteSearch : null;
  const scopedNoteSearchIds = useMemo(() => {
    if (!noteSearchIds) return null;
    if (!app.visibleNoteIds) return noteSearchIds;
    const scoped = new Set<string>();
    for (const id of app.visibleNoteIds) if (noteSearchIds.has(id)) scoped.add(id);
    return scoped;
  }, [noteSearchIds, app.visibleNoteIds]);
  const nodeFlowOrigin = state.navigationHistory[state.historyIndex - 1]?.nodeFlowOrigin;
  const host = useRef<HTMLDivElement>(null);
  const [width, setWidth] = useState(window.innerWidth);
  const sidebarHost = useRef<HTMLElement>(null);
  const [discardDraft, setDiscardDraft] = useState(false);
  const drag = useRef<{ pointerId: number; startX: number; startWidth: number; live?: number } | null>(null);
  const [padMounted, setPadMounted] = useState(section === 'pad');
  const [mapMounted, setMapMounted] = useState(section === 'map');
  const [padSplitVisible, setPadSplitVisible] = useState(false);
  const [padCodeDiagram, setPadCodeDiagram] = useState(false);
  const aiSidebarOpen = useWorkspaceStore(s => s.aiSidebarOpen);
  const aiActiveEngineId = useWorkspaceStore(s => s.aiActiveEngineId);
  const toggleAiSidebar = useWorkspaceStore(s => s.toggleAiSidebar);
  const setAiSidebarOpen = useWorkspaceStore(s => s.setAiSidebarOpen);
  const [aiWidth, setAiWidth] = useState<number>(readInitialAiWidth);
  const [aiMounted, setAiMounted] = useState<boolean>(aiSidebarOpen);
  const aiHost = useRef<HTMLDivElement>(null);
  const aiDrag = useRef<{ pointerId: number; startX: number; startWidth: number; live?: number } | null>(null);
  const dockAiSidebar = width >= 1120;
  useEffect(() => {
    if (aiSidebarOpen) setAiMounted(true);
  }, [aiSidebarOpen]);
  useEffect(() => {
    if (!aiSidebarOpen || dockAiSidebar) return;
    const dismiss = (event: KeyboardEvent) => {
      if (event.key !== 'Escape' || event.defaultPrevented || event.isComposing || event.keyCode === 229) return;
      if (document.querySelector('[role="dialog"], [role="alertdialog"], [role="menu"], [aria-expanded="true"][role="combobox"]')) return;
      event.preventDefault();
      setAiSidebarOpen(false);
    };
    window.addEventListener('keydown', dismiss);
    return () => window.removeEventListener('keydown', dismiss);
  }, [aiSidebarOpen, dockAiSidebar, setAiSidebarOpen]);
  useEffect(() => {
    return registerWorkspaceCommand('view.ai', () => {
      useWorkspaceStore.getState().toggleAiSidebar();
      return true;
    }, { priority: 10 });
  }, []);
  const clampAiWidth = (value: number) => {
    const maxAllowed = dockAiSidebar
      ? Math.min(AI_SIDEBAR_MAX, Math.max(AI_SIDEBAR_MIN, width - 380))
      : Math.min(AI_SIDEBAR_MAX, Math.max(AI_SIDEBAR_MIN, width - 48));
    return Math.round(Math.max(AI_SIDEBAR_MIN, Math.min(maxAllowed, value)));
  };
  const persistAiWidth = (next: number) => {
    const clamped = clampAiWidth(next);
    setAiWidth(clamped);
    try { window.localStorage.setItem(AI_SIDEBAR_WIDTH_KEY, String(clamped)); } catch { /* ignore */ }
  };
  const cancelAiResize = useCallback(() => {
    aiDrag.current = null;
    aiHost.current?.style.removeProperty('--ax-ai-live-width');
  }, []);
  useEffect(() => {
    if (!aiSidebarOpen || !dockAiSidebar) cancelAiResize();
  }, [aiSidebarOpen, dockAiSidebar, cancelAiResize]);
  useEffect(() => {
    if (section === 'pad') setPadMounted(true);
    if (section === 'map') setMapMounted(true);
  }, [section]);
  useEffect(() => {
    const node = host.current;
    if (!node) return;
    let rafId: number | null = null;
    const observer = new ResizeObserver((entries) => {
      const size = entries[0]?.contentRect.width;
      if (!size) return;
      const rounded = Math.round(size);
      if (rafId !== null) cancelAnimationFrame(rafId);
      rafId = requestAnimationFrame(() => {
        rafId = null;
        setWidth(prev => (prev === rounded ? prev : rounded));
      });
    });
    observer.observe(node);
    return () => {
      if (rafId !== null) cancelAnimationFrame(rafId);
      observer.disconnect();
    };
  }, []);
  const metrics = resolveSidebarMetrics({ zoomScale: preferences.value.zoomScale, availableWidth: width, isCanvas: section === 'pad' || section === 'map', persistedWidth: state.sidebarWidth });
  const minWidth = Math.min(metrics.maxWidth, Math.max(metrics.minWidth, Math.round(WORKSPACE_LAYOUT.sidebarMinimum * metrics.widthFactor)));
  const clampWidth = (value: number) => Math.round(Math.max(minWidth, Math.min(metrics.maxWidth, value)));
  const sidebarVisible = state.sidebarVisible && !state.focusMode;
  const cancelResize = useCallback(() => {
    drag.current = null;
    sidebarHost.current?.style.removeProperty('--ax-live-width');
  }, []);
  useEffect(() => {
    if (!sidebarVisible) cancelResize();
    const reset = () => { cancelResize(); cancelAiResize(); setLibrary(emptyLibrary); setSearchQuery(''); setNoteSearch(null); setNotesDestination(''); };
    window.addEventListener('aexus:store-replaced', reset);
    return () => window.removeEventListener('aexus:store-replaced', reset);
  }, [cancelResize, cancelAiResize, sidebarVisible]);
  const persistSidebarWidth = (width: number) => {
    // Save the unscaled preference only when the visible divider actually moved.
    if (width === metrics.width) return;
    const sidebarWidth = Math.min(WORKSPACE_LAYOUT.sidebarMaximum, Math.max(WORKSPACE_LAYOUT.sidebarMinimum, Math.round(width / metrics.widthFactor)));
    if (sidebarWidth === state.sidebarWidth) return;
    state.setSidebarWidth(sidebarWidth);
    app.run(() => preferences.update({ sidebarWidth }));
  };
  const showEditor = app.notesActive && app.viewMode === 'list';
  const [notePaneMounted, setNotePaneMounted] = useState(showEditor);
  useEffect(() => {
    if (showEditor) setNotePaneMounted(true);
  }, [showEditor]);
  const canEdit = showEditor && !!session.note && !session.note.isDeleted && (!session.note.isLocked || session.note.isUnlocked);
  const inspectorApplicable = app.notesActive && !!session.note && !session.note.isDeleted && (!session.note.isLocked || session.note.isUnlocked);
  const inspectorVisible = state.inspectorVisible && inspectorApplicable;
  const dockInspector = resolveInspectorMode(width, state, preferences.value.zoomScale) === 'inline';
  const drawerOpen = inspectorVisible && !dockInspector;
  const inspectorHost = useRef<HTMLElement>(null);
  const panel = usePanelPresence(inspectorVisible, inspectorApplicable);
  const search = usePanelPresence(state.isGlobalSearchOpen);
  const shortcuts = usePanelPresence(app.shortcutsOpen);
  const toggleInspector = () => app.run(() => dispatchWorkspaceCommand('view.inspector'));
  const remaining = width - (state.focusMode ? 0 : metrics.railWidth) - (sidebarVisible ? metrics.width : 0);
  const inspectorWidth = dockInspector ? Math.min(320, Math.max(250, remaining - 540)) : Math.min(295, Math.max(265, width - 80));
  const closeInspector = state.setInspectorVisible;
  useLayoutEffect(() => {
    const drawer = inspectorHost.current;
    if (!drawerOpen || !drawer || document.querySelector('[aria-modal="true"]')) return;
    if (!drawer.contains(document.activeElement)) drawer.focus({ preventScroll: true });
  }, [drawerOpen]);
  useEffect(() => {
    if (!drawerOpen) return;
    const dismiss = (event: KeyboardEvent) => {
      if (event.key !== 'Escape' || event.defaultPrevented || event.isComposing || event.keyCode === 229) return;
      if (document.querySelector('[role="dialog"], [role="alertdialog"], [role="menu"], [aria-expanded="true"][role="combobox"]')) return;
      event.preventDefault();
      closeInspector(false);
      host.current?.querySelector<HTMLElement>('.ax-toolbar-inspector')?.focus({ preventScroll: true });
    };
    window.addEventListener('keydown', dismiss);
    return () => window.removeEventListener('keydown', dismiss);
  }, [drawerOpen, closeInspector]);
  const more = useMoreActions(app);
  const [updateVersion, setUpdateVersion] = useState<string | null>(null);
  useEffect(() => {
    if (!isTauri()) return;
    let active = true;
    const onChecked = (event: Event) => {
      const detail = (event as CustomEvent<AppUpdateInfo>).detail;
      if (active && detail) setUpdateVersion(detail.hasUpdate ? detail.latestVersion : null);
    };
    window.addEventListener('aexus:update-checked', onChecked);
    const timer = window.setTimeout(() => {
      void checkForAppUpdate().then((info) => {
        if (active) setUpdateVersion(info.hasUpdate ? info.latestVersion : null);
      }).catch(() => undefined);
    }, 5000);
    return () => {
      active = false;
      window.clearTimeout(timer);
      window.removeEventListener('aexus:update-checked', onChecked);
    };
  }, []);
  const showDrawer = panel.present && !dockInspector;
  const inspector = panel.present && session.note && !session.revalidatingMask ? <NoteInspector onClose={drawerOpen ? () => closeInspector(false) : undefined} noteId={session.note.id} note={session.note} document={session.note.document} revision={state.revision} onOpenNote={app.openNote} onOpenEntity={app.openEntity} onNotice={app.notify} onChanged={state.refresh} onError={app.onError} /> : null;
  return <div ref={host} className={`ax-app${state.focusMode ? ' ax-focus-mode' : ''}`} data-section={section}
    onContextMenu={event => {
      if (event.defaultPrevented) return;
      const target = event.target instanceof Element ? event.target : null;
      if (target?.closest('input, textarea, [contenteditable="true"]')) return;
      event.preventDefault();
    }}>
    <Toolbar activeSection={section} sidebarVisible={sidebarVisible} inspectorVisible={section === 'pad' ? padSplitVisible : inspectorVisible} aiSidebarOpen={aiSidebarOpen} aiActiveEngineId={aiActiveEngineId} canEdit={canEdit} showEditorTools={showEditor && (section !== 'tags' || !!session.note)} showInspectorToggle={(section === 'pad' && !padCodeDiagram) || inspectorApplicable} showNewNote={section !== 'pages' || !sidebarVisible} zoomScale={preferences.value.zoomScale} searchOpen={state.isGlobalSearchOpen} searchQuery={activeQuery} searchCount={scopedNoteSearchIds?.size ?? 0} onClearSearch={() => setSearchQuery('')}
      canGoBack={state.canNavigateBack} canGoForward={state.canNavigateForward} onBack={() => app.run(app.goBack)} onForward={() => app.run(app.goForward)}
      onEditHistory={id => app.run(() => dispatchWorkspaceCommand(id))}
      nodeFlowLabel={nodeFlowOrigin ? formatForDisplay(nodeFlowDisplayLabel(nodeFlowOrigin)) || t('节点流图', 'Node Flow') : undefined} onSidebar={app.toggleSidebar} onInspector={toggleInspector} onToggleAiSidebar={toggleAiSidebar} onNew={() => app.run(() => app.create(section === 'pad' ? 'pad' : section === 'map' ? 'map' : 'notes'))} onSearch={app.toggleSearch} onEditorCommand={app.command} onCompileToPad={() => app.run(app.noteActions.compileToPad)} moreItems={more} />
    {preferences.error && !app.settingsOpen && <div className="ax-settings-error-bar" role="status">
      <button type="button" className="ax-settings-error" onClick={app.openSettings} title={message(preferences.error)}>
        <CircleAlert size={12} aria-hidden="true" /><span>{t('设置加载失败 · 点击重试', 'Settings unavailable · Open to retry')}</span>
      </button>
    </div>}
    <div className="ax-workspace ax-shell-client">
      {!state.focusMode && <div className="ax-rail-host" inert={drawerOpen} style={{ width: metrics.railWidth }} data-workspace-focus="sidebar"><ActivityRail language={preferences.value.language} onLanguageChange={language => preferences.update({ language })} section={section} sidebarExpanded={sidebarVisible} onSectionChange={app.selectRail} onSettings={app.openSettings} onError={app.onError} updateVersion={updateVersion} /></div>}
      <aside ref={sidebarHost} className="ax-sidebar-host" hidden={!sidebarVisible} inert={!sidebarVisible || drawerOpen} aria-hidden={!sidebarVisible} style={{ '--ax-sidebar-width': `${metrics.width}px` } as CSSProperties} data-workspace-focus="sidebar"><Sidebar library={library} onLibraryChange={setLibrary} section={section} attachmentKind={app.filter.attachmentKind ?? null} selectedId={selectedId} revision={state.revision} onSelect={app.onOpen} onReserveSectionIntent={app.reserveSectionIntent} onSectionChange={app.changeSection} onChanged={state.refresh} onError={app.onError} onFilterChange={app.setFilter} onBeforeMutation={app.beforeMutation} onCreationDestinationChange={app.setCreationDestination} onVisibleNotesChange={app.setVisibleNoteIds} defaultSort={preferences.value.defaultSort} sortDirection={preferences.value.sortDirection} newNoteStartsWith={preferences.value.newNoteStartsWith} noteQuery={searchQuery} noteSearchIds={noteSearchIds} onNoteQueryChange={setSearchQuery} onNoteDestinationChange={setNotesDestination} /></aside>
      {sidebarVisible && <div className="ax-sidebar-resizer" inert={drawerOpen} role="separator" aria-label={t('调整侧边栏宽度', 'Resize Sidebar')} aria-orientation="vertical" aria-valuemin={minWidth} aria-valuemax={metrics.maxWidth} aria-valuenow={metrics.width} tabIndex={0}
        onPointerDown={(event) => {
          if (event.button !== 0 || !event.isPrimary || drag.current) return;
          // WebKit can otherwise start dragging the row that slides under the original press.
          event.preventDefault();
          event.currentTarget.setPointerCapture(event.pointerId);
          drag.current = { pointerId: event.pointerId, startX: event.clientX, startWidth: metrics.width };
        }}
        onPointerMove={(event) => {
          const active = drag.current;
          if (!active || active.pointerId !== event.pointerId) return;
          const movement = event.clientX - active.startX;
          if (active.live === undefined && Math.abs(movement) < 1) return;
          active.live = clampWidth(active.startWidth + movement);
          sidebarHost.current?.style.setProperty('--ax-live-width', active.live + 'px');
        }}
        onPointerUp={(event) => {
          const active = drag.current;
          if (!active || active.pointerId !== event.pointerId) return;
          cancelResize();
          if (event.currentTarget.hasPointerCapture(event.pointerId)) event.currentTarget.releasePointerCapture(event.pointerId);
          if (active.live !== undefined) persistSidebarWidth(active.live);
        }}
        onLostPointerCapture={(event) => { if (drag.current?.pointerId === event.pointerId) cancelResize(); }}
        onPointerCancel={(event) => { if (drag.current?.pointerId === event.pointerId) cancelResize(); }}
        onKeyDown={(event) => {
          if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
          event.preventDefault();
          persistSidebarWidth(clampWidth(metrics.width + (event.key === 'ArrowLeft' ? -10 : 10)));
        }} />}
      <main className="ax-detail" inert={drawerOpen} data-workspace-focus={showEditor ? 'editor' : section === 'pad' || section === 'map' ? 'canvas' : 'sidebar'}>
        {(padMounted || section === 'pad') && <div className="ax-studio-pane" hidden={section !== 'pad'} aria-hidden={section !== 'pad'} inert={section !== 'pad'}><Suspense><PadWorkspace getTemplateFolderId={app.getTemplateFolderId} isActive={section === 'pad'} selectedId={state.selectedBySection.pad} onSelect={(id) => { if (useWorkspaceStore.getState().section === 'pad') { app.reserveSectionIntent(); state.select(id); } }} onOpenNote={app.openNoteFromNodeFlow} onSplitVisibilityChange={setPadSplitVisible} onCodeDiagramModeChange={setPadCodeDiagram} onActionNoteChange={app.setPadActionNote} /></Suspense></div>}
        {(mapMounted || section === 'map') && <div className="ax-studio-pane" hidden={section !== 'map'} aria-hidden={section !== 'map'} inert={section !== 'map'}><Suspense><MapWorkspace selectedId={state.selectedBySection.map} onSelect={(id) => { if (useWorkspaceStore.getState().section === 'map') { app.reserveSectionIntent(); state.select(id); } }} onOpenNote={app.openNote} onActionNoteChange={app.setMapActionNote} /></Suspense></div>}
        {section === 'pages' && <Suspense><PagesWorkspace selectedId={selectedId} onSelect={state.select} onOpenNote={app.openNote} onNotice={app.notify} /></Suspense>}
        {section === 'attachments' && <AttachmentView revision={state.revision} selectedId={selectedId} kind={app.filter.attachmentKind} showsCategoryTabs={!sidebarVisible}
          query={app.attachmentQuery} onQueryChange={app.setAttachmentQuery} onKindChange={attachmentKind => app.setFilter({ attachmentKind })}
          onSelect={state.select} onOpenNote={app.openAttachmentNote} onChanged={state.refresh} />}
        {section === 'trash' && <TrashView revision={state.revision} kind={app.filter.trashKind} onOpen={app.onOpen} onChanged={state.refresh} onBeforeMutation={app.beforeMutation} />}
        {app.notesActive && app.viewMode === 'gallery' && <GalleryView revision={state.revision} selectedId={selectedId} noteIds={scopedNoteSearchIds ?? app.visibleNoteIds} destination={activeQuery ? t('搜索结果', 'Search Results') : notesDestination || t('全部笔记', 'All Notes')} query={searchQuery} onQueryChange={setSearchQuery} groupByDate={preferences.value.groupByDate} sort={preferences.value.defaultSort} direction={preferences.value.sortDirection} onSelect={(id) => app.run(() => app.navigate(section, id))} onOpen={(id) => app.onOpen(id, 'notes')} onChanged={state.refresh} onError={app.onError} onLock={(id, mode = 'lock') => app.setPassword({ id, mode })} onOpenInNewWindow={(id) => app.run(() => app.openWindow(id))} />}
        {(notePaneMounted || showEditor) && <div className="ax-studio-pane" hidden={!showEditor} aria-hidden={!showEditor} inert={!showEditor}><NotePane mainScene library={section === 'notes' ? library : undefined} active={showEditor} note={session.note} selectedId={app.sessionNoteId} scrollTargetId={showEditor && state.activeTarget.id === app.sessionNoteId ? state.activeTarget.subId ?? undefined : undefined} loading={session.loading} revalidatingMask={session.revalidatingMask} error={session.error} saveState={session.saveState} saveError={session.saveError} saveConflict={session.saveConflict} revision={state.revision} preferences={preferences.value} onChange={session.updateDocument} onRetry={session.reload} onRetrySave={() => app.run(session.retrySave)} onDiscardDraft={() => setDiscardDraft(true)} onSaveDraftAsNew={() => app.run(async () => { const id = await session.saveDraftAsNew(); app.openNote(id); })} onNew={() => app.run(() => app.create('notes'))} onSelectTag={app.selectTag} unlock={app.unlock} onRestore={() => app.run(() => app.mutateNote('note.restore'))} onOpen={app.onOpen} onError={app.onError} onChanged={state.refresh} /></div>}
      </main>
      {showDrawer && <button type="button" className="ax-inspector-scrim" aria-label={t('关闭检查器', 'Close Inspector')} onClick={() => state.setInspectorVisible(false)} data-closing={panel.closing || undefined} inert={panel.closing} />}
      {panel.present && <aside ref={inspectorHost} tabIndex={drawerOpen ? -1 : undefined} data-workspace-focus="sidebar" aria-label={t('检查器', 'Inspector')} className={`ax-inspector-host${dockInspector ? '' : ' ax-inspector-drawer'}`} style={{ '--inspector-width': inspectorWidth + 'px' } as CSSProperties}
        data-closing={panel.closing || undefined} inert={panel.closing} aria-hidden={panel.closing} onAnimationEnd={panel.finishExit}>{inspector}</aside>}
      {aiSidebarOpen && !dockAiSidebar && <button type="button" className="ax-ai-scrim" aria-label={t('收起 AI 边栏', 'Close AI Sidebar')} onClick={() => setAiSidebarOpen(false)} />}
      {aiSidebarOpen && dockAiSidebar && <div className="ax-ai-resizer" role="separator" aria-label={t('调整 AI 边栏宽度', 'Resize AI Sidebar')} aria-orientation="vertical" aria-valuemin={AI_SIDEBAR_MIN} aria-valuemax={AI_SIDEBAR_MAX} aria-valuenow={aiWidth} tabIndex={0}
        onPointerDown={(event) => {
          if (event.button !== 0 || !event.isPrimary || aiDrag.current) return;
          event.preventDefault();
          event.currentTarget.setPointerCapture(event.pointerId);
          aiDrag.current = { pointerId: event.pointerId, startX: event.clientX, startWidth: aiWidth };
        }}
        onPointerMove={(event) => {
          const active = aiDrag.current;
          if (!active || active.pointerId !== event.pointerId) return;
          const movement = active.startX - event.clientX;
          if (active.live === undefined && Math.abs(movement) < 1) return;
          active.live = clampAiWidth(active.startWidth + movement);
          aiHost.current?.style.setProperty('--ax-ai-live-width', `${active.live}px`);
        }}
        onPointerUp={(event) => {
          const active = aiDrag.current;
          if (!active || active.pointerId !== event.pointerId) return;
          cancelAiResize();
          if (event.currentTarget.hasPointerCapture(event.pointerId)) event.currentTarget.releasePointerCapture(event.pointerId);
          if (active.live !== undefined) persistAiWidth(active.live);
        }}
        onLostPointerCapture={(event) => { if (aiDrag.current?.pointerId === event.pointerId) cancelAiResize(); }}
        onPointerCancel={(event) => { if (aiDrag.current?.pointerId === event.pointerId) cancelAiResize(); }}
        onKeyDown={(event) => {
          if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
          event.preventDefault();
          persistAiWidth(aiWidth + (event.key === 'ArrowLeft' ? 12 : -12));
        }} />}
      {(aiMounted || aiSidebarOpen) && <div ref={aiHost} className={`ax-ai-host${dockAiSidebar ? '' : ' ax-ai-drawer'}`} hidden={!aiSidebarOpen} aria-hidden={!aiSidebarOpen} inert={!aiSidebarOpen} style={{ '--ax-ai-width': `${clampAiWidth(aiWidth)}px` } as CSSProperties}>
        <Suspense fallback={null}><AiSidebar open={aiSidebarOpen} onClose={() => setAiSidebarOpen(false)} zoomScale={preferences.value.zoomScale} activeNoteTitle={session.note?.title ?? null} activeNoteFolderId={session.note?.folderId ?? null} workspaceRevision={state.revision} onError={app.onError} /></Suspense>
      </div>}
    </div>
    {search.present && <GlobalSearch initialQuery="" folderId={app.searchFolderId} onClose={() => state.setGlobalSearchOpen(false)} onOpen={app.onOpen} onNew={(kind) => app.run(() => app.create(kind))} onShortcuts={() => app.setShortcutsOpen(true)} onInspector={toggleInspector} closing={search.closing} onExit={search.finishExit} />}
    {app.settingsOpen && <SettingsPanel onImportFiles={app.importFiles} onImportFolder={app.importFolder} authentication={app.authentication} value={preferences.value} error={preferences.error} onChange={preferences.update} onClose={app.closeSettings} onChanged={state.refresh} onNotice={app.notify} onBeforeMutation={app.beforeMutation} onReload={preferences.reload} />}
    {app.templatesOpen && <TemplatesDialog revision={state.revision} getFolderId={app.getTemplateFolderId} sourceNoteId={canEdit ? session.note?.id : undefined} onClose={app.closeTemplates} onCreated={app.openNote} onChanged={state.refresh} onBeforeMutation={app.beforeMutation} />}
    {app.welcomeOpen && <WelcomeDialog onClose={app.welcome.close} busy={app.welcome.busy} error={app.welcome.error} />}
    {shortcuts.present && <ShortcutDialog onClose={() => app.setShortcutsOpen(false)} closing={shortcuts.closing} onExit={shortcuts.finishExit} />}
    {discardDraft && <ConfirmDialog title={t('重新载入已保存版本？', 'Reload the Saved Version?')} description={t('当前未保存的草稿会被后端最新版本替换。若要保留内容，请先保存为新笔记。', 'The unsaved draft will be replaced with the latest saved version. Save it as a new note first to keep your changes.')} confirmLabel={t('重新载入', 'Reload')} destructive onClose={() => setDiscardDraft(false)} onConfirm={async () => { await session.discardDraft(); }} />}
    {app.restoreOpen && <ConfirmDialog title={t('恢复工作区备份', 'Restore Workspace Backup')} description={t('恢复会替换当前工作区的笔记、页面、画板和设置。', 'Restoring replaces the notes, pages, pads and settings in this workspace.')} confirmLabel={t('选择备份…', 'Choose Backup…')} destructive onClose={() => app.setRestoreOpen(false)} onConfirm={app.restoreBackup} />}
    {app.password && <PasswordDialog mode={app.password.mode} passwordHint={app.master.hint} onClose={() => app.setPassword(null)} onSubmit={app.submitPassword} />}
    {app.deleting && <NoteDeleteDialog note={app.deleting} onClose={() => app.setDeleting(null)} onDeleted={(id) => { state.forgetEntity(id); state.refresh(); }} />}
    <WorkspaceToast notice={(app.settingsOpen || app.templatesOpen || app.welcomeOpen || shortcuts.present || discardDraft || app.restoreOpen || !!app.password || !!app.deleting) ? null : app.notice} elevated={section === 'pad' || section === 'map'} avoidDrawer={aiSidebarOpen && !dockAiSidebar} onDismiss={app.dismissNotice} />
  </div>;
}

function WorkspaceToast({ notice, elevated, avoidDrawer, onDismiss }: { notice: { text: string; error: boolean } | null; elevated?: boolean; avoidDrawer?: boolean; onDismiss: () => void }) {
  const t = useLanguage();
  const last = useRef(notice);
  useEffect(() => { if (notice) last.current = notice; }, [notice]);
  const presence = usePanelPresence(!!notice);
  const current = notice ?? last.current;
  if (!presence.present || !current) return null;
  const Icon = current.error ? CircleAlert : CircleCheck;
  return createPortal(<div className={`ax-toast${current.error ? ' ax-toast-error' : ''}`} role={current.error ? 'alert' : 'status'}
    data-elevated={elevated ? 'true' : undefined}
    data-avoid-drawer={avoidDrawer ? 'true' : undefined}
    data-closing={presence.closing || undefined} aria-hidden={presence.closing || undefined} onAnimationEnd={presence.finishExit}>
    <Icon size={13} fill="currentColor" aria-hidden="true" /><span>{current.text}</span>
    {current.error && <button type="button" className="ax-toast-dismiss" aria-label={t('关闭提示', 'Dismiss')} onClick={onDismiss}><X size={12} /></button>}
  </div>, document.body);
}
