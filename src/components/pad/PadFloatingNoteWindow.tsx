import { useCallback, useLayoutEffect, useRef, useState } from 'react';
import { ArrowUpRight, File, FileText, Maximize2, Minimize2, PanelRight, X } from 'lucide-react';
import type { KeyboardEvent, PointerEvent, ReactNode } from 'react';
import type { Translate } from './types';
import './padFloatingNoteWindow.css';

export interface PadFloatingNoteTarget {
  noteId: string;
  cellId?: string;
  shapeLabel?: string;
}
export interface PadFloatingNoteWindowProps {
  target: PadFloatingNoteTarget;
  detached: boolean;
  /** A live, privacy-safe title; the shell never reveals a stale shape label. */
  title: string;
  t: Translate;
  onClose: () => void;
  onDock: () => void;
  onOpenNote?: (noteId: string) => void;
  children: ReactNode;
  canvasSize?: { width: number; height: number };
}
interface Offset { x: number; y: number }
interface Drag { pointerId: number; x: number; y: number; origin: Offset; moved: boolean }
const usable = (value: number | undefined): value is number => typeof value === 'number' && Number.isFinite(value) && value > 0;
const bounded = (value: number, limit: number): number => Math.min(limit, Math.max(-limit, value));

/** Native Pad mini-window chrome. Its child owns the one note persistence session. */
export function PadFloatingNoteWindow({ target, detached, title, t, onClose, onDock, onOpenNote, children, canvasSize }: PadFloatingNoteWindowProps) {
  const layer = useRef<HTMLDivElement>(null);
  const panel = useRef<HTMLElement>(null);
  const drag = useRef<Drag | null>(null);
  const [measured, setMeasured] = useState({ width: 0, height: 0 });
  const [expanded, setExpanded] = useState(false);
  const [offset, setOffset] = useState<Offset>({ x: 0, y: 0 });
  const offsetRef = useRef(offset); offsetRef.current = offset;
  const [dragging, setDragging] = useState(false);
  const providedWidth = canvasSize?.width, providedHeight = canvasSize?.height;
  const canvasWidth = usable(providedWidth) ? providedWidth : measured.width;
  const canvasHeight = usable(providedHeight) ? providedHeight : measured.height;
  const width = Math.min(expanded ? 620 : 460, Math.max(320, canvasWidth - 48), Math.max(0, canvasWidth - 16));
  const height = Math.min(expanded ? 600 : 480, Math.max(280, canvasHeight - 84), Math.max(0, canvasHeight - 16));
  const maxX = Math.max(0, Math.min(Math.max(40, (canvasWidth - width) / 2 - 12), (canvasWidth - width) / 2 - 8));
  const maxY = Math.max(0, Math.min(Math.max(30, (canvasHeight - height) / 2 - 16), (canvasHeight - height) / 2 - 8));
  const clamp = useCallback((point: Offset): Offset => ({ x: bounded(point.x, maxX), y: bounded(point.y, maxY) }), [maxX, maxY]);
  const displayTitle = title.trim() || t('节点笔记', 'Node Note');

  useLayoutEffect(() => {
    const element = layer.current;
    if (!element) return;
    const measure = () => {
      const bounds = element.getBoundingClientRect();
      setMeasured(current => current.width === bounds.width && current.height === bounds.height ? current : { width: bounds.width, height: bounds.height });
    };
    measure();
    const observer = new ResizeObserver(measure); observer.observe(element);
    return () => observer.disconnect();
  }, []);
  useLayoutEffect(() => {
    setOffset(current => { const next = clamp(current); offsetRef.current = next; return next.x === current.x && next.y === current.y ? current : next; });
  }, [clamp]);
  useLayoutEffect(() => {
    const element = panel.current;
    const previous = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    element?.focus({ preventScroll: true });
    return () => { if (element?.contains(document.activeElement) && previous?.isConnected) previous.focus({ preventScroll: true }); };
  }, [target.noteId]);

  const begin = (event: PointerEvent<HTMLElement>) => {
    if (event.button !== 0 || (event.target instanceof Element && event.target.closest('button, input, textarea, [contenteditable="true"]'))) return;
    event.preventDefault(); event.stopPropagation();
    event.currentTarget.focus({ preventScroll: true });
    event.currentTarget.setPointerCapture(event.pointerId);
    drag.current = { pointerId: event.pointerId, x: event.clientX, y: event.clientY, origin: offsetRef.current, moved: false };
  };
  const move = (event: PointerEvent<HTMLElement>) => {
    const gesture = drag.current;
    if (!gesture || gesture.pointerId !== event.pointerId) return;
    const dx = event.clientX - gesture.x, dy = event.clientY - gesture.y;
    if (!gesture.moved && Math.hypot(dx, dy) < 2) return;
    gesture.moved = true; setDragging(true);
    const next = clamp({ x: gesture.origin.x + dx, y: gesture.origin.y + dy });
    offsetRef.current = next; setOffset(next);
    event.preventDefault(); event.stopPropagation();
  };
  const finish = (event: PointerEvent<HTMLElement>) => {
    if (drag.current?.pointerId !== event.pointerId) return;
    drag.current = null; setDragging(false);
    if (event.currentTarget.hasPointerCapture(event.pointerId)) event.currentTarget.releasePointerCapture(event.pointerId);
    event.stopPropagation();
  };
  const moveWithKeyboard = (event: KeyboardEvent<HTMLElement>) => {
    if (event.target !== event.currentTarget || event.nativeEvent.isComposing || event.keyCode === 229 || !['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown', 'Home'].includes(event.key)) return;
    event.preventDefault(); event.stopPropagation();
    const step = event.shiftKey ? 24 : 12;
    const next = event.key === 'Home' ? { x: 0, y: 0 } : clamp({
      x: offsetRef.current.x + (event.key === 'ArrowLeft' ? -step : event.key === 'ArrowRight' ? step : 0),
      y: offsetRef.current.y + (event.key === 'ArrowUp' ? -step : event.key === 'ArrowDown' ? step : 0),
    });
    offsetRef.current = next; setOffset(next);
  };
  const expandLabel = expanded ? t('缩小窗口', 'Compact Window') : t('放大窗口', 'Expand Window');
  const closeLabel = t('关闭笔记小窗 (Esc)', 'Close Note Window (Esc)');
  const dockLabel = t('停靠到右侧分屏', 'Dock to Right Split Pane');
  const openLabel = t('在 Notes 页面中打开', 'Open in Notes');
  return <div ref={layer} className="pad-floating-note-layer">
    <section ref={panel} className={'pad-floating-note-window' + (dragging ? ' is-dragging' : '') + (width < 320 ? ' is-narrow' : '')}
      style={{ width, height, transform: `translate(calc(-50% + ${offset.x}px), calc(-50% + ${offset.y}px))`, visibility: canvasWidth > 0 && canvasHeight > 0 ? 'visible' : 'hidden' }}
      role="dialog" aria-modal="false" aria-label={displayTitle} tabIndex={-1} data-workspace-focus="editor"
      onPointerDown={event => event.stopPropagation()} onWheel={event => event.stopPropagation()}
      onKeyDown={event => {
        if (event.key !== 'Escape' || event.defaultPrevented || event.nativeEvent.isComposing || event.keyCode === 229) return;
        event.preventDefault(); event.stopPropagation(); onClose();
      }}>
      <header className="pad-floating-note-titlebar" tabIndex={0} aria-label={t('移动笔记小窗', 'Move Note Window')}
        onPointerDown={begin} onPointerMove={move} onPointerUp={finish} onPointerCancel={finish}
        onLostPointerCapture={() => { drag.current = null; setDragging(false); }} onKeyDown={moveWithKeyboard}>
        <span className={'pad-floating-note-badge' + (detached ? ' is-detached' : '')}>
          {detached ? <File size={10.5} strokeWidth={2} /> : <FileText size={10.5} strokeWidth={2} />}
          <span>{detached ? t('Pad 独立笔记', 'Pad Note') : t('Notes 笔记', 'Linked Note')}</span>
        </span>
        <strong>{displayTitle}</strong>
        <div className="pad-floating-note-actions">
          <button type="button" className="pad-floating-note-button" title={dockLabel} aria-label={dockLabel} onClick={onDock}><PanelRight size={12.5} /></button>
          <button type="button" className="pad-floating-note-button" title={expandLabel} aria-label={expandLabel} aria-pressed={expanded} onClick={() => setExpanded(value => !value)}>
            {expanded ? <Minimize2 size={12.5} /> : <Maximize2 size={12.5} />}
          </button>
          {!detached && onOpenNote && <button type="button" className="pad-floating-note-button" title={openLabel} aria-label={openLabel} onClick={() => onOpenNote(target.noteId)}><ArrowUpRight size={12.5} /></button>}
          <button type="button" className="pad-floating-note-button" title={closeLabel} aria-label={closeLabel} onClick={onClose}><X size={12.5} /></button>
        </div>
      </header>
      <div className="pad-floating-note-content">{children}</div>
    </section>
  </div>;
}
export default PadFloatingNoteWindow;
