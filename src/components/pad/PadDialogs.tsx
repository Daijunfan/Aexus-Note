import { useEffect, useId, useRef, useState } from 'react';
import { formatForDisplay } from '../common/formulaDisplay';
import { installModalKeyTrap, isImeEvent } from '../common/keyboard';
import type { CSSProperties, ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { AlignLeft, FileText, Image, Search, Unlink, X } from 'lucide-react';
import { errorMessage, normId } from './types';
import { padApi } from './padApi';
import type { NoteElementRef, PadDiagram, PadNoteSummary, Translate } from './types';

export function PadModal({ title, children, onClose, closeLabel = 'Close', accentHex }: { title: string; children: ReactNode; onClose: () => void; closeLabel?: string; accentHex?: string }) {
  const dialog = useRef<HTMLDivElement>(null);
  const closeRef = useRef(onClose);
  closeRef.current = onClose;
  const id = useId();
  useEffect(() => {
    const previous = document.activeElement;
    (dialog.current?.querySelector<HTMLElement>('[data-autofocus]') ?? dialog.current?.querySelector<HTMLElement>('input, textarea') ?? dialog.current?.querySelector<HTMLElement>('button'))?.focus();
    const disposeTrap = installModalKeyTrap({
      container: () => dialog.current,
      onEscape: () => closeRef.current(),
    });
    return () => {
      disposeTrap();
      if (previous instanceof HTMLElement && previous.isConnected) previous.focus({ preventScroll: true });
    };
  }, []);
  return createPortal(<div className="pad-modal-backdrop" onPointerDown={(event) => { if (event.target === event.currentTarget) onClose(); }}>
    <div ref={dialog} className="pad-modal" style={accentHex ? { '--pad-accent': accentHex } as CSSProperties : undefined} data-workspace-focus="dialog" role="dialog" aria-modal="true" aria-labelledby={id}><header><h2 id={id}>{title}</h2><button type="button" className="pad-icon-button" aria-label={closeLabel} onClick={onClose}><X size={16}/></button></header>{children}</div>
  </div>, document.body);
}

export function PadTextDialog({ title, initialValue, description, submitLabel, t, onClose, onSubmit, danger = false }: {
  title: string; initialValue?: string; description?: string; submitLabel: string; t: Translate;
  onClose: () => void; onSubmit: (value: string) => Promise<void>; danger?: boolean;
}) {
  const [value, setValue] = useState(initialValue ?? '');
  const [busy, setBusy] = useState(false);
  const busyRef = useRef(false);
  const [error, setError] = useState('');
  return <PadModal title={title} closeLabel={t('关闭', 'Close')} onClose={() => { if (!busyRef.current) onClose(); }}>
    <form onKeyDown={(event) => { if (event.key === 'Enter' && isImeEvent(event)) event.preventDefault(); }}
      onSubmit={(event) => {
        event.preventDefault();
        const trimmed = value.trim();
        if (busyRef.current || (initialValue !== undefined && !trimmed)) return;
        busyRef.current = true;
        setBusy(true); setError('');
        void onSubmit(trimmed).then(onClose).catch((reason: unknown) => setError(errorMessage(reason))).finally(() => {
          busyRef.current = false;
          setBusy(false);
        });
      }}>
      {description && <p className="pad-dialog-description">{description}</p>}
      {initialValue !== undefined && <input className="pad-text-field" autoFocus value={value} aria-label={title} disabled={busy} onChange={(event) => setValue(event.target.value)} onFocus={(event) => event.target.select()}/>}
      {error && <p className="pad-inline-error" role="alert">{error}</p>}
      <footer><button type="button" data-autofocus={danger || undefined} disabled={busy} onClick={onClose}>{t('取消', 'Cancel')}</button><button type="submit" data-autofocus={initialValue === undefined && !danger ? 'true' : undefined} className={danger ? 'pad-danger-button' : 'pad-primary-button'} disabled={busy || (initialValue !== undefined && !value.trim())}>{busy ? t('处理中…', 'Working…') : submitLabel}</button></footer>
    </form>
  </PadModal>;
}

interface PickerProps {
  diagram: PadDiagram;
  t: Translate;
  onClose: () => void;
}

export function PadPairNoteDialog({ diagram, t, onClose, onPair }: PickerProps & {
  onPair: (noteId: string | null, clear: boolean) => Promise<void>;
}) {
  const [query, setQuery] = useState('');
  const [notes, setNotes] = useState<PadNoteSummary[]>();
  const [owners, setOwners] = useState(new Map<string, string>());
  const currentPairedNoteId = normId(diagram.pairedNoteId);
  const [count, setCount] = useState(0);
  const [confirm, setConfirm] = useState<{ id: string | null; title: string }>();
  const cancelConfirmRef = useRef<HTMLButtonElement>(null);
  useEffect(() => {
    if (confirm) cancelConfirmRef.current?.focus({ preventScroll: true });
  }, [confirm]);
  const [busy, setBusy] = useState(false);
  const busyRef = useRef(false);
  const [error, setError] = useState('');
  useEffect(() => {
    let active = true;
    void Promise.all([padApi.notes(), padApi.list(), padApi.listElementBindings(diagram.id)]).then(([rows, pads, links]) => {
      if (!active) return;
      const paired = new Map<string, string>();
      for (const pad of pads) {
        const noteId = normId(pad.pairedNoteId);
        if (noteId && normId(pad.id) !== normId(diagram.id)) paired.set(noteId, pad.title);
      }
      setOwners(paired);
      setCount(links.length);
      setNotes(rows.filter(note => !note.isDeleted));
    }).catch(reason => { if (active) setError(errorMessage(reason)); });
    return () => { active = false; };
  }, [diagram.id]);
  const choose = (id: string | null, title: string, clear = false) => {
    if (busyRef.current) return;
    setError('');
    if (!clear && count) { setConfirm({ id, title }); return; }
    busyRef.current = true;
    setBusy(true);
    void onPair(id, clear).catch(reason => {
      const message = errorMessage(reason);
      const conflict = message.split('PAD_NOTE_PAIR_CONFLICT:')[1];
      const changed = message.match(/PAD_PAIR_HAS_BINDINGS:(\d+)/);
      if (changed) { setCount(Number(changed[1])); setConfirm({ id, title }); }
      else setError(conflict ? t('已配对：', 'Already paired to: ') + conflict.trim() : message);
    }).finally(() => {
      busyRef.current = false;
      setBusy(false);
    });
  };
  const needle = query.trim().toLowerCase();
  const rows = notes?.filter(n => n.title.toLowerCase().includes(needle) || formatForDisplay(n.title).toLowerCase().includes(needle));
  return <PadModal title={t('配对笔记', 'Pair Note')} closeLabel={t('关闭', 'Close')} onClose={() => { if (!busyRef.current) onClose(); }}>
    <div className="pad-note-picker pad-element-picker">
      {confirm ? <>
        <p>{confirm.id ? t('更换为「' + confirm.title + '」？', 'Pair with “' + confirm.title + '”?') : t('解除配对？', 'Remove pairing?')}</p>
        <p>{t('将解除 ' + count + ' 个节点的元素绑定，保留笔记和所有画布节点。', `This clears ${count} element ${count === 1 ? 'binding' : 'bindings'}. Notes and canvas shapes are kept.`)}</p>
        <footer><button ref={cancelConfirmRef} type="button" disabled={busy} onClick={() => setConfirm(undefined)}>{t('取消', 'Cancel')}</button>
          <button type="button" className="pad-danger-button" disabled={busy} onClick={() => choose(confirm.id, confirm.title, true)}>{t('确认并清除绑定', 'Confirm and clear bindings')}</button></footer>
      </> : <>
        <label className="pad-search-field"><Search size={14}/><input autoFocus placeholder={t('搜索工作区笔记', 'Search workspace notes')} value={query} onChange={e => setQuery(e.target.value)}/></label>
        <div className="pad-picker-list">
          {rows?.map(note => {
            const noteId = normId(note.id);
            const title = formatForDisplay(note.title || t('无标题笔记', 'Untitled Note'));
            const current = !!currentPairedNoteId && currentPairedNoteId === noteId;
            const owner = owners.get(noteId);
            const ownerDisplay = owner !== undefined ? formatForDisplay(owner) : undefined;
            const ownerBadge = ownerDisplay !== undefined ? t('已配对：', 'Paired: ') + ownerDisplay : undefined;
            const unavailable = busy || current || owner !== undefined;
            return <div className="pad-picker-row" key={noteId} title={ownerBadge}>
              <button type="button" disabled={unavailable} onClick={() => choose(note.id.trim(), title)}>
                <FileText size={14}/><span>{title}</span>
                {current ? <small>{t('当前配对', 'Current')}</small> : ownerBadge !== undefined && <small title={ownerBadge}>{ownerBadge}</small>}
              </button>
            </div>;
          })}
          {!error && !rows?.length && <p>{rows ? t('无匹配笔记', 'No matching notes') : t('读取中…', 'Loading…')}</p>}
        </div>
        {currentPairedNoteId && <button className="pad-picker-action" disabled={busy || !notes} onClick={() => choose(null, '')}><Unlink size={14}/>{t('解除配对', 'Unpair')}</button>}
      </>}
      {error && <p className="pad-inline-error" role="alert">{error}</p>}
    </div>
  </PadModal>;
}

export function PadElementPicker({ diagram, t, onClose, onPick }: PickerProps & {
  onPick: (item: NoteElementRef) => Promise<void>;
}) {
  const [items, setItems] = useState<NoteElementRef[]>();
  const [filter, setFilter] = useState<'all' | NoteElementRef['elementKind']>('all');
  const [query, setQuery] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const busyRef = useRef(false);
  useEffect(() => {
    let active = true;
    const noteId = diagram.pairedNoteId?.trim();
    if (noteId) void padApi.listNoteElements(noteId).then(rows => {
      if (active) setItems(rows);
    }).catch(reason => { if (active) setError(errorMessage(reason)); });
    return () => { active = false; };
  }, [diagram.pairedNoteId]);
  const needle = query.trim().toLowerCase();
  const matches = items?.filter(item => (filter === 'all' || item.elementKind === filter)
    && (!needle || [item.label, item.preview, item.style, item.mimeType].some(value =>
      value && (value.toLowerCase().includes(needle) || formatForDisplay(value).toLowerCase().includes(needle)))));
  return <PadModal title={t('绑定笔记元素', 'Bind Note Element')} closeLabel={t('关闭', 'Close')} onClose={() => { if (!busyRef.current) onClose(); }}>
    <div className="pad-note-picker pad-element-picker">
      <label className="pad-search-field"><Search size={14}/><input autoFocus value={query} onChange={e => setQuery(e.target.value)} placeholder={formatForDisplay(diagram.pairedNoteTitle || t('搜索文字或图片', 'Find text or images'))}/></label>
      <div className="pad-element-filters">{(['all', 'text', 'image'] as const).map(kind =>
        <button key={kind} aria-pressed={filter === kind} onClick={() => setFilter(kind)}>{kind === 'all' ? t('全部', 'All') : kind === 'text' ? t('文字', 'Text') : t('图片', 'Images')}</button>)}</div>
      <div className="pad-picker-list">
        {matches?.map(item => <button key={item.elementKind + item.elementId} disabled={busy} onClick={() => {
          if (busyRef.current) return;
          busyRef.current = true;
          setBusy(true);
          void onPick(item).then(onClose).catch(reason => setError(errorMessage(reason))).finally(() => {
            busyRef.current = false;
            setBusy(false);
          });
        }}>
          {item.elementKind === 'image' ? <Image size={15}/> : <AlignLeft size={15}/>}
          <span title={formatForDisplay(item.preview || item.label)}>
            {formatForDisplay(item.elementKind === 'image' ? item.label || item.preview : item.preview || item.label)}
          </span>
          <small>{item.elementKind === 'image' ? item.mimeType || t('图片', 'Image') : item.style || t('正文', 'Body')}</small>
        </button>)}
        {!error && !matches?.length && <p>{items ? t('无匹配元素', 'No matching elements') : t('读取中…', 'Loading…')}</p>}
      </div>
      {error && <p className="pad-inline-error" role="alert">{error}</p>}
    </div>
  </PadModal>;
}
