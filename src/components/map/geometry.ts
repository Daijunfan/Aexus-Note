import { NODE_MIN_HEIGHT, NODE_WIDTH } from './types';
import type { MapEdge, MapNode, Point, Viewport } from './types';

export interface Bezier { start: Point; control1: Point; control2: Point; end: Point }
export const clamp = (value: number, minimum: number, maximum: number): number =>
  Math.min(maximum, Math.max(minimum, value));

export function worldToScreen(point: Point, viewport: Viewport): Point {
  return { x: point.x * viewport.zoom + viewport.pan.x, y: point.y * viewport.zoom + viewport.pan.y };
}
export function screenToWorld(point: Point, viewport: Viewport): Point {
  const zoom = Math.max(0.01, viewport.zoom);
  return { x: (point.x - viewport.pan.x) / zoom, y: (point.y - viewport.pan.y) / zoom };
}
export function viewportCenter(viewport: Viewport): Point {
  return screenToWorld({ x: viewport.width / 2, y: viewport.height / 2 }, viewport);
}
export function freeNodePosition(origin: Point, nodes: readonly MapNode[]): Point {
  // Search successive rings around the requested point, leaving room for the connector and binding badge.
  for (let radius = 0; ; radius++) {
    const offsets = [0];
    for (let i = 1; i <= radius; i++) offsets.push(i, -i);
    for (const column of offsets) {
      for (const row of offsets) {
        if (Math.max(Math.abs(row), Math.abs(column)) !== radius) continue;
        const x = origin.x + column * (NODE_WIDTH + 36), y = origin.y + row * (NODE_MIN_HEIGHT + 40);
        if (!nodes.some(node => Math.abs(node.x - x) < NODE_WIDTH + 16 && Math.abs(node.y - y) < NODE_MIN_HEIGHT + 24)) return { x, y };
      }
    }
  }
}
export function zoomAround(viewport: Viewport, proposed: number, anchor?: Point): Viewport {
  const zoom = clamp(proposed, 0.35, 2.2);
  const ratio = zoom / Math.max(0.01, viewport.zoom);
  const pivot = anchor ?? { x: viewport.width / 2, y: viewport.height / 2 };
  return {
    ...viewport, zoom,
    pan: { x: pivot.x - (pivot.x - viewport.pan.x) * ratio, y: pivot.y - (pivot.y - viewport.pan.y) * ratio },
  };
}
export function fitViewport(nodes: readonly MapNode[], viewport: Viewport): Viewport {
  if (nodes.length === 0) return { ...viewport, pan: { x: 0, y: 0 }, zoom: 1 };
  let minX = Infinity, maxX = -Infinity, minY = Infinity, maxY = -Infinity;
  for (const { x, y } of nodes) {
    minX = Math.min(minX, x); maxX = Math.max(maxX, x);
    minY = Math.min(minY, y); maxY = Math.max(maxY, y);
  }
  const contentWidth = Math.max(240, maxX - minX + NODE_WIDTH + 120);
  const contentHeight = Math.max(180, maxY - minY + 180);
  const zoom = clamp(Math.min(Math.max(320, viewport.width - 80) / contentWidth,
    Math.max(260, viewport.height - 100) / contentHeight), 0.45, 1.05);
  return {
    ...viewport, zoom,
    pan: { x: viewport.width / 2 - (minX + maxX) / 2 * zoom, y: viewport.height / 2 - (minY + maxY) / 2 * zoom },
  };
}
export interface NodeSize { width: number; height: number }

export function edgeGeometry(
  startCenter: Point,
  endCenter: Point,
  zoom: number,
  clipEnd = true,
  startSize?: NodeSize,
  endSize?: NodeSize,
): Bezier {
  const startHalfW = (startSize?.width ?? NODE_WIDTH) * zoom / 2 + 3;
  const startHalfH = (startSize?.height ?? NODE_MIN_HEIGHT) * zoom / 2 + 5;
  const endHalfW = (endSize?.width ?? NODE_WIDTH) * zoom / 2 + 3;
  const endHalfH = (endSize?.height ?? NODE_MIN_HEIGHT) * zoom / 2 + 5;
  const dx = endCenter.x - startCenter.x, dy = endCenter.y - startCenter.y;
  const boundary = (center: Point, vx: number, vy: number, hw: number, hh: number): Point => {
    if (Math.abs(vx) <= .5 && Math.abs(vy) <= .5) return center;
    const scale = Math.min(Math.abs(vx) > 0.001 ? hw / Math.abs(vx) : Infinity,
      Math.abs(vy) > 0.001 ? hh / Math.abs(vy) : Infinity);
    return { x: center.x + vx * scale, y: center.y + vy * scale };
  };
  const start = boundary(startCenter, dx, dy, startHalfW, startHalfH);
  const end = clipEnd ? boundary(endCenter, -dx, -dy, endHalfW, endHalfH) : endCenter;
  const length = clamp(Math.hypot(end.x - start.x, end.y - start.y) * 0.28, 24 * zoom, 90 * zoom);
  if (Math.abs(end.x - start.x) >= Math.abs(end.y - start.y)) {
    const sign = end.x >= start.x ? 1 : -1;
    return { start, control1: { x: start.x + sign * length, y: start.y },
      control2: { x: end.x - sign * length, y: end.y }, end };
  }
  const sign = end.y >= start.y ? 1 : -1;
  return { start, control1: { x: start.x, y: start.y + sign * length },
    control2: { x: end.x, y: end.y - sign * length }, end };
}
export function bezierPoint(curve: Bezier, t: number): Point {
  const u = 1 - t;
  return {
    x: u ** 3 * curve.start.x + 3 * u ** 2 * t * curve.control1.x + 3 * u * t ** 2 * curve.control2.x + t ** 3 * curve.end.x,
    y: u ** 3 * curve.start.y + 3 * u ** 2 * t * curve.control1.y + 3 * u * t ** 2 * curve.control2.y + t ** 3 * curve.end.y,
  };
}
export function bezierPath(curve: Bezier): string {
  const { start, control1, control2, end } = curve;
  return `M ${start.x} ${start.y} C ${control1.x} ${control1.y} ${control2.x} ${control2.y} ${end.x} ${end.y}`;
}
export function arrowPath(tip: Point, tail: Point, zoom: number): string {
  const angle = Math.atan2(tip.y - tail.y, tip.x - tail.x);
  const length = Math.max(8, 10 * zoom);
  const spread = Math.PI / 6.5;
  const left = { x: tip.x - length * Math.cos(angle - spread), y: tip.y - length * Math.sin(angle - spread) };
  const right = { x: tip.x - length * Math.cos(angle + spread), y: tip.y - length * Math.sin(angle + spread) };
  return `M ${tip.x} ${tip.y} L ${left.x} ${left.y} L ${right.x} ${right.y} Z`;
}
function segmentDistance(point: Point, start: Point, end: Point): number {
  const dx = end.x - start.x, dy = end.y - start.y, squared = dx * dx + dy * dy;
  if (squared <= 0.001) return Math.hypot(point.x - start.x, point.y - start.y);
  const t = clamp(((point.x - start.x) * dx + (point.y - start.y) * dy) / squared, 0, 1);
  return Math.hypot(point.x - (start.x + t * dx), point.y - (start.y + t * dy));
}
export function hitTestEdge(
  point: Point,
  edges: readonly MapEdge[],
  nodes: ReadonlyMap<string, MapNode>,
  viewport: Viewport,
  nodeSizes?: ReadonlyMap<string, NodeSize>,
): MapEdge | null {
  let best: MapEdge | null = null, distance = 13;
  for (const edge of edges) {
    const source = nodes.get(edge.sourceNodeId), target = nodes.get(edge.targetNodeId);
    if (!source || !target) continue;
    const curve = edgeGeometry(
      worldToScreen(source, viewport),
      worldToScreen(target, viewport),
      viewport.zoom,
      true,
      nodeSizes?.get(source.id),
      nodeSizes?.get(target.id),
    );
    let previous = curve.start;
    for (let step = 1; step <= 16; step += 1) {
      const current = bezierPoint(curve, step / 16);
      const candidate = segmentDistance(point, previous, current);
      if (candidate < distance) { distance = candidate; best = edge; }
      previous = current;
    }
  }
  return best;
}
export function hitTestNode(
  point: Point,
  nodes: readonly MapNode[],
  excludingId: string,
  nodeSizes?: ReadonlyMap<string, NodeSize>,
): MapNode | null {
  return nodes.find(node => {
    if (node.id === excludingId) return false;
    const sz = nodeSizes?.get(node.id);
    const w = sz?.width ?? NODE_WIDTH;
    const h = sz?.height ?? NODE_MIN_HEIGHT;
    return Math.abs(point.x - node.x) <= w / 2 + 18
      && Math.abs(point.y - node.y) <= h / 2 + 24;
  }) ?? null;
}
