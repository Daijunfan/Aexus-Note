import type { WorkspaceSection } from '../types';

export interface WorkspaceNavigationContext {
  /** A segment, canvas cell, or other child to reveal after the entity opens. */
  subId?: string | null;
  pageId?: string | null;
  noteScope?: 'quick';
}

export interface WorkspaceNavigationTarget extends WorkspaceNavigationContext {
  section: WorkspaceSection;
  id: string | null;
  nodeFlowOrigin?: NodeFlowOrigin;
}

export interface NodeFlowOrigin {
  elementId?: string;
  noteId: string;
  diagramId: string;
  diagramTitle: string;
  cellId?: string;
  shapeLabel: string;
  pageId?: string;
}

export interface WorkspaceHistory {
  navigationHistory: readonly WorkspaceNavigationTarget[];
  historyIndex: number;
  canNavigateBack: boolean;
  canNavigateForward: boolean;
}

export const MAX_NAVIGATION_HISTORY = 50;

export function sameNavigationTarget(
  left: WorkspaceNavigationTarget,
  right: WorkspaceNavigationTarget,
): boolean {
  return left.section === right.section && left.id === right.id
    && (left.subId ?? null) === (right.subId ?? null)
    && (left.pageId ?? null) === (right.pageId ?? null)
    && left.noteScope === right.noteScope;
}

export function nodeFlowReturnIndex(history: WorkspaceHistory): number {
  for (let index = history.historyIndex - 1; index >= 0; index -= 1) {
    if (history.navigationHistory[index].nodeFlowOrigin) return index;
  }
  return -1;
}

export function nodeFlowDisplayLabel(origin: NodeFlowOrigin): string {
  const title = origin.diagramTitle.trim(), shape = origin.shapeLabel.trim();
  return title && shape && title !== shape ? title + ' / ' + shape : title || shape;
}

export function historyState(
  navigationHistory: readonly WorkspaceNavigationTarget[],
  historyIndex: number,
): WorkspaceHistory {
  return {
    navigationHistory,
    historyIndex,
    canNavigateBack: historyIndex > 0,
    canNavigateForward: historyIndex >= 0 && historyIndex < navigationHistory.length - 1,
  };
}

export function visitNavigation(
  history: WorkspaceHistory,
  target: WorkspaceNavigationTarget,
): WorkspaceHistory {
  const current = history.navigationHistory[history.historyIndex];
  if (current && sameNavigationTarget(current, target)) return history;
  const entries = history.navigationHistory.slice(0, history.historyIndex + 1);
  entries.push({ ...target });
  if (entries.length > MAX_NAVIGATION_HISTORY) {
    entries.splice(0, entries.length - MAX_NAVIGATION_HISTORY);
  }
  return historyState(entries, entries.length - 1);
}

export function pruneNavigation(
  history: WorkspaceHistory,
  keep: (target: WorkspaceNavigationTarget) => boolean,
): WorkspaceHistory {
  const entries: WorkspaceNavigationTarget[] = [];
  let index = -1;
  history.navigationHistory.forEach((entry, originalIndex) => {
    if (!keep(entry)) return;
    const previous = entries[entries.length - 1];
    if (!previous || !sameNavigationTarget(previous, entry)) entries.push(entry);
    if (originalIndex <= history.historyIndex) index = entries.length - 1;
  });
  return historyState(entries, entries.length === 0 ? -1 : Math.max(0, index));
}

export function emptySectionSelections(): Record<WorkspaceSection, string | null> {
  return {
    notes: null,
    pad: null,
    map: null,
    pages: null,
    tags: null,
    'smart-folders': null,
    attachments: null,
    trash: null,
    templates: null,
    settings: null,
  };
}
