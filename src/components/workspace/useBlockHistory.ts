import { useEffect, useMemo, useRef, useState } from 'react';
import type { KeyboardEvent, RefObject } from 'react';
import { registerWorkspaceCommand } from '../../store';
import { isImeEvent } from '../common/keyboard';
import type { BlockPage, PageBlock } from './domain';
import { moveBlock } from './blockTreeModel';
import type { BlockFocusTarget, BlockTextSelection } from './RichBlockInput';

export type BlockFocusRequest = BlockTextSelection | 'start' | 'end' | { edge: 'start' | 'end'; left?: number };
export type BlockChange<T = PageBlock[]> = (next: T, selection?: BlockTextSelection, blockId?: string, textGroup?: symbol) => void;

type HistoryEntry = { blocks: PageBlock[]; focused: string | null; selection?: BlockTextSelection };
export function createBlockJournal() {
  return { undo: [] as HistoryEntry[], redo: [] as HistoryEntry[], sig: '' as string | symbol, time: 0 };
}

// A linked source owns its own draft, focus and history. Its host only owns the wrapper.
export function useBlockHistory(page: BlockPage, change: (update: (current: BlockPage) => BlockPage) => void,
  root: RefObject<HTMLElement | null>, readOnly: boolean, sharedJournal?: ReturnType<typeof createBlockJournal>, beforeFlush?: Set<() => void>) {
  const [focused, setFocused] = useState<string | null>(null), [focusTarget, setFocusTarget] = useState<BlockFocusTarget | undefined>(undefined);
  const focusSeq = useRef(0);
  const activeSelectionRef = useRef<{ blockId: string; from: number; to: number } | null>(null);
  const focusBlock = (id: string | null, target?: BlockFocusRequest) => {
    setFocused(id);
    if (id !== null && target !== undefined) {
      const seq = ++focusSeq.current;
      setFocusTarget(typeof target === 'string' ? { blockId: id, edge: target, seq } : { blockId: id, ...target, seq });
    } else {
      setFocusTarget(undefined);
    }
  };
  const journal = useMemo(() => sharedJournal ?? createBlockJournal(), [page.id, sharedJournal]);
  const structureSig = (items: PageBlock[]): string => items.map(item =>
    `${item.id}:${item.type}:${item.syncedSourceId ?? ''}:${item.indentLevel}:${item.isChecked ? 1 : 0}:${item.codeLanguage ?? ''}[${structureSig(item.children)}](${item.columns.map(col => structureSig(col.blocks)).join(',')})`
  ).join('|');
  const currentSelectionFor = (blockId: string | null): BlockTextSelection | undefined => {
    const active = activeSelectionRef.current;
    return blockId && active?.blockId === blockId ? { from: active.from, to: active.to } : undefined;
  };
  const setBlocks: BlockChange = (blocks, beforeSelection, beforeBlockId, textGroup) => {
    if (readOnly) return;
    const entryBlockId = beforeBlockId ?? focused;
    const entrySelection = beforeSelection ?? currentSelectionFor(entryBlockId);
    change(value => {
      if (value.properties.isLocked === '1') return value;
      const now = Date.now();
      const nextSig = textGroup ?? structureSig(blocks);
      const sameStructure = textGroup !== undefined || structureSig(value.blocks) === nextSig;
      if (!sameStructure || journal.sig !== nextSig || now - journal.time > 700) {
        journal.undo.push({ blocks: value.blocks, focused: entryBlockId, selection: entrySelection });
        if (journal.undo.length > 60) journal.undo.shift();
      }
      journal.redo = [];
      journal.sig = sameStructure ? nextSig : '';
      journal.time = now;
      return { ...value, blocks };
    });
  };
  const stepBlockHistory = (direction: 'undo' | 'redo'): boolean => {
    if (readOnly) return false;
    if (direction === 'undo' && beforeFlush) {
      for (const flush of beforeFlush) flush();
    }
    const source = direction === 'undo' ? journal.undo : journal.redo;
    const target = direction === 'undo' ? journal.redo : journal.undo;
    const entry = source.pop();
    if (!entry) return false;
    const currentFocused = focused;
    const currentSelection = currentSelectionFor(currentFocused);
    change(value => {
      target.push({ blocks: value.blocks, focused: currentFocused, selection: currentSelection });
      journal.sig = '';
      return { ...value, blocks: entry.blocks };
    });
    focusBlock(entry.focused, entry.selection ?? 'end');
    return true;
  };
  const stepHistoryRef = useRef(stepBlockHistory);
  stepHistoryRef.current = stepBlockHistory;
  const ownsEditor = (element: Element | null, strictInput = false) => {
    const host = root.current;
    if (!host || !host.isConnected || host.closest('[hidden], [inert]') || document.querySelector('[aria-modal="true"]')) return false;
    if (element?.closest('.ax-inline-database, .ax-database')) return false;
    if (element?.matches('[data-block-input],.ax-code-block textarea,.ax-rich-table-cell-editor') && element.closest('[data-block-history]') === host) return true;
    if (strictInput) return false;
    // Allow page-level undo/redo after block delete, drag reorder, checkbox toggle, or clicking page chrome.
    if (!element || element === document.body) return !host.parentElement?.closest('[data-block-history]');
    if (element instanceof HTMLInputElement && element.type === 'checkbox') return element.closest('[data-block-history]') === host;
    if (element.closest('input, textarea, [contenteditable="true"]')) return false;
    return element.closest('[data-block-history]') === host;
  };
  useEffect(() => {
    const options = { priority: 40, when: () => !readOnly && ownsEditor(document.activeElement) };
    const offUndo = registerWorkspaceCommand('edit.undo', () => stepHistoryRef.current('undo'), options);
    const offRedo = registerWorkspaceCommand('edit.redo', () => stepHistoryRef.current('redo'), options);
    return () => { offUndo(); offRedo(); };
  }, [readOnly]);
  const onKeyDownCapture = (event: KeyboardEvent<HTMLElement>) => {
    if (readOnly || isImeEvent(event) || !ownsEditor(event.target as Element, false)) return;
    const key = event.key.toLowerCase();
    if ((event.metaKey || event.ctrlKey) && !event.altKey && (key === 'z' || (event.ctrlKey && key === 'y'))) {
      event.preventDefault();
      event.stopPropagation();
      stepBlockHistory(event.shiftKey || key === 'y' ? 'redo' : 'undo');
    }
  };
  const clearHistory = () => {
    journal.undo = [];
    journal.redo = [];
    journal.sig = '';
    journal.time = 0;
  };
  return { onKeyDownCapture, clearHistory, tree: {
    focusedId: focused, focusTarget, onFocus: focusBlock, onChange: setBlocks,
    onSelectionChange: (blockId: string, selection: BlockTextSelection) => { activeSelectionRef.current = { blockId, ...selection }; },
    onMove: (id: string, targetId: string, after: boolean) => {
      const next = moveBlock(page.blocks, id, targetId, after);
      if (next !== page.blocks) setBlocks(next);
    },
  } };
}
