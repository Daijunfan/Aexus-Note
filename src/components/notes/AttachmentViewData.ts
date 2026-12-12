import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { flushSync } from 'react-dom';
import { isTauri } from '@tauri-apps/api/core';
import { getAttachmentFileIcon, getAttachmentPdfPreview } from '../../api/attachment-output';
import { resolveAttachment } from '../common/files';
import { request } from '../../api';
import type { NoteVisibilityInvalidation } from '../../api';
import { useWorkspaceStore } from '../../store';
import { items, message, numeric, record, text } from '../common/models';

export interface AttachmentRow {
  id: string;
  noteId: string;
  title: string;
  kind: string;
  filename: string;
  mimeType: string;
  ocrText: string;
  byteSize: number;
  createdAt: unknown;
  identity: string;
  token: number;
}
interface Snapshot {
  rows: AttachmentRow[];
  pending: boolean;
  error?: string;
  retired?: boolean;
}

function readable(note: Record<string, unknown>) {
  // The library excludes even temporarily unlocked protected notes.
  return note.isLocked === false && note.isDeleted === false && note.isRedacted !== true;
}

function project(files: unknown, catalog: unknown, previous: Map<string, AttachmentRow>, nextToken: () => number) {
  const owners = new Map(items(record(catalog).notes).map(record).filter(readable)
    .map(note => [text(note.id).toUpperCase(), text(note.title)] as const));
  const rows = new Map<string, AttachmentRow>();
  for (const file of items(files).map(record)) {
    const id = text(file.id), noteId = text(file.noteId);
    const title = owners.get(noteId.toUpperCase());
    if (!id || !noteId || title === undefined) continue;
    const identity = JSON.stringify([id, noteId, file.relativePath, file.createdAt, file.byteSize, file.kind, file.filename, file.mimeType]);
    const old = previous.get(id);
    rows.set(id, {
      id, noteId, title, identity, token: old?.identity === identity ? old.token : nextToken(),
      filename: text(file.filename), kind: text(file.kind), ocrText: text(file.ocrText),
      mimeType: text(file.mimeType), byteSize: numeric(file.byteSize), createdAt: file.createdAt,
    });
  }
  return rows;
}

/** Read catalog and attachment metadata as one projection. A revoked row never reuses its token. */
export function useAttachmentViewData(revision: number) {
  const [snapshot, setSnapshot] = useState<Snapshot>({ rows: [], pending: true });
  const [attempt, setAttempt] = useState(0);
  const reload = useCallback(() => setAttempt(value => value + 1), []);
  const live = useRef(false), sequence = useRef(0), nextToken = useRef(0);
  const verified = useRef<number | null>(null);
  const current = useRef(new Map<string, AttachmentRow>());
  const owns = useCallback((row: AttachmentRow) => live.current && current.current.get(row.id)?.token === row.token, []);
  const canSelect = useCallback((row: AttachmentRow) => {
    const state = useWorkspaceStore.getState();
    return owns(row) && state.section === 'attachments' && verified.current === state.revision;
  }, [owns]);
  const canAct = useCallback((row: AttachmentRow) => canSelect(row) && useWorkspaceStore.getState().selectedId === row.id, [canSelect]);

  useLayoutEffect(() => {
    live.current = true;
    const invalidate = (event: Event) => {
      if (!live.current) return;
      const retired = event.type === 'aexus:store-replaced';
      const ids = retired ? undefined : (event as CustomEvent<NoteVisibilityInvalidation>).detail?.noteIds;
      const revoked = new Set(ids?.map(id => id.toUpperCase()));
      const remaining = new Map<string, AttachmentRow>();
      if (revoked.size) {
        for (const [id, row] of current.current) {
          if (!revoked.has(row.noteId.toUpperCase())) remaining.set(id, row);
        }
      }
      sequence.current += 1;
      verified.current = null;
      current.current = remaining;
      if (retired) live.current = false;
      // Remove DOM and portal contents before the native listener schedules its next revision.
      flushSync(() => {
        setSnapshot({ rows: [...remaining.values()], pending: true, retired });
        if (!retired) reload();
      });
    };
    window.addEventListener('aexus:note-visibility-invalidated', invalidate);
    window.addEventListener('aexus:store-replaced', invalidate);
    return () => {
      live.current = false;
      sequence.current += 1;
      current.current.clear();
      window.removeEventListener('aexus:note-visibility-invalidated', invalidate);
      window.removeEventListener('aexus:store-replaced', invalidate);
    };
  }, [reload]);

  useEffect(() => {
    if (!live.current) return;
    const ticket = ++sequence.current;
    verified.current = null;
    setSnapshot(previous => ({ rows: previous.rows, pending: true }));
    void Promise.all([request('attachment.list'), request('catalog.snapshot', { projection: 'sidebar' })]).then(([files, catalog]) => {
      if (!live.current || sequence.current !== ticket) return;
      current.current = project(files, catalog, current.current, () => ++nextToken.current);
      verified.current = revision;
      setSnapshot({ rows: [...current.current.values()], pending: false });
    }).catch((error: unknown) => {
      if (!live.current || sequence.current !== ticket) return;
      current.current.clear();
      setSnapshot({ rows: [], pending: false, error: message(error) });
    });
    return () => { sequence.current += 1; };
  }, [attempt, revision]);

  return { ...snapshot, owns, canSelect, canAct, reload };
}

export function matchingAttachments(rows: AttachmentRow[], kind: string | null, query: string) {
  const term = query.trim().normalize().toLocaleLowerCase();
  return rows.filter(row => (!kind || row.kind === kind) && (!term || [row.filename, row.mimeType, row.ocrText, row.title]
    .some(field => field.normalize().toLocaleLowerCase().includes(term))));
}

const fileUnits = ['bytes', 'KB', 'MB', 'GB', 'TB', 'PB'];
const byteFormatters = [0, 1, 2].map(maximumFractionDigits => new Intl.NumberFormat(undefined, { maximumFractionDigits }));

/** ByteCountFormatter's file style uses decimal units and suppresses trailing zeroes. */
export function sizeLabel(size: number) {
  const bytes = Math.max(0, size);
  if (bytes < 1000) return byteFormatters[0].format(bytes) + (bytes === 1 ? ' byte' : ' bytes');
  const power = Math.min(Math.floor(Math.log10(bytes) / 3), fileUnits.length - 1);
  return byteFormatters[Math.min(power - 1, 2)].format(bytes / (1000 ** power)) + ' ' + fileUnits[power];
}

export interface AttachmentPreview { url: string; pageCount?: number }

export async function loadAttachmentPreview(row: AttachmentRow): Promise<AttachmentPreview | null> {
  if (row.kind === 'image' || row.kind === 'sketch') {
    const result = await resolveAttachment(row.id);
    return { url: result.url };
  }
  if (!isTauri() || (row.kind !== 'pdf' && row.kind !== 'file')) return null;
  const result = row.kind === 'pdf' ? await getAttachmentPdfPreview(row.id) : await getAttachmentFileIcon(row.id);
  if (result.id !== row.id || !result.dataUrl.startsWith('data:image/png;base64,')) return null;
  if ('pageCount' in result && typeof result.pageCount === 'number' && Number.isSafeInteger(result.pageCount) && result.pageCount > 0) {
    return { url: result.dataUrl, pageCount: result.pageCount };
  }
  return row.kind === 'file' ? { url: result.dataUrl } : null;
}

export async function checkAttachmentOwner(row: AttachmentRow, unavailable: string): Promise<number> {
  const owner = record(await request('attachment.source', { id: row.id }));
  if (!readable(owner) || text(owner.id).toUpperCase() !== row.noteId.toUpperCase()
    || typeof owner.updatedAt !== 'number' || !Number.isFinite(owner.updatedAt)) throw new Error(unavailable);
  return owner.updatedAt;
}
