import { useEffect, useId, useLayoutEffect, useRef, useState } from 'react';
import type { CSSProperties, ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { Check } from 'lucide-react';
import { useWorkspaceStore } from '../../store/workspace';

interface PadMenuProps {
  title: string;
  label: ReactNode;
  children: (close: () => void) => ReactNode;
  width?: number;
  maxHeight?: number;
  onPresent?: () => void;
  className?: string;
  disabled?: boolean;
  allowOutsidePad?: boolean;
  mode?: 'menu' | 'popover';
  contextPoint?: { x: number; y: number; version: number };
  contextOnly?: boolean;
}

/** Arrowless, viewport-clamped menu matching WorkspaceDropdownKit. */
export function PadMenu({ title, label, children, width = 248, maxHeight: heightLimit, className = '', disabled, allowOutsidePad = false, contextPoint, contextOnly = false, onPresent, mode = 'menu' }: PadMenuProps) {
  const section = useWorkspaceStore((state) => state.section);
  const canRender = allowOutsidePad || section === 'pad';
  const [open, setOpen] = useState(false);
  const [point, setPoint] = useState<{x: number; y: number} | null>(null);
  const previousFocusRef = useRef<HTMLElement | null>(null);
  useEffect(() => { setOpen(false); setPoint(null); }, [section]);
  useEffect(() => {
    if (contextPoint && !disabled && canRender) {
      previousFocusRef.current = document.activeElement instanceof HTMLElement ? document.activeElement : null;
      setPoint(contextPoint);
      setOpen(true);
    }
  }, [contextPoint?.version, disabled, canRender]);
  const [position, setPosition] = useState<CSSProperties>({ visibility: 'hidden' });
  const trigger = useRef<HTMLButtonElement>(null);
  const menu = useRef<HTMLDivElement>(null);
  const id = useId();
  const close = () => {
    setOpen(false);
    const target = contextOnly ? previousFocusRef.current : trigger.current;
    if (target?.isConnected) target.focus({ preventScroll: true });
  };

  useLayoutEffect(() => {
    if (!open) return;
    const place = () => {
      const anchor = point ? { left: point.x, right: point.x, top: point.y, bottom: point.y } : trigger.current?.getBoundingClientRect();
      const element = menu.current;
      if (!anchor || !element) return;
      const viewport = window.visualViewport;
      const vw = viewport?.width ?? window.innerWidth;
      const vh = viewport?.height ?? window.innerHeight;
      const menuWidth = Math.min(width, vw - 16);
      const maxHeight = Math.min(heightLimit ?? (mode === 'popover' ? 680 : 560), Math.max(100, vh - 56));
      const menuHeight = Math.min(element.scrollHeight, maxHeight);
      const below = vh - anchor.bottom - 12;
      const top = below >= menuHeight || below >= anchor.top - 12
        ? Math.min(anchor.bottom + 4, vh - menuHeight - 8)
        : anchor.top - menuHeight - 4;
      const theme = trigger.current ? getComputedStyle(trigger.current) : null;
      const next: CSSProperties = { left: Math.max(8, Math.min(anchor.left, vw - menuWidth - 8)), top: Math.max(8, top), width: menuWidth, maxHeight, visibility: 'visible',
        '--pad-accent': theme?.getPropertyValue('--pad-accent').trim() || 'var(--accent)',
        '--pad-accent-ink': theme?.getPropertyValue('--pad-accent-ink').trim() || 'var(--accent-ink)',
      } as CSSProperties;
      setPosition((current) => (Object.keys(next) as (keyof CSSProperties)[]).every((key) => current[key] === next[key]) ? current : next);
    };
    place();
    // A new width may reflow menu labels. Coalesce observers outside the layout pass.
    let placement: number | null = null;
    const observer = new ResizeObserver(() => {
      if (placement !== null) return;
      placement = requestAnimationFrame(() => { placement = null; place(); });
    });
    if (menu.current) observer.observe(menu.current);
    const frame = requestAnimationFrame(() => menu.current?.querySelector<HTMLElement>('button:not([disabled]), input:not([disabled])')?.focus({ preventScroll: true }));
    return () => {
      observer.disconnect(); cancelAnimationFrame(frame);
      if (placement !== null) cancelAnimationFrame(placement);
    };
  }, [open, width, heightLimit, mode, point]);

  useEffect(() => {
    if (!open) return;
    const outside = (event: Event) => {
      const target = event.target;
      if (target instanceof Node && !menu.current?.contains(target) && !trigger.current?.contains(target)) setOpen(false);
    };
    const resized = () => setOpen(false);
    const canvasActivity = () => { if (document.activeElement instanceof HTMLIFrameElement && document.activeElement.classList.contains('pad-drawio-frame')) setOpen(false); };
    document.addEventListener('pointerdown', outside, true);
    document.addEventListener('contextmenu', outside, true);
    window.addEventListener('resize', resized);
    window.addEventListener('aexus:note-visibility-invalidated', resized);
    window.addEventListener('aexus:user-activity', canvasActivity);
    window.addEventListener('aexus:pad-canvas-interact', resized);
    return () => {
      document.removeEventListener('pointerdown', outside, true);
      document.removeEventListener('contextmenu', outside, true);
      window.removeEventListener('resize', resized);
      window.removeEventListener('aexus:note-visibility-invalidated', resized);
      window.removeEventListener('aexus:user-activity', canvasActivity);
      window.removeEventListener('aexus:pad-canvas-interact', resized);
    };
  }, [open]);

  return <>
    <button ref={trigger} type="button" className={`pad-menu-trigger ${className} ${open ? 'is-open' : ''}`} title={title} aria-label={title} aria-haspopup={mode === 'popover' ? 'dialog' : 'menu'} aria-expanded={open} aria-controls={open ? id : undefined} tabIndex={contextOnly ? -1 : undefined} aria-hidden={contextOnly || undefined} disabled={disabled}
      onClick={() => { if (!open) onPresent?.(); setPoint(null); setOpen(value => !value); }} onKeyDown={event => { if (event.key === 'ArrowDown') { event.preventDefault(); if (!open) onPresent?.(); setOpen(true); } }}>
      {label}
    </button>
    {open && canRender && createPortal(<div ref={menu} id={id} className={`pad-menu ${mode === 'popover' ? 'pad-popover' : ''}`} role={mode === 'popover' ? 'dialog' : 'menu'} aria-label={title} style={position}
      onKeyDown={(event) => {
        if (event.nativeEvent.isComposing || event.keyCode === 229) return;
        if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); close(); return; }
        if (mode === 'popover') return;
        if (event.key === 'Tab') { setOpen(false); return; }
        if (event.target instanceof HTMLInputElement || event.target instanceof HTMLTextAreaElement) return;
        const items = Array.from(menu.current?.querySelectorAll<HTMLElement>('[role^="menuitem"]:not([disabled])') ?? []);
        const current = items.indexOf(document.activeElement as HTMLElement);
        let next = current;
        if (event.key === 'ArrowDown') next = (current + 1) % items.length;
        else if (event.key === 'ArrowUp') next = (current - 1 + items.length) % items.length;
        else if (event.key === 'Home') next = 0;
        else if (event.key === 'End') next = items.length - 1;
        else return;
        event.preventDefault(); items[next]?.focus();
      }}>{children(close)}</div>, document.body)}
  </>;
}

export function PadMenuItem({ children, icon, shortcut, checked, disabled, danger, onClick }: {
  children: ReactNode; icon?: ReactNode; shortcut?: string; checked?: boolean; disabled?: boolean; danger?: boolean; onClick: () => void;
}) {
  return <button type="button" role={checked === undefined ? 'menuitem' : 'menuitemcheckbox'} aria-checked={checked} disabled={disabled} className={`pad-menu-item ${danger ? 'is-danger' : ''}`} onClick={onClick}>
    <span className="pad-menu-icon">{icon}</span><span className="pad-menu-title">{children}</span>
    {shortcut && <kbd>{shortcut}</kbd>}{checked && <Check size={13} />}
  </button>;
}

export function PadMenuDivider() { return <div className="pad-menu-divider" role="separator" />; }
