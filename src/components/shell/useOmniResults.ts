import { useLayoutEffect, useMemo, useRef, useState } from 'react';
import { flushSync } from 'react-dom';
import { request } from '../../api';
import { useWorkspaceStore } from '../../store';
import { message, record, text } from '../common/models';
import { isEnglishDocument } from '../common/useLanguage';

export type OmniCategory = 'all' | 'notes' | 'workspace' | 'canvas' | 'pad' | 'map' | 'attachments' | 'commands';
export type OmniResult = { id: string; title: string } & (
  | { kind: 'note'; isLocked: boolean; snippet: string }
  | { kind: 'page'; icon: string; snippet: string }
  | { kind: 'canvas'; snippet: string; padKind?: string; diagramType?: string }
  | { kind: 'topology'; nodeCount: number; edgeCount: number; mapKind?: string; snippet: string }
  | { kind: 'attachment'; noteId: string; segmentId?: string; attachmentKind: string; snippet: string }
);

function invalidResponse(): never {
  throw new Error(isEnglishDocument()
    ? 'The workspace returned an invalid search result.' : '工作区返回的搜索结果无效。');
}

function hit(value: unknown): OmniResult {
  const { id, title, kind, snippet, isLocked, nodeCount, edgeCount, mapKind, padKind, diagramType, noteId, segmentId, icon, attachmentKind } = record(value);
  if (typeof id !== 'string' || !id || typeof title !== 'string' || typeof snippet !== 'string') return invalidResponse();
  switch (kind) {
    case 'note':
      if (typeof isLocked !== 'boolean') return invalidResponse();
      return { kind, id, title, isLocked, snippet: isLocked ? '' : snippet };
    case 'page': return { kind, id, title, icon: text(icon), snippet: snippet.trim() };
    case 'canvas': return {
      kind, id, title, snippet: snippet.trim(),
      padKind: typeof padKind === 'string' ? padKind : undefined,
      diagramType: typeof diagramType === 'string' ? diagramType : undefined,
    };
    case 'topology':
      if (typeof nodeCount !== 'number' || typeof edgeCount !== 'number') return invalidResponse();
      return { kind, id, title, nodeCount, edgeCount, mapKind: typeof mapKind === 'string' ? mapKind : undefined, snippet: snippet.trim() };
    case 'attachment':
      if (typeof noteId !== 'string' || !noteId) return invalidResponse();
      return { kind, id, title, noteId, segmentId: text(segmentId).trim() || undefined, attachmentKind: text(attachmentKind), snippet: snippet.trim() };
    default: return invalidResponse();
  }
}

// Both preview and search use the same catalog order and independent group limits.
// The backend applies each predicate before limiting and returns plain text.
async function loadRows(category: Exclude<OmniCategory, 'commands'>, query: string, folderId?: string) {
  const response = record(await request('search', { mode: 'omni', query, category, ...(folderId ? { folderId } : {}) }));
  if (!Array.isArray(response.results) || response.total !== response.results.length || response.query !== query) return invalidResponse();
  return response.results.map(hit);
}

interface ResponseState { key: object; generation: number; rows: OmniResult[]; error?: string; }

export function useOmniResults(query: string, category: OmniCategory, commandMode: boolean, folderId?: string) {
  const revision = useWorkspaceStore((state) => state.revision);
  const [retry, setRetry] = useState(0);
  const [response, setResponse] = useState<ResponseState | null>(null);
  const [retired, setRetired] = useState(false);
  const generation = useRef(0);
  const commands = commandMode || category === 'commands';
  const preview = !query && !folderId && category !== 'attachments';
  // Returning to a previous query must never reuse an older response by value.
  const key = useMemo(() => ({ revision, retry, query, category, commands, folderId }),
    [revision, retry, query, category, commands, folderId]);

  useLayoutEffect(() => {
    const invalidate = (event: Event) => {
      generation.current += 1;
      // A page can indirectly depend on a locked note without carrying its ID.
      // Retire the complete result list, including pending OCR and page rows.
      flushSync(() => {
        setResponse(null);
        if (event.type === 'aexus:store-replaced') setRetired(true);
        else setRetry((n) => n + 1);
      });
    };
    window.addEventListener('aexus:note-visibility-invalidated', invalidate);
    window.addEventListener('aexus:store-replaced', invalidate);
    return () => {
      generation.current += 1;
      window.removeEventListener('aexus:note-visibility-invalidated', invalidate);
      window.removeEventListener('aexus:store-replaced', invalidate);
    };
  }, []);

  useLayoutEffect(() => {
    if (retired || commandMode || category === 'commands') return;
    const current = ++generation.current;
    const load = () => {
      if (current !== generation.current) return;
      void loadRows(category, query, folderId).then((rows) => {
        if (current === generation.current) setResponse({ key, rows, generation: current });
      }).catch((failure: unknown) => {
        if (current === generation.current) setResponse({ key, rows: [], error: message(failure), generation: current });
      });
    };
    const timer = window.setTimeout(load, query ? 24 : 0);
    return () => {
      generation.current += 1;
      window.clearTimeout(timer);
    };
  }, [category, commandMode, folderId, key, query, retired]);

  const matching = !retired && !commands && response?.key === key ? response : null;
  const display = matching ?? (!retired && !commands ? response : null);
  const stale = !retired && !commands && matching === null && display !== null;
  return {
    key, rows: display?.rows ?? [], waiting: retired || (!commands && !display), stale, error: matching?.error,
    isCurrent: () => matching !== null && matching.generation === generation.current,
    reload: () => setRetry((n) => n + 1), mode: commands ? 'commands' : preview ? 'preview' : 'search',
  };
}
