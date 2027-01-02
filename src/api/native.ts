import { invoke, isTauri } from '@tauri-apps/api/core';
import { listen } from '@tauri-apps/api/event';
import { getCurrentWindow } from '@tauri-apps/api/window';
import type { UnlistenFn } from '@tauri-apps/api/event';
import {
  acquireWorkspaceInert,
  dispatchWorkspaceCommand,
  isTextEditingTarget,
  isWorkspaceInert,
  useWorkspaceStore,
  withWorkspaceWriteBarrier,
} from '../store';
import { isEnglishDocument } from '../components/common/useLanguage';
import type { WorkspaceSection } from '../types';
import { applyPlatform } from '../styles/theme';
import { getPlatform } from './platform';
import { notifyStoreReplaced } from './store-events';
import { dispatchNoteEviction, notifyNoteVisibilityInvalidated } from './visibility-events';
import { createNativeCloseCoordinator } from './native-close';
import type { NativeCloseRequest } from './native-close';
import { installNativeActivity } from './native-activity';
import { openSettingsWindow } from './settings-window';

export interface DesktopIntegrationOptions {
  onError?: (error: Error) => void;
  onUnhandledCommand?: (id: string) => void;
}

const clients = new Set<DesktopIntegrationOptions>();
let sharedInitialization: Promise<() => void> | null = null;
let referenceCount = 0;

function reportError(value: unknown): void {
  const error = value instanceof Error ? value : new Error(String(value));
  const handlers = [...clients].filter((client) => client.onError);
  if (handlers.length > 0) handlers.forEach((client) => client.onError?.(error));
  else window.dispatchEvent(new CustomEvent('aexus:operation-error', { detail: { error } }));
}

async function routeMenuCommand(id: string): Promise<void> {
  if (isWorkspaceInert() || document.querySelector('[role="alertdialog"][aria-modal="true"]')) return;
  const state = useWorkspaceStore.getState();
  if (state.isComposing) return;
  if (id === 'file.delete' && (
    isTextEditingTarget(document.activeElement) ||
    (state.focusContext !== 'tree' && state.focusContext !== 'canvas')
  )) return;
  if (await dispatchWorkspaceCommand(id)) return;
  const sections: Record<string, WorkspaceSection> = {
    'view.notes': 'notes', 'view.pad': 'pad', 'view.map': 'map',
    'view.pages': 'pages', 'view.tags': 'tags', 'view.attachments': 'attachments', 'view.sidebarAttachments': 'attachments',
    'view.trash': 'trash', 'file.fromTemplate': 'templates',
  };
  if (sections[id]) {
    await withWorkspaceWriteBarrier(() => useWorkspaceStore.getState().setSection(sections[id]));
    return;
  }
  switch (id) {
    case 'app.settings': await openSettingsWindow(isEnglishDocument() ? 'Settings' : '设置'); return;
    case 'view.sidebar': state.toggleSidebar(); return;
    case 'view.inspector': state.toggleInspector(); return;
    case 'view.focus': state.setFocusMode(!state.focusMode); return;
    case 'view.back':
      await withWorkspaceWriteBarrier(() => useWorkspaceStore.getState().navigateBack());
      return;
    case 'view.forward':
      await withWorkspaceWriteBarrier(() => useWorkspaceStore.getState().navigateForward());
      return;
    case 'edit.link':
    case 'edit.searchNotes':
    case 'edit.searchEverything':
    case 'file.quickOpen':
      state.setGlobalSearchOpen(true);
      return;
    default:
      clients.forEach((client) => client.onUnhandledCommand?.(id));
      window.dispatchEvent(new CustomEvent('aexus:unhandled-command', { detail: { id } }));
  }
}

async function installIntegration(): Promise<() => void> {
  applyPlatform(getPlatform());
  const compositionStart = () => useWorkspaceStore.getState().setComposing(true);
  const compositionEnd = () => useWorkspaceStore.getState().setComposing(false);
  document.addEventListener('compositionstart', compositionStart, true);
  document.addEventListener('compositionend', compositionEnd, true);
  const cleanups: Array<() => void> = [
    () => document.removeEventListener('compositionstart', compositionStart, true),
    () => document.removeEventListener('compositionend', compositionEnd, true),
  ];
  if (!isTauri()) return () => cleanups.reverse().forEach((cleanup) => cleanup());
  // Own one lease from listener installation through the native readiness
  // handshake. Overlapping close/flush owners cannot restore this lease early.
  const windowLabel = getCurrentWindow().label;
  const releaseReadiness = acquireWorkspaceInert();
  cleanups.push(releaseReadiness);
  cleanups.push(installNativeActivity(reportError));

  const menuTasks = new Set<Promise<void>>();
  const closeCoordinator = createNativeCloseCoordinator(menuTasks, reportError);
  cleanups.push(() => closeCoordinator.dispose());
  let refreshFrame: number | null = null;
  let noteRefreshTimer: number | null = null;

  const trackCommand = (command: Promise<void>) => {
    const task = command.catch(reportError);
    menuTasks.add(task);
    void task.finally(() => menuTasks.delete(task));
  };

  // Like the native key monitor, navigate even when the editor owns Cmd+[ / Cmd+].
  const mac = getPlatform() === 'macos';
  const historyKey = (event: KeyboardEvent) => {
    if (!event.altKey || event.shiftKey || windowLabel !== 'main'
      || (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight')) return;
    const primaryOnly = mac ? event.metaKey && !event.ctrlKey : event.ctrlKey && !event.metaKey;
    if (!primaryOnly || event.defaultPrevented || event.repeat || event.isComposing || event.keyCode === 229
      || closeCoordinator.pending || isWorkspaceInert()) return;
    const state = useWorkspaceStore.getState();
    const back = event.key === 'ArrowLeft';
    if (state.isComposing || !(back ? state.canNavigateBack : state.canNavigateForward)
      || document.querySelector('[aria-modal="true"]')) return;
    event.preventDefault();
    event.stopPropagation();
    trackCommand(routeMenuCommand(back ? 'view.back' : 'view.forward'));
  };
  window.addEventListener('keydown', historyKey, true);
  cleanups.push(() => window.removeEventListener('keydown', historyKey, true));

  const registrations = await Promise.allSettled([
    listen<{ id: string }>('aexus://menu', ({ payload }) => {
      if (closeCoordinator.pending || isWorkspaceInert()) return;
      trackCommand(routeMenuCommand(payload.id));
    }),
    listen<NativeCloseRequest>('aexus://close-requested', ({ payload }) => {
      closeCoordinator.request(payload);
    }),
    listen<NativeCloseRequest>('aexus://close-cancelled', ({ payload }) => {
      closeCoordinator.cancel(payload);
    }),
    listen<{ error: string }>('aexus://native-service-error', ({ payload }) => {
      reportError(payload.error);
    }),
    listen<{ operation: string }>('aexus://store-replaced', ({ payload }) => {
      notifyStoreReplaced(payload.operation);
    }),
    listen<{ operation: string; id?: string; sourceWindow?: string; revokedNoteIds?: string[]; purgedNoteIds?: string[] }>('aexus://data-changed', ({ payload }) => {
      // Mask projections immediately, even if an unrelated event already scheduled this frame.
      notifyNoteVisibilityInvalidated(payload.operation, payload.id, payload.revokedNoteIds);
      dispatchNoteEviction(payload.operation, payload.id, payload.purgedNoteIds);
      if (payload.operation === 'settings.update' || payload.operation === 'gui.reload') {
        window.dispatchEvent(new CustomEvent('aexus:settings-changed'));
        if (payload.operation === 'settings.update' && !payload.revokedNoteIds?.length && !payload.purgedNoteIds?.length) {
          return;
        }
      }
      if (['native.auth.changed', 'security.setPassword', 'security.changePassword'].includes(payload.operation)) {
        window.dispatchEvent(new Event('aexus:auth-changed'));
      }
      // Only debounce our own window's routine content saves. Peer edits,
      // structural tree mutations and revoked credentials revalidate immediately.
      const isOwnWindow = payload.sourceWindow === windowLabel
        && !payload.revokedNoteIds?.length && !payload.purgedNoteIds?.length;
      const ownContentSave = isOwnWindow && (
        (payload.operation === 'note.update' && !!payload.id
          && document.activeElement?.closest('.ax-note-editor[data-note-id]')?.getAttribute('data-note-id') === payload.id)
        || payload.operation === 'pages.update'
        || payload.operation === 'blocks.update'
        || payload.operation === 'workspace.item.update'
        || payload.operation === 'workspace.view.update'
        || payload.operation === 'canvas.update'
        || payload.operation === 'canvas.detached.update'
        || payload.operation === 'topology.update'
        || payload.operation === 'topology.detached.update'
      );
      if (ownContentSave) {
        if (refreshFrame !== null) return;
        if (noteRefreshTimer !== null) window.clearTimeout(noteRefreshTimer);
        noteRefreshTimer = window.setTimeout(() => {
          noteRefreshTimer = null;
          useWorkspaceStore.getState().refresh();
        }, 900);
        return;
      }
      if (noteRefreshTimer !== null) { window.clearTimeout(noteRefreshTimer); noteRefreshTimer = null; }
      if (refreshFrame !== null) return;
      refreshFrame = requestAnimationFrame(() => {
        refreshFrame = null;
        useWorkspaceStore.getState().refresh();
      });
    }),
  ]);
  const listeners: UnlistenFn[] = [];
  for (const registration of registrations) {
    if (registration.status === 'fulfilled') listeners.push(registration.value);
  }
  cleanups.push(() => listeners.forEach((unlisten) => unlisten()));
  cleanups.push(() => {
    if (refreshFrame !== null) cancelAnimationFrame(refreshFrame);
    if (noteRefreshTimer !== null) window.clearTimeout(noteRefreshTimer);
  });
  const failure = registrations.find((registration) => registration.status === 'rejected');
  if (failure?.status === 'rejected') {
    cleanups.reverse().forEach((cleanup) => cleanup());
    throw failure.reason;
  }

  let previousContext = '';
  const synchronizeMenuContext = () => {
    const state = useWorkspaceStore.getState();
    const active = document.activeElement;
    const textEditing = isTextEditingTarget(active);
    const modalOpen = !!document.querySelector('[aria-modal="true"]');
    const interactive = !isWorkspaceInert() && !state.isComposing && !modalOpen;
    const padActive = state.section === 'pad';
    const padCanvasFocused = interactive && padActive && (active?.matches('.pad-drawio-frame') === true
      || (state.focusContext === 'canvas' && !textEditing));
    const main = document.querySelector('.ax-app[data-section]');
    const focusedNote = active?.closest('.ProseMirror')?.closest('.ax-note-editor[data-readonly="false"]');
    const focusedAnyNote = active?.closest('.ax-note-editor');
    // A Notes scene still owns formatting after focus moves to its sidebar or toolbar.
    const noteHost = main?.querySelector('.ax-detail .ax-note-pane') ?? (main ? null : document.body);
    const sceneNote = noteHost?.querySelector('.ax-note-editor[data-readonly="false"]');
    const anySceneNote = noteHost?.querySelector('.ax-note-editor');
    const editor = focusedNote ?? sceneNote;
    const findEditor = focusedAnyNote ?? anySceneNote;
    const canFormatNote = interactive && !padCanvasFocused && !!editor
      && !editor.closest('[hidden], [inert], [data-revalidating-mask="true"]');
    const canFindNote = interactive && !padCanvasFocused && !!findEditor
      && !findEditor.closest('[hidden], [inert], [data-revalidating-mask="true"]');
    const noteSection = state.section === 'notes' || state.section === 'tags' || state.section === 'smart-folders';
    const context = {
      padActive,
      inspectorVisible: padActive ? !!main?.querySelector('.pad-split-pane:not([hidden])') : state.inspectorVisible,
      focusMode: state.focusMode,
      canToggleInspector: windowLabel !== 'main' || padActive || (noteSection && !!state.selectedId),
      canDelete: interactive && !textEditing && (state.focusContext === 'tree' || state.focusContext === 'canvas'),
      canFormatNote,
      padCanvasFocused,
      canFind: canFindNote || (interactive && padActive),
      canNavigateBack: interactive && state.canNavigateBack,
      canNavigateForward: interactive && state.canNavigateForward,
    };
    const key = JSON.stringify(context);
    if (key === previousContext) return;
    previousContext = key;
    void invoke('set_menu_context', { context }).catch((error: unknown) => {
      if (previousContext === key) previousContext = '';
      reportError(error);
    });
  };
  let contextFrame: number | null = null;
  let contextTimer: number | null = null;
  const scheduleContext = () => {
    if (isTextEditingTarget(document.activeElement)) {
      if (contextTimer !== null) window.clearTimeout(contextTimer);
      contextTimer = window.setTimeout(() => { contextTimer = null; synchronizeMenuContext(); }, 140);
      return;
    }
    if (contextTimer !== null) { window.clearTimeout(contextTimer); contextTimer = null; }
    if (contextFrame !== null) return;
    contextFrame = requestAnimationFrame(() => { contextFrame = null; synchronizeMenuContext(); });
  };
  // Text nodes, editor decorations, AI streaming chunks and canvas objects do not
  // change menu ownership. Only watch insertion/removal of a relevant host, and
  // skip deep subtree queries inside high-churn editor/AI/canvas containers.
  const menuHosts = '.ax-note-editor, .ax-note-pane, .ax-app[data-section], .pad-split-pane, [aria-modal="true"]';
  const ignoredChurnSubtree = '.ProseMirror, .ax-ai-feed, .ax-ai-messages, .map-canvas, .pad-drawio-frame';
  const containsHost = (nodes: NodeList, target: Node) => {
    if (target instanceof Element && target.closest(ignoredChurnSubtree)) {
      for (const node of nodes) {
        if (node instanceof Element && node.matches('[aria-modal="true"]')) return true;
      }
      return false;
    }
    for (const node of nodes) {
      if (!(node instanceof Element)) continue;
      if (node.matches(menuHosts)) return true;
      if (node.childElementCount > 0 && !node.matches(ignoredChurnSubtree) && node.querySelector(menuHosts)) return true;
    }
    return false;
  };
  const menuObserver = new MutationObserver(records => {
    if (records.some(record => {
      if (record.type === 'attributes') {
        return record.target instanceof Element && (record.target.matches(menuHosts) || record.target.matches('[hidden], [inert], [data-workspace-busy]'));
      }
      return containsHost(record.addedNodes, record.target) || containsHost(record.removedNodes, record.target);
    })) scheduleContext();
  });
  menuObserver.observe(document.body, { subtree: true, childList: true, attributes: true,
    attributeFilter: ['data-readonly', 'data-section', 'data-revalidating-mask', 'data-workspace-busy', 'aria-modal', 'hidden', 'inert'] });
  document.addEventListener('focusin', scheduleContext, true);
  document.addEventListener('focusout', scheduleContext, true);
  cleanups.push(() => {
    document.removeEventListener('focusin', scheduleContext, true);
    document.removeEventListener('focusout', scheduleContext, true);
    menuObserver.disconnect();
    if (contextFrame !== null) cancelAnimationFrame(contextFrame);
    if (contextTimer !== null) window.clearTimeout(contextTimer);
  });
  cleanups.push(useWorkspaceStore.subscribe((next, previous) => {
    if (next.section !== previous.section || next.focusContext !== previous.focusContext
      || next.focusMode !== previous.focusMode || next.inspectorVisible !== previous.inspectorVisible
      || Boolean(next.selectedId) !== Boolean(previous.selectedId)
      || next.isComposing !== previous.isComposing || next.canNavigateBack !== previous.canNavigateBack
      || next.canNavigateForward !== previous.canNavigateForward) scheduleContext();
  }));
  synchronizeMenuContext();

  try {
    let retiredWhileBlocked = false;
    for (;;) {
      const accepted = await invoke<boolean>('frontend_ready', { ready: true });
      if (accepted === true) break;
      if (accepted !== false) {
        throw new Error('The native workspace readiness response is invalid.');
      }
      // A committing writer cannot include this new editor. Retire any old
      // projection now, but keep listeners and the readiness lease throughout.
      if (!retiredWhileBlocked) {
        notifyStoreReplaced('workspace.ready');
        retiredWhileBlocked = true;
      }
      await new Promise<void>((resolve) => window.setTimeout(resolve, 100));
    }
    // Registration can join an already collecting close/lock/quit cohort.
    // Let that coordinator finish before the initial readiness owner releases.
    await closeCoordinator.waitUntilIdle();
    // Only force a post-readiness teardown if readiness had to wait out an in-flight replacement.
    if (retiredWhileBlocked) {
      notifyStoreReplaced('workspace.ready');
    }
    releaseReadiness();
  } catch (error) {
    // An acknowledgement could have reached native before its IPC reply failed.
    // Deregister before removing listeners so no later cohort waits on this view.
    await invoke('frontend_ready', { ready: false }).catch(reportError);
    cleanups.reverse().forEach((cleanup) => cleanup());
    throw error;
  }
  return () => {
    cleanups.reverse().forEach((cleanup) => cleanup());
    void invoke('frontend_ready', { ready: false }).catch(reportError);
  };
}

/** Reference-counted so React StrictMode cannot attach duplicate menu/save handlers. */
export async function initializeDesktopIntegration(
  options: DesktopIntegrationOptions = {},
): Promise<() => void> {
  const client = { ...options };
  clients.add(client);
  referenceCount += 1;
  sharedInitialization ??= installIntegration();
  const initialization = sharedInitialization;
  let cleanup: () => void;
  try {
    cleanup = await initialization;
  } catch (error) {
    clients.delete(client);
    referenceCount -= 1;
    if (sharedInitialization === initialization) sharedInitialization = null;
    throw error;
  }
  let released = false;
  return () => {
    if (released) return;
    released = true;
    clients.delete(client);
    referenceCount -= 1;
    if (referenceCount === 0 && sharedInitialization === initialization) {
      sharedInitialization = null;
      cleanup();
    }
  };
}

export async function setNativeMenuLanguage(language: 'zhHans' | 'en'): Promise<void> {
  if (isTauri()) await invoke('set_menu_language', { language });
}
