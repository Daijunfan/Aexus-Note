import { useCallback, useLayoutEffect, useRef, useState } from 'react';
import { flushSync } from 'react-dom';
import { request } from '../../api';
import type { NoteVisibilityInvalidation } from '../../api';
import { items, message, numeric, record, text } from '../common/models';

// Menus and pending mutations keep only this versioned target, never a card's
// title, preview or attachment. Revoking and then refetching the same ID must
// produce a different target even when its timestamp is unchanged.
export interface GalleryTarget {
  id: string; updatedAt: number; isLocked: boolean; isPinned: boolean;
}
export interface GalleryNote extends GalleryTarget {
  target: GalleryTarget; title: string; snippet: string; folderId: string; tags: string[];
  isDeleted: boolean; createdAt: number; deletedAt: number; sortOrder: number; thumbnailId: string;
  hasChecklist: boolean; hasTables: boolean; hasSketches: boolean; hasMath: boolean; hasAttachments: boolean;
}
export interface GalleryFolder { id: string; name: string; }
interface Snapshot {
  notes: GalleryNote[];
  folders: Map<string, GalleryFolder>;
  parents: Map<string, string>;
  settings: { sortDirection: string; defaultSort: string; groupByDate: boolean };
}

function projectNote(value: unknown, previous: Map<string, GalleryTarget>): GalleryNote {
  const note = record(value);
  const id = text(note.id), updatedAt = numeric(note.updatedAt, Number.NaN);
  const isLocked = note.isLocked === true || note.isRedacted === true, isPinned = note.isPinned === true;
  const last = previous.get(id);
  const target = last && last.updatedAt === updatedAt && last.isLocked === isLocked && last.isPinned === isPinned
    ? last : { id, updatedAt, isLocked, isPinned };
  return {
    ...target, target, title: text(note.title), folderId: text(note.folderId),
    snippet: isLocked ? '' : text(note.snippet),
    tags: isLocked ? [] : items(note.tags).filter((tag): tag is string => typeof tag === 'string'),
    isDeleted: note.isDeleted === true, createdAt: numeric(note.createdAt),
    deletedAt: numeric(note.deletedAt), sortOrder: numeric(note.sortOrder),
    thumbnailId: isLocked ? '' : text(note.thumbnailAttachmentId),
    hasChecklist: !isLocked && note.hasChecklist === true, hasTables: !isLocked && note.hasTables === true,
    hasSketches: !isLocked && note.hasSketches === true, hasMath: !isLocked && note.hasMath === true,
    hasAttachments: !isLocked && note.hasAttachments === true,
  };
}

function snapshot(catalog: unknown, preferences: unknown, previous: Snapshot | null): Snapshot {
  const source = record(catalog), settings = record(preferences);
  const old = new Map<string, GalleryTarget>(previous?.notes.map(note => [note.id, note.target] as const));
  const notes = items(source.notes).map(value => projectNote(value, old)).filter(note => note.id && !note.isDeleted);
  const folders = new Map<string, GalleryFolder>();
  for (const value of items(source.folders)) {
    const folder = record(value), id = text(folder.id);
    if (id) folders.set(id, { id, name: text(folder.name) });
  }
  const parents = new Map<string, string>();
  for (const kind of ['notes', 'pages']) {
    for (const value of items(source[kind])) {
      const row = record(value), parentNote = text(row.parentNoteId), parentPage = text(row.parentPageId);
      if (parentNote || parentPage) {
        parents.set(kind + ':' + text(row.id), parentNote ? 'notes:' + parentNote : 'pages:' + parentPage);
      }
    }
  }
  return { notes, folders, parents, settings: {
    sortDirection: text(settings.sortDirection, 'descending'), defaultSort: text(settings.defaultSort, 'dateEdited'),
    groupByDate: settings.groupByDate !== false,
  } };
}

// tree.delete includes descendants. A second CAS for a selected descendant
// would necessarily fail after deleting its ancestor.
export function deletionRoots(targets: GalleryTarget[], parents: Map<string, string>): GalleryTarget[] {
  const selected = new Set(targets.map(target => 'notes:' + target.id));
  return targets.filter(target => {
    const seen = new Set<string>();
    let parent = parents.get('notes:' + target.id);
    while (parent && !seen.has(parent)) {
      if (selected.has(parent)) return false;
      seen.add(parent);
      parent = parents.get(parent);
    }
    return true;
  });
}

export function useGalleryProjection(revision: number, retire: (matches: (id: string) => boolean) => void) {
  const [data, setData] = useState<Snapshot | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [attempt, setAttempt] = useState(0);
  const sequence = useRef(0), retireRef = useRef(retire), latest = useRef(data);
  const reload = useCallback(() => setAttempt(value => value + 1), []);
  useLayoutEffect(() => { retireRef.current = retire; latest.current = data; });
  useLayoutEffect(() => {
    const invalidate = (event: Event) => {
      const ids = (event as CustomEvent<NoteVisibilityInvalidation>).detail?.noteIds;
      const revoked = ids?.length ? new Set(ids.map(id => id.toLowerCase())) : null;
      const matches = (id: string) => !revoked || revoked.has(id.toLowerCase());
      ++sequence.current;
      flushSync(() => {
        retireRef.current(matches);
        setError(null);
        setData(current => {
          if (!current || !revoked) return null;
          const notes = current.notes.filter(note => !matches(note.id));
          const parents = new Map(current.parents);
          for (const [child, parent] of parents) {
            if ((child.startsWith('notes:') && matches(child.slice(6))) ||
              (parent.startsWith('notes:') && matches(parent.slice(6)))) parents.delete(child);
          }
          return { ...current, notes, parents };
        });
        reload();
      });
    };
    window.addEventListener('aexus:note-visibility-invalidated', invalidate);
    return () => {
      latest.current = null;
      window.removeEventListener('aexus:note-visibility-invalidated', invalidate);
    };
  }, [reload]);

  useLayoutEffect(() => {
    const current = ++sequence.current;
    setError(null);
    void Promise.all([request('catalog.snapshot'), request('settings.get')]).then(([catalog, settings]) => {
      if (sequence.current !== current) return;
      // Do not retain the unsanitized catalog inside a queued state updater.
      const projected = snapshot(catalog, settings, latest.current);
      setData(projected);
    }).catch((failure: unknown) => {
      if (sequence.current === current) setError(message(failure));
    });
    return () => { sequence.current += 1; };
  }, [revision, attempt]);

  return { data, error, reload };
}
