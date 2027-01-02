import { createContext, useContext, useEffect, useId, useLayoutEffect, useRef, useState } from 'react';
import type { CSSProperties, ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { Check, ChevronDown, FileText, Search, Table2, X } from 'lucide-react';
import type { LucideIcon } from 'lucide-react';
import { isEnglishDocument } from '../common/useLanguage';

export function t(zh: string, en: string): string { return isEnglishDocument() ? en : zh; }
export function errorText(error: unknown): string {
  if (error instanceof Error) return error.message;
  if (error && typeof error === 'object' && 'message' in error) return String(error.message);
  if (typeof error === 'string') { try { const parsed: unknown = JSON.parse(error); if (parsed && typeof parsed === 'object' && 'message' in parsed) return String(parsed.message); } catch { /* Plain error text. */ } return error; }
  return String(error);
}
interface Layer { id: string; parent: string | null }
const layers: Layer[] = [];
const LayerContext = createContext<string | null>(null);
const topLayer = () => layers.at(-1)?.id;
function registerLayer(id: string, parent: string | null) {
  const child = layers.findIndex(value => value.parent === id);
  if (child < 0) layers.push({ id, parent }); else layers.splice(child, 0, { id, parent });
  return () => { const index = layers.findIndex(value => value.id === id); if (index >= 0) layers.splice(index, 1); };
}
const EXTERNAL_PICKER_SELECTOR = '.ax-color-picker-popover, .ax-date-popover, .ax-time-popover, .ax-date-menu-layer';
function hasExternalPickerOpen(): boolean {
  return !!document.querySelector(EXTERNAL_PICKER_SELECTOR);
}
function isInsideExternalPicker(target: EventTarget | null): boolean {
  return target instanceof Element && !!target.closest(EXTERNAL_PICKER_SELECTOR);
}
function composing(event: KeyboardEvent) { return event.isComposing || event.keyCode === 229; }
export function IconButton({ icon: Icon, label, onClick, disabled, active, className = '' }: {
  icon: LucideIcon; label: string; onClick: () => void; disabled?: boolean; active?: boolean; className?: string;
}) {
  return <button type="button" className={`ax-icon-button ${active ? 'is-active' : ''} ${className}`} title={label}
    aria-label={label} aria-pressed={active} onClick={onClick} disabled={disabled}><Icon size={15} strokeWidth={1.7} /></button>;
}
export function Popover({ label, children, title, className = '', menuClassName = '', width = 240, align = 'start',
  disabled = false, open: controlledOpen, onOpenChange }: {
  label: ReactNode; children: ReactNode | ((close: () => void) => ReactNode); title?: string;
  className?: string; menuClassName?: string; width?: number; align?: 'start' | 'end'; disabled?: boolean;
  open?: boolean; onOpenChange?: (open: boolean) => void;
}) {
  const [internalOpen, setInternalOpen] = useState(false);
  const requested = controlledOpen ?? internalOpen;
  const open = !disabled && requested;
  const setOpen = (next: boolean) => { setInternalOpen(next); onOpenChange?.(next); };
  const button = useRef<HTMLButtonElement>(null), menu = useRef<HTMLDivElement>(null), id = useId(), parent = useContext(LayerContext);
  const closeRef = useRef(() => setOpen(false)); closeRef.current = () => setOpen(false);
  const close = () => closeRef.current();
  useLayoutEffect(() => { if (disabled && requested) closeRef.current(); }, [disabled, requested]);
  const [position, setPosition] = useState<CSSProperties>({ left: 0, top: 0, visibility: 'hidden' });
  useLayoutEffect(() => {
    if (!open || !button.current || !menu.current) return;
    const place = () => {
      const anchor = button.current?.getBoundingClientRect(), node = menu.current; if (!anchor || !node) return;
      const margin = 12;
      const maxHeight = Math.max(120, window.innerHeight - margin * 2);
      const w = Math.min(width, window.innerWidth - margin * 2);
      const h = Math.min(node.scrollHeight, maxHeight);
      const left = Math.max(margin, Math.min(align === 'end' ? anchor.right - w : anchor.left, window.innerWidth - w - margin));
      let top = anchor.bottom + 4;
      if (top + h > window.innerHeight - margin && anchor.top > h + margin) top = anchor.top - h - 4;
      top = Math.max(margin, Math.min(top, window.innerHeight - h - margin));
      setPosition(previous => previous.left === left && previous.top === top && previous.width === w
        && previous.maxHeight === maxHeight && previous.visibility === 'visible'
        ? previous : { left, top, width: w, maxHeight, visibility: 'visible' });
    };
    place(); const resize = new ResizeObserver(place); resize.observe(menu.current);
    const onScroll = (event: Event) => {
      if (event.target instanceof Node && menu.current?.contains(event.target)) return;
      place();
    };
    window.addEventListener('scroll', onScroll, true);
    window.addEventListener('resize', place);
    return () => { resize.disconnect(); window.removeEventListener('scroll', onScroll, true); window.removeEventListener('resize', place); };
  }, [open, width, align]);
  useEffect(() => {
    if (!open) return;
    const unregister = registerLayer(id, parent);
    const outside = (event: PointerEvent) => {
      if (topLayer() !== id) return;
      if (hasExternalPickerOpen() || isInsideExternalPicker(event.target)) return;
      const target = event.target as Node;
      if (!menu.current?.contains(target) && !button.current?.contains(target)) close();
    };
    const keydown = (event: KeyboardEvent) => {
      if (event.defaultPrevented || topLayer() !== id || composing(event)) return;
      if (event.key === 'Escape') {
        if (hasExternalPickerOpen()) return;
        event.preventDefault(); event.stopImmediatePropagation(); close(); button.current?.focus({ preventScroll: true }); return;
      }
      if (event.key === 'Tab' && menu.current) {
        if (hasExternalPickerOpen()) return;
        const nodes = Array.from(menu.current.querySelectorAll<HTMLElement>('button:not([disabled]),input:not([disabled]),textarea:not([disabled]),select:not([disabled]),a[href],[tabindex="0"]'))
          .filter(node => node.getClientRects().length);
        if (!nodes.length) { event.preventDefault(); return; }
        const first = nodes[0], last = nodes[nodes.length - 1];
        const active = document.activeElement as HTMLElement | null;
        if (!active || !menu.current.contains(active)) {
          (event.shiftKey ? last : first).focus();
          event.preventDefault();
          return;
        }
        if (event.shiftKey && active === first) { last.focus(); event.preventDefault(); return; }
        if (!event.shiftKey && active === last) { first.focus(); event.preventDefault(); return; }
        return;
      }
      if (!menu.current?.contains(document.activeElement)) return;
      if ((event.target as Element)?.closest('input,textarea,[contenteditable="true"]')) return;
      if (event.key === 'ArrowDown' || event.key === 'ArrowUp' || event.key === 'Home' || event.key === 'End') {
        const nodes = Array.from(menu.current.querySelectorAll<HTMLElement>('button:not([disabled]),input:not([disabled]),select:not([disabled]),[tabindex="0"]'));
        if (!nodes.length) return;
        const current = nodes.indexOf(document.activeElement as HTMLElement);
        const next = event.key === 'Home' ? 0 : event.key === 'End' ? nodes.length - 1 : (current + (event.key === 'ArrowDown' ? 1 : -1) + nodes.length) % nodes.length;
        nodes[next]?.focus(); event.preventDefault(); event.stopImmediatePropagation();
      }
    };
    document.addEventListener('pointerdown', outside, true); document.addEventListener('keydown', keydown, false);
    const timer = window.setTimeout(() => {
      if (!menu.current || menu.current.contains(document.activeElement)) return;
      const preferred = menu.current.querySelector<HTMLElement>('[data-autofocus],[autofocus]')
        ?? menu.current.querySelector<HTMLElement>('input:not([disabled]),textarea:not([disabled]),select:not([disabled]),button:not([disabled]),[tabindex="0"]');
      preferred?.focus({ preventScroll: true });
    }, 0);
    return () => { unregister(); clearTimeout(timer); document.removeEventListener('pointerdown', outside, true);
      document.removeEventListener('keydown', keydown, false); };
  }, [open, id, parent]);
  return <><button ref={button} type="button" className={`ax-popover-trigger ${className} ${open ? 'is-open' : ''}`}
    title={title} aria-label={title} aria-haspopup="dialog" aria-expanded={open} aria-controls={open ? id : undefined}
    disabled={disabled} onClick={() => setOpen(!open)}>{label}</button>
    {open && createPortal(<LayerContext.Provider value={id}><div id={id} ref={menu} className={`ax-workspace ax-floating-menu ${menuClassName}`}
      style={position} role="dialog" aria-label={title}>{typeof children === 'function' ? children(close) : children}</div></LayerContext.Provider>, document.body)}</>;
}
export function MenuRow({ children, icon: Icon, selected, danger, disabled, onClick }: {
  children: ReactNode; icon?: LucideIcon; selected?: boolean; danger?: boolean; disabled?: boolean; onClick: () => void;
}) {
  return <button type="button" className={`ax-menu-row ${danger ? 'is-danger' : ''}`} disabled={disabled} role="menuitem"
    onClick={onClick}>{Icon && <Icon size={14} />}<span>{children}</span>{selected && <Check size={13} />}</button>;
}
interface SelectProps {
  value: string; options: { value: string; label: string; color?: string }[]; onChange: (value: string) => void;
  label?: string; className?: string; disabled?: boolean; search?: string; onOpenChange?: (open: boolean) => void;
}
function SelectOptions({ value, options, onChange, search }: SelectProps) {
  const [query, setQuery] = useState('');
  const [limit, setLimit] = useState(60);
  const needle = query.trim().toLocaleLowerCase();
  const filtered = needle ? options.filter(option => option.label.toLocaleLowerCase().includes(needle)) : options;
  const rows = (search ? filtered.slice(0, limit) : filtered).map(option => <MenuRow key={option.value}
    selected={option.value === value} onClick={() => onChange(option.value)}>
    {option.color && <i className="ax-color-dot" style={{ background: option.color }} />}{option.label}
  </MenuRow>);
  if (!search || options.length <= 6) return rows;
  return <>
    <label className="ax-query-search"><Search size={12} /><input type="search" autoFocus aria-label={search} placeholder={search}
      value={query} onChange={event => { setQuery(event.target.value); setLimit(60); }}
      onKeyDown={event => {
        if (event.nativeEvent.isComposing || event.keyCode === 229 || !filtered.length) return;
        if (event.key === 'Enter' && needle) { event.preventDefault(); onChange(filtered[0].value); }
        if (event.key === 'ArrowDown') {
          event.preventDefault();
          event.currentTarget.closest('label')?.nextElementSibling?.querySelector('button')?.focus();
        }
      }} /></label>
    <div key={needle} className="ax-select-results" onScroll={event => {
      const list = event.currentTarget;
      if (limit < filtered.length && list.scrollHeight - list.scrollTop - list.clientHeight < 90) setLimit(limit + 60);
    }}>{rows.length ? rows : <p className="ax-muted">{t('无匹配选项', 'No matching options')}</p>}</div>
  </>;
}
export function Select({ value, options, onChange, label, className = '', disabled, search, onOpenChange }: SelectProps) {
  const selected = options.find(option => option.value === value);
  return <Popover className={`ax-select ${className}`} title={label} disabled={disabled} onOpenChange={onOpenChange} label={<>
    {selected?.color && <i className="ax-color-dot" style={{ background: selected.color }} />}
    <span>{selected?.label ?? value ?? '—'}</span><ChevronDown size={11} /></>}>
    {close => <SelectOptions value={value} options={options} search={search} onChange={next => { onChange(next); close(); }} />}
  </Popover>;
}
export function Modal({ title, children, onClose, footer, className = '' }: {
  title: string; children: ReactNode; onClose: () => void; footer?: ReactNode; className?: string;
}) {
  const ref = useRef<HTMLDivElement>(null), id = useId(), parent = useContext(LayerContext), closeRef = useRef(onClose); closeRef.current = onClose;
  useEffect(() => {
    const previous = document.activeElement as HTMLElement | null, unregister = registerLayer(id, parent);
    const keydown = (event: KeyboardEvent) => {
      if (event.defaultPrevented || topLayer() !== id || composing(event)) return;
      if (event.key === 'Escape') {
        if (hasExternalPickerOpen()) return;
        event.preventDefault(); event.stopImmediatePropagation(); closeRef.current(); return;
      }
      if (!hasExternalPickerOpen() && ref.current) {
        const active = document.activeElement as HTMLElement | null;
        const footerBtns = Array.from(ref.current.querySelectorAll<HTMLButtonElement>('.ax-modal-footer button:not([disabled]), footer button:not([disabled])')).filter(n => n.getClientRects().length);
        const onFooterBtn = Boolean(active && footerBtns.includes(active as HTMLButtonElement));
        const onContainer = active === ref.current;
        if ((onFooterBtn || onContainer) && (event.key === 'ArrowLeft' || event.key === 'ArrowRight')) {
          if (footerBtns.length >= 2) {
            event.preventDefault(); event.stopImmediatePropagation();
            const idx = active ? footerBtns.indexOf(active as HTMLButtonElement) : -1;
            const step = event.key === 'ArrowRight' ? 1 : -1;
            const next = idx < 0 ? (event.key === 'ArrowRight' ? footerBtns[footerBtns.length - 1] : footerBtns[0])
              : footerBtns[(idx + step + footerBtns.length) % footerBtns.length];
            next?.focus();
            return;
          }
        }
        if ((onFooterBtn || onContainer) && event.key === 'Enter' && !event.metaKey && !event.ctrlKey && !event.altKey) {
          if (onFooterBtn) {
            event.preventDefault(); event.stopImmediatePropagation();
            (active as HTMLButtonElement).click();
            return;
          }
          if (onContainer && footerBtns.length > 0) {
            event.preventDefault(); event.stopImmediatePropagation();
            const hasDanger = footerBtns.some(btn => btn.classList.contains('ax-danger-button') || btn.classList.contains('is-danger'));
            (hasDanger ? footerBtns[0] : footerBtns[footerBtns.length - 1]).click();
            return;
          }
        }
      }
      if (event.key !== 'Tab' || !ref.current || hasExternalPickerOpen()) return;
      const nodes = Array.from(ref.current.querySelectorAll<HTMLElement>('button:not([disabled]),input:not([disabled]),textarea:not([disabled]),select:not([disabled]),a[href],[tabindex="0"]')).filter(node => node.getClientRects().length);
      const first = nodes[0], last = nodes[nodes.length - 1];
      if (!nodes.length) { event.preventDefault(); return; }
      const active = document.activeElement as HTMLElement | null;
      if (!active || !ref.current.contains(active)) { (event.shiftKey ? last : first).focus({ preventScroll: true }); event.preventDefault(); return; }
      if (event.shiftKey && active === first) { last.focus(); event.preventDefault(); }
      if (!event.shiftKey && active === last) { first.focus(); event.preventDefault(); }
    };
    document.addEventListener('keydown', keydown, false);
    if (!ref.current?.contains(document.activeElement)) {
      const footerButtons = Array.from(ref.current?.querySelectorAll<HTMLElement>('.ax-modal-footer button:not([disabled]), footer button:not([disabled])') ?? []);
      const hasDangerAction = footerButtons.some(btn => btn.classList.contains('ax-danger-button') || btn.classList.contains('is-danger'));
      const footerAction = hasDangerAction ? footerButtons[0] : footerButtons.at(-1);
      const preferred = ref.current?.querySelector<HTMLElement>('[data-autofocus],[autofocus]')
        ?? ref.current?.querySelector<HTMLElement>('.ax-modal-body input:not([disabled]),.ax-modal-body textarea:not([disabled]),.ax-modal-body select:not([disabled])')
        ?? ref.current?.querySelector<HTMLElement>('.ax-modal-body button:not([disabled])')
        ?? footerAction
        ?? ref.current?.querySelector<HTMLElement>('button:not([disabled])');
      preferred?.focus({ preventScroll: true });
    }
    return () => { unregister(); document.removeEventListener('keydown', keydown, false); if (previous?.isConnected) previous.focus({ preventScroll: true }); };
  }, [id, parent]);
  return createPortal(<LayerContext.Provider value={id}><div className="ax-workspace ax-modal-shade" onPointerDown={event => {
    if (event.target === event.currentTarget && topLayer() === id && !hasExternalPickerOpen()) closeRef.current();
  }}><div ref={ref} className={`ax-modal ${className}`} role="dialog" aria-modal="true" aria-labelledby={id}>
    <header><h2 id={id}>{title}</h2><IconButton icon={X} label={t('关闭', 'Close')} onClick={onClose} /></header>
    <div className="ax-modal-body">{children}</div>{footer && <footer>{footer}</footer>}
  </div></div></LayerContext.Provider>, document.body);
}
export function EntityIcon({ icon, database = false, size = 18 }: { icon?: string; database?: boolean; size?: number }) {
  const isEmoji = !!icon && !icon.includes('.') && /[^\x00-\x7F]/.test(icon);
  if (isEmoji) return <span className="ax-entity-emoji" style={{ fontSize: size }} aria-hidden="true">{icon}</span>;
  return database ? <Table2 size={size} /> : <FileText size={size} strokeWidth={1.6} />;
}
export function EmptyState({ title, detail, action }: { title: string; detail?: string; action?: ReactNode }) {
  return <div className="ax-empty-state"><Table2 size={36} strokeWidth={1.2} /><h3>{title}</h3>{detail && <p>{detail}</p>}{action}</div>;
}
