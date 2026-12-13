import { useLayoutEffect, useRef } from 'react';
import { createPortal } from 'react-dom';
import type { ReactNode } from 'react';
import type { Translate } from './types';

interface MapDialogProps { title: string; children: ReactNode; onClose: () => void; className?: string; busy?: boolean }
export function MapDialog({ title, children, onClose, className = '', busy = false }: MapDialogProps) {
  const panel = useRef<HTMLDivElement>(null);
  const closeRef = useRef(onClose); closeRef.current = onClose;
  const busyRef = useRef(busy); busyRef.current = busy;
  useLayoutEffect(() => {
    const previous = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    const target = panel.current;
    if (!target) return;
    const key = (event: KeyboardEvent) => {
      if (event.isComposing || event.keyCode === 229) return;
      if (event.key === 'Escape' && !busyRef.current) { event.preventDefault(); event.stopPropagation(); closeRef.current(); }
      if (event.key === 'Tab') {
        const focusable = [...target.querySelectorAll<HTMLElement>('button:not(:disabled), textarea:not(:disabled), input:not(:disabled), [tabindex="0"]')];
        if (!focusable.length) { event.preventDefault(); return; }
        const first = focusable[0], last = focusable[focusable.length - 1];
        if (event.shiftKey && (document.activeElement === first || document.activeElement === target)) { event.preventDefault(); last?.focus(); }
        if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first?.focus(); }
      }
    };
    target.addEventListener('keydown', key);
    const initialFocus = target.querySelector<HTMLElement>('[data-autofocus]:not(:disabled)')
      ?? target.querySelector<HTMLElement>('textarea:not(:disabled), input:not(:disabled), button:not(:disabled)');
    (initialFocus ?? target).focus({ preventScroll: true });
    return () => { target.removeEventListener('keydown', key); if (previous?.isConnected) previous.focus({ preventScroll: true }); };
  }, []);
  return createPortal(<div className="aexus-map-theme map-dialog-backdrop" onPointerDown={event => event.stopPropagation()}>
    <div ref={panel} className={'map-dialog ' + className} role="dialog" data-workspace-focus="dialog" aria-modal="true" aria-label={title} tabIndex={-1}>{children}</div>
  </div>, document.body);
}
interface ConfirmProps { title: string; message: string; confirmLabel: string; translate: Translate; busy: boolean; onConfirm: () => void; onClose: () => void }
export function MapConfirmDialog(props: ConfirmProps) {
  return <MapDialog title={props.title} onClose={props.onClose} busy={props.busy} className="map-confirm">
    <h2>{props.title}</h2><p>{props.message}</p>
    <footer><button className="map-button" data-autofocus="true" disabled={props.busy} onClick={props.onClose}>{props.translate('取消', 'Cancel')}</button>
      <button className="map-button is-danger" disabled={props.busy} onClick={props.onConfirm}>{props.confirmLabel}</button></footer>
  </MapDialog>;
}
