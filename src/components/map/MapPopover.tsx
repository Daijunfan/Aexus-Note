import { useLayoutEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import type { ReactNode } from 'react';
import type { Point } from './types';

export type PopoverAnchor = HTMLElement | Point;
interface MapPopoverProps {
  anchor: PopoverAnchor;
  onClose: () => void;
  children: ReactNode;
  className?: string;
  label: string;
}
export function MapPopover({ anchor, onClose, children, className = '', label }: MapPopoverProps) {
  const panel = useRef<HTMLDivElement>(null);
  const [position, setPosition] = useState({ left: -9999, top: -9999 });
  const onCloseRef = useRef(onClose);
  onCloseRef.current = onClose;
  useLayoutEffect(() => {
    const target = panel.current;
    if (!target) return;
    const previousFocus = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    const reposition = () => {
      const rect = anchor instanceof HTMLElement ? anchor.getBoundingClientRect() :
        { left: anchor.x, right: anchor.x, top: anchor.y, bottom: anchor.y };
      const width = target.offsetWidth, height = target.offsetHeight, gap = 6, inset = 12;
      const left = Math.max(inset, Math.min(rect.left, window.innerWidth - width - inset));
      const below = rect.bottom + gap;
      const above = rect.top - height - gap;
      const preferAbove = anchor instanceof HTMLElement && Boolean(anchor.closest('.map-canvas-bottom, .mind-bottom-hud'));
      const top = preferAbove
        ? (above >= inset ? above : Math.max(inset, Math.min(below, window.innerHeight - height - inset)))
        : (below + height <= window.innerHeight - inset ? below : Math.max(inset, above));
      setPosition(current => (current.left === left && current.top === top ? current : { left, top }));
    };
    const closeOutside = (event: PointerEvent) => {
      if (event.target instanceof Node && !target.contains(event.target)
        && !(anchor instanceof HTMLElement && anchor.contains(event.target))) onCloseRef.current();
    };
    const onWindowKey = (event: KeyboardEvent) => {
      if (event.isComposing || event.keyCode === 229) return;
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        onCloseRef.current();
      }
    };
    const keys = (event: KeyboardEvent) => {
      if (event.isComposing || event.keyCode === 229) return;
      if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); onCloseRef.current(); return; }
      const items = [...target.querySelectorAll<HTMLElement>('button:not(:disabled), input:not(:disabled), [tabindex="0"]')];
      if (!items.length) return;
      const index = items.indexOf(document.activeElement as HTMLElement);
      if ((event.key === 'ArrowDown' || event.key === 'ArrowUp') && !(event.target instanceof HTMLInputElement)) {
        event.preventDefault();
        items[(index + (event.key === 'ArrowDown' ? 1 : -1) + items.length) % items.length]?.focus();
      } else if (event.key === 'Tab') {
        event.preventDefault();
        items[(index + (event.shiftKey ? -1 : 1) + items.length) % items.length]?.focus();
      }
    };
    const onScroll = (event: Event) => {
      if (event.target instanceof Node && target.contains(event.target)) return;
      reposition();
    };
    reposition();
    const observer = new ResizeObserver(reposition); observer.observe(target);
    document.addEventListener('pointerdown', closeOutside, true);
    window.addEventListener('keydown', onWindowKey, true);
    target.addEventListener('keydown', keys);
    window.addEventListener('resize', reposition);
    window.addEventListener('scroll', onScroll, true);
    target.querySelector<HTMLElement>('input, button:not(:disabled), [tabindex="0"]')?.focus();
    return () => {
      observer.disconnect();
      document.removeEventListener('pointerdown', closeOutside, true);
      window.removeEventListener('keydown', onWindowKey, true);
      target.removeEventListener('keydown', keys);
      window.removeEventListener('resize', reposition);
      window.removeEventListener('scroll', onScroll, true);
      const activeEl = document.activeElement;
      if (previousFocus?.isConnected && (!activeEl || activeEl === document.body || target.contains(activeEl))) {
        previousFocus.focus({ preventScroll: true });
      }
    };
  }, [anchor]);
  return createPortal(
    <div className={'aexus-map-theme map-popover ' + className} ref={panel} role="dialog" aria-label={label}
      style={position} onPointerDown={event => event.stopPropagation()}>
      {children}
    </div>, document.body);
}
