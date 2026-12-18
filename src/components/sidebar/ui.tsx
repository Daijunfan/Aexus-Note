import { useEffect, useId, useLayoutEffect, useRef, useState } from 'react';
import type { CSSProperties, KeyboardEvent, ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { Braces, Check, ChevronRight, Code2, FileCode, Layers, PenTool, Presentation, Sigma, X } from 'lucide-react';
import { primaryModifier } from '../../api/platform';
import { PageBadge } from '../common/PageBadge';
import { isMac as isMacPlatform } from '../common/models';
import { useLanguage } from '../common/useLanguage';
import type { TreeRow } from './model';

export type Labeler = (chinese: string, english: string) => string;
export function useSidebarLabels(): Labeler {
  return useLanguage();
}
export { isMacPlatform, primaryModifier };
export function primaryKey(): string { return isMacPlatform() ? '⌘' : 'Ctrl+'; }
export function FolderSymbol({ className = 'ax-sidebar-row-icon is-folder', filled = false, size }: { className?: string; filled?: boolean; size?: number }) {
  const height = size ? Number((size * 16 / 20).toFixed(2)) : undefined;
  if (filled) {
    return <svg className={className} width={size} height={height} viewBox="0 0 20 16" fill="currentColor" stroke="none" aria-hidden="true">
      <path d="M1.45 4.2C1.45 2.65 2.7 1.4 4.25 1.4H7.12C7.88 1.4 8.6 1.72 9.12 2.28L9.95 3.19C10.14 3.39 10.4 3.51 10.68 3.51H15.75C17.16 3.51 18.33 4.56 18.52 5.92H1.45V4.2Z" />
      <path d="M1.45 6.95H18.55V11.8C18.55 13.35 17.3 14.6 15.75 14.6H4.25C2.7 14.6 1.45 13.35 1.45 11.8V6.95Z" />
    </svg>;
  }
  return <svg className={className} width={size} height={height} viewBox="0 0 20 16" fill="none" stroke="currentColor" strokeWidth="1.45" strokeLinejoin="round" aria-hidden="true">
    <path d="M2.1 4.25C2.1 3.04 3.08 2.05 4.3 2.05H7.15C7.77 2.05 8.36 2.31 8.78 2.77L9.62 3.7C9.86 3.96 10.2 4.11 10.55 4.11H15.7C16.92 4.11 17.9 5.1 17.9 6.31V11.75C17.9 12.96 16.92 13.95 15.7 13.95H4.3C3.08 13.95 2.1 12.96 2.1 11.75V4.25Z" />
    <path d="M2.2 6.35H17.8" strokeWidth="1.2" />
  </svg>;
}
// Matches macOS SF Symbol `folder.badge.plus` across Notes, Pad, and Map with a background-independent cutout mask.
export function FolderBadgePlusSymbol({ className = 'ax-sf-folder-plus', size }: { className?: string; size?: number }) {
  const maskId = useId();
  const height = size ? Number((size * 17.5 / 22.5).toFixed(2)) : undefined;
  return <svg className={className} width={size} height={height} viewBox="0 -0.8 22.5 17.5" fill="none" aria-hidden="true">
    <defs>
      <mask id={maskId}>
        <rect x="0" y="-0.8" width="22.5" height="17.5" fill="white" />
        <circle cx="17.75" cy="5.25" r="4.95" fill="black" />
      </mask>
      <mask id={`${maskId}-p`}>
        <rect x="0" y="-0.8" width="22.5" height="17.5" fill="white" />
        <path d="M17.75 3.15V7.35M15.65 5.25H19.85" stroke="black" strokeWidth="1.45" strokeLinecap="round" />
      </mask>
    </defs>
    <g mask={`url(#${maskId})`} stroke="currentColor" strokeLinejoin="round">
      <path d="M1.85 4.85C1.85 3.61 2.86 2.6 4.1 2.6H6.95C7.58 2.6 8.17 2.87 8.59 3.33L9.44 4.27C9.68 4.54 10.02 4.69 10.38 4.69H15.55C16.79 4.69 17.8 5.7 17.8 6.94V12.55C17.8 13.79 16.79 14.8 15.55 14.8H4.1C2.86 14.8 1.85 13.79 1.85 12.55V4.85Z" strokeWidth="1.48" />
      <path d="M1.95 7H17.7" strokeWidth="1.22" />
    </g>
    <circle cx="17.75" cy="5.25" r="3.95" fill="currentColor" mask={`url(#${maskId}-p)`} />
  </svg>;
}
// Matches macOS SF Symbol `flowchart` shared by ActivityRail and Pad sidebar rows/menus.
export function PadFlowchartSymbol({ className = 'ax-sf-flowchart', size, strokeWidth = 1.32 }: { className?: string; size?: number; strokeWidth?: number }) {
  return <svg className={className} width={size} height={size} viewBox="0 0 20 20" fill="none" stroke="currentColor" strokeWidth={strokeWidth} strokeLinejoin="round" strokeLinecap="round" aria-hidden="true" focusable="false">
    <rect x="1.8" y="1.55" width="16.4" height="4.65" rx="1.15" />
    <rect x="1.8" y="9.05" width="16.4" height="4.65" rx="1.15" />
    <path d="M10 6.2V9.05M10 13.7V16.65" />
    <path fill="currentColor" stroke="currentColor" strokeWidth=".65" d="M8.1 16.4h3.8L10 18.85Z" />
  </svg>;
}
export function CodeDiagramSymbol({ className = 'ax-sf-flowchart', size, strokeWidth = 1.45 }: { className?: string; size?: number; strokeWidth?: number }) {
  return <svg className={className} width={size} height={size} viewBox="0 0 20 20" fill="none" stroke="currentColor" strokeWidth={strokeWidth} strokeLinejoin="round" strokeLinecap="round" aria-hidden="true" focusable="false">
    <rect x="2.1" y="2.4" width="15.8" height="15.2" rx="2.6" />
    <path d="M7.6 7.4L5.1 10l2.5 2.6M12.4 7.4l2.5 2.6-2.5 2.6M10.7 6.8l-1.4 6.4" />
  </svg>;
}
// Matches macOS SF Symbol `square.and.arrow.down` used in the Pad sidebar header.
export function SquareAndArrowDownSymbol({ className = 'ax-sf-import', size, strokeWidth = 1.48 }: { className?: string; size?: number; strokeWidth?: number }) {
  const height = size ? Number((size * 19 / 16.5).toFixed(2)) : undefined;
  return <svg className={className} width={size} height={height} viewBox="0 0 16.5 19" fill="none" stroke="currentColor" strokeWidth={strokeWidth} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M5.4 6.55H3.9A2.3 2.3 0 0 0 1.6 8.85V15.2A2.3 2.3 0 0 0 3.9 17.5H12.6A2.3 2.3 0 0 0 14.9 15.2V8.85A2.3 2.3 0 0 0 12.6 6.55H11.1" />
    <path d="M8.25 1.55V12.1M5.25 9.15L8.25 12.2L11.25 9.15" />
  </svg>;
}
// Matches macOS SF Symbol `ellipsis` (crisp uniform horizontal dots) for sidebar headers.
export function EllipsisSymbol({ className = 'ax-sf-ellipsis', size }: { className?: string; size?: number }) {
  return <svg className={className} width={size} height={size} viewBox="0 0 18 18" fill="currentColor" stroke="none" aria-hidden="true">
    <circle cx="3.35" cy="9" r="1.42" />
    <circle cx="9" cy="9" r="1.42" />
    <circle cx="14.65" cy="9" r="1.42" />
  </svg>;
}
// Matches macOS SF Symbol `doc.richtext` for Inspector Block Page button and page icons.
export function DocRichtextSymbol({ className, size = 12 }: { className?: string; size?: number }) {
  return <svg className={className} width={size} height={Number((size * 18 / 15).toFixed(2))} viewBox="0 0 15 18" fill="none" stroke="currentColor" aria-hidden="true">
    <rect x="1.5" y="1.4" width="12" height="15.2" rx="2.1" strokeWidth="1.45" />
    <path d="M4.2 5.1H6.6M4.2 7.3H6.6" strokeWidth="1.2" strokeLinecap="round" />
    <rect x="8.2" y="4.5" width="2.9" height="3.3" rx="0.5" strokeWidth="1.05" />
    <path d="M4.2 10.6H10.9M4.2 13.1H8.8" strokeWidth="1.2" strokeLinecap="round" />
  </svg>;
}
export function NoteTextSymbol({ className = 'ax-sidebar-row-icon is-note', size }: { className?: string; size?: number }) {
  return <svg className={className} width={size} height={size ? Math.round(size * 16 / 18) : undefined} viewBox="0 0 18 16" fill="none" stroke="currentColor" aria-hidden="true">
    <rect x="1.55" y="1.75" width="14.9" height="12.5" rx="2.1" strokeWidth="1.42" />
    <path d="M1.85 3.6C1.85 2.66 2.61 1.9 3.55 1.9H14.45C15.39 1.9 16.15 2.66 16.15 3.6V5.15H1.85V3.6Z" fill="currentColor" stroke="none" />
    <path d="M4.25 7.75H13.75M4.25 9.95H13.75M4.25 12.1H9.8" strokeWidth="1.2" strokeLinecap="round" />
  </svg>;
}
export function DocTextSymbol({ className = 'ax-sidebar-row-icon is-doc', size }: { className?: string; size?: number }) {
  return <svg className={className} width={size} height={size ? Math.round(size * 18 / 16) : undefined} viewBox="0 0 16 18" fill="none" stroke="currentColor" aria-hidden="true">
    <path d="M4.15 1.65H9.55L13.5 5.6V14.35C13.5 15.45 12.6 16.35 11.5 16.35H4.15C3.05 16.35 2.15 15.45 2.15 14.35V3.65C2.15 2.55 3.05 1.65 4.15 1.65Z" strokeWidth="1.4" strokeLinejoin="round" />
    <path d="M9.4 1.75V4.65C9.4 5.26 9.89 5.75 10.5 5.75H13.4" strokeWidth="1.28" strokeLinecap="round" strokeLinejoin="round" />
    <path d="M4.85 8.9H10.8M4.85 11.25H10.8M4.85 13.6H8.3" strokeWidth="1.18" strokeLinecap="round" />
  </svg>;
}
function LockDocSymbol({ className = 'ax-sidebar-row-icon is-doc is-note' }: { className?: string }) {
  return <svg className={className} viewBox="0 0 16 18" fill="none" stroke="currentColor" aria-hidden="true">
    <path d="M4.15 1.65H9.55L13.5 5.6V14.35C13.5 15.45 12.6 16.35 11.5 16.35H4.15C3.05 16.35 2.15 15.45 2.15 14.35V3.65C2.15 2.55 3.05 1.65 4.15 1.65Z" strokeWidth="1.4" strokeLinejoin="round" />
    <path d="M9.4 1.75V4.65C9.4 5.26 9.89 5.75 10.5 5.75H13.4" strokeWidth="1.25" strokeLinecap="round" strokeLinejoin="round" />
    <rect x="5.2" y="10.2" width="5.2" height="3.9" rx="0.9" fill="currentColor" stroke="none" />
    <path d="M6.25 10.2V9.1C6.25 8.24 6.94 7.55 7.8 7.55C8.66 7.55 9.35 8.24 9.35 9.1V10.2" strokeWidth="1.2" strokeLinecap="round" />
  </svg>;
}
export function DisclosureChevronSymbol({ expanded }: { expanded: boolean }) {
  return <svg className={'ax-tree-chevron-icon' + (expanded ? ' is-expanded' : '')} viewBox="0 0 8 12" fill="none" stroke="currentColor" strokeWidth="1.85" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M1.85 1.85L6.05 6L1.85 10.15" />
  </svg>;
}
export function SidebarLeftSymbol({ size = 16.5, strokeWidth = 1.55 }: { size?: number; strokeWidth?: number }) {
  const dashWidth = Math.max(1.1, strokeWidth - 0.18);
  return <svg width={+(size * 1.15).toFixed(2)} height={+(size * 0.92).toFixed(2)} viewBox="0 0 20 16" fill="none" stroke="currentColor" strokeLinejoin="round" aria-hidden="true">
    <rect x="1.5" y="1.75" width="17" height="12.5" rx="2.75" strokeWidth={strokeWidth} />
    <line x1="7.25" y1="2.1" x2="7.25" y2="13.9" strokeWidth={dashWidth} />
    <path d="M3.45 5.15H5.25M3.45 8H5.25M3.45 10.85H5.25" strokeWidth={dashWidth} strokeLinecap="round" />
  </svg>;
}
export function ArrowTriangleBranchSymbol({ size = 12, strokeWidth = 1.38 }: { size?: number; strokeWidth?: number }) {
  return <svg width={size} height={size} viewBox="0 0 14 14" fill="none" stroke="currentColor" strokeWidth={strokeWidth} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M7 12.1V7.35" />
    <path d="M7 7.55C7 5.8 5.25 4.95 3.35 2.75" />
    <path d="M7 7.55C7 5.8 8.75 4.95 10.65 2.75" />
    <path d="M2.55 5.05L3.2 2.45L5.7 3.15" />
    <path d="M8.3 3.15L10.8 2.45L11.45 5.05" />
  </svg>;
}
export function HandRaisedSymbol({ size = 15, strokeWidth = 1.55 }: { size?: number; strokeWidth?: number }) {
  return <svg width={size} height={size} viewBox="0 0 18 18" fill="none" stroke="currentColor" strokeWidth={strokeWidth} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M6.3 9.2V4.15A1.05 1.05 0 0 1 8.4 4.15V8.35" />
    <path d="M8.4 8.35V3.05A1.05 1.05 0 0 1 10.5 3.05V8.35" />
    <path d="M10.5 8.35V4.05A1.05 1.05 0 0 1 12.6 4.05V9.1" />
    <path d="M12.6 8.85V5.75A1 1 0 0 1 14.6 5.75V10.65C14.6 13.7 12.45 15.85 9.35 15.85C6.55 15.85 4.65 14.1 3.7 11.45L2.95 9.25A1.05 1.05 0 0 1 4.88 8.42L6.3 10.55" />
  </svg>;
}
export function CurvedConnectorSymbol({ size = 15, strokeWidth = 1.55 }: { size?: number; strokeWidth?: number }) {
  return <svg width={size} height={size} viewBox="0 0 18 18" fill="none" stroke="currentColor" strokeWidth={strokeWidth} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <circle cx="4.5" cy="4.25" r="2.05" />
    <circle cx="13.5" cy="13.75" r="2.05" />
    <path d="M4.5 6.3C4.5 10.65 13.5 7.35 13.5 11.7" />
  </svg>;
}
export function PaintbrushPointedSymbol({ size = 14.5, strokeWidth = 1.5 }: { size?: number; strokeWidth?: number }) {
  return <svg width={size} height={size} viewBox="0 0 18 18" fill="none" stroke="currentColor" strokeWidth={strokeWidth} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M15.45 2.55C14.78 1.88 13.68 1.98 12.92 2.74L7.72 8.48L9.52 10.28L15.26 5.08C16.02 4.32 16.12 3.22 15.45 2.55Z" />
    <path d="M7.72 8.48L6.52 9.68L8.32 11.48L9.52 10.28" />
    <path d="M6.52 9.68C5.25 9.6 4.18 10.42 3.85 11.7C3.58 12.74 3.35 14.08 2.15 14.9C3.48 15.62 5.45 15.65 6.82 14.68C7.9 13.9 8.42 12.74 8.32 11.48" />
  </svg>;
}
export function RowIcon({ row }: { row: Pick<TreeRow, 'kind' | 'icon' | 'isLocked'> }) {
  const trimmed = row.icon.trim();
  const isNote = row.kind === 'notes';
  let glyph: ReactNode;
  if (row.isLocked) {
    glyph = <LockDocSymbol className={isNote ? 'ax-sidebar-row-icon is-doc is-note' : 'ax-sidebar-row-icon is-doc'} />;
  } else if (trimmed && /[^\x00-\x7F]/.test(trimmed) && !trimmed.includes('.')) {
    glyph = <span className="ax-sidebar-page-icon" aria-hidden="true">{trimmed}</span>;
  } else if (row.kind === 'folder') {
    glyph = <FolderSymbol />;
  } else if (isNote) {
    glyph = <NoteTextSymbol />;
  } else if (trimmed === 'square.stack.3d.up') {
    glyph = <Layers className="ax-sidebar-row-icon is-symbol" strokeWidth={1.6} aria-hidden="true" />;
  } else if (trimmed === 'studio.html') {
    glyph = <Code2 className="ax-sidebar-row-icon is-symbol" strokeWidth={1.65} aria-hidden="true" />;
  } else if (trimmed === 'studio.markdown') {
    glyph = <FileCode className="ax-sidebar-row-icon is-symbol" strokeWidth={1.6} aria-hidden="true" />;
  } else if (trimmed === 'studio.svg') {
    glyph = <PenTool className="ax-sidebar-row-icon is-symbol" strokeWidth={1.6} aria-hidden="true" />;
  } else if (trimmed === 'studio.latex') {
    glyph = <Sigma className="ax-sidebar-row-icon is-symbol" strokeWidth={1.65} aria-hidden="true" />;
  } else if (trimmed === 'studio.slides') {
    glyph = <Presentation className="ax-sidebar-row-icon is-symbol" strokeWidth={1.6} aria-hidden="true" />;
  } else if (trimmed === 'studio.data') {
    glyph = <Braces className="ax-sidebar-row-icon is-symbol" strokeWidth={1.65} aria-hidden="true" />;
  } else if (trimmed === 'doc.richtext') {
    glyph = <DocRichtextSymbol className="ax-sidebar-row-icon is-doc" />;
  } else if (trimmed && !['doc', 'doc.text', 'note.text'].includes(trimmed)) {
    glyph = <span className="ax-sidebar-row-icon is-symbol" aria-hidden="true"><PageBadge icon={trimmed} size={14} /></span>;
  } else {
    glyph = <DocTextSymbol />;
  }
  return <span className="ax-sidebar-row-icon-box" aria-hidden="true">{glyph}</span>;
}
export interface MenuAnchor {
  left: number; top: number; bottom: number; right?: number;
  trigger?: HTMLElement; initialFocus?: 'first' | 'last' | 'pointer';
}
export function anchorAt(element: HTMLElement, side = false): MenuAnchor {
  const rect = element.getBoundingClientRect();
  return { left: side ? rect.right + 4 : rect.left, top: rect.top, bottom: side ? rect.top : rect.bottom + 4, right: side ? rect.left - 4 : undefined, trigger: element };
}
export type SidebarMenuItem =
  | { type: 'separator' }
  | { type: 'label'; label: string }
  | {
      type?: 'item';
      label: string;
      icon?: ReactNode;
      shortcut?: string;
      selected?: boolean;
      destructive?: boolean;
      disabled?: boolean;
      onSelect?: () => void;
      children?: SidebarMenuItem[];
      submenuWidth?: number;
    };

function SidebarMenuPanel({
  anchor,
  items,
  onCloseAll,
  onCloseSelf,
  width = 244,
  railLabel,
  depth = 0,
  panelsRef,
  onPointerEnterPanel,
}: {
  anchor: MenuAnchor;
  items: SidebarMenuItem[];
  onCloseAll: () => void;
  onCloseSelf: () => void;
  width?: number;
  railLabel?: string;
  depth?: number;
  panelsRef: React.MutableRefObject<Set<HTMLElement>>;
  onPointerEnterPanel?: () => void;
}) {
  const menuRef = useRef<HTMLDivElement>(null);
  const [openSub, setOpenSub] = useState<{ index: number; anchor: MenuAnchor; width: number; trigger: HTMLButtonElement; flippedLeft: boolean } | null>(null);
  const [hasMoreBelow, setHasMoreBelow] = useState(false);
  const openTimerRef = useRef<number | null>(null);
  const closeTimerRef = useRef<number | null>(null);

  const clearTimers = () => {
    if (openTimerRef.current !== null) { window.clearTimeout(openTimerRef.current); openTimerRef.current = null; }
    if (closeTimerRef.current !== null) { window.clearTimeout(closeTimerRef.current); closeTimerRef.current = null; }
  };
  useEffect(() => () => clearTimers(), []);

  const syncScrollCue = () => {
    const el = menuRef.current;
    if (!el) return;
    setHasMoreBelow(el.scrollHeight - el.clientHeight - el.scrollTop > 4);
  };

  const closeSubmenu = () => {
    setOpenSub(null);
    requestAnimationFrame(() => {
      const menu = menuRef.current;
      if (!menu || !menu.isConnected) return;
      const active = document.activeElement;
      if (!active || active === document.body || !menu.contains(active)) {
        const insideAnyPanel = Array.from(panelsRef.current).some(panel => panel.contains(active));
        if (!insideAnyPanel) menu.focus({ preventScroll: true });
      }
    });
  };

  const onCloseAllRef = useRef(onCloseAll);
  onCloseAllRef.current = onCloseAll;

  useLayoutEffect(() => {
    const menu = menuRef.current;
    if (!menu) return;
    panelsRef.current.add(menu);
    const place = () => {
      const vw = window.innerWidth, vh = window.innerHeight;
      const availableBelow = Math.max(0, vh - anchor.bottom - 8);
      const availableAbove = Math.max(0, anchor.top - 12);
      const placeBelow = depth === 0 && !railLabel && (availableBelow >= 260 || availableBelow >= availableAbove);
      const maxH = depth > 0
        ? Math.max(180, Math.min(460, vh - 24))
        : railLabel
          ? Math.max(200, vh - 16)
          : placeBelow
            ? Math.max(160, availableBelow)
            : Math.max(160, availableAbove);
      menu.style.maxHeight = maxH + 'px';
      const bounds = menu.getBoundingClientRect();
      const width = Math.max(menu.offsetWidth, bounds.width);
      const height = Math.max(menu.offsetHeight, bounds.height);
      const renderedH = Math.min(height, maxH);
      const shouldFlipLeft = anchor.right !== undefined
        && anchor.left + width > vw - 8
        && anchor.right - width >= 8;
      let preferredLeft = shouldFlipLeft ? anchor.right! - width : anchor.left;
      if (depth > 0 && shouldFlipLeft && preferredLeft < 8) {
        preferredLeft = Math.max(8, vw - width - 8);
      }
      let preferredTop: number;
      if (depth > 0) {
        preferredTop = anchor.top;
      } else if (railLabel) {
        preferredTop = anchor.bottom;
      } else if (placeBelow) {
        preferredTop = anchor.bottom;
      } else {
        preferredTop = anchor.top - renderedH - 4;
      }
      const bottomMargin = depth > 0 ? 12 : 8;
      menu.style.left = Math.max(8, Math.min(preferredLeft, vw - width - 8)) + 'px';
      menu.style.top = Math.max(8, Math.min(preferredTop, vh - renderedH - bottomMargin)) + 'px';
      syncScrollCue();
    };
    place();
    const observer = new ResizeObserver(place);
    observer.observe(menu);
    return () => {
      observer.disconnect();
      panelsRef.current.delete(menu);
    };
  }, [anchor, railLabel, depth, panelsRef]);

  useEffect(() => {
    const menu = menuRef.current;
    if (!menu) return;
    if (depth === 0) {
      const before = anchor.trigger ?? (document.activeElement instanceof HTMLElement ? document.activeElement : null);
      const buttons = menu.querySelectorAll<HTMLButtonElement>(':scope > button:not(:disabled)');
      if (anchor.initialFocus === 'pointer') menu.focus({ preventScroll: true });
      else if (buttons.length) buttons[anchor.initialFocus === 'last' ? buttons.length - 1 : 0]?.focus();
      const outside = (event: Event) => {
        if (!(event.target instanceof Node)) return;
        for (const panel of panelsRef.current) {
          if (panel.contains(event.target)) return;
        }
        if (anchor.trigger?.contains(event.target)) return;
        onCloseAllRef.current();
      };
      const onExternalScroll = (event: Event) => {
        if (event.target instanceof Node) {
          for (const panel of panelsRef.current) {
            if (panel === event.target || panel.contains(event.target)) return;
          }
        }
        onCloseAllRef.current();
      };
      const resize = () => onCloseAllRef.current();
      document.addEventListener('pointerdown', outside, true);
      document.addEventListener('focusin', outside, true);
      document.addEventListener('scroll', onExternalScroll, true);
      window.addEventListener('resize', resize);
      window.addEventListener('blur', resize);
      return () => {
        const activeInPanels = Array.from(panelsRef.current).some(panel => panel.contains(document.activeElement));
        document.removeEventListener('pointerdown', outside, true);
        document.removeEventListener('focusin', outside, true);
        document.removeEventListener('scroll', onExternalScroll, true);
        window.removeEventListener('resize', resize);
        window.removeEventListener('blur', resize);
        if (before?.isConnected && (document.activeElement === document.body || menu.contains(document.activeElement) || activeInPanels)) {
          before.focus({ preventScroll: true });
        }
      };
    }
    if (anchor.initialFocus === 'first') {
      const firstBtn = menu.querySelector<HTMLButtonElement>(':scope > button:not(:disabled)');
      firstBtn?.focus({ preventScroll: true });
    }
  }, [anchor, depth, panelsRef]);

  const openSubmenuFor = (index: number, button: HTMLButtonElement, submenuWidth: number, focusFirst = false) => {
    const rect = button.getBoundingClientRect();
    const clampedW = Math.min(submenuWidth, window.innerWidth - 16);
    const flippedLeft = rect.right + 2 + clampedW > window.innerWidth - 8 && rect.left - 2 - clampedW >= 8;
    const subAnchor: MenuAnchor = {
      left: rect.right + 2,
      right: rect.left - 2,
      top: rect.top - 5,
      bottom: rect.top - 5,
      trigger: button,
      initialFocus: focusFirst ? 'first' : 'pointer',
    };
    setOpenSub({ index, anchor: subAnchor, width: submenuWidth, trigger: button, flippedLeft });
  };

  const onKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.nativeEvent.isComposing || event.keyCode === 229) return;
    if (event.key === 'Tab') { event.preventDefault(); event.stopPropagation(); onCloseAll(); return; }
    if (event.key === 'Escape') {
      event.preventDefault();
      event.stopPropagation();
      if (depth > 0) {
        onCloseSelf();
        anchor.trigger?.focus({ preventScroll: true });
      } else {
        onCloseAll();
      }
      return;
    }
    if (event.key === 'ArrowLeft' && depth > 0) {
      event.preventDefault();
      event.stopPropagation();
      onCloseSelf();
      anchor.trigger?.focus({ preventScroll: true });
      return;
    }
    if (event.key === 'ArrowRight') {
      const active = document.activeElement as HTMLButtonElement | null;
      const itemIndex = active?.dataset.menuItemIndex ? Number(active.dataset.menuItemIndex) : -1;
      const targetItem = itemIndex >= 0 ? items[itemIndex] : undefined;
      if (targetItem && targetItem.type !== 'separator' && targetItem.type !== 'label' && targetItem.children?.length && active) {
        event.preventDefault();
        event.stopPropagation();
        clearTimers();
        openSubmenuFor(itemIndex, active, targetItem.submenuWidth ?? 226, true);
      }
      return;
    }
    if (!['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(event.key)) return;
    const buttons = Array.from(menuRef.current?.querySelectorAll<HTMLButtonElement>(':scope > button:not(:disabled)') ?? []);
    if (buttons.length === 0) return;
    event.preventDefault();
    event.stopPropagation();
    if (openSub) { clearTimers(); setOpenSub(null); }
    const index = buttons.indexOf(document.activeElement as HTMLButtonElement);
    const next = event.key === 'Home' ? 0 : event.key === 'End' ? buttons.length - 1
      : event.key === 'ArrowDown' ? (index + 1) % buttons.length : index <= 0 ? buttons.length - 1 : index - 1;
    buttons[next]?.focus();
  };

  const style: CSSProperties = {
    width: Math.max(0, Math.min(width, window.innerWidth - 16)),
    maxHeight: Math.max(240, window.innerHeight - 16),
    zIndex: `calc(var(--z-popover, 1500) + ${depth})`,
  };

  const liveSubItem = openSub ? items[openSub.index] : undefined;
  const liveSubItems = liveSubItem && liveSubItem.type !== 'separator' && liveSubItem.type !== 'label' ? liveSubItem.children : undefined;

  return <>
    {createPortal(
      <div
        ref={menuRef}
        className={'ax-sidebar-menu' + (railLabel ? ' ax-rail-menu' : '') + (depth > 0 ? ' ax-sidebar-submenu' : '')}
        data-has-more-below={hasMoreBelow || undefined}
        role="menu"
        aria-label={railLabel}
        tabIndex={-1}
        style={style}
        onKeyDown={onKeyDown}
        onScroll={() => {
          syncScrollCue();
          if (openSub) { clearTimers(); closeSubmenu(); }
        }}
        onPointerEnter={() => {
          clearTimers();
          onPointerEnterPanel?.();
        }}
      >
        {items.map((item, index) => {
          if (item.type === 'separator') {
            return <div className="ax-sidebar-menu-divider" role="separator" key={index} />;
          }
          if (item.type === 'label') {
            return <div className="ax-sidebar-menu-label" key={index}>{item.label}</div>;
          }
          const hasSub = Boolean(item.children && item.children.length > 0);
          const isSubOpen = hasSub && openSub?.index === index;
          const isSubFlipped = isSubOpen && openSub?.flippedLeft;
          const classes = [
            item.destructive ? 'is-destructive' : '',
            hasSub ? 'has-submenu' : '',
            isSubOpen ? 'is-submenu-open' : '',
            isSubFlipped ? 'is-submenu-flipped' : '',
          ].filter(Boolean).join(' ') || undefined;
          return (
            <button
              type="button"
              key={index}
              data-menu-item-index={index}
              role={item.selected === undefined ? 'menuitem' : 'menuitemcheckbox'}
              aria-checked={item.selected}
              aria-haspopup={hasSub ? 'menu' : undefined}
              aria-expanded={hasSub ? isSubOpen : undefined}
              className={classes}
              disabled={item.disabled}
              onPointerEnter={event => {
                if (item.disabled) return;
                clearTimers();
                if (hasSub && item.children) {
                  const target = event.currentTarget;
                  if (openSub && openSub.index !== index) {
                    openTimerRef.current = window.setTimeout(() => {
                      openSubmenuFor(index, target, item.submenuWidth ?? 226, false);
                    }, 45);
                  } else {
                    openSubmenuFor(index, target, item.submenuWidth ?? 226, false);
                  }
                } else if (openSub) {
                  closeTimerRef.current = window.setTimeout(() => {
                    closeSubmenu();
                  }, 140);
                }
              }}
              onClick={event => {
                if (hasSub && item.children) {
                  event.stopPropagation();
                  clearTimers();
                  openSubmenuFor(index, event.currentTarget, item.submenuWidth ?? 226, event.detail === 0);
                  return;
                }
                onCloseAll();
                item.onSelect?.();
              }}
            >
              <span className="ax-sidebar-menu-icon">{item.icon}</span>
              <span className="ax-sidebar-menu-title">{item.label}</span>
              {item.shortcut && <kbd>{item.shortcut}</kbd>}
              {item.selected && <Check className="ax-sidebar-menu-check" size={railLabel ? 11 : 13} strokeWidth={railLabel ? 3 : 2} aria-hidden="true" />}
              {hasSub && <ChevronRight className="ax-sidebar-menu-chevron" size={13} strokeWidth={2} aria-hidden="true" />}
            </button>
          );
        })}
      </div>,
      document.body,
    )}
    {openSub && liveSubItems && liveSubItems.length > 0 && (
      <SidebarMenuPanel
        key={openSub.index}
        anchor={openSub.anchor}
        items={liveSubItems}
        onCloseAll={onCloseAll}
        onCloseSelf={() => setOpenSub(null)}
        width={openSub.width}
        depth={depth + 1}
        panelsRef={panelsRef}
        onPointerEnterPanel={() => {
          clearTimers();
          onPointerEnterPanel?.();
        }}
      />
    )}
  </>;
}

export function SidebarMenu({ anchor, items, onClose, width = 244, railLabel }: {
  anchor: MenuAnchor; items: SidebarMenuItem[]; onClose: () => void; width?: number; railLabel?: string;
}) {
  const panelsRef = useRef<Set<HTMLElement>>(new Set());
  return (
    <SidebarMenuPanel
      anchor={anchor}
      items={items}
      onCloseAll={onClose}
      onCloseSelf={onClose}
      width={width}
      railLabel={railLabel}
      depth={0}
      panelsRef={panelsRef}
    />
  );
}
export interface TextDialogState { title: string; initialValue: string; description?: string; submitLabel: string; onSubmit: (value: string) => Promise<void> }
export function SidebarTextDialog({ state, onClose, onError }: { state: TextDialogState; onClose: () => void; onError: (message: string) => void }) {
  const l = useSidebarLabels();
  const [value, setValue] = useState(state.initialValue);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const dialogRef = useRef<HTMLFormElement>(null);
  useEffect(() => {
    const before = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    inputRef.current?.focus(); inputRef.current?.select();
    return () => { if (before?.isConnected) before.focus({ preventScroll: true }); };
  }, []);
  const keyboard = (event: KeyboardEvent<HTMLFormElement>) => {
    if (event.nativeEvent.isComposing || event.keyCode === 229) {
      if (event.key === 'Enter') event.preventDefault();
      return;
    }
    if (event.key === 'Escape' && !busy) { event.preventDefault(); onClose(); }
    if (event.key === 'Tab') {
      const controls = Array.from(dialogRef.current?.querySelectorAll<HTMLElement>('input:not(:disabled), button:not(:disabled)') ?? []);
      if (!controls.length) return;
      const first = controls[0], last = controls[controls.length - 1];
      const inside = document.activeElement instanceof HTMLElement && controls.includes(document.activeElement);
      if (!inside) { event.preventDefault(); (event.shiftKey ? last : first)?.focus(); }
      else if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last?.focus(); }
      else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first?.focus(); }
    }
  };
  return createPortal(<div className="ax-sidebar-dialog-backdrop" onPointerDown={event => { if (event.target === event.currentTarget && !busy) onClose(); }}>
    <form ref={dialogRef} className="ax-sidebar-dialog" role="dialog" aria-modal="true" data-workspace-focus="dialog" aria-label={state.title} onKeyDown={keyboard}
      onSubmit={event => { event.preventDefault(); if (!value.trim() || busy) return; setBusy(true);
        void state.onSubmit(value.trim()).then(onClose).catch(reason => { const message = reason instanceof Error ? reason.message : String(reason); setError(message); onError(message); setBusy(false); }); }}>
      <header><h2>{state.title}</h2><button type="button" className="ax-sidebar-icon-button" onClick={onClose} disabled={busy} aria-label={l('关闭', 'Close')}><X size={15} /></button></header>
      {state.description && <p>{state.description}</p>}
      {error && <p className="ax-sidebar-error" role="alert">{error}</p>}
      <input ref={inputRef} value={value} onChange={event => setValue(event.currentTarget.value)} disabled={busy} aria-label={state.title} />
      <footer><button type="button" onClick={onClose} disabled={busy}>{l('取消', 'Cancel')}</button><button type="submit" className="is-primary" disabled={busy || !value.trim()}>{state.submitLabel}</button></footer>
    </form>
  </div>, document.body);
}

export function SidebarConfirmDialog({ title, description, confirmLabel, onConfirm, onClose }: { title: string; description: string; confirmLabel: string; onConfirm: () => Promise<void>; onClose: () => void }) {
  const l = useSidebarLabels();
  const cancelRef = useRef<HTMLButtonElement>(null);
  const confirmRef = useRef<HTMLButtonElement>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    const before = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    cancelRef.current?.focus();
    return () => { if (before?.isConnected) before.focus({ preventScroll: true }); };
  }, []);
  return createPortal(<div className="ax-sidebar-dialog-backdrop"><section className="ax-sidebar-dialog" role="alertdialog" aria-modal="true" data-workspace-focus="dialog" aria-label={title}
    onKeyDown={event => { if (event.nativeEvent.isComposing || event.keyCode === 229) return;
      if (event.key === 'Escape' && !busy) { event.preventDefault(); onClose(); }
      if (event.key === 'Tab') { event.preventDefault(); if (document.activeElement === cancelRef.current) confirmRef.current?.focus(); else cancelRef.current?.focus(); } }}>
    <h2>{title}</h2><p>{description}</p>{error && <p className="ax-sidebar-error" role="alert">{error}</p>}
    <footer><button ref={cancelRef} type="button" disabled={busy} onClick={onClose}>{l('取消', 'Cancel')}</button><button ref={confirmRef} type="button" disabled={busy} className="is-destructive"
      onClick={() => { setBusy(true); setError(null); void onConfirm().then(onClose).catch(reason => { setError(reason instanceof Error ? reason.message : String(reason)); setBusy(false); }); }}>{confirmLabel}</button></footer>
  </section></div>, document.body);
}
