import { create } from 'zustand';
import type { WorkspaceSection } from '../types';
import { DEFAULT_WORKSPACE_LAYOUT, normalizeLayoutPreferences } from './layout';
import type { WorkspaceLayoutPreferences } from './layout';
import {
  emptySectionSelections, historyState, nodeFlowReturnIndex, pruneNavigation, sameNavigationTarget, visitNavigation,
} from './navigation';
import type { NodeFlowOrigin, WorkspaceHistory, WorkspaceNavigationContext, WorkspaceNavigationTarget } from './navigation';

export type WorkspaceFocusContext = 'none' | 'tree' | 'sidebar' | 'editor' | 'canvas' | 'search' | 'dialog';

export interface WorkspaceState extends WorkspaceLayoutPreferences, WorkspaceHistory {
  section: WorkspaceSection;
  selectedId: string | null;
  revision: number;
  selectedBySection: Readonly<Record<WorkspaceSection, string | null>>;
  activeTarget: WorkspaceNavigationTarget;
  focusContext: WorkspaceFocusContext;
  isComposing: boolean;
  searchQuery: string;
  isGlobalSearchOpen: boolean;

  /** Compatibility setters are synchronous; save owners must flush before calling. */
  setSection: (section: WorkspaceSection) => void;
  select: (id: string | null) => void;
  refresh: () => void;
  navigateTo: (section: WorkspaceSection, id?: string | null, context?: WorkspaceNavigationContext) => void;
  openNoteFromNodeFlow: (noteId: string, origin: NodeFlowOrigin) => void;
  returnToNodeFlowOrigin: () => void;
  dismissNodeFlowReturn: () => void;
  redactNodeFlowReturn: (noteIds?: readonly string[]) => void;
  navigateBack: () => void;
  navigateForward: () => void;
  /** Call after permanent removal or when a selected entity no longer exists. */
  forgetEntity: (id: string, section?: WorkspaceSection) => void;
  clearNavigationHistory: () => void;
  resetSession: () => void;
  setFocusContext: (context: WorkspaceFocusContext) => void;
  setComposing: (composing: boolean) => void;
  setSearchQuery: (query: string) => void;
  setGlobalSearchOpen: (open: boolean) => void;
  toggleGlobalSearch: () => void;
  setSidebarVisible: (visible: boolean) => void;
  toggleSidebar: () => void;
  setSidebarWidth: (width: number) => void;
  setInspectorVisible: (visible: boolean) => void;
  toggleInspector: () => void;
  setInspectorWidth: (width: number) => void;
  setFocusMode: (enabled: boolean) => void;
  applyLayoutPreferences: (preferences: Partial<WorkspaceLayoutPreferences>) => void;
}

function initialNavigation() {
  const target: WorkspaceNavigationTarget = { section: 'notes', id: null };
  return {
    section: target.section,
    selectedId: target.id,
    activeTarget: target,
    selectedBySection: emptySectionSelections(),
    ...historyState([], -1),
    focusContext: 'none' as WorkspaceFocusContext,
    isComposing: false,
    searchQuery: '',
    isGlobalSearchOpen: false,
  };
}

let inspectorBeforeFocus: boolean | null = null;
const FOCUS_SECTIONS = new Set<WorkspaceSection>(['notes', 'tags', 'smart-folders']);

function liveFocusContext(): WorkspaceFocusContext {
  if (typeof document === 'undefined' || !(document.activeElement instanceof HTMLElement)) return 'none';
  const context = document.activeElement.closest<HTMLElement>('[data-workspace-focus]')?.dataset.workspaceFocus;
  return context === 'tree' || context === 'sidebar' || context === 'editor' || context === 'canvas' || context === 'search' || context === 'dialog'
    ? context : 'none';
}

function exitFocusPatch(state: WorkspaceState): Partial<WorkspaceState> {
  if (!state.focusMode) return {};
  const restored = inspectorBeforeFocus;
  inspectorBeforeFocus = null;
  return restored === null ? { focusMode: false } : { focusMode: false, inspectorVisible: restored };
}

function sharesSidebarTree(left: WorkspaceSection, right: WorkspaceSection): boolean {
  return left === right || ((left === 'notes' || left === 'pages') && (right === 'notes' || right === 'pages'));
}

function selectionPatch(state: WorkspaceState, target: WorkspaceNavigationTarget) {
  const focusReset = !FOCUS_SECTIONS.has(target.section) ? exitFocusPatch(state) : {};
  const preservedFocus = sharesSidebarTree(target.section, state.section)
    ? (typeof document !== 'undefined' && document.body?.inert ? state.focusContext : liveFocusContext())
    : 'none';
  return {
    section: target.section,
    selectedId: target.id,
    activeTarget: { ...target },
    selectedBySection: { ...state.selectedBySection, [target.section]: target.id },
    focusContext: preservedFocus,
    isComposing: false,
    ...focusReset,
  };
}

function navigationPatch(state: WorkspaceState, target: WorkspaceNavigationTarget) {
  if (sameNavigationTarget(state.activeTarget, target)) return state;
  return {
    ...selectionPatch(state, target),
    ...visitNavigation(state, target),
  };
}

function historyPosition(state: WorkspaceState, index: number) {
  const target = state.navigationHistory[index];
  if (!target) return state;
  if (target.nodeFlowOrigin) {
    const entries = state.navigationHistory.slice();
    const { nodeFlowOrigin: _origin, ...visited } = target;
    entries[index] = visited;
    return { ...selectionPatch(state, target), ...historyState(entries, index), focusMode: false };
  }
  return {
    ...selectionPatch(state, target), ...historyState(state.navigationHistory, index),
  };
}

// Zustand notifies whole-store subscribers for any new partial object, even
// if every value is unchanged. Editor cleanup and layout replay can coincide
// with a React commit; preserve the exact snapshot for redundant projections.
function layoutPatch(state: WorkspaceState, preferences: Partial<WorkspaceLayoutPreferences>) {
  const next = normalizeLayoutPreferences(preferences, state);
  return next.sidebarVisible === state.sidebarVisible && next.sidebarWidth === state.sidebarWidth
    && next.inspectorVisible === state.inspectorVisible && next.inspectorWidth === state.inspectorWidth
    && next.focusMode === state.focusMode ? state : next;
}

/**
 * UI session state only. Notes, Pages, Pad XML, settings and all durable records
 * remain owned by the Rust store; refresh invalidates views after confirmed writes.
 */
export const useWorkspaceStore = create<WorkspaceState>((set) => ({
  ...DEFAULT_WORKSPACE_LAYOUT,
  ...initialNavigation(),
  revision: 0,

  setSection: (section) => set((state) => navigationPatch(state, {
    section, id: state.selectedBySection[section],
  })),
  select: (id) => set((state) => navigationPatch(state, { section: state.section, id })),
  refresh: () => set((state) => ({ revision: state.revision + 1 })),
  navigateTo: (section, id, context) => set((state) => navigationPatch(state, {
    ...context, section, id: id === undefined ? state.selectedBySection[section] : id,
  })),
  openNoteFromNodeFlow: (noteId, origin) => set((state) => {
    if (state.section !== 'pad' || state.selectedId !== origin.diagramId) return state;
    const target: WorkspaceNavigationTarget = { section: 'notes', id: noteId };
    const entries = state.navigationHistory.slice(0, state.historyIndex);
    entries.push({ section: 'pad', id: origin.diagramId, subId: origin.cellId, pageId: origin.pageId, nodeFlowOrigin: origin });
    return { ...selectionPatch(state, target), ...visitNavigation(historyState(entries, entries.length - 1), target) };
  }),
  returnToNodeFlowOrigin: () => set((state) => historyPosition(state, nodeFlowReturnIndex(state))),
  dismissNodeFlowReturn: () => set((state) => nodeFlowReturnIndex(state) < 0 ? state
    : historyState(state.navigationHistory.map(({ nodeFlowOrigin: _origin, ...target }) => target), state.historyIndex)),
  redactNodeFlowReturn: (noteIds) => set((state) => {
    const ids = noteIds && new Set(noteIds.map(id => id.toLowerCase()));
    const redact = (target: WorkspaceNavigationTarget) => {
      const origin = target.nodeFlowOrigin;
      return origin?.shapeLabel && (!ids || ids.has(origin.noteId.toLowerCase()))
        ? { ...target, nodeFlowOrigin: { ...origin, shapeLabel: '' } } : target;
    };
    const activeTarget = redact(state.activeTarget);
    let entries: WorkspaceNavigationTarget[] | undefined;
    for (const [index, target] of state.navigationHistory.entries()) {
      const next = redact(target);
      if (next === target) continue;
      entries ??= state.navigationHistory.slice();
      entries[index] = next;
    }
    if (!entries && activeTarget === state.activeTarget) return state;
    return { activeTarget, navigationHistory: entries ?? state.navigationHistory };
  }),
  navigateBack: () => set((state) => {
    return state.canNavigateBack ? historyPosition(state, state.historyIndex - 1) : state;
  }),
  navigateForward: () => set((state) => {
    return state.canNavigateForward ? historyPosition(state, state.historyIndex + 1) : state;
  }),
  forgetEntity: (id, section) => {
    if (typeof window !== 'undefined' && (section === undefined || section === 'notes' || section === 'tags' || section === 'smart-folders')) {
      window.dispatchEvent(new CustomEvent('aexus:note-evict-cache', { detail: { id } }));
    }
    return set((state) => {
    const matches = (target: WorkspaceNavigationTarget) =>
      target.id === id && (section === undefined || target.section === section);
    const wasSelected = section === undefined
      ? Object.values(state.selectedBySection).includes(id) : state.selectedBySection[section] === id;
    if (!wasSelected && !matches(state.activeTarget) && !state.navigationHistory.some(matches)) return state;
    const selectedBySection = { ...state.selectedBySection };
    for (const key of Object.keys(selectedBySection) as WorkspaceSection[]) {
      if (selectedBySection[key] === id && (section === undefined || key === section)) {
        selectedBySection[key] = null;
      }
    }
    const activeWasRemoved = matches(state.activeTarget);
    const target = activeWasRemoved
      ? { section: state.section, id: null }
      : state.activeTarget;
    let history = pruneNavigation(state, (entry) => !matches(entry));
    if (activeWasRemoved || history.navigationHistory.length === 0) {
      history = visitNavigation(history, target);
    }
    return {
      ...(activeWasRemoved ? selectionPatch(state, target) : {}),
      selectedBySection,
      ...history,
    };
    });
  },
  clearNavigationHistory: () => set((state) => state.navigationHistory.length === 1
    ? state : historyState([{ ...state.activeTarget }], 0)),
  resetSession: () => set((state) => ({
    ...initialNavigation(),
    revision: state.revision + 1,
  })),

  setFocusContext: (focusContext) => set((state) => state.focusContext === focusContext
    ? state : { focusContext, isComposing: false }),
  setComposing: (isComposing) => set((state) => state.isComposing === isComposing ? state : { isComposing }),
  setSearchQuery: (searchQuery) => set((state) => state.searchQuery === searchQuery ? state : { searchQuery }),
  setGlobalSearchOpen: (isGlobalSearchOpen) => set((state) => state.isGlobalSearchOpen === isGlobalSearchOpen ? state : { isGlobalSearchOpen }),
  toggleGlobalSearch: () => set((state) => ({ isGlobalSearchOpen: !state.isGlobalSearchOpen })),
  setSidebarVisible: (sidebarVisible) => set((state) => state.sidebarVisible === sidebarVisible ? state : { sidebarVisible }),
  toggleSidebar: () => set((state) => state.focusMode
    ? { ...exitFocusPatch(state), sidebarVisible: true }
    : { sidebarVisible: !state.sidebarVisible }),
  setSidebarWidth: (sidebarWidth) => set((state) => layoutPatch(state, { sidebarWidth })),
  setInspectorVisible: (inspectorVisible) => set((state) => state.inspectorVisible === inspectorVisible ? state : { inspectorVisible }),
  toggleInspector: () => set((state) => ({ inspectorVisible: !state.inspectorVisible })),
  setInspectorWidth: (inspectorWidth) => set((state) => layoutPatch(state, { inspectorWidth })),
  setFocusMode: (focusMode) => set((state) => {
    if (state.focusMode === focusMode) return state;
    if (focusMode) {
      inspectorBeforeFocus = state.inspectorVisible;
      return { focusMode: true, inspectorVisible: false };
    }
    return exitFocusPatch(state);
  }),
  applyLayoutPreferences: (preferences) => set((state) => layoutPatch(state, preferences)),
}));

export interface NoteEditorDraftProbe {
  flushIfSettled: () => 'clean' | 'flushed' | 'composing';
  discardPending: () => void;
}
const noteEditorProbes = new Map<string, Set<NoteEditorDraftProbe>>();
const noteEditorSettledListeners = new Map<string, Set<() => void>>();

export function registerNoteEditorProbe(noteId: string, probe: NoteEditorDraftProbe): () => void {
  let set = noteEditorProbes.get(noteId);
  if (!set) { set = new Set(); noteEditorProbes.set(noteId, set); }
  set.add(probe);
  return () => {
    set?.delete(probe);
    if (set?.size === 0) noteEditorProbes.delete(noteId);
  };
}

export function flushNoteEditorDrafts(noteId?: string): 'clean' | 'flushed' | 'composing' {
  const groups = noteId !== undefined ? [noteEditorProbes.get(noteId)] : Array.from(noteEditorProbes.values());
  let outcome: 'clean' | 'flushed' | 'composing' = 'clean';
  for (const group of groups) {
    if (!group) continue;
    for (const probe of Array.from(group)) {
      const next = probe.flushIfSettled();
      if (next === 'composing') outcome = 'composing';
      else if (next === 'flushed' && outcome === 'clean') outcome = 'flushed';
    }
  }
  return outcome;
}

export function discardNoteEditorPending(noteId: string): void {
  const group = noteEditorProbes.get(noteId);
  if (!group) return;
  for (const probe of Array.from(group)) probe.discardPending();
}

export function subscribeNoteEditorSettled(noteId: string, listener: () => void): () => void {
  let set = noteEditorSettledListeners.get(noteId);
  if (!set) { set = new Set(); noteEditorSettledListeners.set(noteId, set); }
  set.add(listener);
  return () => {
    set?.delete(listener);
    if (set?.size === 0) noteEditorSettledListeners.delete(noteId);
  };
}

export function notifyNoteEditorSettled(noteId: string): void {
  const group = noteEditorSettledListeners.get(noteId);
  if (!group) return;
  for (const listener of Array.from(group)) listener();
}
