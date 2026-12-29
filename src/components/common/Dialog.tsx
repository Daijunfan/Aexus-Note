import { useLayoutEffect, useId, useRef, useState } from 'react';
import type { AnimationEventHandler, ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { X } from 'lucide-react';
import { installModalKeyTrap, queryModalFocusables } from './keyboard';
import { message } from './models';
import { useLanguage } from './useLanguage';

interface DialogProps { title: string; children: ReactNode; onClose: () => void; className?: string; footer?: ReactNode; busy?: boolean; closing?: boolean; onExit?: AnimationEventHandler; }
export function Dialog({ title, children, onClose, className = '', footer, busy = false, closing = false, onExit }: DialogProps) {
  const heading = useId();
  const t = useLanguage();
  const panel = useRef<HTMLDivElement>(null);
  const closeRef = useRef(onClose); closeRef.current = onClose;
  const busyRef = useRef(busy); busyRef.current = busy;
  useLayoutEffect(() => {
    if (closing) return;
    const previous = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    const node = panel.current;
    const target = node?.querySelector<HTMLElement>('[data-autofocus]') ?? queryModalFocusables(node)[0] ?? node;
    target?.focus();
    // Guard against passive cleanup from a just-closed context menu pulling focus back out of the modal.
    const raf = requestAnimationFrame(() => {
      if (node && !node.contains(document.activeElement)) {
        (node.querySelector<HTMLElement>('[data-autofocus]') ?? queryModalFocusables(node)[0] ?? node)?.focus({ preventScroll: true });
      }
    });
    const disposeTrap = installModalKeyTrap({
      container: () => panel.current,
      onEscape: () => closeRef.current(),
      canEscape: () => !busyRef.current,
      enableButtonArrows: true,
    });
    return () => { cancelAnimationFrame(raf); disposeTrap(); if (previous?.isConnected) previous.focus(); };
  }, [closing]);
  return createPortal(<div className="ax-dialog-backdrop" data-closing={closing || undefined} inert={closing} aria-hidden={closing || undefined}
    onAnimationEnd={onExit} onMouseDown={(event) => { if (event.target === event.currentTarget && !busy && !closing) onClose(); }}>
    <div ref={panel} role={closing ? undefined : 'dialog'} data-workspace-focus="dialog" aria-modal={!closing || undefined} aria-labelledby={heading} tabIndex={-1} className={`ax-dialog ${className}`}>
      <header className="ax-dialog-header"><h2 id={heading}>{title}</h2><button type="button" className="ax-icon-button" aria-label={t('关闭', 'Close')} onClick={onClose} disabled={busy}><X size={17} /></button></header>
      <div className="ax-dialog-content">{children}</div>{footer && <footer className="ax-dialog-footer">{footer}</footer>}
    </div>
  </div>, document.body);
}
interface ConfirmProps { title: string; description: string; confirmLabel?: string; destructive?: boolean; onConfirm: () => Promise<void>; onClose: () => void; }
export function ConfirmDialog({ title, description, confirmLabel, destructive = false, onConfirm, onClose }: ConfirmProps) {
  const t = useLanguage();
  const [busy, setBusy] = useState(false);
  const busyAction = useRef(false);
  const wasBusyRef = useRef(false);
  const confirmBtnRef = useRef<HTMLButtonElement>(null);
  const [error, setError] = useState('');
  useLayoutEffect(() => {
    if (wasBusyRef.current && !busy) {
      confirmBtnRef.current?.focus({ preventScroll: true });
    }
    wasBusyRef.current = busy;
  }, [busy]);
  const confirm = async () => {
    if (busyAction.current) return;
    busyAction.current = true;
    setBusy(true); setError('');
    try {
      await onConfirm();
      onClose();
    } catch (failure) {
      busyAction.current = false;
      setError(message(failure));
      setBusy(false);
    }
  };
  return <Dialog title={title} onClose={onClose} busy={busy} footer={<><button type="button" className="ax-button" disabled={busy} onClick={onClose}>{t('取消', 'Cancel')}</button><button ref={confirmBtnRef} type="button" data-autofocus="true" className={`ax-button ${destructive ? 'ax-danger' : 'ax-primary'}`} disabled={busy} onClick={() => void confirm()}>{busy ? t('处理中…', 'Working…') : confirmLabel ?? t('确定', 'Confirm')}</button></>}>
    <p className="ax-dialog-description">{description}</p>{error && <p className="ax-inline-error" role="alert">{error}</p>}
  </Dialog>;
}
