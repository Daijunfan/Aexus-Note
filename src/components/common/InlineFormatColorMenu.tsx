import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import type { PointerEvent as ReactPointerEvent, ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { ChevronRight } from 'lucide-react';
import { EDITOR_TEXT_COLORS } from '../../styles/colors';
import { isMac, modifierLabel } from './models';
import { useLanguage } from './useLanguage';
import {
  normalizeHexColor,
  recordColorUsage,
  reorderStripColor,
  togglePinColor,
  useSmartColorSwatches,
} from './smartColorPalette';
import type { SmartColorPaletteKind } from './smartColorPalette';
import './inline-context-menu.css';

const PRESET_TEXT_COLOR_VARS = new Map<string, string>([
  ...EDITOR_TEXT_COLORS.filter(preset => preset.lightHex).flatMap(preset => [
    [preset.lightHex!.toUpperCase(), `var(--ax-editor-color-${preset.id}, ${preset.lightHex})`] as [string, string],
    ...(preset.darkHex ? [[preset.darkHex.toUpperCase(), `var(--ax-editor-color-${preset.id}, ${preset.lightHex})`] as [string, string]] : []),
  ]),
  ['#EA580C', 'var(--ax-editor-color-coral, #C2410C)'],
]);

export type InlineFormatAction = 'bold' | 'italic' | 'underline' | 'strike' | 'inlineCode' | 'clearFormatting';

export type ContextMenuEntry =
  | { type: 'separator' }
  | {
    type?: 'item';
    id: string;
    label: string;
    shortcut?: string;
    icon?: ReactNode;
    disabled?: boolean;
    destructive?: boolean;
    onSelect: () => void;
  }
  | {
    type: 'submenu';
    id: string;
    label: string;
    icon?: ReactNode;
    items: ContextMenuEntry[];
  };

export function SmartColorStrip({
  title,
  kind,
  activeHex,
  onPickColor,
  onOpenUniversalPicker,
}: {
  title: string;
  kind: SmartColorPaletteKind;
  activeHex: string | null;
  onPickColor: (hex: string | null) => void;
  onOpenUniversalPicker: (origin: { x: number; y: number }) => void;
}) {
  const t = useLanguage();
  const swatches = useSmartColorSwatches(kind);
  const normalizedActive = normalizeHexColor(activeHex);
  const dotRefs = useRef<(HTMLButtonElement | null)[]>([]);
  const dragRef = useRef<{ hex: string; startX: number; moved: boolean } | null>(null);
  const [draggingHex, setDraggingHex] = useState<string | null>(null);
  const [dropIndex, setDropIndex] = useState<number | null>(null);

  const closestIndex = (clientX: number): number => {
    let best = 0;
    let bestDist = Infinity;
    for (let i = 0; i < swatches.length; i++) {
      const rect = dotRefs.current[i]?.getBoundingClientRect();
      if (!rect) continue;
      const dist = Math.abs(clientX - (rect.left + rect.width / 2));
      if (dist < bestDist) {
        bestDist = dist;
        best = i;
      }
    }
    return best;
  };

  const onDotPointerDown = (event: ReactPointerEvent<HTMLButtonElement>, hex: string) => {
    if (event.button === 2) return;
    event.preventDefault();
    if (event.altKey) {
      togglePinColor(kind, hex);
      return;
    }
    dragRef.current = { hex, startX: event.clientX, moved: false };
    event.currentTarget.setPointerCapture(event.pointerId);
  };

  const onDotPointerMove = (event: ReactPointerEvent<HTMLButtonElement>) => {
    const drag = dragRef.current;
    if (!drag || !event.currentTarget.hasPointerCapture(event.pointerId)) return;
    if (!drag.moved && Math.abs(event.clientX - drag.startX) > 5) {
      drag.moved = true;
      setDraggingHex(drag.hex);
    }
    if (drag.moved) {
      setDropIndex(closestIndex(event.clientX));
    }
  };

  const onDotPointerUp = (event: ReactPointerEvent<HTMLButtonElement>, hex: string, name: string) => {
    const drag = dragRef.current;
    dragRef.current = null;
    if (event.currentTarget.hasPointerCapture(event.pointerId)) {
      event.currentTarget.releasePointerCapture(event.pointerId);
    }
    if (event.button !== 0 || !drag) return;
    if (drag.moved) {
      const target = closestIndex(event.clientX);
      setDraggingHex(null);
      setDropIndex(null);
      reorderStripColor(kind, drag.hex, target);
      return;
    }
    setDraggingHex(null);
    setDropIndex(null);
    recordColorUsage(kind, hex, name);
    onPickColor(hex);
  };

  const onDotPointerCancel = () => {
    dragRef.current = null;
    setDraggingHex(null);
    setDropIndex(null);
  };

  return (
    <div className="ax-color-strip" data-color-kind={kind}>
      <div className="ax-color-strip-header">
        <span className="ax-color-strip-title">{title}</span>
        <span className="ax-color-strip-hint">{t('右键固定 · 拖拽排序', 'Right-click pin · Drag')}</span>
      </div>
      <div className="ax-color-strip-dots" role="group" aria-label={title}>
        <button
          type="button"
          className={'ax-color-dot is-reset' + (normalizedActive === null ? ' is-active' : '')}
          title={t('恢复默认颜色', 'Reset to Default')}
          aria-label={t('恢复默认颜色', 'Reset to Default')}
          aria-pressed={normalizedActive === null}
          onMouseDown={event => event.preventDefault()}
          onClick={() => onPickColor(null)}
        />
        {swatches.map((swatch, index) => {
          const isActive = normalizedActive === swatch.hex;
          const isDragged = draggingHex === swatch.hex;
          const showInsert = draggingHex !== null && dropIndex === index && !isDragged;
          const displayName = swatch.nameZh ? t(swatch.nameZh, swatch.name) : swatch.name;
          const pinHint = swatch.isPinned
            ? t('已固定 · 右键取消固定 · 拖拽排序', 'Pinned · Right-click to unpin · Drag to reorder')
            : t('右键固定 · 拖拽排序', 'Right-click to pin · Drag to reorder');
          return (
            <button
              key={swatch.hex}
              ref={el => { dotRefs.current[index] = el; }}
              type="button"
              className={
                'ax-color-dot'
                + (isActive ? ' is-active' : '')
                + (swatch.isPinned ? ' is-pinned' : '')
                + (isDragged ? ' is-dragging' : '')
                + (showInsert ? ' has-drop-before' : '')
              }
              style={{ backgroundColor: kind === 'textColor' ? (PRESET_TEXT_COLOR_VARS.get(swatch.hex.toUpperCase()) ?? swatch.hex) : swatch.hex }}
              title={`${displayName} (${swatch.hex}) · ${pinHint}`}
              aria-label={displayName}
              aria-pressed={isActive}
              data-hex={swatch.hex}
              onPointerDown={event => onDotPointerDown(event, swatch.hex)}
              onPointerMove={onDotPointerMove}
              onPointerUp={event => onDotPointerUp(event, swatch.hex, swatch.name)}
              onPointerCancel={onDotPointerCancel}
              onKeyDown={event => {
                if (event.key !== 'Enter' && event.key !== ' ') return;
                event.preventDefault();
                recordColorUsage(kind, swatch.hex, swatch.name);
                onPickColor(swatch.hex);
              }}
              onContextMenu={event => {
                event.preventDefault();
                event.stopPropagation();
                togglePinColor(kind, swatch.hex);
              }}
            />
          );
        })}
        <button
          type="button"
          className="ax-color-dot is-rainbow"
          title={t('万能取色器（自选任意颜色并自动记忆）', 'Universal Color Picker (remembers custom colors)')}
          aria-label={t('自定义颜色', 'Custom Color')}
          onMouseDown={event => event.preventDefault()}
          onClick={event => {
            const rect = event.currentTarget.getBoundingClientRect();
            onOpenUniversalPicker({ x: rect.left - 180, y: rect.bottom + 8 });
          }}
        />
      </div>
    </div>
  );
}

function SubmenuPanel({
  parentEl,
  items,
  onClose,
}: {
  parentEl: HTMLElement;
  items: ContextMenuEntry[];
  onClose: () => void;
}) {
  const ref = useRef<HTMLDivElement>(null);
  const hasAnyIcon = items.some(entry => entry.type !== 'separator' && entry.icon);
  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    const anchor = parentEl.getBoundingClientRect();
    const bounds = el.getBoundingClientRect();
    const fitsRight = anchor.right + bounds.width + 6 <= window.innerWidth;
    if (fitsRight) {
      el.style.left = 'calc(100% - 2px)';
      el.style.right = 'auto';
    } else {
      el.style.left = 'auto';
      el.style.right = 'calc(100% - 2px)';
    }
    const overflowBottom = anchor.top - 5 + bounds.height - (window.innerHeight - 8);
    el.style.top = `${overflowBottom > 0 ? -5 - overflowBottom : -5}px`;
  }, [parentEl, items]);
  return (
    <div ref={ref} className="ax-inline-ctx-menu ax-inline-ctx-submenu" role="menu">
      {items.map((entry, idx) => entry.type === 'separator'
        ? <div key={`sep-${idx}`} className="ax-inline-ctx-divider" role="separator" />
        : entry.type === 'submenu' ? null
          : (
            <button
              key={entry.id}
              type="button"
              role="menuitem"
              className={'ax-inline-ctx-row' + (entry.destructive ? ' is-destructive' : '')}
              disabled={entry.disabled}
              onMouseDown={event => event.preventDefault()}
              onClick={() => { onClose(); entry.onSelect(); }}
            >
              {hasAnyIcon && <span className="ax-inline-ctx-icon" aria-hidden="true">{entry.icon}</span>}
              <span className="ax-inline-ctx-label">{entry.label}</span>
              {entry.shortcut && <kbd>{entry.shortcut}</kbd>}
            </button>
          ))}
    </div>
  );
}

export interface InlineFormatColorMenuProps {
  point: { x: number; y: number };
  activeFormats: ReadonlySet<InlineFormatAction>;
  activeTextColor: string | null;
  activeHighlightColor: string | null;
  onFormat: (action: InlineFormatAction) => void;
  onTextColor: (hex: string | null) => void;
  onHighlightColor: (hex: string | null) => void;
  onOpenCustomColor: (kind: SmartColorPaletteKind, origin: { x: number; y: number }) => void;
  items: ContextMenuEntry[];
  onClose: () => void;
}

export function InlineFormatColorMenu({
  point,
  activeFormats,
  activeTextColor,
  activeHighlightColor,
  onFormat,
  onTextColor,
  onHighlightColor,
  onOpenCustomColor,
  items,
  onClose,
}: InlineFormatColorMenuProps) {
  const t = useLanguage();
  const mac = isMac();
  const mod = modifierLabel();
  const strikeKey = mac ? '⇧⌘X' : 'Ctrl+Shift+X';
  const menuRef = useRef<HTMLDivElement>(null);
  const [openSub, setOpenSub] = useState<{ id: string; el: HTMLElement; items: ContextMenuEntry[] } | null>(null);
  const closeTimer = useRef<number | null>(null);

  useLayoutEffect(() => {
    const el = menuRef.current;
    if (!el) return;
    const place = () => {
      const bounds = el.getBoundingClientRect();
      const left = point.x + bounds.width + 8 <= window.innerWidth
        ? Math.max(8, point.x)
        : Math.max(8, window.innerWidth - bounds.width - 8);
      const top = point.y + bounds.height + 8 <= window.innerHeight
        ? Math.max(8, point.y)
        : Math.max(8, window.innerHeight - bounds.height - 8);
      el.style.left = `${left}px`;
      el.style.top = `${top}px`;
    };
    place();
    const observer = new ResizeObserver(place);
    observer.observe(el);
    return () => observer.disconnect();
  }, [point.x, point.y]);

  const onCloseRef = useRef(onClose);
  onCloseRef.current = onClose;

  useEffect(() => {
    const outside = (event: PointerEvent) => {
      if (event.target instanceof Node && !menuRef.current?.contains(event.target)) onCloseRef.current();
    };
    const onKey = (event: KeyboardEvent) => {
      if (event.isComposing || event.keyCode === 229) return;
      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        onCloseRef.current();
      }
    };
    const dismiss = () => onCloseRef.current();
    document.addEventListener('pointerdown', outside, true);
    document.addEventListener('keydown', onKey, true);
    window.addEventListener('resize', dismiss);
    window.addEventListener('blur', dismiss);
    return () => {
      if (closeTimer.current !== null) window.clearTimeout(closeTimer.current);
      document.removeEventListener('pointerdown', outside, true);
      document.removeEventListener('keydown', onKey, true);
      window.removeEventListener('resize', dismiss);
      window.removeEventListener('blur', dismiss);
    };
  }, []);

  const cancelSubClose = () => {
    if (closeTimer.current !== null) {
      window.clearTimeout(closeTimer.current);
      closeTimer.current = null;
    }
  };

  const scheduleSubClose = () => {
    cancelSubClose();
    closeTimer.current = window.setTimeout(() => setOpenSub(null), 130);
  };

  const formatButtons: { action: InlineFormatAction; glyph: string; title: string; className: string }[] = [
    { action: 'bold', glyph: 'B', title: `${t('粗体', 'Bold')} (${mod}B)`, className: 'is-bold' },
    { action: 'italic', glyph: 'I', title: `${t('斜体', 'Italic')} (${mod}I)`, className: 'is-italic' },
    { action: 'underline', glyph: 'U', title: `${t('下划线', 'Underline')} (${mod}U)`, className: 'is-underline' },
    { action: 'strike', glyph: 'S', title: `${t('删除线', 'Strikethrough')} (${strikeKey})`, className: 'is-strike' },
    { action: 'inlineCode', glyph: '</>', title: `${t('行内代码', 'Inline Code')} (${mod}E)`, className: 'is-code' },
    { action: 'clearFormatting', glyph: 'Tx', title: t('清除格式', 'Clear Formatting'), className: 'is-clear' },
  ];

  return createPortal(
    <div
      ref={menuRef}
      className="ax-inline-ctx-menu"
      role="menu"
      aria-label={t('编辑与格式菜单', 'Formatting and Edit Menu')}
      onMouseDown={event => event.preventDefault()}
      onContextMenu={event => event.preventDefault()}
    >
      <div className="ax-inline-format-strip" role="group" aria-label={t('行内格式', 'Inline Formatting')}>
        {formatButtons.map(btn => (
          <button
            key={btn.action}
            type="button"
            className={`ax-inline-format-btn ${btn.className}` + (activeFormats.has(btn.action) ? ' is-active' : '')}
            title={btn.title}
            aria-label={btn.title}
            aria-pressed={btn.action === 'clearFormatting' ? undefined : activeFormats.has(btn.action)}
            onClick={() => { onClose(); onFormat(btn.action); }}
          >
            {btn.glyph}
          </button>
        ))}
      </div>
      <SmartColorStrip
        title={t('文字颜色', 'Text Color')}
        kind="textColor"
        activeHex={activeTextColor}
        onPickColor={hex => { onClose(); onTextColor(hex); }}
        onOpenUniversalPicker={origin => { onClose(); onOpenCustomColor('textColor', origin); }}
      />
      <SmartColorStrip
        title={t('高亮', 'Highlight')}
        kind="highlight"
        activeHex={activeHighlightColor}
        onPickColor={hex => { onClose(); onHighlightColor(hex); }}
        onOpenUniversalPicker={origin => { onClose(); onOpenCustomColor('highlight', origin); }}
      />
      {items.length > 0 && <div className="ax-inline-ctx-divider" role="separator" />}
      {(() => {
        const hasAnyIcon = items.some(entry => entry.type !== 'separator' && entry.icon);
        return items.map((entry, idx) => {
          if (entry.type === 'separator') {
            return <div key={`sep-${idx}`} className="ax-inline-ctx-divider" role="separator" />;
          }
          if (entry.type === 'submenu') {
            const isOpen = openSub?.id === entry.id;
            return (
              <div
                key={entry.id}
                className="ax-inline-ctx-subwrap"
                onMouseEnter={event => {
                  cancelSubClose();
                  setOpenSub({ id: entry.id, el: event.currentTarget, items: entry.items });
                }}
                onMouseLeave={scheduleSubClose}
              >
                <button
                  type="button"
                  role="menuitem"
                  aria-haspopup="menu"
                  aria-expanded={isOpen}
                  className={'ax-inline-ctx-row' + (isOpen ? ' is-hovered' : '')}
                  onClick={event => {
                    cancelSubClose();
                    setOpenSub({ id: entry.id, el: event.currentTarget.parentElement ?? event.currentTarget, items: entry.items });
                  }}
                >
                  {hasAnyIcon && <span className="ax-inline-ctx-icon" aria-hidden="true">{entry.icon}</span>}
                  <span className="ax-inline-ctx-label">{entry.label}</span>
                  <ChevronRight size={13} className="ax-inline-ctx-chevron" aria-hidden="true" />
                </button>
                {isOpen && openSub && (
                  <SubmenuPanel parentEl={openSub.el} items={openSub.items} onClose={onClose} />
                )}
              </div>
            );
          }
          return (
            <button
              key={entry.id}
              type="button"
              role="menuitem"
              className={'ax-inline-ctx-row' + (entry.destructive ? ' is-destructive' : '')}
              disabled={entry.disabled}
              onMouseEnter={scheduleSubClose}
              onClick={() => { onClose(); entry.onSelect(); }}
            >
              {hasAnyIcon && <span className="ax-inline-ctx-icon" aria-hidden="true">{entry.icon}</span>}
              <span className="ax-inline-ctx-label">{entry.label}</span>
              {entry.shortcut && <kbd>{entry.shortcut}</kbd>}
            </button>
          );
        });
      })()}
    </div>,
    document.body,
  );
}
