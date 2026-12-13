import { useCallback, useId, useLayoutEffect, useRef, useState } from 'react';
import type { ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { Check } from 'lucide-react';
import { isTextInput } from './models';

export interface MenuItem {
  id: string; label?: string; icon?: ReactNode; shortcut?: string;
  checked?: boolean; disabled?: boolean; danger?: boolean; separator?: boolean; section?: string;
  onSelect?: () => void;
}
interface DropdownProps {
  label: string; trigger: ReactNode; items: MenuItem[]; className?: string;
  align?: 'start' | 'end'; placement?: 'bottom' | 'right'; disabled?: boolean;
  width?: number; minWidth?: number; maxWidth?: number; maxHeight?: number;
  resignFirstResponderOnOpen?: boolean; help?: string;
}

const edge = 8, gap = 4;
const clamp = (value: number, max: number) => Math.round(Math.max(edge, Math.min(value, max - edge)));

function positionPopup(anchor: HTMLElement, popup: HTMLElement, align: 'start' | 'end', placement: 'bottom' | 'right', maxHeight: number) {
  const rect = anchor.getBoundingClientRect();
  const vw = window.innerWidth, vh = window.innerHeight;
  const below = vh - rect.bottom - gap - edge, above = rect.top - gap - edge;
  const space = placement === 'right' ? vh - edge * 2 : Math.max(above, below);
  popup.style.maxHeight = Math.max(0, Math.min(maxHeight, Math.max(240, vh - 56), space)) + 'px';
  const { width, height } = popup.getBoundingClientRect();
  let left = align === 'end' ? rect.right - width : rect.left;
  let top = rect.bottom + gap;
  if (placement === 'right') {
    left = rect.right + gap;
    if (left + width > vw - edge) left = rect.left - width - gap;
    top = rect.top;
  } else if (height > below && above > below) {
    top = rect.top - gap - height;
  }
  popup.style.left = clamp(left, vw - width) + 'px';
  popup.style.top = clamp(top, vh - height) + 'px';
}

// Insert keeps the editor as first responder. Route menu keys before the editor
// sees them, without replacing its live selection with a stale DOM Range.
function bindMenuKeys(popup: HTMLElement, preserve: boolean, initial: 'first' | 'last' | 'pointer', close: () => void) {
  const buttons = () => Array.from(popup.querySelectorAll<HTMLButtonElement>('button:not(:disabled)'));
  let current: HTMLButtonElement | undefined;
  let prefix = '', lastTyped = 0;
  const activate = (button?: HTMLButtonElement) => {
    if (!button) return;
    current?.removeAttribute('data-highlighted');
    current = button;
    current.dataset.highlighted = 'true';
    popup.setAttribute('aria-activedescendant', current.id);
    if (!preserve) current.focus({ preventScroll: true });
    current.scrollIntoView({ block: 'nearest', inline: 'nearest' });
  };
  const pointer = (event: PointerEvent) => {
    if (!(event.target instanceof Element)) return;
    current?.removeAttribute('data-highlighted');
    popup.removeAttribute('aria-activedescendant');
    current = event.target.closest<HTMLButtonElement>('button:not(:disabled)') ?? undefined;
  };
  const keydown = (event: KeyboardEvent) => {
    const key = event.key;
    if (event.isComposing || event.keyCode === 229) return;
    if (key === 'Tab') { event.stopPropagation(); close(); return; }
    if (event.altKey || event.ctrlKey || event.metaKey) return;
    if (key === 'Shift' || key === 'Control' || key === 'Meta' || key === 'Alt') return;
    event.preventDefault();
    event.stopPropagation();
    if (key === 'Escape') { close(); return; }
    const rows = buttons();
    if (!rows.length) return;
    const index = current ? rows.indexOf(current) : -1;
    if (key === 'Enter' || key === ' ') {
      if (!event.repeat && index >= 0) rows[index].click();
    } else if (key === 'Home') activate(rows[0]);
    else if (key === 'End') activate(rows.at(-1));
    else if (key === 'ArrowDown') activate(rows[(index + 1) % rows.length]);
    else if (key === 'ArrowUp') activate(rows[index <= 0 ? rows.length - 1 : index - 1]);
    else if (key.length === 1) {
      const now = Date.now(), char = key.toLocaleLowerCase();
      prefix = now - lastTyped > 700 || prefix === char ? char : prefix + char;
      lastTyped = now;
      const start = Math.max(0, index + (prefix.length === 1 ? 1 : 0));
      const ordered = [...rows.slice(start), ...rows.slice(0, start)];
      activate(ordered.find(row => row.querySelector('.ax-menu-label')?.textContent?.trim().toLocaleLowerCase().startsWith(prefix)));
    }
  };
  if (!preserve) popup.focus({ preventScroll: true });
  if (initial !== 'pointer') activate(buttons().at(initial === 'last' ? -1 : 0));
  document.addEventListener('keydown', keydown, true);
  popup.addEventListener('pointermove', pointer);
  return () => {
    document.removeEventListener('keydown', keydown, true);
    popup.removeEventListener('pointermove', pointer);
  };
}

export function Dropdown({
  label, trigger, items, className = '', align = 'start', placement = 'bottom', disabled = false,
  width, minWidth = width ?? 180, maxWidth = width ?? 280, maxHeight = 560, resignFirstResponderOnOpen = true, help,
}: DropdownProps) {
  const [open, setOpen] = useState(false);
  const anchor = useRef<HTMLButtonElement>(null), menu = useRef<HTMLDivElement>(null);
  const initial = useRef<'first' | 'last' | 'pointer'>('pointer');
  const menuId = useId();
  const close = useCallback(() => {
    if (menu.current?.contains(document.activeElement)) anchor.current?.focus({ preventScroll: true });
    setOpen(false);
  }, []);

  useLayoutEffect(() => {
    if (disabled) { setOpen(false); return; }
    const popup = menu.current, button = anchor.current;
    if (!open || !popup || !button) return;
    const responder = document.activeElement;
    const preserve = !resignFirstResponderOnOpen && isTextInput(responder);
    const place = () => positionPopup(button, popup, align, placement, maxHeight);
    place();
    let frame: number | undefined;
    const schedulePlacement = () => {
      if (frame !== undefined) return;
      frame = requestAnimationFrame(() => {
        frame = undefined;
        if (!popup.isConnected || !button.isConnected) return;
        const rect = button.getBoundingClientRect();
        if (!rect.width || !rect.height || rect.right <= 0 || rect.left >= window.innerWidth ||
            rect.bottom <= 0 || rect.top >= window.innerHeight) {
          close();
          return;
        }
        place();
        popup.querySelector<HTMLElement>('[data-highlighted="true"]')?.scrollIntoView({ block: 'nearest', inline: 'nearest' });
      });
    };
    const observer = new ResizeObserver(schedulePlacement);
    observer.observe(popup);
    observer.observe(button);
    const releaseKeys = bindMenuKeys(popup, preserve, initial.current, close);
    const dismiss = () => setOpen(false);
    const outside = (event: Event) => {
      const target = event.target;
      if (event.type === 'focusin' && preserve && target === responder) return;
      if (target instanceof Node && !popup.contains(target) && !button.contains(target)) dismiss();
    };
    const scroll = (event: Event) => {
      // A sidebar reveal may scroll while a toolbar menu is opening. Only a
      // scroll on the anchor's own ancestor chain can move that anchor.
      const target = event.target;
      if (target === window || (target instanceof Node && !popup.contains(target) && target.contains(button))) dismiss();
    };
    document.addEventListener('pointerdown', outside, true);
    document.addEventListener('focusin', outside, true);
    window.addEventListener('scroll', scroll, true);
    window.addEventListener('resize', schedulePlacement);
    window.addEventListener('blur', dismiss);
    return () => {
      observer.disconnect();
      if (frame !== undefined) cancelAnimationFrame(frame);
      releaseKeys();
      document.removeEventListener('pointerdown', outside, true);
      document.removeEventListener('focusin', outside, true);
      window.removeEventListener('scroll', scroll, true);
      window.removeEventListener('resize', schedulePlacement);
      window.removeEventListener('blur', dismiss);
    };
  }, [open, disabled, align, placement, maxHeight, resignFirstResponderOnOpen, close]);

  const bounded = (size: number) => 'min(' + size + 'px, max(0px, 100vw - ' + edge * 2 + 'px))';
  return <>
    <button ref={anchor} type="button" className={`ax-menu-trigger ${className}`} aria-label={label} title={help ?? label}
      aria-haspopup="menu" aria-expanded={open} aria-controls={open ? menuId : undefined} disabled={disabled}
      onMouseDown={event => { if (!resignFirstResponderOnOpen) event.preventDefault(); }}
      onClick={event => { initial.current = event.detail === 0 ? 'first' : 'pointer'; setOpen(value => !value); }}
      onKeyDown={event => {
        if (event.nativeEvent.isComposing || event.keyCode === 229 || (event.key !== 'ArrowDown' && event.key !== 'ArrowUp')) return;
        event.preventDefault(); event.stopPropagation();
        initial.current = event.key === 'ArrowUp' ? 'last' : 'first';
        setOpen(true);
      }}>{trigger}</button>
    {open && !disabled && createPortal(<div ref={menu} id={menuId} role="menu" tabIndex={-1} aria-label={label}
      className="ax-dropdown ax-bounded-menu" style={{ minWidth: bounded(minWidth), maxWidth: bounded(Math.max(minWidth, maxWidth)) }}
      onMouseDown={event => { if (!resignFirstResponderOnOpen) event.preventDefault(); }}>
      {items.map((item, index) => item.separator ? <div className="ax-menu-divider" role="separator" key={item.id} />
        : item.section ? <div key={item.id} className="ax-menu-section" role="presentation">{item.section}</div>
        : <button key={item.id} id={menuId + '-' + index} type="button" tabIndex={-1}
          role={item.checked === undefined ? 'menuitem' : 'menuitemcheckbox'} aria-checked={item.checked}
          disabled={item.disabled} className={`ax-menu-item${item.danger ? ' ax-destructive' : ''}`}
          onClick={() => { close(); item.onSelect?.(); }}>
          {item.icon && <span className="ax-menu-icon" aria-hidden="true">{item.icon}</span>}
          <span className="ax-menu-label">{item.label}</span>
          {item.shortcut && <kbd>{item.shortcut}</kbd>}
          {item.checked && <Check className="ax-menu-check" size={11} strokeWidth={3} aria-hidden="true" />}
        </button>)}
    </div>, document.body)}
  </>;
}
