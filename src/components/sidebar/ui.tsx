import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import type { CSSProperties, KeyboardEvent, ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { Check, Layers, X } from 'lucide-react';
import { PageBadge } from '../workspace/PageNavigation';
import type { TreeRow } from './model';

export type Labeler = (chinese: string, english: string) => string;
export function useSidebarLabels(): Labeler {
  const readLanguage = () => typeof document === 'undefined' ? 'zh' : document.documentElement.lang || navigator.language || 'zh';
  const [language, setLanguage] = useState(readLanguage);
  useEffect(() => {
    const update = () => setLanguage(readLanguage());
    const observer = new MutationObserver(update);
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ['lang'] });
    window.addEventListener('languagechange', update);
    return () => { observer.disconnect(); window.removeEventListener('languagechange', update); };
  }, []);
  return useCallback((chinese: string, english: string) => language.toLowerCase().startsWith('en') ? english : chinese, [language]);
}
export function isMacPlatform(): boolean { return typeof navigator !== 'undefined' && /Mac|iPhone|iPad/.test(navigator.platform); }
export function primaryModifier(event: { metaKey: boolean; ctrlKey: boolean }): boolean { return isMacPlatform() ? event.metaKey : event.ctrlKey; }
export function primaryKey(): string { return isMacPlatform() ? '⌘' : 'Ctrl+'; }
export function FolderSymbol({ className = 'ax-sidebar-row-icon is-folder' }: { className?: string }) {
  return <svg className={className} viewBox="0 0 20 16" fill="none" stroke="currentColor" strokeWidth="1.45" strokeLinejoin="round" aria-hidden="true">
    <path d="M2.2 4.35C2.2 3.16 3.16 2.2 4.35 2.2H7.22C7.82 2.2 8.39 2.45 8.8 2.89L9.65 3.82C9.88 4.07 10.2 4.21 10.54 4.21H15.65C16.84 4.21 17.8 5.17 17.8 6.36V11.65C17.8 12.84 16.84 13.8 15.65 13.8H4.35C3.16 13.8 2.2 12.84 2.2 11.65V4.35Z" />
  </svg>;
}
export function NoteTextSymbol({ className = 'ax-sidebar-row-icon is-note', size }: { className?: string; size?: number }) {
  return <svg className={className} width={size} height={size ? Math.round(size * 16 / 18) : undefined} viewBox="0 0 18 16" fill="none" stroke="currentColor" aria-hidden="true">
    <rect x="1.55" y="1.75" width="14.9" height="12.5" rx="2.1" strokeWidth="1.42" />
    <path d="M1.85 3.6C1.85 2.66 2.61 1.9 3.55 1.9H14.45C15.39 1.9 16.15 2.66 16.15 3.6V5.15H1.85V3.6Z" fill="currentColor" stroke="none" />
    <path d="M4.25 7.75H13.75M4.25 9.95H13.75M4.25 12.1H9.8" strokeWidth="1.2" strokeLinecap="round" />
  </svg>;
}
export function DocTextSymbol({ className = 'ax-sidebar-row-icon is-doc', size }: { className?: string; size?: number }) {
  return <svg className={className} width={size} height={size ? Math.round(size * 18 / 16) : undefined} viewBox="0 0 16 18" fill="none" stroke="currentColor" aria-hidden="true">
    <path d="M4.15 1.65H9.55L13.5 5.6V14.35C13.5 15.45 12.6 16.35 11.5 16.35H4.15C3.05 16.35 2.15 15.45 2.15 14.35V3.65C2.15 2.55 3.05 1.65 4.15 1.65Z" strokeWidth="1.4" strokeLinejoin="round" />
    <path d="M9.4 1.75V4.65C9.4 5.26 9.89 5.75 10.5 5.75H13.4" strokeWidth="1.28" strokeLinecap="round" strokeLinejoin="round" />
    <path d="M4.85 8.9H10.8M4.85 11.25H10.8M4.85 13.6H8.3" strokeWidth="1.18" strokeLinecap="round" />
  </svg>;
}
function LockDocSymbol({ className = 'ax-sidebar-row-icon is-doc is-note' }: { className?: string }) {
  return <svg className={className} viewBox="0 0 16 18" fill="none" stroke="currentColor" aria-hidden="true">
    <path d="M4.15 1.65H9.55L13.5 5.6V14.35C13.5 15.45 12.6 16.35 11.5 16.35H4.15C3.05 16.35 2.15 15.45 2.15 14.35V3.65C2.15 2.55 3.05 1.65 4.15 1.65Z" strokeWidth="1.4" strokeLinejoin="round" />
    <path d="M9.4 1.75V4.65C9.4 5.26 9.89 5.75 10.5 5.75H13.4" strokeWidth="1.25" strokeLinecap="round" strokeLinejoin="round" />
    <rect x="5.2" y="10.2" width="5.2" height="3.9" rx="0.9" fill="currentColor" stroke="none" />
    <path d="M6.25 10.2V9.1C6.25 8.24 6.94 7.55 7.8 7.55C8.66 7.55 9.35 8.24 9.35 9.1V10.2" strokeWidth="1.2" strokeLinecap="round" />
  </svg>;
}
export function DisclosureChevronSymbol({ expanded }: { expanded: boolean }) {
  return <svg className={'ax-tree-chevron-icon' + (expanded ? ' is-expanded' : '')} viewBox="0 0 8 12" fill="none" stroke="currentColor" strokeWidth="1.85" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M1.85 1.85L6.05 6L1.85 10.15" />
  </svg>;
}
export function RowIcon({ row }: { row: Pick<TreeRow, 'kind' | 'icon' | 'isLocked'> }) {
  const trimmed = row.icon.trim();
  const isNote = row.kind === 'notes';
  let glyph: ReactNode;
  if (row.isLocked) {
    glyph = <LockDocSymbol className={isNote ? 'ax-sidebar-row-icon is-doc is-note' : 'ax-sidebar-row-icon is-doc'} />;
  } else if (trimmed && /[^\x00-\x7F]/.test(trimmed) && !trimmed.includes('.')) {
    glyph = <span className="ax-sidebar-page-icon" aria-hidden="true">{trimmed}</span>;
  } else if (row.kind === 'folder') {
    glyph = <FolderSymbol />;
  } else if (isNote) {
    glyph = <NoteTextSymbol />;
  } else if (trimmed === 'square.stack.3d.up') {
    glyph = <Layers className="ax-sidebar-row-icon is-symbol" strokeWidth={1.6} aria-hidden="true" />;
  } else if (trimmed && !['doc', 'doc.text', 'doc.richtext', 'note.text'].includes(trimmed)) {
    glyph = <span className="ax-sidebar-row-icon is-symbol" aria-hidden="true"><PageBadge icon={trimmed} size={14} /></span>;
  } else {
    glyph = <DocTextSymbol />;
  }
  return <span className="ax-sidebar-row-icon-box" aria-hidden="true">{glyph}</span>;
}
export interface MenuAnchor {
  left: number; top: number; bottom: number; right?: number;
  trigger?: HTMLElement; initialFocus?: 'first' | 'last' | 'pointer';
}
export function anchorAt(element: HTMLElement, side = false): MenuAnchor {
  const rect = element.getBoundingClientRect();
  return { left: side ? rect.right + 4 : rect.left, top: rect.top, bottom: side ? rect.top : rect.bottom + 4, right: side ? rect.left - 4 : undefined };
}
export type SidebarMenuItem =
  | { type: 'separator' }
  | { type: 'label'; label: string }
  | { type?: 'item'; label: string; icon?: ReactNode; shortcut?: string; selected?: boolean; destructive?: boolean; disabled?: boolean; onSelect: () => void };
export function SidebarMenu({ anchor, items, onClose, width = 244, railLabel }: {
  anchor: MenuAnchor; items: SidebarMenuItem[]; onClose: () => void; width?: number; railLabel?: string;
}) {
  const menuRef = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    const menu = menuRef.current;
    if (!menu) return;
    const place = () => {
      const bounds = menu.getBoundingClientRect();
      const preferredLeft = anchor.right !== undefined && anchor.left + bounds.width > window.innerWidth - 8 ? anchor.right - bounds.width : anchor.left;
      const above = anchor.top - bounds.height - 4;
      const preferredTop = !railLabel && anchor.bottom + bounds.height > window.innerHeight - 8 && above >= 8 ? above : anchor.bottom;
      menu.style.left = Math.max(8, Math.min(preferredLeft, window.innerWidth - bounds.width - 8)) + 'px';
      menu.style.top = Math.max(8, Math.min(preferredTop, window.innerHeight - bounds.height - 8)) + 'px';
    };
    place();
    const observer = new ResizeObserver(place);
    observer.observe(menu);
    return () => observer.disconnect();
  }, [anchor, railLabel]);
  useEffect(() => {
    const before = anchor.trigger ?? (document.activeElement instanceof HTMLElement ? document.activeElement : null);
    const menu = menuRef.current;
    const buttons = menu?.querySelectorAll<HTMLButtonElement>('button:not(:disabled)');
    if (anchor.initialFocus === 'pointer') menu?.focus({ preventScroll: true });
    else if (buttons?.length) buttons[anchor.initialFocus === 'last' ? buttons.length - 1 : 0]?.focus();
    const outside = (event: PointerEvent) => {
      if (event.target instanceof Node && !menu?.contains(event.target) && !anchor.trigger?.contains(event.target)) onClose();
    };
    const resize = () => onClose();
    document.addEventListener('pointerdown', outside, true);
    window.addEventListener('resize', resize);
    window.addEventListener('blur', resize);
    return () => {
      document.removeEventListener('pointerdown', outside, true);
      window.removeEventListener('resize', resize);
      window.removeEventListener('blur', resize);
      if (before?.isConnected && (document.activeElement === document.body || menu?.contains(document.activeElement))) before.focus({ preventScroll: true });
    };
  }, [anchor, onClose]);
  const onKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.nativeEvent.isComposing) return;
    if (event.key === 'Escape' || event.key === 'Tab') { event.preventDefault(); event.stopPropagation(); onClose(); return; }
    if (!['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(event.key)) return;
    const buttons = Array.from(menuRef.current?.querySelectorAll<HTMLButtonElement>('button:not(:disabled)') ?? []);
    if (buttons.length === 0) return;
    event.preventDefault();
    event.stopPropagation();
    const index = buttons.indexOf(document.activeElement as HTMLButtonElement);
    const next = event.key === 'Home' ? 0 : event.key === 'End' ? buttons.length - 1
      : event.key === 'ArrowDown' ? (index + 1) % buttons.length : index <= 0 ? buttons.length - 1 : index - 1;
    buttons[next]?.focus();
  };
  const style: CSSProperties = {
    width: Math.max(0, Math.min(width, window.innerWidth - 16)),
    maxHeight: Math.max(0, Math.min(560, Math.max(240, window.innerHeight - 56), window.innerHeight - 16)),
  };
  return createPortal(<div ref={menuRef} className={'ax-sidebar-menu' + (railLabel ? ' ax-rail-menu' : '')}
    role="menu" aria-label={railLabel} tabIndex={-1} style={style} onKeyDown={onKeyDown}>
    {items.map((item, index) => item.type === 'separator'
      ? <div className="ax-sidebar-menu-divider" role="separator" key={index} />
      : item.type === 'label' ? <div className="ax-sidebar-menu-label" key={index}>{item.label}</div>
      : <button type="button" role={item.selected === undefined ? 'menuitem' : 'menuitemcheckbox'} aria-checked={item.selected}
        className={item.destructive ? 'is-destructive' : undefined} disabled={item.disabled} key={index}
        onClick={() => { onClose(); item.onSelect(); }}>
        <span className="ax-sidebar-menu-icon">{item.icon}</span><span className="ax-sidebar-menu-title">{item.label}</span>
        {item.shortcut && <kbd>{item.shortcut}</kbd>}{item.selected && <Check className="ax-sidebar-menu-check" size={railLabel ? 11 : 13} strokeWidth={railLabel ? 3 : 2} aria-hidden="true" />}
      </button>)}
  </div>, document.body);
}
export interface TextDialogState { title: string; initialValue: string; description?: string; submitLabel: string; onSubmit: (value: string) => Promise<void> }
export function SidebarTextDialog({ state, onClose, onError }: { state: TextDialogState; onClose: () => void; onError: (message: string) => void }) {
  const l = useSidebarLabels();
  const [value, setValue] = useState(state.initialValue);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const dialogRef = useRef<HTMLFormElement>(null);
  useEffect(() => {
    const before = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    inputRef.current?.focus(); inputRef.current?.select();
    return () => { if (before?.isConnected) before.focus({ preventScroll: true }); };
  }, []);
  const keyboard = (event: KeyboardEvent<HTMLFormElement>) => {
    if (event.nativeEvent.isComposing) return;
    if (event.key === 'Escape' && !busy) { event.preventDefault(); onClose(); }
    if (event.key === 'Tab') {
      const controls = Array.from(dialogRef.current?.querySelectorAll<HTMLElement>('input:not(:disabled), button:not(:disabled)') ?? []);
      const first = controls[0], last = controls[controls.length - 1];
      if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last?.focus(); }
      else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first?.focus(); }
    }
  };
  return createPortal(<div className="ax-sidebar-dialog-backdrop" onPointerDown={event => { if (event.target === event.currentTarget && !busy) onClose(); }}>
    <form ref={dialogRef} className="ax-sidebar-dialog" role="dialog" aria-modal="true" data-workspace-focus="dialog" aria-label={state.title} onKeyDown={keyboard}
      onSubmit={event => { event.preventDefault(); if (!value.trim() || busy) return; setBusy(true);
        void state.onSubmit(value.trim()).then(onClose).catch(reason => { const message = reason instanceof Error ? reason.message : String(reason); setError(message); onError(message); setBusy(false); }); }}>
      <header><h2>{state.title}</h2><button type="button" className="ax-sidebar-icon-button" onClick={onClose} disabled={busy} aria-label={l('关闭', 'Close')}><X size={15} /></button></header>
      {state.description && <p>{state.description}</p>}
      {error && <p className="ax-sidebar-error" role="alert">{error}</p>}
      <input ref={inputRef} value={value} onChange={event => setValue(event.currentTarget.value)} disabled={busy} aria-label={state.title} />
      <footer><button type="button" onClick={onClose} disabled={busy}>{l('取消', 'Cancel')}</button><button type="submit" className="is-primary" disabled={busy || !value.trim()}>{state.submitLabel}</button></footer>
    </form>
  </div>, document.body);
}

export function SidebarConfirmDialog({ title, description, confirmLabel, onConfirm, onClose }: { title: string; description: string; confirmLabel: string; onConfirm: () => Promise<void>; onClose: () => void }) {
  const l = useSidebarLabels();
  const cancelRef = useRef<HTMLButtonElement>(null);
  const confirmRef = useRef<HTMLButtonElement>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    const before = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    cancelRef.current?.focus();
    return () => { if (before?.isConnected) before.focus({ preventScroll: true }); };
  }, []);
  return createPortal(<div className="ax-sidebar-dialog-backdrop"><section className="ax-sidebar-dialog" role="alertdialog" aria-modal="true" data-workspace-focus="dialog" aria-label={title}
    onKeyDown={event => { if (event.key === 'Escape' && !busy) { event.preventDefault(); onClose(); }
      if (event.key === 'Tab') { event.preventDefault(); if (document.activeElement === cancelRef.current) confirmRef.current?.focus(); else cancelRef.current?.focus(); } }}>
    <h2>{title}</h2><p>{description}</p>{error && <p className="ax-sidebar-error" role="alert">{error}</p>}
    <footer><button ref={cancelRef} type="button" disabled={busy} onClick={onClose}>{l('取消', 'Cancel')}</button><button ref={confirmRef} type="button" disabled={busy} className="is-destructive"
      onClick={() => { setBusy(true); setError(null); void onConfirm().then(onClose).catch(reason => { setError(reason instanceof Error ? reason.message : String(reason)); setBusy(false); }); }}>{confirmLabel}</button></footer>
  </section></div>, document.body);
}
