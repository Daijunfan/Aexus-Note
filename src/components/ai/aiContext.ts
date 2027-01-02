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

// Exact Unicode `White_Space` property set (25 code points) matching Rust `char::is_whitespace`
// (includes U+0085 NEL, excludes U+FEFF BOM) for 1:1 trim & token parity with `runner.rs::estimate_tokens`.
const UNICODE_WS_TRIM_RE = /^[\t-\r \x85\xA0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000]+|[\t-\r \x85\xA0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000]+$/g;
const UNICODE_WS_COLLAPSE_RE = /[\t-\r \x85\xA0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000]+/g;

export function trimUnicodeWhitespace(text: string): string {
  return text.replace(UNICODE_WS_TRIM_RE, '');
}

export function countCodePoints(text: string): number {
  let count = 0;
  for (const _ch of text) count += 1;
  return count;
}

export function sliceCodePoints(text: string, maxChars: number): string {
  const chars = Array.from(text);
  if (chars.length <= maxChars) return text;
  return chars.slice(0, maxChars).join('');
}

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

const ENTITY_PREFIX_RE = /^(?:notes|note|notion|page|pages|folder|folders|pad|diagram|canvas|map|maps|topology|mindmap):/i;

export function normalizeEntityId(id: string): string {
  const trimmed = id.trim();
  const stripped = trimmed.replace(ENTITY_PREFIX_RE, '');
  return stripped.toLowerCase();
}

function collectAncestorIds(
  itemId: string,
  folderId: string | null | undefined,
  entities: readonly WorkspaceEntityItem[],
): Set<string> {
  const byNormId = new Map<string, WorkspaceEntityItem>();
  for (const entity of entities) {
    byNormId.set(normalizeEntityId(entity.id), entity);
  }

  const lineage = new Set<string>();
  const queue: string[] = [];
  const enqueue = (raw: string | null | undefined) => {
    if (!raw) return;
    const norm = normalizeEntityId(raw);
    if (!norm || lineage.has(norm)) return;
    lineage.add(norm);
    queue.push(norm);
  };

  enqueue(itemId);
  enqueue(folderId);

  while (queue.length > 0) {
    const current = queue.shift()!;
    const entity = byNormId.get(current);
    if (!entity) continue;
    if (entity.parentId) enqueue(entity.parentId);
    if (entity.parentIds) {
      for (const pid of entity.parentIds) enqueue(pid);
    }
  }
  return lineage;
}

export function evaluatePagePermission(
  profile: AiPermissionProfile | null | undefined,
  itemId: string | null,
  folderId?: string | null,
  entities: readonly WorkspaceEntityItem[] = [],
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

  const lineage = collectAncestorIds(itemId, folderId, entities);

  if (profile.mode === 'allowlist') {
    const allowedSet = new Set(profile.allowedIds.map(normalizeEntityId).filter(Boolean));
    let isAllowed = false;
    for (const id of lineage) {
      if (allowedSet.has(id)) {
        isAllowed = true;
        break;
      }
    }
    if (!isAllowed) {
      return { allowed: false, readOnly: !profile.allowCliWrite, reason: 'not-in-allowlist' };
    }
    return { allowed: true, readOnly: !profile.allowCliWrite, reason: null };
  }

  if (profile.mode === 'denylist') {
    const deniedSet = new Set(profile.deniedIds.map(normalizeEntityId).filter(Boolean));
    for (const id of lineage) {
      if (deniedSet.has(id)) {
        return { allowed: false, readOnly: !profile.allowCliWrite, reason: 'in-denylist' };
      }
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
  const compact = trimUnicodeWhitespace(text.replace(UNICODE_WS_COLLAPSE_RE, ' '));
  if (!compact) return '';
  const chars = Array.from(compact);
  if (chars.length <= 42) return compact;
  return `${chars.slice(0, 42).join('')}…`;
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
      const slice = trimUnicodeWhitespace(activeEl.value.slice(start, end));
      return { text: sliceCodePoints(slice, MAX_CAPTURED_SELECTION), fromWorkspace: true };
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
  const raw = selection.isCollapsed ? '' : trimUnicodeWhitespace(selection.toString());
  return { text: sliceCodePoints(raw, MAX_CAPTURED_SELECTION), fromWorkspace: true };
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
  open?: boolean;
  activeNoteTitle?: string | null;
  activeNoteFolderId?: string | null;
  entities: WorkspaceEntityItem[];
}

export function useLiveWorkspaceContext({
  open = true,
  activeNoteTitle,
  activeNoteFolderId,
  entities,
}: LiveContextOptions) {
  const workspace = useWorkspaceStore(useShallow(s => ({
    section: s.section,
    selectedId: s.selectedId,
    selectedBySection: s.selectedBySection,
  })));

  const effectiveSection: WorkspaceSection = workspace.section === 'settings' || workspace.section === 'templates'
    ? 'notes'
    : workspace.section;
  const itemId = workspace.selectedId ?? workspace.selectedBySection[effectiveSection] ?? null;
  const itemKind = sectionToItemKind(effectiveSection);
  const liveTitle = useWorkspaceStore(s => (open && itemId && itemKind === 'note' ? s.liveNoteTitles[itemId] : undefined));

  const entityMatch = itemId ? entities.find(e => e.id === itemId) : undefined;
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
    if (!open) return;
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
  }, [open]);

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
