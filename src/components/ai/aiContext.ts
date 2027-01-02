import { useCallback, useEffect, useRef, useState } from 'react';
import { useShallow } from 'zustand/react/shallow';
import { useWorkspaceStore } from '../../store';
import type { WorkspaceSection } from '../../types';
import type {
  AiItemKind,
  AiLiveContext,
  AiPermissionProfile,
  PagePermissionVerdict,
  WorkspaceEntityItem,
} from './aiTypes';

const MAX_CAPTURED_SELECTION = 4000;

export function sectionToItemKind(section: WorkspaceSection): AiItemKind {
  switch (section) {
    case 'notes':
    case 'tags':
    case 'smart-folders':
      return 'note';
    case 'pages':
      return 'page';
    case 'pad':
      return 'pad';
    case 'map':
      return 'map';
    case 'attachments':
      return 'attachment';
    case 'trash':
      return 'trash';
    default:
      return 'workspace';
  }
}

export function sectionDisplayName(section: string, english: boolean): string {
  switch (section) {
    case 'notes':
    case 'tags':
    case 'smart-folders':
      return 'Notes';
    case 'pages':
      return 'Pages';
    case 'pad':
      return 'Pad';
    case 'map':
      return 'Map';
    case 'attachments':
      return english ? 'Attachments' : '附件';
    case 'trash':
      return english ? 'Trash' : '最近删除';
    default:
      return english ? 'Workspace' : '工作区';
  }
}

export function evaluatePagePermission(
  profile: AiPermissionProfile | null | undefined,
  itemId: string | null,
  folderId?: string | null,
): PagePermissionVerdict {
  if (!profile || profile.mode === 'full') {
    return { allowed: true, readOnly: false, reason: 'full' };
  }
  if (profile.mode === 'readonly') {
    return { allowed: true, readOnly: true, reason: 'readonly' };
  }
  if (!itemId) {
    return { allowed: true, readOnly: !profile.allowCliWrite, reason: null };
  }
  const normalizedItem = itemId.toLowerCase();
  const normalizedFolder = folderId ? folderId.toLowerCase() : null;

  if (profile.mode === 'allowlist') {
    const allowedSet = new Set(profile.allowedIds.map(id => id.toLowerCase()));
    const isAllowed = allowedSet.has(normalizedItem) || (normalizedFolder !== null && allowedSet.has(normalizedFolder));
    if (!isAllowed) {
      return { allowed: false, readOnly: !profile.allowCliWrite, reason: 'not-in-allowlist' };
    }
    return { allowed: true, readOnly: !profile.allowCliWrite, reason: null };
  }

  if (profile.mode === 'denylist') {
    const deniedSet = new Set(profile.deniedIds.map(id => id.toLowerCase()));
    const isDenied = deniedSet.has(normalizedItem) || (normalizedFolder !== null && deniedSet.has(normalizedFolder));
    if (isDenied) {
      return { allowed: false, readOnly: !profile.allowCliWrite, reason: 'in-denylist' };
    }
    return { allowed: true, readOnly: !profile.allowCliWrite, reason: null };
  }

  return { allowed: true, readOnly: false, reason: null };
}

function isInsideAiSidebar(node: Node | EventTarget | null): boolean {
  if (!node) return false;
  const el = node instanceof Element ? node : node instanceof Node ? node.parentElement : null;
  return Boolean(el?.closest('.ax-ai-sidebar, .ax-dialog-backdrop'));
}

function isInsideWorkspaceMain(node: Node | EventTarget | null): boolean {
  if (!node) return false;
  const el = node instanceof Element ? node : node instanceof Node ? node.parentElement : null;
  return Boolean(el?.closest('.ax-detail'));
}

function summarizeSelection(text: string): string {
  const compact = text.replace(/\s+/g, ' ').trim();
  if (!compact) return '';
  if (compact.length <= 42) return compact;
  return `${compact.slice(0, 42)}…`;
}

function readDomSelectionFromWorkspace(): { text: string; fromWorkspace: boolean } {
  const activeEl = document.activeElement;

  // Handle textarea / input selections (e.g. Pad code diagram editor, title fields inside workspace)
  if (
    activeEl
    && (activeEl instanceof HTMLTextAreaElement || (activeEl instanceof HTMLInputElement && /^(text|search|url|email)$/i.test(activeEl.type)))
    && isInsideWorkspaceMain(activeEl)
  ) {
    const start = activeEl.selectionStart ?? 0;
    const end = activeEl.selectionEnd ?? 0;
    if (end > start) {
      const slice = activeEl.value.slice(start, end).trim();
      return { text: slice.slice(0, MAX_CAPTURED_SELECTION), fromWorkspace: true };
    }
    return { text: '', fromWorkspace: true };
  }

  const selection = window.getSelection();
  if (!selection || selection.rangeCount === 0) {
    if (activeEl && isInsideAiSidebar(activeEl)) {
      return { text: '', fromWorkspace: false };
    }
    return { text: '', fromWorkspace: isInsideWorkspaceMain(activeEl) };
  }
  const anchorNode = selection.anchorNode;
  const focusNode = selection.focusNode;
  if (isInsideAiSidebar(anchorNode) || isInsideAiSidebar(focusNode)) {
    return { text: '', fromWorkspace: false };
  }
  const inWorkspace = isInsideWorkspaceMain(anchorNode) || isInsideWorkspaceMain(focusNode);
  if (!inWorkspace) {
    return { text: '', fromWorkspace: false };
  }
  const raw = selection.isCollapsed ? '' : selection.toString().trim();
  return { text: raw.slice(0, MAX_CAPTURED_SELECTION), fromWorkspace: true };
}

function resolveDomFallbackTitle(section: WorkspaceSection): string {
  if (section === 'pad') {
    const el = document.querySelector('.ax-detail .pad-diagram-title, .ax-detail .pad-title-input, .ax-detail [data-pad-title]');
    if (el instanceof HTMLInputElement) return el.value.trim();
    const text = el?.textContent?.trim();
    if (text) return text;
  }
  if (section === 'map') {
    const el = document.querySelector('.ax-detail .map-title-input, .ax-detail .map-header-title');
    if (el instanceof HTMLInputElement) return el.value.trim();
    const text = el?.textContent?.trim();
    if (text) return text;
  }
  if (section === 'pages') {
    const el = document.querySelector('.ax-detail .bp-title-input, .ax-detail .ax-page-title');
    if (el instanceof HTMLInputElement || el instanceof HTMLTextAreaElement) return el.value.trim();
    const text = el?.textContent?.trim();
    if (text) return text;
  }
  return '';
}

export interface LiveContextOptions {
  activeNoteTitle?: string | null;
  activeNoteFolderId?: string | null;
  entities: WorkspaceEntityItem[];
}

export function useLiveWorkspaceContext({
  activeNoteTitle,
  activeNoteFolderId,
  entities,
}: LiveContextOptions) {
  const workspace = useWorkspaceStore(useShallow(s => ({
    section: s.section,
    selectedId: s.selectedId,
    selectedBySection: s.selectedBySection,
    liveNoteTitles: s.liveNoteTitles,
  })));

  const effectiveSection: WorkspaceSection = workspace.section === 'settings' || workspace.section === 'templates'
    ? 'notes'
    : workspace.section;
  const itemId = workspace.selectedId ?? workspace.selectedBySection[effectiveSection] ?? null;
  const itemKind = sectionToItemKind(effectiveSection);

  const entityMatch = itemId ? entities.find(e => e.id === itemId) : undefined;
  const liveTitle = itemId && itemKind === 'note' ? workspace.liveNoteTitles[itemId] : undefined;
  const resolvedTitle = (
    (itemKind === 'note' ? liveTitle || activeNoteTitle || entityMatch?.title : entityMatch?.title)
    || resolveDomFallbackTitle(effectiveSection)
    || (itemId ? itemId : '')
  ).trim();
  const folderId = (itemKind === 'note' ? activeNoteFolderId ?? entityMatch?.parentId : entityMatch?.parentId) ?? null;

  const [selectedText, setSelectedText] = useState('');
  const [attachPage, setAttachPage] = useState(true);
  const [attachSelection, setAttachSelection] = useState(true);
  const lastItemIdRef = useRef<string | null>(itemId);

  // Clear captured selection when switching to a different page/item.
  useEffect(() => {
    if (lastItemIdRef.current !== itemId) {
      lastItemIdRef.current = itemId;
      setSelectedText('');
    }
  }, [itemId]);

  useEffect(() => {
    let timer: number | null = null;
    const capture = () => {
      const result = readDomSelectionFromWorkspace();
      if (!result.fromWorkspace) return;
      setSelectedText(prev => {
        if (result.text === prev) return prev;
        if (result.text) setAttachSelection(true);
        return result.text;
      });
    };
    const scheduleCapture = () => {
      if (timer !== null) window.clearTimeout(timer);
      timer = window.setTimeout(capture, 100);
    };
    document.addEventListener('selectionchange', scheduleCapture);
    document.addEventListener('mouseup', scheduleCapture);
    document.addEventListener('keyup', scheduleCapture);
    return () => {
      if (timer !== null) window.clearTimeout(timer);
      document.removeEventListener('selectionchange', scheduleCapture);
      document.removeEventListener('mouseup', scheduleCapture);
      document.removeEventListener('keyup', scheduleCapture);
    };
  }, []);

  const clearSelection = useCallback(() => {
    setSelectedText('');
  }, []);

  const context: AiLiveContext = {
    section: effectiveSection,
    itemId,
    itemTitle: resolvedTitle,
    itemKind,
    selectedText,
    selectedSummary: summarizeSelection(selectedText),
    attachPage: attachPage && Boolean(itemId),
    attachSelection: attachSelection && Boolean(selectedText),
    folderId,
  };

  return {
    context,
    attachPage,
    setAttachPage,
    attachSelection,
    setAttachSelection,
    clearSelection,
  };
}
