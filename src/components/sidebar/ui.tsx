import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import type { CSSProperties, KeyboardEvent, ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { Check, FileText, Folder, LockKeyhole, X } from 'lucide-react';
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
export function RowIcon({ row }: { row: Pick<TreeRow, 'kind' | 'icon' | 'isLocked'> }) {
  const className = row.kind === 'notes' ? 'ax-sidebar-row-icon is-note' : 'ax-sidebar-row-icon';
  if (row.isLocked) return <LockKeyhole className={className} size={14} aria-hidden="true" />;
  if (row.icon && /[^\x00-\x7F]/.test(row.icon) && !row.icon.includes('.')) return <span className="ax-sidebar-page-icon" aria-hidden="true">{row.icon}</span>;
  if (row.kind === 'folder') return <Folder className={className} size={14} aria-hidden="true" />;
  return <FileText className={className} size={14} aria-hidden="true" />;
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
