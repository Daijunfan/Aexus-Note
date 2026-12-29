import { memo, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import type { KeyboardEvent as ReactKeyboardEvent, MouseEvent as ReactMouseEvent } from 'react';
import { createPortal, flushSync } from 'react-dom';
import { ArrowUpRight, CheckCircle2, Circle, CircleX, Copy, Folder, Grid2X2, ListChecks, LockKeyhole, Paperclip, Pin, Search, Sigma, Spline, Table2, Trash2, UnlockKeyhole } from 'lucide-react';
import { request } from '../../api';
import { registerWorkspaceCommand, withWorkspaceWriteBarrier } from '../../store';
import { ConfirmDialog } from '../common/Dialog';
import { isDeleteShortcut } from '../common/keyboard';
import type { MenuItem } from '../common/Dropdown';
import { resolveAttachment } from '../common/files';
import { formatForDisplay } from '../common/formulaDisplay';
import { dateValue, isMac, isTextInput, items, message, modifierLabel, primaryKey, record, text } from '../common/models';
import { EmptyState, ErrorState, LoadingState } from '../common/ResourceState';
import { useLanguage } from '../common/useLanguage';
import { deletionRoots, useGalleryProjection } from './useGalleryProjection';
import type { GalleryFolder, GalleryNote, GalleryTarget } from './useGalleryProjection';
import './gallery.css';

interface GallerySection { id: string; title: string; pinned: boolean; notes: GalleryNote[]; }
interface PreviewLine { kind: 'heading' | 'checklist' | 'bullet' | 'code' | 'body'; text: string; checked: boolean; }
export interface GalleryViewProps {
  revision: number; selectedId: string | null; onSelect: (id: string | null) => void; onOpen: (id: string) => void;
  onChanged?: () => void; onError?: (message: string) => void;
  onLock?: (id: string, mode?: 'lock' | 'remove' | 'unlock') => void; onOpenInNewWindow?: (id: string) => void;
  noteIds?: Iterable<string>; folderId?: string | null; groupByDate?: boolean; sort?: string; direction?: string;
  destination: string; query: string; onQueryChange: (query: string) => void;
}

function previewLines(value: unknown, title: string): PreviewLine[] {
  const note = record(value);
  if (note.isLocked === true || note.isRedacted === true || note.isDeleted === true) return [];
  const source = record(note.document), result: PreviewLine[] = [];
  let skippedTitle = false;
  for (const raw of items(source.segments)) {
    const segment = record(raw), rich = record(segment.richText);
    if ('richText' in segment) {
      for (const entry of items(rich.paragraphs ?? rich._1)) {
        const paragraph = record(entry), style = text(paragraph.style, 'body');
        const content = items(paragraph.runs).map((run) => text(record(run).text)).join('').trim();
        if (!content) continue;
        if (!skippedTitle && (style === 'title' || content.toLocaleLowerCase() === title.trim().toLocaleLowerCase())) { skippedTitle = true; continue; }
        const kind = ['title', 'heading', 'subheading'].includes(style) ? 'heading'
          : style === 'checklist' ? 'checklist' : ['bulletList', 'dashedList', 'numberedList'].includes(style) ? 'bullet'
          : style === 'monostyled' ? 'code' : 'body';
        result.push({ kind, text: kind === 'code' ? content : formatForDisplay(content), checked: paragraph.isChecked === true });
        if (result.length >= 7) return result;
      }
    } else if ('latex' in segment) {
      const latex = record(segment.latex), raw = text(latex.expression ?? latex._1).trim(), content = formatForDisplay(raw).replaceAll('\n', ' ').trim();
      if (!content) continue;
      if (!skippedTitle && [raw.toLocaleLowerCase(), content.toLocaleLowerCase()].includes(title.trim().toLocaleLowerCase())) { skippedTitle = true; continue; }
      result.push({ kind: 'body', text: content, checked: false });
      if (result.length >= 7) return result;
    }
  }
  return result;
}
function sectionsFor(notes: GalleryNote[], group: boolean, t: (zh: string, en: string) => string): GallerySection[] {
  const pinned = notes.filter((note) => note.isPinned && !note.isDeleted), unpinned = notes.filter((note) => !note.isPinned || note.isDeleted);
  const sections: GallerySection[] = pinned.length ? [{ id: 'pinned', title: t('置顶', 'Pinned'), pinned: true, notes: pinned }] : [];
  if (!unpinned.length) return sections;
  if (!group) return [...sections, { id: 'all', title: pinned.length ? t('笔记', 'Notes') : '', pinned: false, notes: unpinned }];
  const now = new Date(), today = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  const yesterday = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1).getTime();
  const past7 = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 7).getTime(), past30 = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 30).getTime();
  const buckets = new Map<string, { title: string; rank: number; time: number; notes: GalleryNote[] }>();
  for (const note of unpinned) {
    const date = dateValue(note.isDeleted ? note.deletedAt || note.updatedAt : note.updatedAt) ?? new Date(0), time = date.getTime();
    const [key, title, rank] = time >= today ? ['today', t('今天', 'Today'), 0] as const
      : time >= yesterday ? ['yesterday', t('昨天', 'Yesterday'), 1] as const
      : time >= past7 ? ['past7', t('过去 7 天', 'Previous 7 Days'), 2] as const
      : time >= past30 ? ['past30', t('过去 30 天', 'Previous 30 Days'), 3] as const
      : date.getFullYear() === now.getFullYear() ? [`month-${date.getMonth()}`, new Intl.DateTimeFormat(document.documentElement.lang || undefined, { month: 'long' }).format(date), 4] as const
      : [`year-${date.getFullYear()}`, t(`${date.getFullYear()}年`, String(date.getFullYear())), 5] as const;
    const bucket = buckets.get(key) ?? { title, rank, time, notes: [] as GalleryNote[] };
    bucket.notes.push(note); bucket.time = Math.max(bucket.time, time); buckets.set(key, bucket);
  }
  return [...sections, ...[...buckets.entries()].sort((a, b) => a[1].rank - b[1].rank || b[1].time - a[1].time)
    .map(([id, bucket]) => ({ id, title: bucket.title, pinned: false, notes: bucket.notes }))];
}
function cardDate(note: GalleryNote, t: (zh: string, en: string) => string): string {
  const date = dateValue(note.isDeleted ? note.deletedAt || note.updatedAt : note.updatedAt);
  if (!date) return '';
  const now = new Date(), midnight = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  if (date >= midnight) return new Intl.DateTimeFormat(document.documentElement.lang || undefined, { hour: 'numeric', minute: '2-digit' }).format(date);
  const yesterday = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1);
  if (date >= yesterday) return t('昨天', 'Yesterday');
  return new Intl.DateTimeFormat(document.documentElement.lang || undefined, { dateStyle: 'short' }).format(date);
}

const GalleryCard = memo(function GalleryCard({ note, folder, selected, current, visibilityEpoch, onSelectNote, onOpenNote, onContextNote }: {
  note: GalleryNote; folder?: GalleryFolder; selected: boolean; current: boolean; visibilityEpoch: number;
  onSelectNote: (note: GalleryNote, event: ReactMouseEvent<HTMLButtonElement>) => void;
  onOpenNote: (note: GalleryNote) => void;
  onContextNote: (note: GalleryNote, event: ReactMouseEvent<HTMLButtonElement>) => void;
}) {
  const t = useLanguage(), host = useRef<HTMLButtonElement>(null);
  const [visible, setVisible] = useState(false), [preview, setPreview] = useState<{ key: string; lines: PreviewLine[]; image?: string; error?: string; redacted?: boolean } | null>(null);
  const key = `${note.id}:${note.updatedAt}:${note.isLocked}:${note.thumbnailId}`;
  useEffect(() => {
    const element = host.current;
    if (!element) return;
    const observer = new IntersectionObserver((entries) => { if (entries.some((entry) => entry.isIntersecting)) { setVisible(true); observer.disconnect(); } }, { rootMargin: '200px' });
    observer.observe(element); return () => observer.disconnect();
  }, []);
  useLayoutEffect(() => {
    let live = true;
    setPreview(previous => previous?.key === key && !note.isLocked ? previous : null);
    if (!visible || note.isLocked || note.isDeleted) return () => { live = false; };
    void (async () => {
      const raw = record(await request('note.get', { id: note.id }));
      if (!live) return;
      if (raw.id !== note.id || raw.isLocked === true || raw.isRedacted === true || raw.isDeleted === true) {
        setPreview({ key, lines: [], redacted: true }); return;
      }
      const lines = previewLines(raw, note.title);
      if (!note.thumbnailId) { setPreview({ key, lines }); return; }
      setPreview(previous => ({ key, lines, image: previous?.key === key ? previous.image : undefined }));
      const image = await resolveAttachment(note.thumbnailId);
      if (live) setPreview({ key, lines, image: image.mimeType.startsWith('image/') ? image.url : undefined });
    })().catch((failure: unknown) => {
      if (!live) return;
      setPreview(previous => {
        if (previous?.key === key && previous.redacted) return previous;
        return { key, lines: previous?.key === key ? previous.lines : [], error: message(failure) };
      });
    });
    return () => { live = false; };
  }, [visible, key, visibilityEpoch, note.id, note.isLocked, note.isDeleted, note.title, note.thumbnailId]);
  const currentPreview = !note.isLocked && preview?.key === key ? preview : null;
  const cardLocked = note.isLocked || currentPreview?.redacted === true;
  const rawTitle = formatForDisplay(note.title.trim());
  const title = currentPreview?.redacted ? t('已锁定笔记', 'Locked Note')
    : !rawTitle || rawTitle === 'New Note' ? t('无标题笔记', 'New Note') : rawTitle;
  return <button ref={host} type="button" role="option" aria-selected={selected} data-gallery-id={note.id}
    className={`ax-gallery-card${selected ? ' is-selected' : ''}`} tabIndex={current ? 0 : -1}
    onClick={event => onSelectNote(note, event)} onDoubleClick={() => onOpenNote(note)} onContextMenu={event => onContextNote(note, event)} title={title}>
    <span className={`ax-gallery-paper${currentPreview?.image ? ' has-image' : ''}`}>
      {cardLocked ? <span className="ax-gallery-locked"><span><LockKeyhole size={22} /></span><span>{t('已锁定笔记', 'Locked Note')}</span></span>
        : currentPreview?.image ? <><img src={currentPreview.image} alt="" draggable={false} /><span className="ax-gallery-image-shade" /></>
        : <span className="ax-gallery-mini"><strong>{title}</strong>
          {currentPreview?.lines.length ? currentPreview.lines.map((line, index) => <span key={index} className={`ax-gallery-mini-line is-${line.kind}${line.checked ? ' is-checked' : ''}`}>
            {line.kind === 'checklist' ? line.checked ? <CheckCircle2 size={8} /> : <Circle size={8} /> : line.kind === 'bullet' ? <b>•</b> : null}<span>{line.text}</span>
          </span>) : <span className={`ax-gallery-mini-snippet${note.snippet ? '' : ' is-empty'}`}>{formatForDisplay(note.snippet) || t('无其他文本', 'No additional text')}</span>}
          {note.hasTables && <span className="ax-gallery-mini-table" aria-hidden="true">{Array.from({ length: 6 }, (_, index) => <i key={index} />)}</span>}
        </span>}
      {!cardLocked && <span className="ax-gallery-badges" aria-hidden="true">
        {note.hasChecklist && <span><ListChecks size={9} /></span>}{note.hasTables && <span><Table2 size={9} /></span>}
        {note.hasSketches && <span><Spline size={9} /></span>}{note.hasMath && <span><Sigma size={9} /></span>}
        {note.hasAttachments && !currentPreview?.image && <span><Paperclip size={9} /></span>}
      </span>}
      {!cardLocked && currentPreview?.error && <span className="ax-gallery-preview-error" title={currentPreview.error}>{t('预览不可用', 'Preview unavailable')}</span>}
    </span>
    <span className="ax-gallery-caption"><span className="ax-gallery-title">{note.isPinned && !note.isDeleted && <Pin size={10} />}{cardLocked && <LockKeyhole size={10} />}<strong>{title}</strong></span>
      <span className="ax-gallery-metadata"><time>{cardDate(note, t)}</time>{folder && <span className="ax-gallery-folder"><Folder size={10} /><span>{formatForDisplay(folder.name)}</span></span>}
        {!cardLocked && note.tags[0] && <span className="ax-gallery-tag">#{note.tags[0]}</span>}
      </span>
    </span>
  </button>;
});

function ContextMenu({ point, entries, onClose }: { point: { x: number; y: number }; entries: MenuItem[]; onClose: () => void }) {
  const host = useRef<HTMLDivElement>(null), [position, setPosition] = useState({ left: point.x, top: point.y });
  const close = useRef(onClose); close.current = onClose;
  useEffect(() => {
    const node = host.current;
    if (!node) return;
    const bounds = node.getBoundingClientRect();
    setPosition({ left: Math.max(8, Math.min(point.x, window.innerWidth - bounds.width - 8)), top: Math.max(8, Math.min(point.y, window.innerHeight - bounds.height - 8)) });
    const previous = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    node.querySelector<HTMLButtonElement>('button:not(:disabled)')?.focus();
    const outside = (event: PointerEvent) => { if (event.target instanceof Node && !node.contains(event.target)) close.current(); };
    const dismiss = () => close.current();
    document.addEventListener('pointerdown', outside, true); window.addEventListener('resize', dismiss); window.addEventListener('blur', dismiss);
    return () => { document.removeEventListener('pointerdown', outside, true); window.removeEventListener('resize', dismiss); window.removeEventListener('blur', dismiss); if (previous?.isConnected && !document.querySelector('[aria-modal="true"]')) previous.focus(); };
  }, [point.x, point.y]);
  return createPortal(<div ref={host} className="ax-dropdown ax-gallery-context" role="menu" style={position} onKeyDown={(event) => {
    // Portal events bubble through the gallery in React. Let Enter/Space
    // activate the menu button without also opening the selected note.
    event.stopPropagation();
    if (event.nativeEvent.isComposing || event.keyCode === 229) return;
    if (event.key === 'Escape' || event.key === 'Tab') { event.preventDefault(); onClose(); return; }
    if (!['ArrowUp', 'ArrowDown', 'Home', 'End'].includes(event.key)) return;
    event.preventDefault();
    const buttons = Array.from(host.current?.querySelectorAll<HTMLButtonElement>('button:not(:disabled)') ?? []), index = buttons.indexOf(document.activeElement as HTMLButtonElement);
    buttons[event.key === 'Home' ? 0 : event.key === 'End' ? buttons.length - 1 : (index + (event.key === 'ArrowDown' ? 1 : -1) + buttons.length) % buttons.length]?.focus();
  }}>{entries.map((entry) => entry.separator ? <div key={entry.id} role="separator" className="ax-menu-divider" /> : <button key={entry.id} type="button" role="menuitem" disabled={entry.disabled} className={`ax-menu-item${entry.danger ? ' ax-destructive' : ''}`} onClick={() => { onClose(); entry.onSelect?.(); }}><span className="ax-menu-icon">{entry.icon}</span><span className="ax-menu-label">{entry.label}</span></button>)}</div>, document.body);
}

export function GalleryView(props: GalleryViewProps) {
  const [session, setSession] = useState<number | null>(0);
  const generation = useRef(0);
  useLayoutEffect(() => {
    const replaced = () => {
      const next = ++generation.current;
      // Retire all cards, command owners and portals synchronously, even when
      // the incoming store contains notes with the same IDs and timestamps.
      flushSync(() => setSession(null));
      queueMicrotask(() => { if (generation.current === next) setSession(next); });
    };
    window.addEventListener('aexus:store-replaced', replaced);
    return () => { generation.current += 1; window.removeEventListener('aexus:store-replaced', replaced); };
  }, []);
  return session === null ? null : <GallerySession key={session} {...props} />;
}

function GallerySession({ revision, selectedId, onSelect, onOpen, onChanged, onError, onLock, onOpenInNewWindow, noteIds, folderId, groupByDate, sort, direction, destination, query, onQueryChange }: GalleryViewProps) {
  const t = useLanguage(), host = useRef<HTMLDivElement>(null);
  const searchField = useRef<HTMLInputElement>(null);
  const [selection, setSelection] = useState<Set<string>>(() => new Set(selectedId ? [selectedId] : []));
  const [columns, setColumns] = useState(1);
  const [context, setContext] = useState<{ note: GalleryTarget; x: number; y: number } | null>(null);
  const [deleting, setDeleting] = useState<GalleryTarget[]>([]);
  const [actionError, setActionError] = useState<string | null>(null), [busy, setBusy] = useState(false);
  const [visibilityEpoch, setVisibilityEpoch] = useState(0);
  const pending = useRef<Set<GalleryTarget> | null>(null);
  const projection = useGalleryProjection(revision, matches => {
    setVisibilityEpoch(value => value + 1);
    setSelection(current => new Set([...current].filter(id => !matches(id))));
    setContext(current => current && matches(current.note.id) ? null : current);
    setDeleting(current => current.some(target => matches(target.id)) ? [] : current);
    setActionError(null);
    if (pending.current && [...pending.current].some(target => matches(target.id))) {
      pending.current = null;
      setBusy(false);
    }
  });
  const data = projection.data;
  const notes = useMemo(() => {
    if (!data || projection.error) return [];
    const allowed = noteIds ? new Set(noteIds) : null;
    const rows = data.notes.filter(note => (!allowed || allowed.has(note.id)) && (!folderId || note.folderId === folderId));
    const order = direction ?? data.settings.sortDirection, mode = sort ?? data.settings.defaultSort, multiplier = order === 'ascending' ? 1 : -1;
    return rows.sort((a, b) => mode === 'title' ? multiplier * a.title.localeCompare(b.title)
      : mode === 'manual' ? a.sortOrder - b.sortOrder
      : multiplier * ((mode === 'dateCreated' ? a.createdAt : a.updatedAt) - (mode === 'dateCreated' ? b.createdAt : b.updatedAt)));
  }, [data, projection.error, noteIds, folderId, sort, direction]);
  const { sections, ordered, ids, idIndex, posById } = useMemo(() => {
    const nextSections = sectionsFor(notes, groupByDate ?? data?.settings.groupByDate ?? true, t);
    const nextOrdered = nextSections.flatMap(section => section.notes);
    const nextIds = nextOrdered.map(note => note.id);
    const nextIdIndex = new Map<string, number>();
    nextIds.forEach((id, idx) => nextIdIndex.set(id, idx));
    const nextPosById = new Map<string, { sectionIdx: number; pos: number }>();
    nextSections.forEach((section, sectionIdx) => {
      section.notes.forEach((note, pos) => nextPosById.set(note.id, { sectionIdx, pos }));
    });
    return { sections: nextSections, ordered: nextOrdered, ids: nextIds, idIndex: nextIdIndex, posById: nextPosById };
  }, [notes, groupByDate, data?.settings.groupByDate, t]);
  const idSignature = ids.join('\u0000');
  const targets = useRef(new Set<GalleryTarget>());
  const valid = (note: GalleryTarget) => targets.current.has(note);
  useLayoutEffect(() => {
    const visible = new Set(notes.map(note => note.target));
    targets.current = visible;
    setContext(current => current && !visible.has(current.note) ? null : current);
    setDeleting(current => current.some(note => !visible.has(note)) ? [] : current);
  }, [notes]);
  useLayoutEffect(() => () => { targets.current.clear(); pending.current = null; }, []);
  useLayoutEffect(() => {
    const element = host.current;
    if (!element) return;
    const measure = () => setColumns(Math.max(1, Math.floor((element.clientWidth - 36 + 16) / (175 + 16))));
    measure(); const observer = new ResizeObserver(measure); observer.observe(element); return () => observer.disconnect();
  }, [!!data, projection.error, notes.length === 0]);
  const pendingFocusCandidatesRef = useRef<{ removedIds: Set<string>; candidates: string[] } | null>(null);
  const deleteRef = useRef(() => {});
  const confirmDeleteRef = useRef(() => {});
  useLayoutEffect(() => {
    deleteRef.current = () => {
      if (pending.current) return;
      const targetsToRemove = ordered.filter(note => selection.has(note.id)).map(note => note.target);
      if (!targetsToRemove.length) return;
      void mutate('tree.delete', targetsToRemove).then((succeeded) => {
        if (succeeded) {
          window.dispatchEvent(new CustomEvent('aexus:toast', {
            detail: { message: t('已移至最近删除', 'Moved to Recently Deleted') },
          }));
        }
      });
    };
    confirmDeleteRef.current = () => {
      if (!pending.current) setDeleting(ordered.filter(note => selection.has(note.id)).map(note => note.target));
    };
  });
  useEffect(() => {
    const plan = pendingFocusCandidatesRef.current;
    if (!plan) return;
    const active = document.activeElement;
    const focusMovedOutside = active instanceof HTMLElement
      && active !== document.body
      && active !== host.current
      && !host.current?.contains(active);
    if (isTextInput(active) || focusMovedOutside || document.querySelector('[aria-modal="true"]')) {
      pendingFocusCandidatesRef.current = null;
      return;
    }
    // Wait until the projection reload has actually removed the deleted cards before consuming focus.
    const stillContainsRemoved = ids.some(id => plan.removedIds.has(id));
    if (stillContainsRemoved) return;
    const existingId = plan.candidates.find(id => host.current?.querySelector(`[data-gallery-id="${CSS.escape(id)}"]`));
    const fallbackCard = existingId
      ? host.current?.querySelector<HTMLButtonElement>(`[data-gallery-id="${CSS.escape(existingId)}"]`)
      : host.current?.querySelector<HTMLButtonElement>('[data-gallery-id]');
    if (fallbackCard) {
      pendingFocusCandidatesRef.current = null;
      const resolvedId = fallbackCard.dataset.galleryId;
      if (resolvedId && resolvedId !== selectedId) {
        setSelection(new Set([resolvedId]));
        onSelect(resolvedId);
      }
      fallbackCard.focus({ preventScroll: true });
    } else if (ids.length === 0) {
      pendingFocusCandidatesRef.current = null;
      host.current?.focus({ preventScroll: true });
    }
  }, [idSignature, ids, selectedId, onSelect]);
  useLayoutEffect(() => {
    const allowed = new Set(idSignature ? idSignature.split('\u0000') : []);
    setSelection((value) => {
      const next = new Set([...value].filter((id) => allowed.has(id)));
      if (selectedId && allowed.has(selectedId) && !next.has(selectedId)) return new Set([selectedId]);
      return next;
    });
  }, [selectedId, idSignature]);
  useLayoutEffect(() => {
    const deleteSelectionDirect = () => { deleteRef.current(); return true; };
    const deleteSelectionConfirmed = () => { confirmDeleteRef.current(); return true; };
    const releaseFile = registerWorkspaceCommand('file.delete', deleteSelectionDirect, {
      priority: 20, when: () => !document.querySelector('[aria-modal="true"]') && !!host.current?.contains(document.activeElement) && !isTextInput(document.activeElement),
    });
    const releaseToolbar = registerWorkspaceCommand('gallery.deleteSelection', deleteSelectionConfirmed);
    return () => { releaseToolbar(); releaseFile(); };
  }, []);
  const mutate = async (operation: 'tree.delete' | 'tree.duplicate' | 'note.pin', requested: GalleryTarget[]): Promise<boolean> => {
    if (!data || pending.current || !requested.length || !requested.every(valid)) return false;
    const batch = new Set(requested);
    const removed = new Set<string>();
    const roots = operation === 'tree.delete' ? deletionRoots(requested, data.parents) : requested;
    const stale = () => new Error(t('笔记已更改，请重新选择。', 'These notes have changed. Select them again.'));
    const deleteFocusPlan = operation === 'tree.delete'
      ? (() => {
        const directRemovedKeys = new Set(requested.map(note => 'notes:' + note.id));
        const cascadeRemoved = new Set(requested.map(note => note.id));
        for (const id of ids) {
          if (cascadeRemoved.has(id)) continue;
          const seen = new Set<string>();
          for (let cur = data.parents.get('notes:' + id); cur && !seen.has(cur); cur = data.parents.get(cur)) {
            seen.add(cur);
            if (directRemovedKeys.has(cur)) { cascadeRemoved.add(id); break; }
          }
        }
        const firstIdx = ids.findIndex(id => cascadeRemoved.has(id));
        const candidates = firstIdx < 0
          ? []
          : [
            ...ids.slice(firstIdx + 1).filter(id => !cascadeRemoved.has(id)),
            ...ids.slice(0, firstIdx).reverse().filter(id => !cascadeRemoved.has(id)),
          ];
        return { removedIds: cascadeRemoved, candidates };
      })()
      : null;
    pending.current = batch;
    setBusy(true); setActionError(null);
    let succeeded = false;
    try {
      // The barrier flushes the mounted editors and keeps replacement queued
      // until the entire batch settles. Every write also uses the core CAS.
      await withWorkspaceWriteBarrier(async () => {
        if (pending.current !== batch) return;
        if (!roots.length || !requested.every(valid)) throw stale();
        for (const note of roots) {
          if (pending.current !== batch) return;
          if (!valid(note) || !Number.isFinite(note.updatedAt) || (operation === 'tree.duplicate' && note.isLocked)) throw stale();
          await request(operation, {
            id: note.id, expectedUpdatedAt: note.updatedAt,
            ...(operation === 'note.pin' ? { isPinned: !note.isPinned } : { kind: 'notes' }),
          });
          if (pending.current !== batch) return;
          if (operation === 'tree.delete') removed.add(note.id);
        }
        if (operation === 'tree.delete') requested.forEach(note => removed.add(note.id));
        succeeded = true;
      });
    } catch (failure) {
      if (pending.current === batch) {
        const detail = message(failure);
        setActionError(detail); onError?.(detail);
      }
      return false;
    } finally {
      if (pending.current === batch) {
        pending.current = null;
        setBusy(false);
        if (removed.size && deleteFocusPlan) {
          pendingFocusCandidatesRef.current = deleteFocusPlan;
          const nextId = deleteFocusPlan.candidates[0] ?? null;
          if (nextId) {
            setSelection(new Set([nextId]));
            onSelect(nextId);
          } else {
            setSelection(current => new Set([...current].filter(id => !deleteFocusPlan.removedIds.has(id))));
            if (selectedId && deleteFocusPlan.removedIds.has(selectedId)) onSelect(null);
          }
        }
        onChanged?.();
        projection.reload();
      }
    }
    return succeeded;
  };
  const rangeAnchor = useRef<string | null>(null);
  const select = (id: string, modifiers: { shiftKey: boolean; metaKey: boolean; ctrlKey: boolean }) => {
    let next: Set<string>;
    const anchor = modifiers.shiftKey ? (rangeAnchor.current && idIndex.has(rangeAnchor.current) ? rangeAnchor.current : selectedId) : null;
    const from = anchor ? (idIndex.get(anchor) ?? -1) : -1, to = idIndex.get(id) ?? -1;
    if (modifiers.shiftKey && from >= 0 && to >= 0) {
      rangeAnchor.current = anchor;
      next = new Set(ids.slice(Math.min(from, to), Math.max(from, to) + 1));
    } else if (primaryKey(modifiers)) {
      rangeAnchor.current = id;
      next = new Set(selection); if (next.has(id)) next.delete(id); else next.add(id);
    } else {
      rangeAnchor.current = id;
      next = new Set([id]);
    }
    setSelection(next); onSelect(next.has(id) ? id : [...next].at(-1) ?? null);
  };
  const selectRef = useRef(select); selectRef.current = select;
  const selectionRef = useRef(selection); selectionRef.current = selection;
  const onSelectPropRef = useRef(onSelect); onSelectPropRef.current = onSelect;
  const onOpenPropRef = useRef(onOpen); onOpenPropRef.current = onOpen;
  const handleSelectNote = useCallback((note: GalleryNote, event: ReactMouseEvent<HTMLButtonElement>) => {
    if (valid(note.target)) selectRef.current(note.id, event);
  }, []);
  const handleOpenNote = useCallback((note: GalleryNote) => {
    if (valid(note.target)) {
      rangeAnchor.current = note.id;
      setSelection(new Set([note.id]));
      onSelectPropRef.current(note.id);
      onOpenPropRef.current(note.id);
    }
  }, []);
  const handleContextNote = useCallback((note: GalleryNote, event: ReactMouseEvent<HTMLButtonElement>) => {
    event.preventDefault(); event.stopPropagation();
    if (!valid(note.target) || pending.current) return;
    if (!selectionRef.current.has(note.id)) {
      rangeAnchor.current = note.id;
      setSelection(new Set([note.id]));
      onSelectPropRef.current(note.id);
    }
    setContext({ note: note.target, x: event.clientX, y: event.clientY });
  }, []);
  const keydown = (event: ReactKeyboardEvent<HTMLDivElement>) => {
    if (event.nativeEvent.isComposing || event.keyCode === 229 || isTextInput(event.target) || document.querySelector('[aria-modal="true"]')) return;
    if (primaryKey(event) && event.key.toLowerCase() === 'a') { event.preventDefault(); event.stopPropagation(); setSelection(new Set(ids)); return; }
    if (isDeleteShortcut(event, isMac())) { event.preventDefault(); event.stopPropagation(); deleteRef.current(); return; }
    const active = selectedId && idIndex.has(selectedId) ? selectedId : ids[0];
    if (!active) return;
    if (event.key === 'Enter') { event.preventDefault(); event.stopPropagation(); onOpen(active); return; }
    if (!['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown', 'Home', 'End'].includes(event.key)) return;
    event.preventDefault(); event.stopPropagation();
    const index = idIndex.get(active) ?? 0;
    let next: string | undefined = event.key === 'Home' ? ids[0]
      : event.key === 'End' ? ids.at(-1)
      : ids[Math.max(0, Math.min(ids.length - 1, index + (event.key === 'ArrowLeft' ? -1 : 1)))];
    if (event.key === 'ArrowUp' || event.key === 'ArrowDown') {
      const loc = posById.get(active);
      if (loc) {
        const { sectionIdx, pos } = loc;
        const list = sections[sectionIdx].notes;
        const row = Math.floor(pos / columns), col = pos % columns;
        if (event.key === 'ArrowDown') {
          if ((row + 1) * columns < list.length) next = list[Math.min(list.length - 1, (row + 1) * columns + col)].id;
          else if (sectionIdx + 1 < sections.length) {
            const below = sections[sectionIdx + 1].notes;
            next = below[Math.min(below.length - 1, col)]?.id ?? active;
          } else next = active;
        } else {
          if (row > 0) next = list[(row - 1) * columns + col].id;
          else if (sectionIdx > 0) {
            const above = sections[sectionIdx - 1].notes;
            const lastRowStart = Math.floor((above.length - 1) / columns) * columns;
            next = above[Math.min(above.length - 1, lastRowStart + col)]?.id ?? active;
          } else next = active;
        }
      }
    }
    if (next) {
      select(next, { shiftKey: event.shiftKey, metaKey: false, ctrlKey: false });
      const node = host.current?.querySelector<HTMLButtonElement>(`[data-gallery-id="${CSS.escape(next)}"]`);
      node?.focus(); node?.scrollIntoView({ block: 'nearest' });
    }
  };
  const menu: MenuItem[] = context ? [
    { id: 'window', label: t('在新窗口中打开', 'Open in New Window'), icon: <ArrowUpRight size={15} />, disabled: !onOpenInNewWindow || busy, onSelect: () => { if (valid(context.note)) onOpenInNewWindow?.(context.note.id); } },
    { id: 'divider-1', separator: true },
    { id: 'pin', label: context.note.isPinned ? t('取消置顶', 'Unpin Note') : t('置顶笔记', 'Pin Note'), icon: <Pin size={15} />, disabled: busy, onSelect: () => void mutate('note.pin', [context.note]) },
    { id: 'lock', label: context.note.isLocked ? t('移除锁定', 'Remove Lock') : t('锁定笔记', 'Lock Note'), icon: context.note.isLocked ? <UnlockKeyhole size={15} /> : <LockKeyhole size={15} />, disabled: !onLock || busy, onSelect: () => { if (valid(context.note)) onLock?.(context.note.id, context.note.isLocked ? 'remove' : 'lock'); } },
    { id: 'duplicate', label: t('创建副本', 'Duplicate Note'), icon: <Copy size={15} />, disabled: context.note.isLocked || busy, onSelect: () => void mutate('tree.duplicate', [context.note]) },
    { id: 'divider-2', separator: true },
    { id: 'delete', label: t('删除', 'Delete'), icon: <Trash2 size={15} />, danger: true, disabled: busy, onSelect: () => { if (valid(context.note)) setDeleting([context.note]); } },
  ] : [];
  const searchLabel = t('搜索画廊', 'Search Gallery');
  const editLabel = t('在编辑器中打开', 'Open in Editor');
  const selectionVisible = selectedId !== null && idIndex.has(selectedId);
  return <>
    <header className="ax-gallery-header">
      <strong>{destination}</strong>
      <span>{t(`${notes.length} 篇笔记`, `${notes.length} ${notes.length === 1 ? 'Note' : 'Notes'}`)}</span>
      <label className="ax-gallery-search"><Search size={12} aria-hidden="true" />
        <input ref={searchField} value={query} aria-label={searchLabel} placeholder={searchLabel}
          onFocus={() => { pendingFocusCandidatesRef.current = null; }}
          onChange={event => onQueryChange(event.currentTarget.value)}
          onKeyDown={event => { if (event.key === 'Escape' && !event.nativeEvent.isComposing && event.keyCode !== 229) onQueryChange(''); }} />
        {query.trim() && <button type="button" aria-label={t('清除搜索', 'Clear Search')} onClick={() => { onQueryChange(''); searchField.current?.focus(); }}><CircleX size={12} /></button>}
      </label>
      {selectionVisible && <button type="button" className="ax-gallery-open" aria-label={editLabel} onClick={() => onOpen(selectedId)}>
        <span>{editLabel}</span><span>{t('编辑', 'Edit')}</span>
      </button>}
    </header>
    {projection.error ? <ErrorState error={projection.error} onRetry={projection.reload} />
      : !data ? <LoadingState label={t('正在载入画廊…', 'Loading Gallery…')} />
      : !notes.length ? <div className="ax-gallery-empty"><EmptyState title={t('当前视图暂无笔记', 'No Notes in This View')} description={t('新建一篇笔记或选择其他文件夹，即可在此浏览纸质卡片预览。', 'Create a new note or choose another folder to browse rich paper cards here.')} icon={<Grid2X2 size={26} strokeWidth={1.3} />}><p><kbd>{modifierLabel()}N</kbd> {t('新建笔记', 'to create a note')}</p></EmptyState></div>
      : <div ref={host} tabIndex={-1} className="ax-gallery" data-workspace-focus="tree" role="listbox" aria-multiselectable="true" aria-label={t('笔记画廊', 'Notes Gallery')} onKeyDown={keydown}>
    {actionError && <div className="ax-gallery-action-error" role="alert">{actionError}</div>}
    {sections.map((section) => <section className="ax-gallery-section" key={section.id} aria-label={section.title || t('笔记', 'Notes')}>
      {section.title && <h2>{section.pinned && <Pin size={11} />}<span>{section.title}</span><small>{section.notes.length}</small></h2>}
      <div className="ax-gallery-grid" style={{ gridTemplateColumns: `repeat(${columns}, minmax(0, 235px))` }}>{section.notes.map((note) => <GalleryCard key={note.id} note={note} folder={data.folders.get(note.folderId)} selected={selection.has(note.id) || selectedId === note.id} current={selectedId === note.id || (!selectionVisible && ids[0] === note.id)} visibilityEpoch={visibilityEpoch}
        onSelectNote={handleSelectNote} onOpenNote={handleOpenNote} onContextNote={handleContextNote} />)}</div>
    </section>)}
    {context && <ContextMenu point={{ x: context.x, y: context.y }} entries={menu} onClose={() => setContext(null)} />}
    {deleting.length > 0 && <ConfirmDialog title={t('移到最近删除？', 'Move to Recently Deleted?')} description={t(`将 ${deleting.length} 篇笔记及其子页面移到最近删除。`, deleting.length === 1 ? 'Move 1 note and its subpages to Recently Deleted.' : `Move ${deleting.length} notes and their subpages to Recently Deleted.`)} confirmLabel={t('移到最近删除', 'Move to Recently Deleted')} destructive onClose={() => {
      const targetId = selectedId ?? deleting[0]?.id ?? null;
      setDeleting([]);
      // If opened from a context menu (whose button unmounted), Dialog cleanup cannot restore
      // focus automatically; return focus cleanly to the active gallery card unless a delete succeeded.
      requestAnimationFrame(() => {
        if (pendingFocusCandidatesRef.current || document.querySelector('[aria-modal="true"]')) return;
        const active = document.activeElement;
        if (active && active !== document.body && active !== host.current) return;
        const card = (targetId ? host.current?.querySelector<HTMLButtonElement>(`[data-gallery-id="${CSS.escape(targetId)}"]`) : null)
          ?? host.current?.querySelector<HTMLButtonElement>('[data-gallery-id]');
        (card ?? host.current)?.focus({ preventScroll: true });
      });
    }}
      onConfirm={async () => { await mutate('tree.delete', deleting); }} />}
  </div>}</>;
}

export default GalleryView;
