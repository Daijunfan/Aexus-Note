import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import type { PointerEvent as ReactPointerEvent, RefObject } from 'react';
import { createPortal } from 'react-dom';
import { X } from 'lucide-react';
import { useLanguage } from './useLanguage';
import { getCustomSwatches, normalizeHexColor } from './smartColorPalette';
import type { SmartColorPaletteKind } from './smartColorPalette';
import './inline-context-menu.css';

function hexToHsv(hex: string): [number, number, number] {
  const norm = normalizeHexColor(hex) ?? '#2563EB';
  const r = parseInt(norm.slice(1, 3), 16) / 255;
  const g = parseInt(norm.slice(3, 5), 16) / 255;
  const b = parseInt(norm.slice(5, 7), 16) / 255;
  const max = Math.max(r, g, b), min = Math.min(r, g, b);
  const d = max - min;
  let h = 0;
  if (d > 0) {
    if (max === r) h = ((g - b) / d + (g < b ? 6 : 0)) * 60;
    else if (max === g) h = ((b - r) / d + 2) * 60;
    else h = ((r - g) / d + 4) * 60;
  }
  const s = max === 0 ? 0 : d / max;
  return [h, s, max];
}

function hsvToHex(h: number, s: number, v: number): string {
  const hue = ((h % 360) + 360) % 360;
  const sat = Math.max(0, Math.min(1, s));
  const val = Math.max(0, Math.min(1, v));
  const c = val * sat;
  const x = c * (1 - Math.abs(((hue / 60) % 2) - 1));
  const m = val - c;
  let r = 0, g = 0, b = 0;
  if (hue < 60) [r, g, b] = [c, x, 0];
  else if (hue < 120) [r, g, b] = [x, c, 0];
  else if (hue < 180) [r, g, b] = [0, c, x];
  else if (hue < 240) [r, g, b] = [0, x, c];
  else if (hue < 300) [r, g, b] = [x, 0, c];
  else [r, g, b] = [c, 0, x];
  const byte = (n: number) => Math.round((n + m) * 255).toString(16).padStart(2, '0').toUpperCase();
  return `#${byte(r)}${byte(g)}${byte(b)}`;
}

const QUICK_PALETTE = [
  '#111827', '#6B7280', '#DC2626', '#EA580C', '#D97706', '#16A34A',
  '#0D9488', '#2563EB', '#4F46E5', '#9333EA', '#DB2777', '#FEF08A',
];

export interface UniversalColorPickerProps {
  anchor: { x: number; y: number };
  triggerRef?: RefObject<HTMLElement | null>;
  initialHex?: string | null;
  title?: string;
  kind?: SmartColorPaletteKind;
  onChange: (hex: string) => void;
  onCommit?: (hex: string) => void;
  onReset?: () => void;
  onClose: () => void;
}

export function UniversalColorPicker({
  anchor,
  triggerRef,
  initialHex,
  title,
  kind,
  onChange,
  onCommit,
  onReset,
  onClose,
}: UniversalColorPickerProps) {
  const t = useLanguage();
  const initial = normalizeHexColor(initialHex) ?? (kind === 'highlight' ? '#FEF08A' : '#2563EB');
  const [hsv, setHsv] = useState<[number, number, number]>(() => hexToHsv(initial));
  const [hexDraft, setHexDraft] = useState(initial);
  const panelRef = useRef<HTMLDivElement>(null);
  const fieldRef = useRef<HTMLDivElement>(null);
  const hueRef = useRef<HTMLDivElement>(null);
  const latestHex = useRef(initial);
  const currentHex = hsvToHex(hsv[0], hsv[1], hsv[2]);
  latestHex.current = currentHex;

  useLayoutEffect(() => {
    const el = panelRef.current;
    if (!el) return;
    const rect = el.getBoundingClientRect();
    const left = Math.max(8, Math.min(anchor.x, window.innerWidth - rect.width - 8));
    const top = Math.max(8, Math.min(anchor.y, window.innerHeight - rect.height - 8));
    el.style.left = `${left}px`;
    el.style.top = `${top}px`;
  }, [anchor.x, anchor.y]);

  const onCloseRef = useRef(onClose);
  onCloseRef.current = onClose;

  useEffect(() => {
    const focusable = () => Array.from(panelRef.current?.querySelectorAll<HTMLElement>(
      'input:not([disabled]), button:not([disabled]), [tabindex="0"]',
    ) ?? []).filter(node => node.getClientRects().length);
    const initial = panelRef.current?.querySelector<HTMLElement>('.ax-color-picker-hex') ?? focusable()[0];
    initial?.focus({ preventScroll: true });
    const onPointerDown = (event: PointerEvent) => {
      if (event.target instanceof Node && !panelRef.current?.contains(event.target) && !triggerRef?.current?.contains(event.target)) onCloseRef.current();
    };
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.isComposing || event.keyCode === 229) return;
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        onCloseRef.current();
        triggerRef?.current?.focus({ preventScroll: true });
        return;
      }
      if (event.key === 'Tab') {
        const nodes = focusable();
        if (!nodes.length) { event.preventDefault(); return; }
        const first = nodes[0], last = nodes[nodes.length - 1];
        const active = document.activeElement as HTMLElement | null;
        const inside = !!active && !!panelRef.current?.contains(active);
        if (!inside) { (event.shiftKey ? last : first).focus({ preventScroll: true }); event.preventDefault(); event.stopPropagation(); return; }
        if (event.shiftKey && active === first) { last.focus({ preventScroll: true }); event.preventDefault(); event.stopPropagation(); }
        else if (!event.shiftKey && active === last) { first.focus({ preventScroll: true }); event.preventDefault(); event.stopPropagation(); }
      }
    };
    const onDismiss = () => onCloseRef.current();
    document.addEventListener('pointerdown', onPointerDown, true);
    document.addEventListener('keydown', onKeyDown, true);
    window.addEventListener('resize', onDismiss);
    window.addEventListener('blur', onDismiss);
    return () => {
      document.removeEventListener('pointerdown', onPointerDown, true);
      document.removeEventListener('keydown', onKeyDown, true);
      window.removeEventListener('resize', onDismiss);
      window.removeEventListener('blur', onDismiss);
    };
  }, [triggerRef]);

  const dragFrameRef = useRef<number | null>(null);
  const pendingDragHexRef = useRef<string | null>(null);
  const onChangeRef = useRef(onChange);
  onChangeRef.current = onChange;

  useEffect(() => () => {
    if (dragFrameRef.current !== null) {
      cancelAnimationFrame(dragFrameRef.current);
      dragFrameRef.current = null;
    }
  }, []);

  const flushPendingDragChange = () => {
    if (dragFrameRef.current !== null) {
      cancelAnimationFrame(dragFrameRef.current);
      dragFrameRef.current = null;
    }
    const pending = pendingDragHexRef.current;
    if (pending !== null) {
      pendingDragHexRef.current = null;
      onChangeRef.current(pending);
    }
  };

  const applyHsv = (next: [number, number, number], throttle = false) => {
    setHsv(next);
    const hex = hsvToHex(next[0], next[1], next[2]);
    setHexDraft(hex);
    if (!throttle) {
      if (dragFrameRef.current !== null) {
        cancelAnimationFrame(dragFrameRef.current);
        dragFrameRef.current = null;
      }
      pendingDragHexRef.current = null;
      onChangeRef.current(hex);
      return;
    }
    pendingDragHexRef.current = hex;
    if (dragFrameRef.current === null) {
      dragFrameRef.current = requestAnimationFrame(() => {
        dragFrameRef.current = null;
        const latest = pendingDragHexRef.current;
        if (latest !== null) {
          pendingDragHexRef.current = null;
          onChangeRef.current(latest);
        }
      });
    }
  };

  const updateField = (clientX: number, clientY: number, throttle = false) => {
    const rect = fieldRef.current?.getBoundingClientRect();
    if (!rect || rect.width <= 0 || rect.height <= 0) return;
    const s = Math.max(0, Math.min(1, (clientX - rect.left) / rect.width));
    const v = Math.max(0, Math.min(1, 1 - (clientY - rect.top) / rect.height));
    applyHsv([hsv[0], s, v], throttle);
  };

  const updateHue = (clientX: number, throttle = false) => {
    const rect = hueRef.current?.getBoundingClientRect();
    if (!rect || rect.width <= 0) return;
    const ratio = Math.max(0, Math.min(1, (clientX - rect.left) / rect.width));
    applyHsv([ratio * 359.9, hsv[1], hsv[2]], throttle);
  };

  const startFieldDrag = (event: ReactPointerEvent<HTMLDivElement>) => {
    event.preventDefault();
    event.currentTarget.setPointerCapture(event.pointerId);
    updateField(event.clientX, event.clientY, false);
  };

  const moveFieldDrag = (event: ReactPointerEvent<HTMLDivElement>) => {
    if (!event.currentTarget.hasPointerCapture(event.pointerId)) return;
    updateField(event.clientX, event.clientY, true);
  };

  const startHueDrag = (event: ReactPointerEvent<HTMLDivElement>) => {
    event.preventDefault();
    event.currentTarget.setPointerCapture(event.pointerId);
    updateHue(event.clientX, false);
  };

  const moveHueDrag = (event: ReactPointerEvent<HTMLDivElement>) => {
    if (!event.currentTarget.hasPointerCapture(event.pointerId)) return;
    updateHue(event.clientX, true);
  };

  const endDrag = () => { flushPendingDragChange(); };

  const customRecent = kind ? getCustomSwatches(kind).slice(0, 6) : [];
  const hueHex = hsvToHex(hsv[0], 1, 1);

  return createPortal(
    <div
      ref={panelRef}
      className="ax-color-picker-popover"
      role="dialog"
      aria-label={title ?? t('自定义颜色', 'Custom Color')}
      onMouseDown={event => {
        if (!(event.target instanceof HTMLInputElement)) event.preventDefault();
      }}
      onContextMenu={event => event.preventDefault()}
    >
      <div className="ax-color-picker-header">
        <span>{title ?? t('自定义颜色', 'Custom Color')}</span>
        <button type="button" className="ax-color-picker-close" aria-label={t('关闭', 'Close')} onClick={() => { onClose(); triggerRef?.current?.focus({ preventScroll: true }); }}>
          <X size={13} />
        </button>
      </div>
      <div
        ref={fieldRef}
        className="ax-color-picker-field"
        style={{ backgroundColor: hueHex }}
        onPointerDown={startFieldDrag}
        onPointerMove={moveFieldDrag}
        onPointerUp={endDrag}
        onPointerCancel={endDrag}
      >
        <div className="ax-color-picker-field-white" />
        <div className="ax-color-picker-field-black" />
        <span
          className="ax-color-picker-thumb"
          style={{ left: `${hsv[1] * 100}%`, top: `${(1 - hsv[2]) * 100}%`, backgroundColor: currentHex }}
        />
      </div>
      <div
        ref={hueRef}
        className="ax-color-picker-hue"
        onPointerDown={startHueDrag}
        onPointerMove={moveHueDrag}
        onPointerUp={endDrag}
        onPointerCancel={endDrag}
      >
        <span
          className="ax-color-picker-hue-thumb"
          style={{ left: `${(hsv[0] / 360) * 100}%`, backgroundColor: hueHex }}
        />
      </div>
      <div className="ax-color-picker-presets">
        {QUICK_PALETTE.map(hex => (
          <button
            key={hex}
            type="button"
            className={'ax-color-picker-chip' + (currentHex === hex ? ' is-active' : '')}
            style={{ backgroundColor: hex }}
            aria-label={hex}
            onClick={() => {
              setHsv(hexToHsv(hex));
              setHexDraft(hex);
              onChange(hex);
            }}
          />
        ))}
      </div>
      {customRecent.length > 0 && (
        <div className="ax-color-picker-recent">
          <span>{t('最近自选', 'Recent')}</span>
          <div>
            {customRecent.map(item => (
              <button
                key={item.hex}
                type="button"
                className={'ax-color-picker-chip' + (currentHex === item.hex ? ' is-active' : '')}
                style={{ backgroundColor: item.hex }}
                title={item.hex}
                aria-label={item.hex}
                onClick={() => {
                  setHsv(hexToHsv(item.hex));
                  setHexDraft(item.hex);
                  onChange(item.hex);
                }}
              />
            ))}
          </div>
        </div>
      )}
      <div className="ax-color-picker-footer">
        <span className="ax-color-picker-preview" style={{ backgroundColor: currentHex }} aria-hidden="true" />
        <input
          type="text"
          className="ax-color-picker-hex"
          value={hexDraft}
          spellCheck={false}
          maxLength={7}
          aria-label={t('十六进制色值', 'Hex color')}
          onChange={event => {
            const raw = event.currentTarget.value;
            setHexDraft(raw);
            const parsed = normalizeHexColor(raw);
            if (parsed) {
              setHsv(hexToHsv(parsed));
              onChange(parsed);
            }
          }}
          onKeyDown={event => {
            if (event.nativeEvent.isComposing || event.keyCode === 229) return;
            if (event.key === 'Enter') {
              event.preventDefault();
              const parsed = normalizeHexColor(hexDraft) ?? latestHex.current;
              (onCommit ?? onChange)(parsed);
              onClose();
              triggerRef?.current?.focus({ preventScroll: true });
            }
          }}
        />
        {onReset && (
          <button type="button" className="ax-color-picker-btn" onClick={() => { onReset(); onClose(); triggerRef?.current?.focus({ preventScroll: true }); }}>
            {t('重置', 'Reset')}
          </button>
        )}
        <button
          type="button"
          className="ax-color-picker-btn is-primary"
          onClick={() => { (onCommit ?? onChange)(latestHex.current); onClose(); triggerRef?.current?.focus({ preventScroll: true }); }}
        >
          {t('确定', 'Done')}
        </button>
      </div>
    </div>,
    document.body,
  );
}

export function UniversalColorSwatchButton({
  value,
  title,
  ariaLabel,
  onChange,
  onReset,
  className = 'ax-swatch-rainbow-btn',
  size = 18,
}: {
  value: string;
  title?: string;
  ariaLabel: string;
  onChange: (hex: string) => void;
  onReset?: () => void;
  className?: string;
  size?: number;
}) {
  const [anchor, setAnchor] = useState<{ x: number; y: number } | null>(null);
  const buttonRef = useRef<HTMLButtonElement>(null);
  return <>
    <button
      ref={buttonRef}
      type="button"
      className={className}
      title={title ?? ariaLabel}
      aria-label={ariaLabel}
      style={{ width: size, height: size, backgroundColor: value }}
      onClick={event => {
        event.stopPropagation();
        const rect = event.currentTarget.getBoundingClientRect();
        setAnchor(open => open ? null : { x: rect.left, y: rect.bottom + 6 });
      }}
    />
    {anchor && (
      <UniversalColorPicker
        anchor={anchor}
        triggerRef={buttonRef}
        initialHex={value}
        title={ariaLabel}
        onChange={onChange}
        onReset={onReset}
        onClose={() => setAnchor(null)}
      />
    )}
  </>;
}
