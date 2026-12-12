import { useLayoutEffect, useId, useRef, useState } from 'react';
import type { AnimationEventHandler, ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { X } from 'lucide-react';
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
    const focusable = () => Array.from(node?.querySelectorAll<HTMLElement>('button:not(:disabled),input:not(:disabled),textarea:not(:disabled),select:not(:disabled),[tabindex="0"]') ?? []).filter((element) => element.getClientRects().length > 0 && !element.closest('[inert]'));
    const target = node?.querySelector<HTMLElement>('[data-autofocus]') ?? focusable()[0] ?? node;
    target?.focus();
    const keydown = (event: KeyboardEvent) => {
      if (event.key === 'Escape' && !event.isComposing && event.keyCode !== 229) {
        event.preventDefault(); event.stopPropagation(); if (!busyRef.current) closeRef.current();
      }
      if (event.key !== 'Tab') return;
      const options = focusable();
      const first = options[0]; const last = options.at(-1);
      if (!first || !last) { event.preventDefault(); node?.focus(); return; }
      if (event.shiftKey && (document.activeElement === first || document.activeElement === node)) { event.preventDefault(); last.focus(); }
      else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first.focus(); }
    };
    node?.addEventListener('keydown', keydown);
    return () => { node?.removeEventListener('keydown', keydown); if (previous?.isConnected) previous.focus(); };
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
  const [error, setError] = useState('');
  const confirm = async () => {
    if (busyAction.current) return;
    busyAction.current = true;
    setBusy(true); setError('');
    try { await onConfirm(); onClose(); } catch (failure) { busyAction.current = false; setError(message(failure)); setBusy(false); }
  };
  return <Dialog title={title} onClose={onClose} busy={busy} footer={<><button type="button" className="ax-button" data-autofocus={destructive ? undefined : 'true'} disabled={busy} onClick={onClose}>{t('取消', 'Cancel')}</button><button type="button" data-autofocus={destructive ? 'true' : undefined} className={`ax-button ${destructive ? 'ax-danger' : 'ax-primary'}`} disabled={busy} onClick={() => void confirm()}>{busy ? t('处理中…', 'Working…') : confirmLabel ?? t('确定', 'Confirm')}</button></>}>
    <p className="ax-dialog-description">{description}</p>{error && <p className="ax-inline-error" role="alert">{error}</p>}
  </Dialog>;
}
