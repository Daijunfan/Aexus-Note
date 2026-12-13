import { useEffect, useId, useMemo, useRef, useState } from 'react';
import type { CSSProperties, ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { FileText, Search, StickyNote, X } from 'lucide-react';
import { errorMessage } from './types';
import type { PadNoteSummary, Translate } from './types';

export function PadModal({ title, children, onClose, closeLabel = 'Close', accentHex }: { title: string; children: ReactNode; onClose: () => void; closeLabel?: string; accentHex?: string }) {
  const dialog = useRef<HTMLDivElement>(null);
  const id = useId();
  useEffect(() => {
    const previous = document.activeElement;
    (dialog.current?.querySelector<HTMLElement>('[data-autofocus]') ?? dialog.current?.querySelector<HTMLElement>('input, textarea') ?? dialog.current?.querySelector<HTMLElement>('button'))?.focus();
    return () => { if (previous instanceof HTMLElement && previous.isConnected) previous.focus({ preventScroll: true }); };
  }, []);
  return createPortal(<div className="pad-modal-backdrop" onPointerDown={(event) => { if (event.target === event.currentTarget) onClose(); }}>
    <div ref={dialog} className="pad-modal" style={accentHex ? { '--pad-accent': accentHex } as CSSProperties : undefined} data-workspace-focus="dialog" role="dialog" aria-modal="true" aria-labelledby={id} onKeyDown={(event) => {
      if (event.nativeEvent.isComposing || event.keyCode === 229) return;
      if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); onClose(); }
      if (event.key === 'Tab') {
        const items = Array.from(dialog.current?.querySelectorAll<HTMLElement>('button:not([disabled]), input:not([disabled]), textarea:not([disabled]), [tabindex="0"]') ?? []);
        const first = items[0]; const last = items.at(-1);
        if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last?.focus(); }
        else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first?.focus(); }
      }
    }}><header><h2 id={id}>{title}</h2><button type="button" className="pad-icon-button" aria-label={closeLabel} onClick={onClose}><X size={16}/></button></header>{children}</div>
  </div>, document.body);
}

export function PadTextDialog({ title, initialValue, description, submitLabel, t, onClose, onSubmit, danger = false }: {
  title: string; initialValue?: string; description?: string; submitLabel: string; t: Translate;
  onClose: () => void; onSubmit: (value: string) => Promise<void>; danger?: boolean;
}) {
  const [value, setValue] = useState(initialValue ?? '');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  return <PadModal title={title} closeLabel={t('关闭', 'Close')} onClose={() => { if (!busy) onClose(); }}>
    <form onKeyDown={(event) => { if (event.key === 'Enter' && (event.nativeEvent.isComposing || event.keyCode === 229)) event.preventDefault(); }}
      onSubmit={(event) => { event.preventDefault(); setBusy(true); setError(''); void onSubmit(value.trim()).then(onClose).catch((reason: unknown) => setError(errorMessage(reason))).finally(() => setBusy(false)); }}>
      {description && <p className="pad-dialog-description">{description}</p>}
      {initialValue !== undefined && <input className="pad-text-field" autoFocus value={value} aria-label={title} disabled={busy} onChange={(event) => setValue(event.target.value)} onFocus={(event) => event.target.select()}/>}
      {error && <p className="pad-inline-error" role="alert">{error}</p>}
      <footer><button type="button" data-autofocus={danger || undefined} disabled={busy} onClick={onClose}>{t('取消', 'Cancel')}</button><button type="submit" data-autofocus={initialValue === undefined && !danger ? 'true' : undefined} className={danger ? 'pad-danger-button' : 'pad-primary-button'} disabled={busy || (initialValue !== undefined && !value.trim())}>{busy ? t('处理中…', 'Working…') : submitLabel}</button></footer>
    </form>
  </PadModal>;
}

const noteBatch = 48;

export function PadNotePicker({ catalogError, loading, notes, defaultTitle, t, onClose, onPick, onCreate, accentHex }: {
  catalogError: string | null; loading: boolean; notes: PadNoteSummary[]; defaultTitle: string; t: Translate; accentHex?: string; onClose: () => void; onPick: (note: PadNoteSummary) => Promise<void>;
  onCreate: (title: string, detached: boolean) => Promise<void>;
}) {
  const [query, setQuery] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const title = query.trim() || defaultTitle.trim() || t('新节点', 'New Node');
  const needle = query.trim().toLocaleLowerCase();
  const matching = useMemo(() => needle ? notes.filter(note => note.title.toLocaleLowerCase().includes(needle)) : notes, [notes, needle]);
  const [limit, setLimit] = useState(noteBatch);
  const picker = useRef<HTMLDivElement>(null);
  const list = useRef<HTMLDivElement>(null);
  const search = useRef<HTMLInputElement>(null);
  const act = (action: () => Promise<void>) => { setBusy(true); setError(''); void action().then(onClose).catch((reason: unknown) => setError(errorMessage(reason))).finally(() => setBusy(false)); };
  return <PadModal title={t('绑定笔记', 'Bind a note')} closeLabel={t('关闭', 'Close')} accentHex={accentHex} onClose={() => { if (!busy) onClose(); }}>
    <div ref={picker} className="pad-note-picker" onKeyDown={event => {
      if (busy || event.nativeEvent.isComposing || event.keyCode === 229) return;
      const field = event.target === search.current;
      if (field && event.key === 'Enter' && needle) {
        event.preventDefault();
        if (matching.length) act(() => onPick(matching[0]));
        else if (!loading && !catalogError) act(() => onCreate(title, false));
        return;
      }
      if (event.key !== 'ArrowDown' && event.key !== 'ArrowUp') return;
      const buttons = picker.current?.querySelectorAll<HTMLButtonElement>('.pad-picker-list button:not(:disabled), .pad-picker-action:not(:disabled)');
      if (!buttons?.length) return;
      const index = Array.from(buttons).findIndex(button => button === event.target);
      if (!field && index < 0) return;
      event.preventDefault();
      if (field && event.key === 'ArrowUp') return;
      const next = field ? 0 : index + (event.key === 'ArrowDown' ? 1 : -1);
      if (next < 0) search.current?.focus();
      else buttons[Math.min(buttons.length - 1, next)]?.focus();
    }}>
      <label className="pad-search-field"><Search size={14}/><input ref={search} disabled={busy} value={query} placeholder={t('搜索笔记或输入新标题', 'Search notes or enter a title')} aria-label={t('搜索笔记', 'Search notes')} onChange={(event) => { setQuery(event.target.value); setLimit(noteBatch); }}/></label>
      <div ref={list} key={needle} className="pad-picker-list" aria-busy={loading} onScroll={event => {
        const el = event.currentTarget;
        if (limit < matching.length && el.scrollHeight - el.scrollTop - el.clientHeight < 100) setLimit(limit + noteBatch);
      }}>
        {matching.slice(0, limit).map(note => <button type="button" key={note.id} disabled={busy} onClick={() => act(() => onPick(note))}>
          <FileText size={14}/><span>{note.title || t('无标题笔记', 'Untitled Note')}</span></button>)}
        {catalogError ? <p role="alert">{catalogError}</p> : !matching.length && <p>{loading
          ? t('正在读取笔记…', 'Loading notes…') : t('没有匹配的笔记', 'No matching notes')}</p>}
      </div>
      <button type="button" className="pad-picker-action" disabled={busy} onClick={() => act(() => onCreate(title, false))}><FileText size={14}/><span>{t(`在 Notes 中新建「${title}」`, `Create in Notes · ${title}`)}</span></button>
      <button type="button" className="pad-picker-action" disabled={busy} onClick={() => act(() => onCreate(title, true))}><StickyNote size={14}/><span>{t(`仅在 Pad 中新建「${title}」`, `Create in Pad only · ${title}`)}</span></button>
      {error && <p className="pad-inline-error" role="alert">{error}</p>}
    </div>
  </PadModal>;
}
