import {
  forwardRef,
  useCallback,
  useEffect,
  useImperativeHandle,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
} from 'react';
import type { PointerEvent as ReactPointerEvent, ReactNode } from 'react';
import './diagramViewport.css';

export interface DiagramViewportHandle {
  fit: () => void;
  reset100: () => void;
  zoomBy: (factor: number) => void;
  getZoom: () => number;
}

export interface DiagramViewportProps {
  svg: string;
  /** Unique key that resets camera to fit-view when switching documents/types. */
  fitKey: string;
  /** Optional background color for the framed paper card around the SVG. */
  paperBackground?: string;
  /** Render inside an isolated ShadowRoot (for untrusted/arbitrary user SVG). */
  isolateShadow?: boolean;
  /** Bottom inset reserved for floating HUD pills so fit-to-view never hides behind them. */
  bottomHudInset?: number;
  className?: string;
  ariaLabel?: string;
  onZoomChange?: (zoomPercent: number) => void;
  children?: ReactNode;
}

interface Camera {
  tx: number;
  ty: number;
  scale: number;
}

const MIN_SCALE = 0.01;
const MAX_SCALE = 8;
const MARGIN_VISIBLE = 72;

const SHADOW_HOST_CSS =
  '<style>:host{display:block;width:100%;height:100%;line-height:0;}'
  + 'svg{display:block!important;width:100%!important;height:100%!important;'
  + 'max-width:none!important;max-height:none!important;}</style>';

export function parseSvgDimensions(svgMarkup: string): { width: number; height: number } | null {
  if (!svgMarkup) return null;
  const openTag = svgMarkup.match(/<svg\b[^>]*>/i)?.[0];
  if (!openTag) return null;
  const vb = openTag.match(/(?:^|\s)viewBox\s*=\s*["']([^"']+)["']/i)?.[1];
  if (vb) {
    const nums = vb
      .trim()
      .split(/[\s,]+/)
      .map(Number)
      .filter(Number.isFinite);
    if (nums.length === 4 && nums[2] > 0 && nums[3] > 0) {
      return { width: nums[2], height: nums[3] };
    }
  }
  const wMatch = openTag.match(/(?:^|\s)width\s*=\s*["']\s*([\d.]+(?:e[+-]?\d+)?)(?:px)?\s*["']/i)?.[1];
  const hMatch = openTag.match(/(?:^|\s)height\s*=\s*["']\s*([\d.]+(?:e[+-]?\d+)?)(?:px)?\s*["']/i)?.[1];
  const w = wMatch ? Number(wMatch) : NaN;
  const h = hMatch ? Number(hMatch) : NaN;
  if (Number.isFinite(w) && w > 0 && Number.isFinite(h) && h > 0) {
    return { width: w, height: h };
  }
  return null;
}

function clamp(value: number, min: number, max: number): number {
  return Math.max(min, Math.min(max, value));
}

function clampCamera(cam: Camera, vw: number, vh: number, sw: number, sh: number): Camera {
  const scale = clamp(cam.scale, MIN_SCALE, MAX_SCALE);
  if (vw <= 0 || vh <= 0 || sw <= 0 || sh <= 0) {
    return { tx: cam.tx, ty: cam.ty, scale };
  }
  const scaledW = sw * scale;
  const scaledH = sh * scale;
  const keepX = Math.min(MARGIN_VISIBLE, scaledW * 0.5, vw * 0.45);
  const keepY = Math.min(MARGIN_VISIBLE, scaledH * 0.5, vh * 0.45);
  const minTx = keepX - scaledW;
  const maxTx = vw - keepX;
  const minTy = keepY - scaledH;
  const maxTy = vh - keepY;
  return {
    scale,
    tx: clamp(cam.tx, minTx, maxTx),
    ty: clamp(cam.ty, minTy, maxTy),
  };
}

/**
 * WebKit-hardened 2D CAD pan/zoom viewport for rendered Mermaid & SVG diagrams.
 * - Uses explicit top-left `transform-origin: 0 0` + `translate3d(...) scale(...)`.
 * - Never applies CSS `filter: drop-shadow` to a scaled SVG (eliminates WKWebView
 *   GPU tile clipping/smearing during drag).
 * - Updates transform directly via rAF ref with zero React re-renders per pointermove.
 * - Supports pointer drag, smooth pixel-mode trackpad pan, trackpad pinch (Ctrl+wheel
 *   and WebKit native `gesturechange`), discrete mouse-wheel zoom, double-click fit,
 *   and soft-clamped viewport bounds.
 */
export const DiagramViewport = forwardRef<DiagramViewportHandle, DiagramViewportProps>(
  function DiagramViewport(
    {
      svg,
      fitKey,
      paperBackground,
      isolateShadow = false,
      bottomHudInset = 68,
      className = '',
      ariaLabel,
      onZoomChange,
      children,
    },
    ref,
  ) {
    const viewportRef = useRef<HTMLDivElement>(null);
    const stageRef = useRef<HTMLDivElement>(null);
    const shadowHostRef = useRef<HTMLDivElement>(null);

    const dims = useMemo(() => parseSvgDimensions(svg) ?? { width: 800, height: 600 }, [svg]);
    const dimsRef = useRef(dims);
    dimsRef.current = dims;
    const svgRef = useRef(svg);
    svgRef.current = svg;

    const camRef = useRef<Camera>({ tx: 0, ty: 0, scale: 1 });
    const modeRef = useRef<'fit' | 'manual'>('fit');
    const rafRef = useRef<number>(0);
    // Initialize to null so every mount/remount always syncs the parent HUD readout.
    const lastReportedPct = useRef<number | null>(null);
    const onZoomChangeRef = useRef(onZoomChange);
    onZoomChangeRef.current = onZoomChange;

    const dragRef = useRef<{
      pointerId: number;
      startX: number;
      startY: number;
      startTx: number;
      startTy: number;
    } | null>(null);
    const [dragging, setDragging] = useState(false);

    const applyTransformNow = useCallback((next: Camera) => {
      if (!svgRef.current) return;
      if (rafRef.current) {
        cancelAnimationFrame(rafRef.current);
        rafRef.current = 0;
      }
      const vp = viewportRef.current;
      const stage = stageRef.current;
      const { width: sw, height: sh } = dimsRef.current;
      const clamped = vp
        ? clampCamera(next, vp.clientWidth, vp.clientHeight, sw, sh)
        : { ...next, scale: clamp(next.scale, MIN_SCALE, MAX_SCALE) };
      camRef.current = clamped;
      if (stage) {
        stage.style.transform = `translate3d(${clamped.tx.toFixed(2)}px, ${clamped.ty.toFixed(2)}px, 0) scale(${clamped.scale.toFixed(5)})`;
      }
      const pct = Math.max(1, Math.round(clamped.scale * 100));
      if (pct !== lastReportedPct.current) {
        lastReportedPct.current = pct;
        onZoomChangeRef.current?.(pct);
      }
    }, []);

    const scheduleTransform = useCallback((next: Camera) => {
      camRef.current = next;
      if (rafRef.current) return;
      rafRef.current = requestAnimationFrame(() => {
        rafRef.current = 0;
        applyTransformNow(camRef.current);
      });
    }, [applyTransformNow]);

    const computeFitCamera = useCallback((): Camera | null => {
      if (!svgRef.current) return null;
      const vp = viewportRef.current;
      if (!vp || !vp.clientWidth || !vp.clientHeight) return null;
      const { width: sw, height: sh } = dimsRef.current;
      if (!sw || !sh) return null;
      const vw = vp.clientWidth;
      const vh = vp.clientHeight;
      const padX = 56;
      const padTop = 32;
      const padBottom = Math.max(32, bottomHudInset);
      const availW = Math.max(80, vw - padX);
      const availH = Math.max(80, vh - padTop - padBottom);
      const scale = clamp(Math.min(1.25, availW / sw, availH / sh), MIN_SCALE, 1.25);
      const tx = (vw - sw * scale) / 2;
      const ty = padTop + Math.max(0, (availH - sh * scale) / 2);
      return { tx, ty, scale };
    }, [bottomHudInset]);

    const fit = useCallback(() => {
      modeRef.current = 'fit';
      const next = computeFitCamera();
      if (next) applyTransformNow(next);
    }, [computeFitCamera, applyTransformNow]);

    const reset100 = useCallback(() => {
      if (!svgRef.current) return;
      const vp = viewportRef.current;
      if (!vp) return;
      modeRef.current = 'manual';
      const { width: sw, height: sh } = dimsRef.current;
      const tx = (vp.clientWidth - sw) / 2;
      const ty = Math.max(28, (vp.clientHeight - bottomHudInset - sh) / 2);
      applyTransformNow({ tx, ty, scale: 1 });
    }, [applyTransformNow, bottomHudInset]);

    const zoomAroundPoint = useCallback((px: number, py: number, factor: number) => {
      if (!svgRef.current) return;
      modeRef.current = 'manual';
      const cur = camRef.current;
      const nextScale = clamp(cur.scale * factor, MIN_SCALE, MAX_SCALE);
      const ratio = nextScale / cur.scale;
      const nextTx = px - (px - cur.tx) * ratio;
      const nextTy = py - (py - cur.ty) * ratio;
      scheduleTransform({ tx: nextTx, ty: nextTy, scale: nextScale });
    }, [scheduleTransform]);

    const zoomBy = useCallback((factor: number) => {
      const vp = viewportRef.current;
      if (!vp) return;
      zoomAroundPoint(vp.clientWidth / 2, (vp.clientHeight - bottomHudInset / 2) / 2, factor);
    }, [zoomAroundPoint, bottomHudInset]);

    useImperativeHandle(ref, () => ({
      fit,
      reset100,
      zoomBy,
      getZoom: () => Math.max(1, Math.round(camRef.current.scale * 100)),
    }), [fit, reset100, zoomBy]);

    // Reset to fit-mode when switching diagram or diagram type.
    useLayoutEffect(() => {
      modeRef.current = 'fit';
    }, [fitKey]);

    // Mount ShadowRoot markup with internal SVG sizing rules (light-DOM CSS does not pierce ShadowRoot).
    useLayoutEffect(() => {
      if (!isolateShadow) return;
      const host = shadowHostRef.current;
      if (!host) return;
      const shadow = host.shadowRoot ?? host.attachShadow({ mode: 'open' });
      shadow.innerHTML = svg ? `${SHADOW_HOST_CSS}${svg}` : '';
    }, [isolateShadow, svg]);

    // Apply fit-view whenever SVG or fitKey changes while in fit mode; clamp if in manual mode.
    useLayoutEffect(() => {
      if (!svg) return;
      if (modeRef.current === 'fit') {
        const next = computeFitCamera();
        if (next) applyTransformNow(next);
      } else {
        applyTransformNow(camRef.current);
      }
    }, [svg, fitKey, dims.width, dims.height, computeFitCamera, applyTransformNow]);

    // Respond smoothly to viewport resizes (Split <-> Preview, window resize).
    useEffect(() => {
      const vp = viewportRef.current;
      if (!vp || typeof ResizeObserver === 'undefined') return;
      let resizeRaf = 0;
      const observer = new ResizeObserver(() => {
        if (!svgRef.current) return;
        if (resizeRaf) cancelAnimationFrame(resizeRaf);
        resizeRaf = requestAnimationFrame(() => {
          if (!svgRef.current) return;
          if (modeRef.current === 'fit') {
            const next = computeFitCamera();
            if (next) applyTransformNow(next);
          } else {
            applyTransformNow(camRef.current);
          }
        });
      });
      observer.observe(vp);
      return () => {
        if (resizeRaf) cancelAnimationFrame(resizeRaf);
        observer.disconnect();
      };
    }, [computeFitCamera, applyTransformNow]);

    // Wheel, trackpad pan, Ctrl/Cmd+wheel zoom, and WebKit native pinch gesture support.
    useEffect(() => {
      const vp = viewportRef.current;
      if (!vp) return;
      const onWheel = (event: WheelEvent) => {
        if (!svgRef.current) return;
        event.preventDefault();
        const rect = vp.getBoundingClientRect();
        const px = event.clientX - rect.left;
        const py = event.clientY - rect.top;

        if (event.ctrlKey || event.metaKey || event.altKey) {
          // Trackpad pinch (ctrlKey) or Cmd/Ctrl/Alt + wheel zoom anchored at pointer.
          const clamped = clamp(event.deltaY, -120, 120);
          const sensitivity = event.deltaMode ? 0.08 : 0.008;
          const factor = Math.exp(-clamped * sensitivity);
          zoomAroundPoint(px, py, factor);
          return;
        }

        if (event.shiftKey) {
          modeRef.current = 'manual';
          const delta = event.deltaX !== 0 ? event.deltaX : event.deltaY;
          const cur = camRef.current;
          scheduleTransform({ ...cur, tx: cur.tx - delta });
          return;
        }

        if (event.deltaMode !== 0) {
          // Discrete line/page-mode mouse scroll wheel zooms cleanly at pointer.
          const factor = Math.exp(-event.deltaY * 0.06);
          zoomAroundPoint(px, py, factor);
          return;
        }

        // Pixel-mode smooth trackpad scroll always pans consistently regardless of swipe speed.
        modeRef.current = 'manual';
        const cur = camRef.current;
        scheduleTransform({
          ...cur,
          tx: cur.tx - event.deltaX,
          ty: cur.ty - event.deltaY,
        });
      };

      // Native Safari / WKWebView trackpad pinch magnification events.
      let pinchStartScale = 1;
      const onGestureStart = (event: Event) => {
        if (!svgRef.current) return;
        event.preventDefault();
        pinchStartScale = camRef.current.scale;
      };
      const onGestureChange = (event: Event) => {
        if (!svgRef.current) return;
        event.preventDefault();
        const g = event as Event & { scale?: number; clientX?: number; clientY?: number };
        if (typeof g.scale !== 'number' || !Number.isFinite(g.scale) || g.scale <= 0) return;
        const rect = vp.getBoundingClientRect();
        const px = typeof g.clientX === 'number' ? g.clientX - rect.left : rect.width / 2;
        const py = typeof g.clientY === 'number' ? g.clientY - rect.top : rect.height / 2;
        const cur = camRef.current;
        const targetScale = clamp(pinchStartScale * g.scale, MIN_SCALE, MAX_SCALE);
        const factor = targetScale / cur.scale;
        zoomAroundPoint(px, py, factor);
      };

      vp.addEventListener('wheel', onWheel, { passive: false });
      vp.addEventListener('gesturestart', onGestureStart);
      vp.addEventListener('gesturechange', onGestureChange);
      return () => {
        vp.removeEventListener('wheel', onWheel);
        vp.removeEventListener('gesturestart', onGestureStart);
        vp.removeEventListener('gesturechange', onGestureChange);
      };
    }, [zoomAroundPoint, scheduleTransform]);

    useEffect(() => () => {
      if (rafRef.current) cancelAnimationFrame(rafRef.current);
    }, []);

    const handlePointerDown = (event: ReactPointerEvent<HTMLDivElement>) => {
      if (!svgRef.current) return;
      if (event.button !== 0 && event.button !== 1) return;
      if ((event.target as HTMLElement)?.closest('button, a, input, textarea, [role="menu"], [role="dialog"]')) {
        return;
      }
      event.preventDefault();
      event.currentTarget.setPointerCapture(event.pointerId);
      const cur = camRef.current;
      dragRef.current = {
        pointerId: event.pointerId,
        startX: event.clientX,
        startY: event.clientY,
        startTx: cur.tx,
        startTy: cur.ty,
      };
      setDragging(true);
    };

    const handlePointerMove = (event: ReactPointerEvent<HTMLDivElement>) => {
      const drag = dragRef.current;
      if (!drag || drag.pointerId !== event.pointerId) return;
      event.preventDefault();
      modeRef.current = 'manual';
      const cur = camRef.current;
      scheduleTransform({
        ...cur,
        tx: drag.startTx + (event.clientX - drag.startX),
        ty: drag.startTy + (event.clientY - drag.startY),
      });
    };

    const endDrag = (event: ReactPointerEvent<HTMLDivElement>) => {
      const drag = dragRef.current;
      if (!drag || drag.pointerId !== event.pointerId) return;
      dragRef.current = null;
      setDragging(false);
      if (event.currentTarget.hasPointerCapture(event.pointerId)) {
        try { event.currentTarget.releasePointerCapture(event.pointerId); } catch { /* ignore */ }
      }
    };

    const svgHtml = useMemo(() => ({ __html: svg }), [svg]);

    return (
      <div
        ref={viewportRef}
        className={`ax-diagram-viewport ${dragging ? 'is-dragging' : ''} ${className}`.trim()}
        role="region"
        aria-label={ariaLabel}
        onPointerDown={handlePointerDown}
        onPointerMove={handlePointerMove}
        onPointerUp={endDrag}
        onPointerCancel={endDrag}
        onLostPointerCapture={endDrag}
        onDragStart={(event) => event.preventDefault()}
        onDoubleClick={(event) => {
          if ((event.target as HTMLElement)?.closest('button, a, input, textarea')) return;
          fit();
        }}
      >
        {svg ? (
          <div
            ref={stageRef}
            className="ax-diagram-stage"
            style={{ width: dims.width, height: dims.height }}
          >
            <div
              className="ax-diagram-paper-frame"
              style={{
                width: dims.width,
                height: dims.height,
                backgroundColor: paperBackground || 'transparent',
              }}
            >
              {isolateShadow ? (
                <div ref={shadowHostRef} className="ax-diagram-svg-host" inert />
              ) : (
                <div className="ax-diagram-svg-host" dangerouslySetInnerHTML={svgHtml} />
              )}
            </div>
          </div>
        ) : (
          children
        )}
      </div>
    );
  },
);
