import { useLayoutEffect, useRef, useState } from 'react';
import type { ReactNode } from 'react';

// Keep pointer motion local so the canvas and editor retain their identity.
// Only the final width after a drag or keyboard repeat reaches preferences.
export function ResizableSplit({ visible = true, narrow = false, minimum, maximum, savedWidth,
  handleClass, paneClass, label, onCommit, children }: {
  visible?: boolean; narrow?: boolean; minimum: number; maximum: number; savedWidth: number;
  handleClass: string; paneClass: string; label: string; onCommit: (width: number) => void; children: ReactNode;
}) {
  const [preview, setPreview] = useState<number | null>(null);
  const drag = useRef<{ id: number; x: number; width: number; next: number } | null>(null);
  const frame = useRef<number | null>(null);
  const keyboard = useRef<number | null>(null);
  const clamp = (width: number) => Math.max(minimum, Math.min(maximum, width));
  const width = clamp(preview ?? savedWidth);
  const cancelFrame = () => {
    if (frame.current !== null) cancelAnimationFrame(frame.current);
    frame.current = null;
  };
  const commit = (next: number) => {
    setPreview(null);
    if (next === clamp(savedWidth)) return;
    onCommit(next);
  };
  const endKeys = () => {
    const next = keyboard.current;
    keyboard.current = null;
    if (next !== null) commit(clamp(next));
  };
  const finish = (id: number, x?: number) => {
    const current = drag.current;
    if (!current || current.id !== id) return;
    drag.current = null;
    cancelFrame();
    const next = clamp(x === undefined ? current.next : current.width + current.x - x);
    if (next === current.width) setPreview(null);
    else commit(next);
  };
  useLayoutEffect(() => {
    if (!visible || narrow) {
      drag.current = null;
      keyboard.current = null;
      cancelFrame();
      setPreview(null);
    }
    return cancelFrame;
  }, [visible, narrow]);
  return <>
    {visible && !narrow && <div className={handleClass} role="separator" aria-orientation="vertical"
      aria-label={label} aria-valuemin={minimum} aria-valuemax={maximum} aria-valuenow={width} tabIndex={0}
      onKeyDown={event => {
        if (drag.current || (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight')) return;
        event.preventDefault();
        keyboard.current = clamp((keyboard.current ?? width) + (event.key === 'ArrowLeft' ? 16 : -16));
        setPreview(keyboard.current);
      }}
      onKeyUp={event => { if (event.key === 'ArrowLeft' || event.key === 'ArrowRight') endKeys(); }}
      onBlur={endKeys}
      onPointerDown={event => {
        if (event.button !== 0 || drag.current) return;
        endKeys();
        event.currentTarget.setPointerCapture(event.pointerId);
        drag.current = { id: event.pointerId, x: event.clientX, width, next: width };
      }}
      onPointerMove={event => {
        const current = drag.current;
        if (!current || current.id !== event.pointerId) return;
        current.next = clamp(current.width + current.x - event.clientX);
        if (frame.current === null) frame.current = requestAnimationFrame(() => {
          frame.current = null;
          if (drag.current === current) setPreview(current.next);
        });
      }}
      onPointerUp={event => finish(event.pointerId, event.clientX)}
      onPointerCancel={event => finish(event.pointerId)}
      onLostPointerCapture={event => finish(event.pointerId)} />}
    <div className={paneClass} hidden={!visible} style={{ width: narrow ? '100%' : width }}>{children}</div>
  </>;
}
