import { forwardRef, useCallback, useEffect, useId, useImperativeHandle, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { Minus, Plus } from 'lucide-react';
import type { KeyboardEvent as ReactKeyboardEvent, PointerEvent as ReactPointerEvent, ReactNode } from 'react';
import { clamp, fitViewport, hitTestEdge, hitTestNode, screenToWorld, viewportCenter, worldToScreen, zoomAround } from './geometry';
import { MapEdgeLabel, MapEdgeLayer, MapNodeCard } from './MapObjects';
import { useArrivalPulse } from './navigation';
import { isTextInput } from './platform';
import { NODE_WIDTH } from './types';
import type { MapDocument, MapNode, NoteSummary, Point, Selection, Translate, Viewport } from './types';

export interface MapCanvasHandle { focusNode: (nodeId: string) => void; fit: () => void; zoom: (delta: number) => void; newNodePoint: (anchor?: Point) => Point; focus: () => void }
interface MapCanvasProps {
  map: MapDocument; selection: Selection; editing: Selection; openNoteNodeId: string | null; translate: Translate;
  bindingTitles: ReadonlyMap<string, Pick<NoteSummary, 'title' | 'path'> | undefined>; children?: ReactNode;
  onSelect: (selection: Selection) => void; onEdit: (selection: Selection) => void;
  onRenameNode: (id: string, title: string) => void; onRenameEdge: (id: string, label: string) => void;
  onMoveNode: (id: string, point: Point) => void; onCreateNode: (point: Point, sourceId?: string) => void;
  onConnect: (sourceId: string, targetId: string) => void; onOpenNote: (nodeId: string) => void;
  onOpenLink: (mapId: string) => void;
  onContext: (point: Point, nodeId?: string) => void; onKeyDown: (event: ReactKeyboardEvent<HTMLDivElement>) => void;
}
type Gesture =
  | { kind: 'pan'; pointerId: number; start: Point; pan: Point; moved: boolean }
  | { kind: 'node'; pointerId: number; start: Point; node: MapNode; moved: boolean; current: Point }
  | { kind: 'connect'; pointerId: number; start: Point; node: MapNode; cursor: Point; target: string | null; moved: boolean };

// Limit transient changes to screen-space arrow size and clipping insets.
const MAX_PROJECTION_SCALE = 1.35;

export const MapCanvas = forwardRef<MapCanvasHandle, MapCanvasProps>(function MapCanvas(props, forwardedRef) {
  const { map, translate: t } = props;
  const canvas = useRef<HTMLDivElement>(null);
  const [{ viewport, projectionZoom, fitted }, setCamera] = useState({
    viewport: { pan: { x: 0, y: 0 }, zoom: 1, width: 900, height: 640 },
    projectionZoom: 1, fitted: true,
  });
  const viewportRef = useRef<Viewport>(viewport);
  const followsContent = useRef(true);
  const [pulseNodeId, pulse] = useArrivalPulse(map.id);
  const focusFrame = useRef(0);
  const propsRef = useRef(props); propsRef.current = props;
  const gesture = useRef<Gesture | null>(null);
  const [liveGesture, setLiveGesture] = useState<Gesture | null>(null);
  const frame = useRef<number | null>(null);
  const suppressClickUntil = useRef(0);
  const gridId = useId().replace(/:/g, '');
  const settleFrame = useRef<number | null>(null);
  const cancelCamera = useCallback(() => {
    cancelAnimationFrame(focusFrame.current);
    if (settleFrame.current !== null) cancelAnimationFrame(settleFrame.current);
    settleFrame.current = null;
  }, []);
  const publishViewport = useCallback((next: Viewport) => {
    cancelCamera();
    viewportRef.current = next;
    setCamera({ viewport: next, projectionZoom: next.zoom, fitted: followsContent.current });
  }, [cancelCamera]);
  const applyViewport = useCallback((next: Viewport) => {
    cancelAnimationFrame(focusFrame.current);
    const current = viewportRef.current;
    if (next.zoom === current.zoom && next.pan.x === current.pan.x && next.pan.y === current.pan.y) return;
    followsContent.current = false;
    // React batches the camera updates. Keep the live coordinates for the next
    // input, without adding a second animation frame before projecting a wheel.
    viewportRef.current = next;
    setCamera(previous => {
      const ratio = next.zoom / previous.projectionZoom;
      const rebase = ratio > MAX_PROJECTION_SCALE || ratio < 1 / MAX_PROJECTION_SCALE;
      return { viewport: next, projectionZoom: rebase ? next.zoom : previous.projectionZoom, fitted: false };
    });
    if (next.zoom === current.zoom) return;
    // Wait for a quiet input interval AND several frames even on a slow display.
    // An idle canvas has no running frame loop or timer.
    if (settleFrame.current !== null) cancelAnimationFrame(settleFrame.current);
    const started = performance.now();
    let frames = 0;
    const settle = () => {
      if (++frames < 3 || performance.now() - started < 50) {
        settleFrame.current = requestAnimationFrame(settle);
        return;
      }
      settleFrame.current = null;
      setCamera(state => state.projectionZoom === state.viewport.zoom
        ? state : { ...state, projectionZoom: state.viewport.zoom });
    };
    settleFrame.current = requestAnimationFrame(settle);
  }, []);
  const measure = useCallback((forceFit = false) => {
    const target = canvas.current;
    if (!target) return;
    const size = getComputedStyle(target);
    // Preserve fractional layout pixels so hit testing and drag increments use the painted scale.
    const width = parseFloat(size.width), height = parseFloat(size.height), current = viewportRef.current;
    if (!(width > 0 && height > 0) || (!forceFit && width === current.width && height === current.height)) return;
    const resized = { ...current, width, height };
    // The element already excludes the split handle and note. Fit its actual content box.
    if (followsContent.current) {
      publishViewport(fitViewport(propsRef.current.map.nodes, resized));
      return;
    }
    // A hand-positioned camera keeps its zoom and the world point under its center.
    const dx = (width - current.width) / 2, dy = (height - current.height) / 2;
    const drag = gesture.current;
    if (drag?.kind === 'pan') gesture.current = { ...drag, pan: { x: drag.pan.x + dx, y: drag.pan.y + dy } };
    publishViewport({ ...resized, pan: { x: current.pan.x + dx, y: current.pan.y + dy } });
  }, [publishViewport]);
  const fit = useCallback(() => { followsContent.current = true; measure(true); }, [measure]);
  useLayoutEffect(() => {
    gesture.current = null; setLiveGesture(null); fit();
  }, [map.id, fit]);
  useLayoutEffect(() => { measure(); }, [props.openNoteNodeId, measure]);
  useLayoutEffect(() => {
    const target = canvas.current;
    if (!target) return;
    const observer = new ResizeObserver(() => measure()); observer.observe(target);
    return () => observer.disconnect();
  }, [measure]);
  const localPoint = useCallback((event: { clientX: number; clientY: number }): Point => {
    const bounds = canvas.current?.getBoundingClientRect();
    const current = viewportRef.current;
    return bounds && bounds.width > 0 && bounds.height > 0
      ? { x: (event.clientX - bounds.left) * current.width / bounds.width, y: (event.clientY - bounds.top) * current.height / bounds.height }
      : { x: 0, y: 0 };
  }, []);
  useImperativeHandle(forwardedRef, () => ({
    fit, zoom: delta => applyViewport(zoomAround(viewportRef.current, viewportRef.current.zoom + delta)),
    focusNode: nodeId => {
      const node = propsRef.current.map.nodes.find(item => item.id === nodeId);
      if (!node) return;
      followsContent.current = false;
      propsRef.current.onSelect({ kind: 'node', id: nodeId });
      pulse(nodeId);
      const start = viewportRef.current;
      const zoom = clamp(start.zoom, .9, 1.25);
      const since = performance.now();
      const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
      const step = (now: number) => {
        const k = reduced ? 1 : 1 - Math.pow(1 - clamp((now - since) / 220, 0, 1), 3);
        const { width, height } = viewportRef.current;
        const x = width / 2 - node.x * zoom, y = height / 2 - node.y * zoom;
        publishViewport({ width, height, zoom: start.zoom + (zoom - start.zoom) * k,
          pan: { x: start.pan.x + (x - start.pan.x) * k, y: start.pan.y + (y - start.pan.y) * k } });
        if (k < 1) focusFrame.current = requestAnimationFrame(step);
      };
      step(since);
    },
    focus: () => canvas.current?.focus({ preventScroll: true }),
    newNodePoint: anchor => {
      const view = viewportRef.current;
      return anchor ? screenToWorld(localPoint({ clientX: anchor.x, clientY: anchor.y }), view) : viewportCenter(view);
    },
  }), [fit, applyViewport, localPoint, publishViewport, pulse]);
  const editingNode = props.editing?.kind === 'node' ? props.editing.id : null;
  const editScale = editingNode ? Math.max(1, 1 / viewport.zoom) : 1;
  useLayoutEffect(() => {
    if (!editingNode) return;
    const view = viewportRef.current, point = propsRef.current.map.nodes.find(node => node.id === editingNode);
    if (!point) return;
    // Keep the inline title visible without moving existing nodes or changing the user's zoom.
    const screen = worldToScreen(point, view);
    const side = Math.min(view.width / 2, NODE_WIDTH * Math.max(1, view.zoom) / 2 + 20);
    const top = Math.min(view.height / 2, 40 * Math.max(1, view.zoom) + 12);
    const dx = clamp(screen.x, side, view.width - side) - screen.x;
    const dy = clamp(screen.y, top, Math.max(top, view.height - top - 80)) - screen.y;
    if (dx || dy) applyViewport({ ...view, pan: { x: view.pan.x + dx, y: view.pan.y + dy } });
  }, [editingNode, applyViewport]);
  useEffect(() => {
    const target = canvas.current;
    if (!target) return;
    const wheel = (event: WheelEvent) => {
      if (isTextInput(event.target)) return;
      event.preventDefault();
      const current = viewportRef.current;
      const precise = event.deltaMode === WheelEvent.DOM_DELTA_PIXEL;
      if (event.ctrlKey || event.metaKey || event.altKey) {
        // Swift's Command/Option gestures zoom about the canvas center.
        // Retain pointer anchoring for the cross-platform Ctrl+wheel shortcut.
        const anchor = event.ctrlKey ? localPoint(event) : undefined;
        const clamped = Math.max(-120, Math.min(120, event.deltaY));
        const factor = Math.exp(-clamped * (precise ? 0.0018 : 0.05));
        applyViewport(zoomAround(current, current.zoom * factor, anchor));
      } else {
        const scale = precise ? 1 : 12;
        applyViewport({ ...current, pan: { x: current.pan.x - event.deltaX * scale, y: current.pan.y - event.deltaY * scale } });
      }
    };
    // WebKit sends cumulative gesture magnification instead of Ctrl+wheel.
    let pinchStart = 1;
    const pinch = (event: Event) => {
      event.preventDefault();
      if (event.type === 'gesturestart') pinchStart = viewportRef.current.zoom;
      else if ('scale' in event && typeof event.scale === 'number') {
        applyViewport(zoomAround(viewportRef.current, pinchStart * event.scale));
      }
    };
    target.addEventListener('gesturestart', pinch);
    target.addEventListener('gesturechange', pinch);
    target.addEventListener('wheel', wheel, { passive: false });
    return () => {
      target.removeEventListener('wheel', wheel);
      target.removeEventListener('gesturestart', pinch);
      target.removeEventListener('gesturechange', pinch);
      cancelCamera();
      if (frame.current !== null) cancelAnimationFrame(frame.current);
      frame.current = null;
    };
  }, [applyViewport, cancelCamera, localPoint]);

  const beginGesture = useCallback((event: ReactPointerEvent, node?: MapNode, connecting = false) => {
    if (event.button !== 0 || isTextInput(event.target)) return;
    cancelAnimationFrame(focusFrame.current);
    const editing = propsRef.current.editing;
    if (node && editing?.kind === 'node' && editing.id === node.id && !connecting) return;
    if (settleFrame.current !== null) publishViewport(viewportRef.current);
    event.stopPropagation(); event.preventDefault();
    canvas.current?.focus({ preventScroll: true });
    event.currentTarget.setPointerCapture(event.pointerId);
    const start = localPoint(event);
    if (node) {
      propsRef.current.onSelect({ kind: 'node', id: node.id });
      gesture.current = connecting
        ? { kind: 'connect', pointerId: event.pointerId, start, node, cursor: screenToWorld(start, viewportRef.current), target: null, moved: false }
        : { kind: 'node', pointerId: event.pointerId, start, node, current: node, moved: false };
    } else gesture.current = { kind: 'pan', pointerId: event.pointerId, start, pan: viewportRef.current.pan, moved: false };
    setLiveGesture(gesture.current);
  }, [localPoint, publishViewport]);
  const moveGesture = (event: ReactPointerEvent) => {
    const active = gesture.current;
    if (!active || active.pointerId !== event.pointerId) return;
    const point = localPoint(event), delta = { x: point.x - active.start.x, y: point.y - active.start.y };
    const moved = active.moved || Math.hypot(delta.x, delta.y) >= (active.kind === 'connect' ? 2 : 3);
    if (active.kind === 'pan') {
      gesture.current = { ...active, moved };
      if (moved) applyViewport({ ...viewportRef.current, pan: { x: active.pan.x + delta.x, y: active.pan.y + delta.y } });
      if (moved && !active.moved) setLiveGesture(gesture.current);
      return;
    } else if (active.kind === 'node') {
      gesture.current = { ...active, moved, current: { x: active.node.x + delta.x / viewportRef.current.zoom, y: active.node.y + delta.y / viewportRef.current.zoom } };
    } else {
      const cursor = screenToWorld(point, viewportRef.current);
      gesture.current = { ...active, moved, cursor, target: hitTestNode(cursor, propsRef.current.map.nodes, active.node.id, nodeSizesRef.current)?.id ?? null };
    }
    if (frame.current === null) frame.current = requestAnimationFrame(() => {
      setLiveGesture(gesture.current); frame.current = null;
    });
  };
  const endGesture = (event: ReactPointerEvent, cancelled = false) => {
    const active = gesture.current;
    if (!active || active.pointerId !== event.pointerId) return;
    if (frame.current !== null) { cancelAnimationFrame(frame.current); frame.current = null; }
    if (!cancelled) moveGesture(event);
    const final = gesture.current ?? active;
    if (frame.current !== null) { cancelAnimationFrame(frame.current); frame.current = null; }
    gesture.current = null; setLiveGesture(null);
    if (event.target instanceof Element && event.target.hasPointerCapture(event.pointerId)) event.target.releasePointerCapture(event.pointerId);
    if (cancelled) return;
    if (final.moved) suppressClickUntil.current = performance.now() + 280;
    if (final.kind === 'node' && final.moved) props.onMoveNode(final.node.id, final.current);
    if (final.kind === 'connect' && final.moved) {
      const pointAtRelease = localPoint(event);
      if (final.target) props.onConnect(final.node.id, final.target);
      else if (Math.hypot(pointAtRelease.x - final.start.x, pointAtRelease.y - final.start.y) > 48) {
        let point = final.cursor;
        const dx = point.x - final.node.x, dy = point.y - final.node.y, distance = Math.hypot(dx, dy), minimum = NODE_WIDTH + 36;
        if (distance < minimum && distance > 1) point = { x: final.node.x + dx / distance * minimum, y: final.node.y + dy / distance * minimum };
        props.onCreateNode(point, final.node.id);
      }
    }
  };
  const dragged = liveGesture?.kind === 'node' && liveGesture.moved ? liveGesture : null;
  const displayNodes = useMemo(() => dragged ? map.nodes.map(node =>
    node.id === dragged.node.id ? { ...node, ...dragged.current } : node) : map.nodes, [map.nodes, dragged]);
  const nodesById = useMemo(() => new Map(displayNodes.map(node => [node.id, node])), [displayNodes]);
  const connecting = liveGesture?.kind === 'connect' ? liveGesture : null;
  const connectSource = connecting?.node.id, connectTarget = connecting?.target;
  // Nodes stay at their world coordinates. Camera input changes a single parent transform.
  const nodeActions = useMemo(() => map.nodes.map(node => ({
    onSelect: () => propsRef.current.onSelect({ kind: 'node', id: node.id }),
    onEdit: () => propsRef.current.onEdit({ kind: 'node', id: node.id }),
    onCommit: (title: string) => propsRef.current.onRenameNode(node.id, title),
    onCancel: () => propsRef.current.onEdit(null),
    onDrag: (event: ReactPointerEvent<HTMLDivElement>) => beginGesture(event, node),
    onConnect: (event: ReactPointerEvent<HTMLButtonElement>) => beginGesture(event, node, true),
    onOpenLink: () => { if (node.targetMapId) propsRef.current.onOpenLink(node.targetMapId); },
    onOpenNote: () => propsRef.current.onOpenNote(node.id),
    onContextMenu: (point: Point) => propsRef.current.onContext(point, node.id),
  })), [map.nodes, beginGesture]);
  const cards = useMemo(() => displayNodes.map((node, index) => <MapNodeCard key={node.id} node={node} translate={t}
      selected={props.selection?.kind === 'node' && props.selection.id === node.id}
      pulsing={pulseNodeId === node.id} target={connectTarget === node.id}
      connecting={connectSource === node.id}
      editScale={editingNode === node.id ? editScale : null}
      bindingTitle={props.bindingTitles.get(node.id)} noteOpen={props.openNoteNodeId === node.id}
    {...nodeActions[index]} />),
  [displayNodes, pulseNodeId, props.selection, editingNode, editScale, props.bindingTitles, props.openNoteNodeId, t, connectSource, connectTarget, nodeActions]);

  // Cull only after manual navigation. Round outwards in world space so a
  // full scan is needed only at tile boundaries. The extra 256 units cover
  // the node half-size, clipping, both Bezier handles and the arrow at 35%.
  // A link with *both* endpoints off screen can still cross the viewport.
  const cull = !fitted && map.edges.length >= 128;
  const tile = 512;
  const left = cull ? Math.floor(-viewport.pan.x / viewport.zoom / tile) * tile - 256 : -Infinity;
  const top = cull ? Math.floor(-viewport.pan.y / viewport.zoom / tile) * tile - 256 : -Infinity;
  const right = cull ? Math.ceil((viewport.width - viewport.pan.x) / viewport.zoom / tile) * tile + 256 : Infinity;
  const bottom = cull ? Math.ceil((viewport.height - viewport.pan.y) / viewport.zoom / tile) * tile + 256 : Infinity;
  const editingEdge = props.editing?.kind === 'edge' ? props.editing.id : null;
  const selectedEdge = props.selection?.kind === 'edge' ? props.selection.id : null;
  const visibleEdges = useMemo(() => {
    if (!cull) return map.edges;
    const visible = map.edges.filter(edge => {
      if (edge.id === editingEdge || edge.id === selectedEdge) return true;
      const a = nodesById.get(edge.sourceNodeId), b = nodesById.get(edge.targetNodeId);
      return a && b && Math.max(a.x, b.x) >= left && Math.min(a.x, b.x) <= right
        && Math.max(a.y, b.y) >= top && Math.min(a.y, b.y) <= bottom;
    });
    return visible.length === map.edges.length ? map.edges : visible;
  }, [cull, map.edges, nodesById, editingEdge, selectedEdge, left, top, right, bottom]);

  // The camera is always live. Only the SVG projection is reused between
  // wheel events. Pointer gestures and editing use exact screen geometry.
  const baseZoom = connecting || dragged || props.editing ? viewport.zoom : projectionZoom;
  const scale = viewport.zoom / baseZoom;
  const edgeSpace = useMemo<Viewport>(() => ({ pan: { x: 0, y: 0 }, zoom: baseZoom,
    width: viewport.width, height: viewport.height }), [baseZoom, viewport.width, viewport.height]);
  const [nodeSizes, setNodeSizes] = useState<ReadonlyMap<string, { width: number; height: number }>>(() => new Map());
  const nodeSizesRef = useRef<ReadonlyMap<string, { width: number; height: number }>>(nodeSizes);
  nodeSizesRef.current = nodeSizes;
  useEffect(() => {
    const el = canvas.current;
    if (!el || typeof ResizeObserver === 'undefined') return;
    const measure = () => {
      const next = new Map<string, { width: number; height: number }>();
      el.querySelectorAll<HTMLElement>('.map-node[data-node-id]').forEach(nodeEl => {
        const nid = nodeEl.dataset.nodeId;
        if (nid && nodeEl.offsetWidth > 0 && nodeEl.offsetHeight > 0) {
          next.set(nid, { width: nodeEl.offsetWidth, height: nodeEl.offsetHeight });
        }
      });
      setNodeSizes(prev => {
        if (prev.size === next.size) {
          let same = true;
          for (const [k, v] of next) {
            const p = prev.get(k);
            if (!p || Math.abs(p.width - v.width) > 1 || Math.abs(p.height - v.height) > 1) { same = false; break; }
          }
          if (same) return prev;
        }
        return next;
      });
    };
    const observer = new ResizeObserver(measure);
    el.querySelectorAll<HTMLElement>('.map-node[data-node-id]').forEach(nodeEl => observer.observe(nodeEl));
    measure();
    return () => observer.disconnect();
  }, [map.id, map.nodes]);

  const links = useMemo(() => <MapEdgeLayer edges={visibleEdges} nodes={nodesById} viewport={edgeSpace}
    selection={props.selection} nodeSizes={nodeSizes} connection={connecting?.moved ? { start: connecting.node, cursor: connecting.cursor } : null} />,
    [visibleEdges, nodesById, edgeSpace, props.selection, connecting, nodeSizes]);
  const labeledEdges = useMemo(() => map.edges.filter(edge => edge.label || edge.id === editingEdge), [map.edges, editingEdge]);
  const labels = useMemo(() => labeledEdges.map(edge => {
      const source = nodesById.get(edge.sourceNodeId), target = nodesById.get(edge.targetNodeId);
      const editing = editingEdge === edge.id;
      return source && target ? <MapEdgeLabel key={edge.id} edge={edge} source={source} target={target} viewport={edgeSpace}
        translate={t} selected={selectedEdge === edge.id} editing={editing}
        onSelect={() => { if (!editing) canvas.current?.focus({ preventScroll: true }); propsRef.current.onSelect({ kind: 'edge', id: edge.id }); }} onEdit={() => propsRef.current.onEdit({ kind: 'edge', id: edge.id })}
        onCommit={label => propsRef.current.onRenameEdge(edge.id, label)} onCancel={() => propsRef.current.onEdit(null)} /> : null;
    }), [labeledEdges, nodesById, editingEdge, selectedEdge, t, edgeSpace]);
  const offset = 'translate(' + viewport.pan.x + 'px, ' + viewport.pan.y + 'px)';
  const projection = scale === 1 ? offset : offset + ' scale(' + scale + ')';
  const selectAt = (point: Point, edit: boolean) => {
    const edge = hitTestEdge(point, visibleEdges, nodesById, viewportRef.current, nodeSizes);
    if (edge) {
      props.onSelect({ kind: 'edge', id: edge.id });
      if (edit) props.onEdit({ kind: 'edge', id: edge.id });
    } else if (edit) props.onCreateNode(screenToWorld(point, viewportRef.current));
    else { props.onEdit(null); props.onSelect(null); }
  };
  const spacing = Math.max(20, 28 * baseZoom);
  const liveSpacing = Math.max(20, 28 * viewport.zoom);
  const gridScale = liveSpacing / spacing;
  const extent = gridScale === 1 ? '100%' : MAX_PROJECTION_SCALE * 100 + '%';
  const gridSize = 'calc(' + extent + ' + ' + (2 * spacing) + 'px)';
  const gridX = viewport.pan.x % liveSpacing - liveSpacing, gridY = viewport.pan.y % liveSpacing - liveSpacing;
  return <div ref={canvas} className={'map-canvas ' + (scale !== 1 ? 'is-zooming ' : '') + (liveGesture?.kind === 'pan' && liveGesture.moved ? 'is-panning' : '')}
    tabIndex={0} data-workspace-focus="canvas" aria-label={t('图谱画布', 'Map canvas')} onKeyDown={event => {
      const active = gesture.current;
      if (active && event.key === 'Escape') {
        event.preventDefault(); event.stopPropagation();
        gesture.current = null; setLiveGesture(null);
        if (active.kind === 'pan') applyViewport({ ...viewportRef.current, pan: active.pan });
        suppressClickUntil.current = performance.now() + 280;
        return;
      }
      props.onKeyDown(event);
    }}
    onPointerDown={event => beginGesture(event)}
    onPointerMove={moveGesture} onPointerUp={event => endGesture(event)} onPointerCancel={event => endGesture(event, true)}
    onLostPointerCapture={event => endGesture(event, true)}
    onClick={event => {
      if (performance.now() < suppressClickUntil.current) return;
      if (event.target instanceof Element && event.target.closest('button, input, .map-node, .map-edge-label, .map-actions')) return;
      selectAt(localPoint(event), false);
    }}
    onDoubleClick={event => {
      if (event.target instanceof Element && event.target.closest('button, input, .map-node, .map-edge-label, .map-actions')) return;
      suppressClickUntil.current = performance.now() + 280; selectAt(localPoint(event), true);
    }}
    onContextMenu={event => { event.preventDefault(); props.onContext({ x: event.clientX, y: event.clientY }); }}>
    <svg className="map-grid" aria-hidden="true" style={{
      width: gridSize, height: gridSize,
      transform: 'translate3d(' + gridX + 'px, ' + gridY + 'px, 0) scale(' + gridScale + ')',
    }}><defs>
      <pattern id={gridId} x={-spacing / 2} y={-spacing / 2} width={spacing} height={spacing} patternUnits="userSpaceOnUse">
        <rect x={spacing / 2 - .9} y={spacing / 2 - .9} width={1.8} height={1.8} fill="var(--map-grid)" />
      </pattern>
    </defs><rect width="100%" height="100%" fill={'url(#' + gridId + ')'} /></svg>
    <div className="map-links" style={{ transform: projection }}>{links}</div>
    <div className="map-labels" style={props.editing?.kind === 'edge'
      ? { left: viewport.pan.x, top: viewport.pan.y } : { transform: projection }}>{labels}</div>
    <div className="map-world" style={{ transform: offset + ' scale(' + viewport.zoom + ')' }}>{cards}</div>
    {!map.nodes.length && <div className="map-empty-guide"><strong>{t('双击画布新建节点 · 点击节点右侧圆点拖拽连线', 'Double-click canvas to add a node · Drag the right handle to connect')}</strong>
      <span>{t('单击连线选中并修改样式 · 双击连线编辑标签', 'Click any line to style or reverse · Double-click a line to label it')}</span></div>}
    <div className="map-canvas-bottom" onPointerDown={event => event.stopPropagation()}>
      <div className="map-zoom-pill">
        <button aria-label={t('缩小', 'Zoom out')} onClick={() => applyViewport(zoomAround(viewportRef.current, viewportRef.current.zoom - 0.15))}><Minus size={12} /></button>
        <button className="map-zoom-label" onClick={fit} title={t('点击适应画布', 'Click to fit view')}>{Math.round(viewport.zoom * 100)}%</button>
        <button aria-label={t('放大', 'Zoom in')} onClick={() => applyViewport(zoomAround(viewportRef.current, viewportRef.current.zoom + 0.15))}><Plus size={12} /></button>
      </div>
      {props.children}
    </div>
  </div>;
});
