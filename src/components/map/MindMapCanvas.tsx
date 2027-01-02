import { forwardRef, useCallback, useEffect, useImperativeHandle, useMemo, useRef, useState } from 'react';
import type { KeyboardEvent as ReactKeyboardEvent, PointerEvent as ReactPointerEvent } from 'react';
import { FileText } from 'lucide-react';
import { flushSync } from 'react-dom';
import { isImeEvent, isNewlineShortcut, isPlainEnter } from '../common/keyboard';
import { formatForDisplay } from '../common/formulaDisplay';
import { useArrivalPulse } from './navigation';
import { walkSheetTopics, walkTopics } from './mindmapTypes';
import type {
  MindLayoutCallout, MindLayoutEdge, MindLayoutNode, MindSheet, MindSheetLayout, MindTopic,
} from './mindmapTypes';
import type { Point } from './types';

export interface MindMapCanvasHandle {
  focusTopic: (topicId: string) => void;
  fit: () => void;
  zoomBy: (factor: number) => void;
  resetZoom: () => void;
  focusCanvas: () => void;
  commitEdit: () => void;
}

export interface MindAnnotationSelection {
  kind: 'summary' | 'boundary' | 'relationship';
  id: string;
}

export interface MindMapCanvasProps {
  sheet: MindSheet;
  layout: MindSheetLayout | null;
  selectedTopicId: string | null;
  selectedAnnotation?: MindAnnotationSelection | null;
  editingTopicId: string | null;
  editingInitialText?: string | null;
  noteTitlesByTopicId: ReadonlyMap<string, { label: string; isDetached: boolean; isRedacted?: boolean }>;
  linkingFromId: string | null;
  onSelectTopic: (topicId: string | null) => void;
  onSelectAnnotation?: (annotation: MindAnnotationSelection | null) => void;
  onDeleteAnnotation?: (annotation: MindAnnotationSelection) => void;
  onStartEdit: (topicId: string, initialChar?: string) => void;
  onCommitEdit: (topicId: string, title: string) => void;
  onCancelEdit: () => void;
  onAddChild: (parentId: string) => void;
  onAddSibling: (targetId: string, before?: boolean) => void;
  onDeleteTopic: (topicId: string) => void;
  onToggleCollapse: (topicId: string) => void;
  onReparent: (sourceId: string, targetId: string, placement: 'child' | 'before' | 'after') => void;
  onOpenNoteForTopic: (topicId: string) => void;
  onContextMenuTopic: (topicId: string, point: Point) => void;
  onCompleteLink?: (sourceId: string, targetId: string) => void;
  onCancelLink?: () => void;
  onUndo: () => void;
  onRedo: () => void;
  onZoomChange?: (zoom: number) => void;
}

interface Camera { x: number; y: number; zoom: number }
interface DropCue { targetId: string; placement: 'child' | 'before' | 'after'; node: MindLayoutNode; vertical: boolean }

const MIN_ZOOM = 0.06;
const MAX_ZOOM = 3.0;
const clampZoom = (z: number) => Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, z));

function isDarkColor(hex: string | undefined): boolean {
  if (!hex || !hex.startsWith('#') || hex.length < 7) return false;
  const r = parseInt(hex.slice(1, 3), 16);
  const g = parseInt(hex.slice(3, 5), 16);
  const b = parseInt(hex.slice(5, 7), 16);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b < 110;
}

function pillBadgeRect(node: MindLayoutNode) {
  const size = 20;
  return {
    x: node.x + node.width - size * 0.55,
    y: node.y - size * 0.35,
    width: size,
    height: size,
  };
}

const VERTICAL_SKELETONS = new Set([
  'organization',
  'organizationUp',
  'treeTableVertical',
  'matrix',
  'timelineHorizontal',
  'timelineHorizontalUp',
  'timelineHorizontalDown',
]);

const UPWARD_VERTICAL_SKELETONS = new Set([
  'organizationUp',
  'timelineHorizontalUp',
]);

function resolvedNodeSkeleton(node: MindLayoutNode, sheetSkeleton?: string | null): string {
  return (node as unknown as { resolvedSkeleton?: string; skeleton?: string }).resolvedSkeleton
    ?? (node as unknown as { skeleton?: string }).skeleton
    ?? sheetSkeleton
    ?? '';
}

function isVerticalSkeleton(node: MindLayoutNode, sheetSkeleton?: string | null): boolean {
  return VERTICAL_SKELETONS.has(resolvedNodeSkeleton(node, sheetSkeleton));
}

function collapsePillRect(node: MindLayoutNode, sheetSkeleton?: string | null) {
  const r = 10;
  const sk = resolvedNodeSkeleton(node, sheetSkeleton);
  if (VERTICAL_SKELETONS.has(sk)) {
    const up = UPWARD_VERTICAL_SKELETONS.has(sk);
    const cx = node.x + node.width / 2;
    const cy = up ? node.y - r - 4 : node.y + node.height + r + 4;
    return { cx, cy, r, x: cx - r, y: cy - r, width: r * 2, height: r * 2 };
  }
  const cx = node.side < 0 ? node.x - r - 3 : node.x + node.width + r + 3;
  const cy = node.y + node.height / 2;
  return { cx, cy, r, x: cx - r, y: cy - r, width: r * 2, height: r * 2 };
}

function quickAddRect(node: MindLayoutNode, sheetSkeleton?: string | null) {
  const r = 9.5;
  const sk = resolvedNodeSkeleton(node, sheetSkeleton);
  if (VERTICAL_SKELETONS.has(sk)) {
    const up = UPWARD_VERTICAL_SKELETONS.has(sk);
    const offset = node.childCount > 0 ? 34 : 14;
    const cx = node.x + node.width / 2;
    const cy = up ? node.y - offset : node.y + node.height + offset;
    return { cx, cy, r, x: cx - r, y: cy - r, width: r * 2, height: r * 2 };
  }
  const offset = node.childCount > 0 ? 36 : 15;
  const cx = node.side < 0 ? node.x - offset : node.x + node.width + offset;
  const cy = node.y + node.height / 2;
  return { cx, cy, r, x: cx - r, y: cy - r, width: r * 2, height: r * 2 };
}

function hitRect(px: number, py: number, r: { x: number; y: number; width: number; height: number }, pad = 0) {
  return px >= r.x - pad && px <= r.x + r.width + pad && py >= r.y - pad && py <= r.y + r.height + pad;
}

function isCjkOrBreakable(ch: string): boolean {
  const cp = ch.codePointAt(0) ?? 0;
  return cp >= 0x2e80 || ch === '/' || ch === '-' || ch === '·' || ch === '—';
}

function tokenizeForWrap(paragraph: string): string[] {
  const chars = Array.from(paragraph);
  const tokens: string[] = [];
  let buffer = '';
  for (let i = 0; i < chars.length; i += 1) {
    const ch = chars[i];
    if (/\s/.test(ch)) {
      if (buffer) { tokens.push(buffer); buffer = ''; }
      tokens.push(ch);
    } else if (isCjkOrBreakable(ch)) {
      if (buffer) { tokens.push(buffer); buffer = ''; }
      tokens.push(ch);
    } else {
      buffer += ch;
    }
  }
  if (buffer) tokens.push(buffer);
  return tokens;
}

function wrapCanvasText(
  ctx: CanvasRenderingContext2D,
  rawText: string,
  maxWidth: number,
  maxLines: number,
): string[] {
  const safeWidth = Math.max(24, maxWidth);
  const limit = Math.max(1, maxLines);
  const lines: string[] = [];
  for (const para of rawText.split('\n')) {
    if (!para || ctx.measureText(para).width <= safeWidth) {
      lines.push(para);
      continue;
    }
    const tokens = tokenizeForWrap(para);
    let current = '';
    for (const token of tokens) {
      if (!current && /^\s+$/.test(token)) continue;
      const candidate = current + token;
      if (ctx.measureText(candidate).width <= safeWidth) {
        current = candidate;
        continue;
      }
      if (current.trimEnd()) {
        lines.push(current.trimEnd());
        current = '';
      }
      const trimmed = token.trimStart();
      if (!trimmed) continue;
      if (ctx.measureText(trimmed).width <= safeWidth) {
        current = trimmed;
      } else {
        // Hard-break an overlong single token across characters without horizontal squishing.
        let piece = '';
        for (const ch of Array.from(trimmed)) {
          if (piece && ctx.measureText(piece + ch).width > safeWidth) {
            lines.push(piece);
            piece = ch;
          } else {
            piece += ch;
          }
        }
        current = piece;
      }
    }
    if (current.trimEnd()) lines.push(current.trimEnd());
  }
  if (lines.length <= limit) return lines;
  const clipped = lines.slice(0, limit);
  let last = clipped[limit - 1];
  while (last.length > 1 && ctx.measureText(last + '…').width > safeWidth) {
    last = Array.from(last).slice(0, -1).join('');
  }
  clipped[limit - 1] = last.trimEnd() + '…';
  return clipped;
}

interface BoxRect { x: number; y: number; width: number; height: number }

function segmentIntersectsRect(ax: number, ay: number, bx: number, by: number, r: BoxRect): boolean {
  const minX = r.x, maxX = r.x + r.width, minY = r.y, maxY = r.y + r.height;
  let t0 = 0, t1 = 1;
  const dx = bx - ax, dy = by - ay;
  const clip = (p: number, q: number) => {
    if (p === 0) return q >= 0;
    const t = q / p;
    if (p < 0) { if (t > t1) return false; if (t > t0) t0 = t; }
    else { if (t < t0) return false; if (t < t1) t1 = t; }
    return true;
  };
  return clip(-dx, ax - minX) && clip(dx, maxX - ax) && clip(-dy, ay - minY) && clip(dy, maxY - ay) && t0 <= t1;
}

function edgeSegments(edge: MindLayoutEdge): [Point, Point][] {
  const pts = edge.points;
  if (!pts || pts.length < 2) return [];
  if (pts.length === 4 && (edge.kind === 'bezier' || edge.kind === 'brace')) {
    const [p0, c1, c2, p3] = pts;
    const out: [Point, Point][] = [];
    let prev = p0;
    const steps = 8;
    for (let i = 1; i <= steps; i += 1) {
      const t = i / steps, mt = 1 - t;
      const cur = {
        x: mt ** 3 * p0.x + 3 * mt ** 2 * t * c1.x + 3 * mt * t ** 2 * c2.x + t ** 3 * p3.x,
        y: mt ** 3 * p0.y + 3 * mt ** 2 * t * c1.y + 3 * mt * t ** 2 * c2.y + t ** 3 * p3.y,
      };
      out.push([prev, cur]);
      prev = cur;
    }
    return out;
  }
  const out: [Point, Point][] = [];
  for (let i = 1; i < pts.length; i += 1) out.push([pts[i - 1], pts[i]]);
  return out;
}

function countEdgeHits(rect: BoxRect, edges: MindLayoutEdge[]): { hits: number; stemX: number | null } {
  const padded: BoxRect = { x: rect.x - 3, y: rect.y - 3, width: rect.width + 6, height: rect.height + 6 };
  let hits = 0;
  let stemX: number | null = null;
  for (const edge of edges) {
    for (const [a, b] of edgeSegments(edge)) {
      if (segmentIntersectsRect(a.x, a.y, b.x, b.y, padded)) {
        hits += 1;
        if (stemX === null) stemX = (a.x + b.x) / 2;
        break;
      }
    }
  }
  return { hits, stemX };
}

function boxesOverlap(a: BoxRect, b: BoxRect, pad = 4): boolean {
  return a.x - pad < b.x + b.width && a.x + a.width + pad > b.x
    && a.y - pad < b.y + b.height && a.y + a.height + pad > b.y;
}

function buildCalloutTail(pill: BoxRect, owner: BoxRect): Point[] {
  const clamp = (v: number, lo: number, hi: number) => Math.max(lo, Math.min(hi, v));
  const pillCx = pill.x + pill.width / 2;
  const pillCy = pill.y + pill.height / 2;
  if (pill.y + pill.height <= owner.y + 2) {
    const tipX = clamp(pillCx, owner.x + 12, owner.x + owner.width - 12);
    const baseX = clamp(tipX, pill.x + 10, pill.x + pill.width - 10);
    return [
      { x: baseX - 5, y: pill.y + pill.height - 1 },
      { x: baseX + 5, y: pill.y + pill.height - 1 },
      { x: tipX, y: owner.y - 1 },
    ];
  }
  if (pill.y >= owner.y + owner.height - 2) {
    const tipX = clamp(pillCx, owner.x + 12, owner.x + owner.width - 12);
    const baseX = clamp(tipX, pill.x + 10, pill.x + pill.width - 10);
    return [
      { x: baseX - 5, y: pill.y + 1 },
      { x: baseX + 5, y: pill.y + 1 },
      { x: tipX, y: owner.y + owner.height + 1 },
    ];
  }
  if (pill.x + pill.width <= owner.x + 2) {
    const tipY = clamp(pillCy, owner.y + 8, owner.y + owner.height - 8);
    const baseY = clamp(tipY, pill.y + 6, pill.y + pill.height - 6);
    return [
      { x: pill.x + pill.width - 1, y: baseY - 5 },
      { x: pill.x + pill.width - 1, y: baseY + 5 },
      { x: owner.x - 1, y: tipY },
    ];
  }
  const tipY = clamp(pillCy, owner.y + 8, owner.y + owner.height - 8);
  const baseY = clamp(tipY, pill.y + 6, pill.y + pill.height - 6);
  return [
    { x: pill.x + 1, y: baseY - 5 },
    { x: pill.x + 1, y: baseY + 5 },
    { x: owner.x + owner.width + 1, y: tipY },
  ];
}

function resolveCalloutPlacement(
  c: MindLayoutCallout,
  pillW: number,
  pillH: number,
  layout: MindSheetLayout,
  nodesById: ReadonlyMap<string, MindLayoutNode>,
): { pillX: number; pillY: number; tail: Point[] } {
  const defaultX = c.body.x + (c.body.width - pillW) / 2;
  const defaultY = c.body.y;
  if (layout.skeleton === 'treeTable' || layout.skeleton === 'treeTableVertical') {
    return { pillX: defaultX, pillY: defaultY, tail: c.tail };
  }
  const defaultRect: BoxRect = { x: defaultX, y: defaultY, width: pillW, height: pillH };
  const initialCheck = countEdgeHits(defaultRect, layout.edges);
  if (initialCheck.hits === 0) {
    return { pillX: defaultX, pillY: defaultY, tail: c.tail };
  }
  const owner = nodesById.get(c.topicId);
  if (!owner) {
    return { pillX: defaultX, pillY: defaultY, tail: c.tail };
  }
  const stemX = initialCheck.stemX ?? (owner.x + owner.width / 2);
  const gap = 10;
  const candidates: BoxRect[] = [
    { x: Math.max(stemX + gap, owner.x + owner.width * 0.56), y: owner.y - pillH - 10, width: pillW, height: pillH },
    { x: Math.min(stemX - gap - pillW, owner.x + owner.width * 0.44 - pillW), y: owner.y - pillH - 10, width: pillW, height: pillH },
    { x: owner.x + owner.width - pillW, y: owner.y - pillH - 10, width: pillW, height: pillH },
    { x: owner.x, y: owner.y - pillH - 10, width: pillW, height: pillH },
    { x: owner.x - pillW - 14, y: owner.y + (owner.height - pillH) / 2, width: pillW, height: pillH },
    { x: owner.x + owner.width + 14, y: owner.y + (owner.height - pillH) / 2, width: pillW, height: pillH },
    { x: Math.max(stemX + gap, owner.x + owner.width * 0.56), y: owner.y + owner.height + 10, width: pillW, height: pillH },
    { x: Math.min(stemX - gap - pillW, owner.x + owner.width * 0.44 - pillW), y: owner.y + owner.height + 10, width: pillW, height: pillH },
  ];
  let best = defaultRect;
  let bestScore = initialCheck.hits * 10000;
  for (const cand of candidates) {
    const edgeHits = countEdgeHits(cand, layout.edges).hits;
    let nodeOverlaps = 0;
    for (const node of layout.nodes) {
      if (boxesOverlap(cand, node, 3)) nodeOverlaps += 1;
    }
    const dist = Math.hypot(cand.x - defaultX, cand.y - defaultY);
    const score = edgeHits * 10000 + nodeOverlaps * 1000 + dist * 0.1;
    if (score < bestScore) {
      bestScore = score;
      best = cand;
    }
  }
  return { pillX: best.x, pillY: best.y, tail: buildCalloutTail(best, owner) };
}

function drawRoundedRect(ctx: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, radius: number) {
  const r = Math.min(radius, w / 2, h / 2);
  ctx.beginPath();
  ctx.moveTo(x + r, y);
  ctx.arcTo(x + w, y, x + w, y + h, r);
  ctx.arcTo(x + w, y + h, x, y + h, r);
  ctx.arcTo(x, y + h, x, y, r);
  ctx.arcTo(x, y, x + w, y, r);
  ctx.closePath();
}

function drawTopicShape(ctx: CanvasRenderingContext2D, node: MindLayoutNode, x: number, y: number) {
  const { width: w, height: h, shape } = node;
  if (shape === 'underline') {
    ctx.beginPath();
    ctx.moveTo(x, y + h - 1);
    ctx.lineTo(x + w, y + h - 1);
    return 'strokeOnly' as const;
  }
  if (shape === 'none') return 'none' as const;
  if (shape === 'pill') {
    drawRoundedRect(ctx, x, y, w, h, h / 2);
  } else if (shape === 'ellipse') {
    ctx.beginPath();
    ctx.ellipse(x + w / 2, y + h / 2, w / 2, h / 2, 0, 0, Math.PI * 2);
  } else if (shape === 'diamond') {
    ctx.beginPath();
    ctx.moveTo(x + w / 2, y);
    ctx.lineTo(x + w, y + h / 2);
    ctx.lineTo(x + w / 2, y + h);
    ctx.lineTo(x, y + h / 2);
    ctx.closePath();
  } else if (shape === 'hexagon') {
    const cut = Math.min(14, w * 0.16);
    ctx.beginPath();
    ctx.moveTo(x + cut, y);
    ctx.lineTo(x + w - cut, y);
    ctx.lineTo(x + w, y + h / 2);
    ctx.lineTo(x + w - cut, y + h);
    ctx.lineTo(x + cut, y + h);
    ctx.lineTo(x, y + h / 2);
    ctx.closePath();
  } else if (shape === 'rect' || shape === 'rectangle' || shape === 'square') {
    drawRoundedRect(ctx, x, y, w, h, 4);
  } else {
    drawRoundedRect(ctx, x, y, w, h, node.depth === 0 ? 12 : 9);
  }
  return 'fillAndStroke' as const;
}

function drawEdge(ctx: CanvasRenderingContext2D, edge: MindLayoutEdge) {
  const pts = edge.points;
  if (!pts || pts.length < 2) return;
  ctx.save();
  // The layout assigns the fishbone spine its own neutral color.
  ctx.strokeStyle = ctx.fillStyle = edge.color;
  ctx.lineWidth = Math.max(1.2, edge.width || 1.8);
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';
  if (edge.dash === 'dashed') ctx.setLineDash([6, 4]);
  else if (edge.dash === 'dotted') ctx.setLineDash([2, 4]);

  if (edge.kind === 'bezier' && edge.tapered && pts.length === 4) {
    // Smooth tapered filled bezier polygon (organic branch feel)
    const [p0, c1, c2, p3] = pts;
    const steps = 16;
    const upper: Point[] = [];
    const lower: Point[] = [];
    const baseHalf = Math.max(2.6, (edge.width || 2) * 1.45);
    const tipHalf = 0.8;
    for (let i = 0; i <= steps; i += 1) {
      const t = i / steps;
      const mt = 1 - t;
      const bx = mt ** 3 * p0.x + 3 * mt ** 2 * t * c1.x + 3 * mt * t ** 2 * c2.x + t ** 3 * p3.x;
      const by = mt ** 3 * p0.y + 3 * mt ** 2 * t * c1.y + 3 * mt * t ** 2 * c2.y + t ** 3 * p3.y;
      const tx = 3 * mt ** 2 * (c1.x - p0.x) + 6 * mt * t * (c2.x - c1.x) + 3 * t ** 2 * (p3.x - c2.x);
      const ty = 3 * mt ** 2 * (c1.y - p0.y) + 6 * mt * t * (c2.y - c1.y) + 3 * t ** 2 * (p3.y - c2.y);
      const len = Math.hypot(tx, ty) || 1;
      const nx = -ty / len;
      const ny = tx / len;
      const hw = baseHalf * (1 - t) + tipHalf * t;
      upper.push({ x: bx + nx * hw, y: by + ny * hw });
      lower.push({ x: bx - nx * hw, y: by - ny * hw });
    }
    ctx.beginPath();
    ctx.moveTo(upper[0].x, upper[0].y);
    for (let i = 1; i < upper.length; i += 1) ctx.lineTo(upper[i].x, upper[i].y);
    for (let i = lower.length - 1; i >= 0; i -= 1) ctx.lineTo(lower[i].x, lower[i].y);
    ctx.closePath();
    ctx.fill();
    ctx.restore();
    return;
  }

  ctx.beginPath();
  ctx.moveTo(pts[0].x, pts[0].y);
  if (pts.length === 4 && (edge.kind === 'bezier' || edge.kind === 'brace')) {
    ctx.bezierCurveTo(pts[1].x, pts[1].y, pts[2].x, pts[2].y, pts[3].x, pts[3].y);
  } else {
    for (let i = 1; i < pts.length; i += 1) ctx.lineTo(pts[i].x, pts[i].y);
  }
  ctx.stroke();
  ctx.restore();
}

export const MindMapCanvas = forwardRef<MindMapCanvasHandle, MindMapCanvasProps>(function MindMapCanvas({
  sheet, layout, selectedTopicId, selectedAnnotation, editingTopicId, editingInitialText, noteTitlesByTopicId, linkingFromId,
  onSelectTopic, onSelectAnnotation, onDeleteAnnotation, onStartEdit, onCommitEdit, onCancelEdit,
  onAddChild, onAddSibling, onDeleteTopic, onToggleCollapse, onReparent,
  onOpenNoteForTopic, onContextMenuTopic, onCompleteLink, onCancelLink, onUndo, onRedo, onZoomChange,
}, ref) {
  const hostRef = useRef<HTMLDivElement>(null);
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const editorRef = useRef<HTMLTextAreaElement>(null);
  const [camera, setCamera] = useState<Camera>({ x: 0, y: 0, zoom: 1 });
  const cameraRef = useRef<Camera>(camera);
  const panState = useRef<{ start: Point; origin: Camera } | null>(null);
  if (!panState.current) cameraRef.current = camera;
  const [viewport, setViewport] = useState({ width: 900, height: 600 });
  const [pulseTopicId, pulse] = useArrivalPulse(sheet.id);
  const badges = useRef(new Map<string, HTMLButtonElement>());
  const pulseBox = useRef<HTMLDivElement>(null);
  const [hoveredId, setHoveredId] = useState<string | null>(null);
  const [editDraft, setEditDraft] = useState('');
  const lastFittedRef = useRef<{ sheetId: string; skeleton: string; viewportW: number; viewportH: number } | null>(null);
  const animPositions = useRef(new Map<string, { x: number; y: number }>());
  const dragStateRef = useRef<{
    sourceId: string;
    startScreen: Point;
    currentWorld: Point;
    active: boolean;
    dropCue: DropCue | null;
  } | null>(null);
  const reflowRef = useRef<{ startTime: number; duration: number; prevMap: Map<string, { x: number; y: number }> } | null>(null);
  const paintRef = useRef<(() => void) | null>(null);
  const liveRafRef = useRef(0);
  const scheduleLivePaint = useCallback(() => {
    if (liveRafRef.current) return;
    liveRafRef.current = requestAnimationFrame(() => {
      liveRafRef.current = 0;
      paintRef.current?.();
    });
  }, []);

  const nodesById = useMemo(() => {
    const map = new Map<string, MindLayoutNode>();
    for (const node of layout?.nodes ?? []) map.set(node.id, node);
    return map;
  }, [layout]);

  // Keep the raw topic titles for editing and format only once per layout.
  const linkedTitles = useMemo(() => {
    const titles = new Map<string, { title: string; label: string; isDetached: boolean }>();
    for (const [id, binding] of noteTitlesByTopicId) {
      const node = nodesById.get(id);
      if (node) titles.set(id, { title: formatForDisplay(node.title), label: formatForDisplay(binding.label), isDetached: binding.isDetached });
    }
    return titles;
  }, [nodesById, noteTitlesByTopicId]);

  const topicsById = useMemo(() => {
    const map = new Map<string, MindTopic>();
    walkSheetTopics(sheet, t => map.set(t.id, t));
    return map;
  }, [sheet]);
  const topicsByIdRef = useRef(topicsById);
  topicsByIdRef.current = topicsById;
  const lastAnimatedLayoutRef = useRef<MindSheetLayout | null>(null);
  const dotPatternCacheRef = useRef<{ key: string; pattern: CanvasPattern } | null>(null);

  const fit = useCallback(() => {
    if (!layout) return;
    const vw = hostRef.current?.clientWidth || viewport.width;
    const vh = hostRef.current?.clientHeight || viewport.height;
    if (!vw || !vh) return;
    const minX = Number.isFinite(layout.boundsMinX) ? layout.boundsMinX : -120;
    const minY = Number.isFinite(layout.boundsMinY) ? layout.boundsMinY : -80;
    const maxX = Number.isFinite(layout.boundsMaxX) ? layout.boundsMaxX : 120;
    const maxY = Number.isFinite(layout.boundsMaxY) ? layout.boundsMaxY : 80;
    const padX = Math.min(64, Math.max(24, vw * 0.07));
    const padTop = Math.min(56, Math.max(24, vh * 0.08));
    const padBottom = Math.min(96, Math.max(68, vh * 0.14));
    const w = Math.max(120, maxX - minX);
    const h = Math.max(80, maxY - minY);
    const availW = Math.max(120, vw - padX * 2);
    const availH = Math.max(120, vh - padTop - padBottom);
    const zoom = clampZoom(Math.min(availW / w, availH / h, 1.12));
    const cx = (minX + maxX) / 2;
    const cy = (minY + maxY) / 2;
    const centerY = padTop + availH / 2;
    const next: Camera = {
      x: vw / 2 - cx * zoom,
      y: centerY - cy * zoom,
      zoom,
    };
    setCamera(next);
  }, [layout, viewport.width, viewport.height]);

  const zoomBy = useCallback((factor: number, screenAnchor?: Point) => {
    setCamera(prev => {
      const nextZoom = clampZoom(prev.zoom * factor);
      const ax = screenAnchor?.x ?? viewport.width / 2;
      const ay = screenAnchor?.y ?? viewport.height / 2;
      const wx = (ax - prev.x) / prev.zoom;
      const wy = (ay - prev.y) / prev.zoom;
      return { x: ax - wx * nextZoom, y: ay - wy * nextZoom, zoom: nextZoom };
    });
  }, [viewport.width, viewport.height]);

  const resetZoom = useCallback(() => {
    setCamera(prev => {
      const ax = viewport.width / 2;
      const ay = viewport.height / 2;
      const wx = (ax - prev.x) / prev.zoom;
      const wy = (ay - prev.y) / prev.zoom;
      return { x: ax - wx, y: ay - wy, zoom: 1 };
    });
  }, [viewport.width, viewport.height]);

  useEffect(() => {
    onZoomChange?.(camera.zoom);
  }, [camera.zoom, onZoomChange]);

  const editingNode = editingTopicId ? nodesById.get(editingTopicId) : null;
  const focusedEditKeyRef = useRef<string | null>(null);
  const editEndedRef = useRef(false);
  const editStateRef = useRef({ editingTopicId, editingNode, editDraft, onCommitEdit });
  editStateRef.current = { editingTopicId, editingNode, editDraft, onCommitEdit };

  const commitActiveEdit = useCallback(() => {
    const { editingTopicId: activeId, editingNode: activeNode, editDraft: draft, onCommitEdit: commit } = editStateRef.current;
    if (!activeId || editEndedRef.current) return;
    editEndedRef.current = true;
    const rawFallback = topicsByIdRef.current.get(activeId)?.title ?? activeNode?.title ?? '';
    commit(activeId, draft.trim() || rawFallback);
  }, []);

  useImperativeHandle(ref, () => ({
    fit,
    zoomBy: (f: number) => zoomBy(f),
    resetZoom,
    focusTopic: topicId => {
      const node = nodesById.get(topicId);
      if (!node) return;
      const width = hostRef.current?.clientWidth || viewport.width;
      const height = hostRef.current?.clientHeight || viewport.height;
      const zoom = Math.min(1.25, Math.max(.9, cameraRef.current.zoom));
      setCamera({ zoom, x: width / 2 - (node.x + node.width / 2) * zoom,
        y: height / 2 - (node.y + node.height / 2) * zoom });
      onSelectTopic(topicId);
      pulse(topicId);
    },
    focusCanvas: () => hostRef.current?.focus({ preventScroll: true }),
    commitEdit: commitActiveEdit,
  }), [fit, zoomBy, resetZoom, commitActiveEdit, nodesById, viewport, onSelectTopic, pulse]);

  // Measure host viewport
  useEffect(() => {
    const el = hostRef.current;
    if (!el) return;
    const measure = () => {
      if (el.clientWidth > 0 && el.clientHeight > 0) {
        setViewport({ width: el.clientWidth, height: el.clientHeight });
      }
    };
    measure();
    const ro = new ResizeObserver(measure);
    ro.observe(el);
    return () => ro.disconnect();
  }, []);

  // Auto-fit when opening a sheet, when a newly computed skeleton layout lands, or when split-pane resizes the canvas
  useEffect(() => {
    if (!layout || !viewport.width || !viewport.height) return;
    // Ignore stale layouts belonging to a previously open MindMap sheet
    const root = layout.nodes.find(n => n.id === sheet.root.id);
    if (!root || layout.skeleton !== sheet.skeleton) return;
    const layoutSkeleton = sheet.skeletonKey ?? layout.skeleton;
    const prev = lastFittedRef.current;
    const sheetChanged = !prev || prev.sheetId !== sheet.id;
    const skeletonChanged = Boolean(prev && prev.skeleton !== layoutSkeleton);
    const viewportChangedSignificantly = Boolean(
      prev && (Math.abs(prev.viewportW - viewport.width) > 80 || Math.abs(prev.viewportH - viewport.height) > 80),
    );
    if (sheetChanged || skeletonChanged || viewportChangedSignificantly) {
      if (pulseTopicId && nodesById.has(pulseTopicId) && !sheetChanged && !skeletonChanged) {
        const node = nodesById.get(pulseTopicId)!;
        setCamera(c => ({ ...c, x: viewport.width / 2 - (node.x + node.width / 2) * c.zoom,
          y: viewport.height / 2 - (node.y + node.height / 2) * c.zoom }));
      } else fit();
      lastFittedRef.current = {
        sheetId: sheet.id,
        skeleton: layoutSkeleton,
        viewportW: viewport.width,
        viewportH: viewport.height,
      };
    }
  }, [layout, sheet.id, sheet.root.id, sheet.skeleton, sheet.skeletonKey, fit, viewport.width, viewport.height, pulseTopicId, nodesById]);

  // Sync inline editor text ONLY when editingTopicId activates (never wipe on background sheet refresh)
  useEffect(() => {
    if (!editingTopicId) {
      focusedEditKeyRef.current = null;
      editEndedRef.current = false;
      return;
    }
    editEndedRef.current = false;
    if (editingInitialText !== null && editingInitialText !== undefined) {
      setEditDraft(editingInitialText);
      return;
    }
    const topic = topicsByIdRef.current.get(editingTopicId);
    setEditDraft(topic?.title ?? '');
  }, [editingTopicId, editingInitialText]);

  // Focus & select inline editor strictly AFTER both the layout node has mounted AND React has flushed the initial draft into the textarea!
  useEffect(() => {
    if (!editingTopicId || !editingNode) return;
    const expectedDraft = editingInitialText !== null && editingInitialText !== undefined
      ? editingInitialText
      : (topicsByIdRef.current.get(editingTopicId)?.title ?? '');
    if (editDraft !== expectedDraft) return;
    const focusKey = `${editingTopicId}:${editingInitialText ?? ''}`;
    if (focusedEditKeyRef.current === focusKey) return;
    const el = editorRef.current;
    if (!el || el.value !== expectedDraft) return;
    focusedEditKeyRef.current = focusKey;
    el.focus();
    if (editingInitialText !== null && editingInitialText !== undefined) {
      el.setSelectionRange(el.value.length, el.value.length);
    } else {
      el.setSelectionRange(0, el.value.length);
    }
  }, [editingTopicId, editingInitialText, editingNode, editDraft]);

  // Global Escape cancels inline topic edit cleanly without firing onBlur commit
  useEffect(() => {
    if (!editingTopicId) return;
    const onWindowKeyDown = (event: globalThis.KeyboardEvent) => {
      if (event.key === 'Escape' && !event.isComposing && event.keyCode !== 229) {
        event.preventDefault();
        event.stopPropagation();
        editEndedRef.current = true;
        onCancelEdit();
        hostRef.current?.focus();
      }
    };
    window.addEventListener('keydown', onWindowKeyDown, true);
    return () => window.removeEventListener('keydown', onWindowKeyDown, true);
  }, [editingTopicId, onCancelEdit]);

  // Resize backing canvas buffer ONLY when viewport size changes (never on every pan/hover frame)
  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const dpr = window.devicePixelRatio || 1;
    const targetW = Math.max(1, Math.round(viewport.width * dpr));
    const targetH = Math.max(1, Math.round(viewport.height * dpr));
    if (canvas.width !== targetW || canvas.height !== targetH) {
      canvas.width = targetW;
      canvas.height = targetH;
    }
  }, [viewport.width, viewport.height]);

  // Native non-passive wheel listener so canvas zoom/pan never triggers scroll warnings
  useEffect(() => {
    const el = hostRef.current;
    if (!el) return;
    const onWheel = (event: globalThis.WheelEvent) => {
      if (event.target instanceof HTMLTextAreaElement) return;
      event.preventDefault();
      const unitScale = event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? 400 : 1;
      const dx = event.deltaX * unitScale;
      const dy = event.deltaY * unitScale;
      const rect = el.getBoundingClientRect();
      const anchor = { x: event.clientX - rect.left, y: event.clientY - rect.top };
      if (event.ctrlKey || event.metaKey) {
        const clamped = Math.max(-0.5, Math.min(0.5, -dy * 0.008));
        const factor = Math.exp(clamped);
        zoomBy(factor, anchor);
      } else {
        setCamera(prev => ({ ...prev, x: prev.x - dx, y: prev.y - dy }));
      }
    };
    el.addEventListener('wheel', onWheel, { passive: false });
    return () => el.removeEventListener('wheel', onWheel);
  }, [zoomBy]);

  const screenToWorld = useCallback((clientX: number, clientY: number): Point => {
    const rect = hostRef.current?.getBoundingClientRect();
    const sx = clientX - (rect?.left ?? 0);
    const sy = clientY - (rect?.top ?? 0);
    const c = cameraRef.current;
    return { x: (sx - c.x) / c.zoom, y: (sy - c.y) / c.zoom };
  }, []);

  // Paint Canvas2D with smooth 180ms eased reflow that persists across hover/selection/edit re-renders
  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas || !layout) return;
    const ctx = canvas.getContext('2d');
    if (!ctx) return;

    const layoutChanged = lastAnimatedLayoutRef.current !== layout;
    if (layoutChanged) {
      lastAnimatedLayoutRef.current = layout;
      const prevMap = new Map(animPositions.current);
      reflowRef.current = {
        startTime: performance.now(),
        duration: prevMap.size > 0 ? 180 : 0,
        prevMap,
      };
    }

    let disposed = false;
    let rafId = 0;

    const scheduleFrame = () => {
      if (disposed || rafId) return;
      rafId = requestAnimationFrame(now => {
        rafId = 0;
        if (!disposed) renderFrame(now);
      });
    };

    const renderFrame = (now: number) => {
      const dpr = window.devicePixelRatio || 1;
      const targetW = Math.max(1, Math.round(viewport.width * dpr));
      const targetH = Math.max(1, Math.round(viewport.height * dpr));
      if (canvas.width !== targetW || canvas.height !== targetH) {
        canvas.width = targetW;
        canvas.height = targetH;
      }

      const activeCamera = cameraRef.current;
      const activeDrag = dragStateRef.current;
      const reflow = reflowRef.current;
      const rawT = reflow && reflow.duration > 0 ? Math.min(1, (now - reflow.startTime) / reflow.duration) : 1;
      const ease = 1 - (1 - rawT) ** 3;
      const prevMap = reflow?.prevMap;

      ctx.save();
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

      // Canvas background
      const paperBg = layout.canvasPalette?.paper || '#FAF8F4';
      const darkCanvas = isDarkColor(paperBg);
      ctx.fillStyle = paperBg;
      ctx.fillRect(0, 0, viewport.width, viewport.height);

      // Cached offscreen CanvasPattern dot grid (single fillRect instead of thousands of arc() calls)
      const gridStep = 24 * activeCamera.zoom;
      if (gridStep >= 9) {
        const stepPx = Math.max(9, Math.round(gridStep));
        const dotColor = darkCanvas ? 'rgba(255,255,255,0.08)' : 'rgba(60,50,30,0.09)';
        const patKey = `${stepPx}:${dotColor}`;
        let cached = dotPatternCacheRef.current;
        if (!cached || cached.key !== patKey) {
          const tile = document.createElement('canvas');
          tile.width = stepPx;
          tile.height = stepPx;
          const tctx = tile.getContext('2d');
          if (tctx) {
            tctx.fillStyle = dotColor;
            tctx.beginPath();
            tctx.arc(1, 1, 1, 0, Math.PI * 2);
            tctx.fill();
            const pattern = ctx.createPattern(tile, 'repeat');
            if (pattern) {
              cached = { key: patKey, pattern };
              dotPatternCacheRef.current = cached;
            }
          }
        }
        if (cached) {
          const ox = ((activeCamera.x % stepPx) + stepPx) % stepPx;
          const oy = ((activeCamera.y % stepPx) + stepPx) % stepPx;
          ctx.save();
          ctx.translate(ox, oy);
          ctx.fillStyle = cached.pattern;
          ctx.fillRect(-stepPx, -stepPx, viewport.width + stepPx * 2, viewport.height + stepPx * 2);
          ctx.restore();
        }
      }

      ctx.translate(activeCamera.x, activeCamera.y);
      ctx.scale(activeCamera.zoom, activeCamera.zoom);

      // Compute interpolated positions & deltas so edges stay attached during reflow
      const interp = new Map<string, { x: number; y: number }>();
      const delta = new Map<string, { dx: number; dy: number }>();
      for (const node of layout.nodes) {
        const from = prevMap?.get(node.id);
        const ix = from && ease < 1 ? from.x + (node.x - from.x) * ease : node.x;
        const iy = from && ease < 1 ? from.y + (node.y - from.y) * ease : node.y;
        interp.set(node.id, { x: ix, y: iy });
        if (ease < 1 && from) delta.set(node.id, { dx: ix - node.x, dy: iy - node.y });
      }

      // 1. Boundaries
      for (const b of layout.boundaries ?? []) {
        const isSel = selectedAnnotation?.kind === 'boundary' && selectedAnnotation.id === b.id;
        ctx.save();
        drawRoundedRect(ctx, b.x, b.y, b.width, b.height, 12);
        ctx.fillStyle = b.fillColor || 'rgba(229,169,0,0.08)';
        ctx.fill();
        ctx.strokeStyle = isSel ? '#007AFF' : (b.borderColor || '#D99B00');
        ctx.lineWidth = isSel ? 2.6 : (b.borderWidth || 1.5);
        if (b.lineStyle === 'dashed' && !isSel) ctx.setLineDash([6, 4]);
        ctx.stroke();
        if (b.title) {
          ctx.setLineDash([]);
          ctx.font = '600 11px -apple-system, BlinkMacSystemFont, sans-serif';
          const tw = ctx.measureText(b.title).width + 14;
          drawRoundedRect(ctx, b.x + 10, b.y - 11, tw, 20, 6);
          ctx.fillStyle = isSel ? '#007AFF' : (b.borderColor || '#D99B00');
          ctx.fill();
          ctx.fillStyle = '#FFFFFF';
          ctx.textBaseline = 'middle';
          ctx.fillText(b.title, b.x + 17, b.y - 1);
        }
        ctx.restore();
      }

      // 2. Edges (interpolated smoothly alongside moving nodes during reflow)
      for (const edge of layout.edges ?? []) {
        if (ease < 1 && delta.size > 0 && edge.points && edge.points.length >= 2) {
          const d0 = delta.get(edge.fromId) ?? { dx: 0, dy: 0 };
          const d1 = delta.get(edge.toId) ?? { dx: 0, dy: 0 };
          if (d0.dx !== 0 || d0.dy !== 0 || d1.dx !== 0 || d1.dy !== 0) {
            const lastIdx = edge.points.length - 1;
            const shifted = edge.points.map((pt, idx) => {
              const frac = idx / lastIdx;
              return { x: pt.x + d0.dx + (d1.dx - d0.dx) * frac, y: pt.y + d0.dy + (d1.dy - d0.dy) * frac };
            });
            drawEdge(ctx, { ...edge, points: shifted });
            continue;
          }
        }
        drawEdge(ctx, edge);
      }

      // 3. Summaries (supports both right-side and left-side braces)
      for (const sum of layout.summaries ?? []) {
        const isSel = selectedAnnotation?.kind === 'summary' && selectedAnnotation.id === sum.id;
        ctx.save();
        ctx.strokeStyle = isSel ? '#007AFF' : (sum.lineColor || '#B47B00');
        ctx.lineWidth = isSel ? 3 : 2;
        const dir = sum.labelX < sum.braceX ? -1 : 1;
        const midY = (sum.braceY1 + sum.braceY2) / 2;
        const halfH = Math.max(10, (sum.braceY2 - sum.braceY1) / 2);
        const r = Math.min(8, halfH * 0.45);
        ctx.beginPath();
        ctx.moveTo(sum.braceX - dir * 6, sum.braceY1);
        ctx.quadraticCurveTo(sum.braceX, sum.braceY1, sum.braceX, sum.braceY1 + r);
        ctx.lineTo(sum.braceX, midY - r);
        ctx.quadraticCurveTo(sum.braceX, midY, sum.braceX + dir * 7, midY);
        ctx.quadraticCurveTo(sum.braceX, midY, sum.braceX, midY + r);
        ctx.lineTo(sum.braceX, sum.braceY2 - r);
        ctx.quadraticCurveTo(sum.braceX, sum.braceY2, sum.braceX - dir * 6, sum.braceY2);
        ctx.stroke();
        if (sum.title) {
          const sumTitle = formatForDisplay(sum.title);
          ctx.font = '600 12px -apple-system, BlinkMacSystemFont, sans-serif';
          if (isSel) {
            const tw = ctx.measureText(sumTitle).width + 14;
            drawRoundedRect(ctx, sum.labelX - tw / 2, sum.labelY - 11, tw, 22, 8);
            ctx.fillStyle = 'rgba(0,122,255,0.12)';
            ctx.fill();
            ctx.strokeStyle = '#007AFF';
            ctx.lineWidth = 1.4;
            ctx.stroke();
          }
          ctx.fillStyle = isSel ? '#007AFF' : (sum.lineColor || '#855B00');
          ctx.textAlign = 'center';
          ctx.textBaseline = 'middle';
          ctx.fillText(sumTitle, sum.labelX, sum.labelY);
        }
        ctx.restore();
      }

      // 4. Relationships
      for (const rel of layout.relationships ?? []) {
        const isSel = selectedAnnotation?.kind === 'relationship' && selectedAnnotation.id === rel.id;
        ctx.save();
        ctx.strokeStyle = isSel ? '#007AFF' : (rel.lineColor || '#B47B00');
        ctx.lineWidth = isSel ? 2.8 : (rel.lineWidth || 1.75);
        if (rel.lineStyle !== 'solid' && !isSel) ctx.setLineDash([5, 4]);
        ctx.beginPath();
        ctx.moveTo(rel.p0.x, rel.p0.y);
        ctx.bezierCurveTo(rel.c1.x, rel.c1.y, rel.c2.x, rel.c2.y, rel.p3.x, rel.p3.y);
        ctx.stroke();
        // End arrow
        const ang = Math.atan2(rel.p3.y - rel.c2.y, rel.p3.x - rel.c2.x);
        ctx.setLineDash([]);
        ctx.fillStyle = isSel ? '#007AFF' : (rel.lineColor || '#B47B00');
        ctx.beginPath();
        ctx.moveTo(rel.p3.x, rel.p3.y);
        ctx.lineTo(rel.p3.x - 9 * Math.cos(ang - 0.42), rel.p3.y - 9 * Math.sin(ang - 0.42));
        ctx.lineTo(rel.p3.x - 9 * Math.cos(ang + 0.42), rel.p3.y - 9 * Math.sin(ang + 0.42));
        ctx.closePath();
        ctx.fill();
        if (rel.title) {
          const relLabel = formatForDisplay(rel.title);
          const mx = 0.125 * rel.p0.x + 0.375 * rel.c1.x + 0.375 * rel.c2.x + 0.125 * rel.p3.x;
          const my = 0.125 * rel.p0.y + 0.375 * rel.c1.y + 0.375 * rel.c2.y + 0.125 * rel.p3.y;
          ctx.font = '500 11px -apple-system, BlinkMacSystemFont, sans-serif';
          const tw = ctx.measureText(relLabel).width + 12;
          drawRoundedRect(ctx, mx - tw / 2, my - 10, tw, 20, 10);
          ctx.fillStyle = paperBg;
          ctx.fill();
          ctx.strokeStyle = rel.lineColor || '#B47B00';
          ctx.lineWidth = 1;
          ctx.stroke();
          ctx.fillStyle = rel.lineColor || '#855B00';
          ctx.textAlign = 'center';
          ctx.textBaseline = 'middle';
          ctx.fillText(relLabel, mx, my);
        }
        ctx.restore();
      }

      // 5. Callouts (measure actual Canvas2D text width & shift clear of incoming branch stems)
      for (const c of layout.callouts ?? []) {
        ctx.save();
        const calloutText = formatForDisplay(c.text);
        const fontSize = c.fontSize || 11.5;
        ctx.font = `500 ${fontSize}px -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif`;
        const measuredW = ctx.measureText(calloutText).width;
        const pillW = Math.max(c.body.width, measuredW + 22);
        const pillH = c.body.height;
        const { pillX, pillY, tail } = resolveCalloutPlacement(c, pillW, pillH, layout, nodesById);
        drawRoundedRect(ctx, pillX, pillY, pillW, pillH, c.cornerRadius || 8);
        ctx.fillStyle = layout.canvasPalette?.calloutFill || (darkCanvas ? '#2c271c' : '#FFF8E1');
        ctx.fill();
        ctx.strokeStyle = '#E5A900';
        ctx.lineWidth = 1.2;
        ctx.stroke();
        if (tail?.length === 3) {
          ctx.beginPath();
          ctx.moveTo(tail[0].x, tail[0].y);
          ctx.lineTo(tail[1].x, tail[1].y);
          ctx.lineTo(tail[2].x, tail[2].y);
          ctx.closePath();
          ctx.fill();
        }
        ctx.fillStyle = layout.canvasPalette?.calloutText || (darkCanvas ? '#F5E7C1' : '#5D4400');
        ctx.textAlign = 'center';
        ctx.textBaseline = 'middle';
        ctx.fillText(calloutText, pillX + pillW / 2, pillY + pillH / 2);
        ctx.restore();
      }

      // 6. Topic nodes
      for (const node of layout.nodes) {
        const pos = interp.get(node.id) ?? { x: node.x, y: node.y };
        const x = pos.x;
        const y = pos.y;
        const isSelected = node.id === selectedTopicId;
        const isHovered = node.id === hoveredId;
        const isLinkingSrc = node.id === linkingFromId;
        const isDragging = activeDrag?.active && activeDrag.sourceId === node.id;

        ctx.save();
        if (isDragging) ctx.globalAlpha = 0.4;

        // Soft paper elevation shadow
        if (node.shape !== 'underline' && node.shape !== 'none') {
          ctx.shadowColor = darkCanvas ? 'rgba(0,0,0,0.45)' : 'rgba(40,30,10,0.08)';
          ctx.shadowBlur = 6;
          ctx.shadowOffsetY = 1.5;
        }

        const mode = drawTopicShape(ctx, node, x, y);
        const focusStroke = isLinkingSrc ? '#007AFF' : isSelected ? (darkCanvas ? '#E5B651' : '#C48A20') : null;
        if (mode === 'fillAndStroke') {
          ctx.fillStyle = node.effectiveFill || '#FFFFFF';
          ctx.fill();
          ctx.shadowColor = 'transparent';
          ctx.strokeStyle = focusStroke || node.effectiveBorder || 'rgba(0,0,0,0.12)';
          ctx.lineWidth = focusStroke ? 1.8 : Math.max(1, node.borderWidth || 1.2);
          ctx.stroke();
        } else if (mode === 'strokeOnly') {
          ctx.shadowColor = 'transparent';
          ctx.strokeStyle = focusStroke || node.branchColor || '#8c7a5b';
          ctx.lineWidth = focusStroke ? 2 : 1.6;
          ctx.stroke();
        }

        // Only text-only topics need a separate focus outline.
        if ((focusStroke && mode === 'none') || (!focusStroke && isHovered)) {
          ctx.shadowColor = 'transparent';
          drawRoundedRect(ctx, x - 2, y - 2, node.width + 4, node.height + 4, node.depth === 0 ? 13 : 10);
          ctx.strokeStyle = focusStroke || 'rgba(229,169,0,0.28)';
          ctx.lineWidth = 1.5;
          ctx.stroke();
        }

        // Title text (hidden while inline textarea is open for this node)
        if (editingTopicId !== node.id) {
          ctx.shadowColor = 'transparent';
          const weight = node.bold || node.depth === 0 ? 600 : 500;
          const fontSize = Math.max(11, node.fontSize || (node.depth === 0 ? 15 : 13));
          ctx.font = `${node.italic ? 'italic ' : ''}${weight} ${fontSize}px -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif`;
          ctx.fillStyle = node.effectiveText || (darkCanvas ? '#F5F2EB' : '#1F1D19');
          ctx.textAlign = 'center';
          ctx.textBaseline = 'middle';
          const rawTitle = linkedTitles.get(node.id)?.title ?? formatForDisplay(node.title ?? '');
          const lineH = fontSize * 1.32;
          const maxTextWidth = Math.max(24, node.width - 18);
          const maxLines = Math.max(1, Math.floor((node.height - 6) / lineH));
          const lines = wrapCanvasText(ctx, rawTitle, maxTextWidth, maxLines);
          const startY = y + node.height / 2 - ((lines.length - 1) * lineH) / 2;
          for (let li = 0; li < lines.length; li += 1) {
            ctx.fillText(lines[li], x + node.width / 2, startY + li * lineH);
          }
        }

        // Match the live Canvas2D transform during panning and animated reflow.
        const badge = badges.current.get(node.id);
        const { zoom } = activeCamera;
        if (badge) {
          const br = pillBadgeRect({ ...node, x, y });
          badge.style.transform = `translate(${activeCamera.x + br.x * zoom}px, ${activeCamera.y + br.y * zoom}px) scale(${zoom})`;
        }
        if (node.id === pulseTopicId && pulseBox.current) {
          pulseBox.current.style.transform = `translate(${activeCamera.x + x * zoom}px, ${activeCamera.y + y * zoom}px) scale(${zoom})`;
        }

        // Collapse pill (always shown when collapsed; shown on hover/select when expanded & has children)
        if (node.childCount > 0 && (node.collapsed || isHovered || isSelected)) {
          const cp = collapsePillRect({ ...node, x, y });
          ctx.shadowColor = 'transparent';
          ctx.beginPath();
          ctx.arc(cp.cx, cp.cy, cp.r, 0, Math.PI * 2);
          ctx.fillStyle = node.collapsed ? (node.branchColor || '#B47B00') : (darkCanvas ? '#2c2924' : '#FFFFFF');
          ctx.fill();
          ctx.strokeStyle = node.branchColor || '#B47B00';
          ctx.lineWidth = 1.4;
          ctx.stroke();
          ctx.font = '600 10px -apple-system, BlinkMacSystemFont, sans-serif';
          ctx.fillStyle = node.collapsed ? '#FFFFFF' : (node.branchColor || '#855B00');
          ctx.textAlign = 'center';
          ctx.textBaseline = 'middle';
          ctx.fillText(node.collapsed ? String(node.childCount) : '−', cp.cx, cp.cy + 0.5);
        }

        // Quick-add "+" orb on hover/selected
        if ((isHovered || isSelected) && !activeDrag?.active && !editingTopicId) {
          const qa = quickAddRect({ ...node, x, y }, sheet.skeletonKey ?? sheet.skeleton);
          ctx.shadowColor = 'rgba(0,0,0,0.12)';
          ctx.shadowBlur = 4;
          ctx.beginPath();
          ctx.arc(qa.cx, qa.cy, qa.r, 0, Math.PI * 2);
          ctx.fillStyle = darkCanvas ? '#2c2924' : '#FFFFFF';
          ctx.fill();
          ctx.shadowColor = 'transparent';
          ctx.strokeStyle = '#E5A900';
          ctx.lineWidth = 1.5;
          ctx.stroke();
          ctx.strokeStyle = darkCanvas ? '#E5A900' : '#855B00';
          ctx.lineWidth = 1.6;
          ctx.beginPath();
          ctx.moveTo(qa.cx - 3.8, qa.cy); ctx.lineTo(qa.cx + 3.8, qa.cy);
          ctx.moveTo(qa.cx, qa.cy - 3.8); ctx.lineTo(qa.cx, qa.cy + 3.8);
          ctx.stroke();
        }

        ctx.restore();
      }

      // 7. Drag ghost & drop cue
      if (activeDrag?.active) {
        const src = nodesById.get(activeDrag.sourceId);
        if (activeDrag.dropCue) {
          const dn = activeDrag.dropCue.node;
          ctx.save();
          if (activeDrag.dropCue.placement === 'child') {
            drawRoundedRect(ctx, dn.x - 4, dn.y - 4, dn.width + 8, dn.height + 8, 12);
            ctx.fillStyle = 'rgba(229,169,0,0.16)';
            ctx.fill();
            ctx.strokeStyle = '#E5A900';
            ctx.lineWidth = 2.2;
            ctx.stroke();
          } else if (activeDrag.dropCue.vertical) {
            const lx = activeDrag.dropCue.placement === 'before' ? dn.x - 5 : dn.x + dn.width + 5;
            ctx.strokeStyle = '#E5A900';
            ctx.lineWidth = 3;
            ctx.beginPath();
            ctx.moveTo(lx, dn.y);
            ctx.lineTo(lx, dn.y + dn.height);
            ctx.stroke();
            ctx.fillStyle = '#E5A900';
            ctx.beginPath();
            ctx.arc(lx, dn.y, 4, 0, Math.PI * 2);
            ctx.fill();
          } else {
            const ly = activeDrag.dropCue.placement === 'before' ? dn.y - 5 : dn.y + dn.height + 5;
            ctx.strokeStyle = '#E5A900';
            ctx.lineWidth = 3;
            ctx.beginPath();
            ctx.moveTo(dn.x, ly);
            ctx.lineTo(dn.x + dn.width, ly);
            ctx.stroke();
            ctx.fillStyle = '#E5A900';
            ctx.beginPath();
            ctx.arc(dn.x, ly, 4, 0, Math.PI * 2);
            ctx.fill();
          }
          ctx.restore();
        }
        if (src) {
          ctx.save();
          ctx.globalAlpha = 0.85;
          drawRoundedRect(ctx, activeDrag.currentWorld.x - src.width / 2, activeDrag.currentWorld.y - src.height / 2, src.width, src.height, 9);
          ctx.fillStyle = src.effectiveFill || '#FFFDF7';
          ctx.fill();
          ctx.strokeStyle = '#E5A900';
          ctx.lineWidth = 2;
          ctx.stroke();
          ctx.font = '600 13px -apple-system, BlinkMacSystemFont, sans-serif';
          ctx.fillStyle = src.effectiveText || '#1F1D19';
          ctx.textAlign = 'center';
          ctx.textBaseline = 'middle';
          const ghostTitle = linkedTitles.get(src.id)?.title ?? formatForDisplay(src.title ?? '');
          const ghostLines = wrapCanvasText(ctx, ghostTitle, Math.max(24, src.width - 16), Math.max(1, Math.floor((src.height - 6) / 17)));
          const ghostStartY = activeDrag.currentWorld.y - ((ghostLines.length - 1) * 17) / 2;
          for (let gi = 0; gi < ghostLines.length; gi += 1) {
            ctx.fillText(ghostLines[gi], activeDrag.currentWorld.x, ghostStartY + gi * 17);
          }
          ctx.restore();
        }
      }

      ctx.restore();
      animPositions.current = interp;

      if (rawT < 1) {
        scheduleFrame();
      } else if (reflowRef.current) {
        reflowRef.current = null;
      }
    };

    paintRef.current = scheduleFrame;
    scheduleFrame();
    return () => {
      disposed = true;
      cancelAnimationFrame(rafId);
      if (liveRafRef.current) {
        cancelAnimationFrame(liveRafRef.current);
        liveRafRef.current = 0;
      }
    };
  }, [layout, camera, viewport, selectedTopicId, selectedAnnotation, hoveredId, editingTopicId, linkedTitles, linkingFromId, nodesById, pulseTopicId, sheet.skeletonKey, sheet.skeleton]);

  const hitTest = useCallback((worldPt: Point) => {
    if (!layout) return null;
    const sheetSk = sheet.skeletonKey ?? sheet.skeleton;
    for (let i = layout.nodes.length - 1; i >= 0; i -= 1) {
      const node = layout.nodes[i];
      if (!linkingFromId && node.childCount > 0 && (node.collapsed || node.id === hoveredId || node.id === selectedTopicId)
        && hitRect(worldPt.x, worldPt.y, collapsePillRect(node, sheetSk), 3)) {
        return { kind: 'collapse' as const, node };
      }
      if (!linkingFromId && !editingTopicId && (node.id === hoveredId || node.id === selectedTopicId)
        && hitRect(worldPt.x, worldPt.y, quickAddRect(node, sheetSk), 3)) {
        return { kind: 'quickAdd' as const, node };
      }
      if (hitRect(worldPt.x, worldPt.y, node, 2)) {
        return { kind: 'node' as const, node };
      }
    }
    if (!linkingFromId) {
      // 1. Summary hit test (label pill or brace)
      for (const sum of layout.summaries ?? []) {
        const halfLabelW = Math.max(32, (sum.title ? sum.title.length * 7 : 24) + 12);
        const onLabel = Math.abs(worldPt.x - sum.labelX) <= halfLabelW && Math.abs(worldPt.y - sum.labelY) <= 15;
        const onBrace = Math.abs(worldPt.x - sum.braceX) <= 12 && worldPt.y >= sum.braceY1 - 6 && worldPt.y <= sum.braceY2 + 6;
        if (onLabel || onBrace) return { kind: 'annotation' as const, annotation: { kind: 'summary' as const, id: sum.id } };
      }
      // 2. Relationship hit test (midpoint label or sampled Bezier curve)
      for (const rel of layout.relationships ?? []) {
        const mx = 0.125 * rel.p0.x + 0.375 * rel.c1.x + 0.375 * rel.c2.x + 0.125 * rel.p3.x;
        const my = 0.125 * rel.p0.y + 0.375 * rel.c1.y + 0.375 * rel.c2.y + 0.125 * rel.p3.y;
        if (rel.title && Math.abs(worldPt.x - mx) <= Math.max(30, rel.title.length * 6 + 10) && Math.abs(worldPt.y - my) <= 14) {
          return { kind: 'annotation' as const, annotation: { kind: 'relationship' as const, id: rel.id } };
        }
        let prev = rel.p0;
        for (let step = 1; step <= 16; step += 1) {
          const t = step / 16;
          const u = 1 - t;
          const cur = {
            x: u * u * u * rel.p0.x + 3 * u * u * t * rel.c1.x + 3 * u * t * t * rel.c2.x + t * t * t * rel.p3.x,
            y: u * u * u * rel.p0.y + 3 * u * u * t * rel.c1.y + 3 * u * t * t * rel.c2.y + t * t * t * rel.p3.y,
          };
          const dx = cur.x - prev.x, dy = cur.y - prev.y, l2 = dx * dx + dy * dy;
          const proj = l2 > 0.001 ? Math.max(0, Math.min(1, ((worldPt.x - prev.x) * dx + (worldPt.y - prev.y) * dy) / l2)) : 0;
          const dist = Math.hypot(worldPt.x - (prev.x + proj * dx), worldPt.y - (prev.y + proj * dy));
          if (dist <= 9) return { kind: 'annotation' as const, annotation: { kind: 'relationship' as const, id: rel.id } };
          prev = cur;
        }
      }
      // 3. Boundary hit test (title pill or border edges)
      for (const b of layout.boundaries ?? []) {
        if (b.title && worldPt.x >= b.x + 8 && worldPt.x <= b.x + Math.max(60, b.title.length * 8 + 26) && worldPt.y >= b.y - 13 && worldPt.y <= b.y + 11) {
          return { kind: 'annotation' as const, annotation: { kind: 'boundary' as const, id: b.id } };
        }
        const inOuter = worldPt.x >= b.x - 8 && worldPt.x <= b.x + b.width + 8 && worldPt.y >= b.y - 8 && worldPt.y <= b.y + b.height + 8;
        const nearEdge = Math.abs(worldPt.x - b.x) <= 9 || Math.abs(worldPt.x - (b.x + b.width)) <= 9
          || Math.abs(worldPt.y - b.y) <= 9 || Math.abs(worldPt.y - (b.y + b.height)) <= 9;
        if (inOuter && nearEdge) return { kind: 'annotation' as const, annotation: { kind: 'boundary' as const, id: b.id } };
      }
    }
    return null;
  }, [layout, editingTopicId, linkingFromId, hoveredId, selectedTopicId, noteTitlesByTopicId, sheet.skeletonKey, sheet.skeleton]);

  const dragDescendantsCacheRef = useRef<{ source: MindTopic; ids: Set<string> } | null>(null);
  const getDragExcludedIds = useCallback((sourceId: string): Set<string> => {
    const source = topicsById.get(sourceId);
    if (!source) return new Set([sourceId]);
    const cached = dragDescendantsCacheRef.current;
    if (cached?.source === source) return cached.ids;
    const ids = new Set<string>();
    walkTopics(source, node => ids.add(node.id));
    dragDescendantsCacheRef.current = { source, ids };
    return ids;
  }, [topicsById]);

  const computeDropCue = useCallback((sourceId: string, worldPt: Point): DropCue | null => {
    if (!layout) return null;
    const excluded = getDragExcludedIds(sourceId);
    const sheetSk = sheet.skeletonKey ?? sheet.skeleton;
    for (let i = layout.nodes.length - 1; i >= 0; i -= 1) {
      const node = layout.nodes[i];
      if (excluded.has(node.id)) continue;
      if (hitRect(worldPt.x, worldPt.y, node, 12)) {
        const vertical = isVerticalSkeleton(node, sheetSk);
        if (node.id === sheet.root.id) return { targetId: node.id, placement: 'child', node, vertical };
        const ratio = vertical
          ? (worldPt.x - node.x) / Math.max(1, node.width)
          : (worldPt.y - node.y) / Math.max(1, node.height);
        const placement = ratio < 0.25 ? 'before' : ratio > 0.75 ? 'after' : 'child';
        return { targetId: node.id, placement, node, vertical };
      }
    }
    return null;
  }, [layout, sheet.root, sheet.skeletonKey, sheet.skeleton, getDragExcludedIds]);

  const handlePointerDown = (event: ReactPointerEvent<HTMLDivElement>) => {
    if (event.button !== 0) return;
    if (event.target instanceof HTMLTextAreaElement) return;
    if (editingTopicId) commitActiveEdit();
    hostRef.current?.focus({ preventScroll: true });
    const worldPt = screenToWorld(event.clientX, event.clientY);
    const hit = hitTest(worldPt);
    if (hit?.kind === 'collapse') {
      event.stopPropagation();
      onToggleCollapse(hit.node.id);
      return;
    }
    if (hit?.kind === 'quickAdd') {
      event.stopPropagation();
      onAddChild(hit.node.id);
      return;
    }
    if (hit?.kind === 'node') {
      event.stopPropagation();
      onSelectAnnotation?.(null);
      if (linkingFromId && linkingFromId !== hit.node.id && onCompleteLink) {
        onCompleteLink(linkingFromId, hit.node.id);
        return;
      }
      onSelectTopic(hit.node.id);
      if (hit.node.id !== sheet.root.id) {
        event.currentTarget.setPointerCapture(event.pointerId);
        dragStateRef.current = {
          sourceId: hit.node.id,
          startScreen: { x: event.clientX, y: event.clientY },
          currentWorld: worldPt,
          active: false,
          dropCue: null,
        };
      }
      return;
    }
    if (hit?.kind === 'annotation') {
      event.stopPropagation();
      onSelectTopic(null);
      onSelectAnnotation?.(hit.annotation);
      return;
    }
    // Background pan
    onSelectTopic(null);
    onSelectAnnotation?.(null);
    event.currentTarget.setPointerCapture(event.pointerId);
    panState.current = { start: { x: event.clientX, y: event.clientY }, origin: { ...cameraRef.current } };
  };

  const handlePointerMove = (event: ReactPointerEvent<HTMLDivElement>) => {
    if (panState.current) {
      const dx = event.clientX - panState.current.start.x;
      const dy = event.clientY - panState.current.start.y;
      cameraRef.current = {
        x: panState.current.origin.x + dx,
        y: panState.current.origin.y + dy,
        zoom: panState.current.origin.zoom,
      };
      scheduleLivePaint();
      return;
    }
    const worldPt = screenToWorld(event.clientX, event.clientY);
    const liveDrag = dragStateRef.current;
    if (liveDrag) {
      const dist = Math.hypot(event.clientX - liveDrag.startScreen.x, event.clientY - liveDrag.startScreen.y);
      const active = liveDrag.active || dist > 6;
      dragStateRef.current = {
        ...liveDrag,
        active,
        currentWorld: worldPt,
        dropCue: active ? computeDropCue(liveDrag.sourceId, worldPt) : null,
      };
      if (active) scheduleLivePaint();
      return;
    }
    const hit = hitTest(worldPt);
    const nextHover = hit && hit.kind !== 'annotation' ? hit.node.id : null;
    if (nextHover !== hoveredId) setHoveredId(nextHover);
  };

  const handlePointerUp = () => {
    if (panState.current) {
      panState.current = null;
      setCamera({ ...cameraRef.current });
      return;
    }
    const liveDrag = dragStateRef.current;
    if (liveDrag) {
      dragStateRef.current = null;
      if (liveDrag.active && liveDrag.dropCue) {
        onReparent(liveDrag.sourceId, liveDrag.dropCue.targetId, liveDrag.dropCue.placement);
      }
      scheduleLivePaint();
    }
  };

  const handlePointerCancel = () => {
    if (panState.current) {
      panState.current = null;
      setCamera({ ...cameraRef.current });
    }
    if (dragStateRef.current) {
      dragStateRef.current = null;
      scheduleLivePaint();
    }
  };

  const handleDoubleClick = (event: ReactPointerEvent<HTMLDivElement>) => {
    if (event.target instanceof HTMLTextAreaElement) return;
    const worldPt = screenToWorld(event.clientX, event.clientY);
    const hit = hitTest(worldPt);
    if (hit?.kind === 'node') {
      event.stopPropagation();
      onStartEdit(hit.node.id);
    }
  };

  const handleContextMenu = (event: React.MouseEvent<HTMLDivElement>) => {
    event.preventDefault();
    const worldPt = screenToWorld(event.clientX, event.clientY);
    const hit = hitTest(worldPt);
    if (hit?.kind === 'node') {
      onSelectTopic(hit.node.id);
      onContextMenuTopic(hit.node.id, { x: event.clientX, y: event.clientY });
    }
  };

  const navigateArrow = (dir: 'ArrowUp' | 'ArrowDown' | 'ArrowLeft' | 'ArrowRight') => {
    if (!layout || !selectedTopicId) {
      if (sheet.root) onSelectTopic(sheet.root.id);
      return;
    }
    const curr = nodesById.get(selectedTopicId);
    if (!curr) return;
    const cx = curr.x + curr.width / 2;
    const cy = curr.y + curr.height / 2;
    let best: MindLayoutNode | null = null;
    let bestScore = Infinity;
    for (const cand of layout.nodes) {
      if (cand.id === curr.id) continue;
      const dx = cand.x + cand.width / 2 - cx;
      const dy = cand.y + cand.height / 2 - cy;
      if (dir === 'ArrowRight' && dx <= 8) continue;
      if (dir === 'ArrowLeft' && dx >= -8) continue;
      if (dir === 'ArrowDown' && dy <= 8) continue;
      if (dir === 'ArrowUp' && dy >= -8) continue;
      const primary = dir === 'ArrowLeft' || dir === 'ArrowRight' ? Math.abs(dx) : Math.abs(dy);
      const ortho = dir === 'ArrowLeft' || dir === 'ArrowRight' ? Math.abs(dy) : Math.abs(dx);
      const score = primary + ortho * 2.2;
      if (score < bestScore) { bestScore = score; best = cand; }
    }
    if (best) onSelectTopic(best.id);
  };

  const handleKeyDown = (event: ReactKeyboardEvent<HTMLDivElement>) => {
    if (editingTopicId || event.target instanceof HTMLTextAreaElement || event.target instanceof HTMLInputElement) return;
    if (event.nativeEvent.isComposing || event.keyCode === 229) return;
    const mod = event.metaKey || event.ctrlKey;
    const lower = event.key.toLowerCase();
    if (mod && lower === 'z') {
      event.preventDefault();
      event.stopPropagation();
      if (event.shiftKey) onRedo(); else onUndo();
      return;
    }
    if (mod && lower === 'y') {
      event.preventDefault();
      event.stopPropagation();
      onRedo();
      return;
    }
    if (mod && event.key === '0') { event.preventDefault(); event.stopPropagation(); fit(); return; }
    if (mod && (event.key === '=' || event.key === '+')) { event.preventDefault(); event.stopPropagation(); zoomBy(1.15); return; }
    if (mod && event.key === '-') { event.preventDefault(); event.stopPropagation(); zoomBy(1 / 1.15); return; }
    if (mod && event.key === '/' && selectedTopicId) { event.preventDefault(); event.stopPropagation(); onToggleCollapse(selectedTopicId); return; }
    if (mod && lower === 'o' && selectedTopicId) { event.preventDefault(); event.stopPropagation(); onOpenNoteForTopic(selectedTopicId); return; }
    if (event.key === 'Tab' && selectedTopicId) { event.preventDefault(); event.stopPropagation(); onAddChild(selectedTopicId); return; }
    if (event.key === 'Enter' && selectedTopicId) { event.preventDefault(); event.stopPropagation(); onAddSibling(selectedTopicId, event.shiftKey); return; }
    if ((event.key === 'F2' || event.key === ' ') && selectedTopicId) { event.preventDefault(); event.stopPropagation(); onStartEdit(selectedTopicId); return; }
    if ((event.key === 'Backspace' || event.key === 'Delete') && selectedAnnotation) {
      event.preventDefault(); event.stopPropagation(); onDeleteAnnotation?.(selectedAnnotation); return;
    }
    if ((event.key === 'Backspace' || event.key === 'Delete') && selectedTopicId && selectedTopicId !== sheet.root.id) {
      event.preventDefault(); event.stopPropagation(); onDeleteTopic(selectedTopicId); return;
    }
    if (event.key === 'ArrowUp' || event.key === 'ArrowDown' || event.key === 'ArrowLeft' || event.key === 'ArrowRight') {
      event.preventDefault(); event.stopPropagation(); navigateArrow(event.key); return;
    }
    if (event.key === 'Escape') {
      event.preventDefault();
      event.stopPropagation();
      if (linkingFromId) onCancelLink?.();
      else { onSelectTopic(null); onSelectAnnotation?.(null); }
      return;
    }
    if (!mod && !event.altKey && event.key.length === 1 && selectedTopicId) {
      event.preventDefault();
      event.stopPropagation();
      onStartEdit(selectedTopicId, event.key);
    }
  };

  const editorStyle = editingNode ? {
    left: camera.x + editingNode.x * camera.zoom,
    top: camera.y + editingNode.y * camera.zoom,
    width: Math.max(120, Math.round(editingNode.width * camera.zoom)),
    height: Math.max(28, Math.round(editingNode.height * camera.zoom)),
    fontSize: Math.max(12, Math.round((editingNode.fontSize || 13) * camera.zoom)),
  } : undefined;

  const pulsing = pulseTopicId && nodesById.get(pulseTopicId);
  // Keep selected node visible when navigating via keyboard or adding new nodes
  useEffect(() => {
    if (!selectedTopicId || !layout || viewport.width <= 0 || viewport.height <= 0) return;
    const node = nodesById.get(selectedTopicId);
    if (!node) return;
    const sx = node.x * camera.zoom + camera.x;
    const sy = node.y * camera.zoom + camera.y;
    const sw = node.width * camera.zoom;
    const sh = node.height * camera.zoom;
    const margin = 48;
    const outOfView = sx < margin || sy < margin || sx + sw > viewport.width - margin || sy + sh > viewport.height - margin;
    if (outOfView) {
      setCamera(prev => ({
        ...prev,
        x: viewport.width / 2 - (node.x + node.width / 2) * prev.zoom,
        y: viewport.height / 2 - (node.y + node.height / 2) * prev.zoom,
      }));
    }
  }, [selectedTopicId, layout]);

  return <div ref={hostRef} className={'mind-canvas-host' + (linkingFromId ? ' is-linking' : '')} tabIndex={0}
    onCompositionStart={() => {
      if (selectedTopicId && !editingTopicId && !linkingFromId) {
        onStartEdit(selectedTopicId, '');
      }
    }}
    onPointerDown={handlePointerDown}
    onPointerMove={handlePointerMove}
    onPointerUp={handlePointerUp}
    onPointerCancel={handlePointerCancel}
    onLostPointerCapture={handlePointerCancel}
    onDoubleClick={handleDoubleClick}
    onContextMenu={handleContextMenu}
    onKeyDown={handleKeyDown}>
    <canvas ref={canvasRef} className="mind-canvas-el" />
    {pulsing && <div key={pulsing.id} ref={pulseBox} className="mind-arrival" data-link-pulse="true"
      style={{ width: pulsing.width, height: pulsing.height }}/>}
    {!linkingFromId && Array.from(linkedTitles, ([id, binding]) =>
      <button type="button" key={id} title={binding.label} aria-label={binding.label}
        className={'mind-note-link ax-xview-chip' + (binding.isDetached ? ' is-detached' : '')}
        ref={el => { if (el) badges.current.set(id, el); else badges.current.delete(id); }}
        onPointerDown={e => e.stopPropagation()} onDoubleClick={e => e.stopPropagation()}
        onKeyDown={e => e.stopPropagation()}
        onClick={e => { e.stopPropagation(); commitActiveEdit(); onSelectTopic(id); onOpenNoteForTopic(id); }}>
        <FileText size={12}/>
      </button>)}

    {editingTopicId && editingNode && editorStyle && (
      <textarea ref={el => {
        editorRef.current = el;
        if (el) {
          el.style.height = 'auto';
          const minH = typeof editorStyle.height === 'number' ? editorStyle.height : 32;
          el.style.height = `${Math.min(260, Math.max(minH, el.scrollHeight))}px`;
        }
      }} className="mind-inline-editor" style={{ ...editorStyle, overflowY: 'auto' }} value={editDraft}
        onChange={e => {
          setEditDraft(e.target.value);
          const el = e.currentTarget;
          el.style.height = 'auto';
          const minH = typeof editorStyle.height === 'number' ? editorStyle.height : 32;
          el.style.height = `${Math.min(260, Math.max(minH, el.scrollHeight))}px`;
        }}
        onBlur={() => {
          if (editEndedRef.current) return;
          editEndedRef.current = true;
          const rawFallback = topicsByIdRef.current.get(editingTopicId)?.title ?? editingNode.title;
          onCommitEdit(editingTopicId, editDraft.trim() || rawFallback);
        }}
        onKeyDown={e => {
          e.stopPropagation();
          if (isImeEvent(e)) return;
          if (e.key === 'Escape') {
            e.preventDefault();
            editEndedRef.current = true;
            onCancelEdit();
            hostRef.current?.focus();
          } else if (isNewlineShortcut(e)) {
            if (!e.shiftKey) {
              e.preventDefault();
              const target = e.currentTarget;
              const start = target.selectionStart ?? editDraft.length;
              const end = target.selectionEnd ?? editDraft.length;
              const next = editDraft.slice(0, start) + '\n' + editDraft.slice(end);
              flushSync(() => setEditDraft(next));
              target.setSelectionRange(start + 1, start + 1);
            }
          } else if (isPlainEnter(e)) {
            e.preventDefault();
            if (editEndedRef.current) return;
            editEndedRef.current = true;
            const rawFallback = topicsByIdRef.current.get(editingTopicId)?.title ?? editingNode.title;
            onCommitEdit(editingTopicId, editDraft.trim() || rawFallback);
            hostRef.current?.focus();
          } else if (e.key === 'Tab') {
            e.preventDefault();
            if (editEndedRef.current) return;
            editEndedRef.current = true;
            const rawFallback = topicsByIdRef.current.get(editingTopicId)?.title ?? editingNode.title;
            onCommitEdit(editingTopicId, editDraft.trim() || rawFallback);
            onAddChild(editingTopicId);
          }
        }} />
    )}
  </div>;
});
