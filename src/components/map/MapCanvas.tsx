import { forwardRef, useCallback, useEffect, useId, useImperativeHandle, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { Minus, Plus } from 'lucide-react';
import type { KeyboardEvent as ReactKeyboardEvent, PointerEvent as ReactPointerEvent, ReactNode } from 'react';
import { fitViewport, hitTestEdge, hitTestNode, screenToWorld, viewportCenter, zoomAround } from './geometry';
import { MapEdgeLabel, MapEdgeLayer, MapNodeCard } from './MapObjects';
import { isTextInput } from './platform';
import { NODE_WIDTH } from './types';
import type { MapDocument, MapNode, Point, Selection, Translate, Viewport } from './types';

export interface MapCanvasHandle { fit: () => void; zoom: (delta: number) => void; center: () => Point; focus: () => void }
interface MapCanvasProps {
  map: MapDocument; selection: Selection; editing: Selection; openNoteNodeId: string | null; translate: Translate;
  bindingTitles: ReadonlyMap<string, string>; children?: ReactNode;
  onSelect: (selection: Selection) => void; onEdit: (selection: Selection) => void;
  onRenameNode: (id: string, title: string) => void; onRenameEdge: (id: string, label: string) => void;
  onMoveNode: (id: string, point: Point) => void; onCreateNode: (point: Point, sourceId?: string) => void;
  onConnect: (sourceId: string, targetId: string) => void; onOpenNote: (nodeId: string) => void;
  onContext: (point: Point, nodeId?: string) => void; onKeyDown: (event: ReactKeyboardEvent<HTMLDivElement>) => void;
}
type Gesture =
  | { kind: 'pan'; pointerId: number; start: Point; pan: Point; moved: boolean }
  | { kind: 'node'; pointerId: number; start: Point; node: MapNode; moved: boolean; current: Point }
  | { kind: 'connect'; pointerId: number; start: Point; node: MapNode; cursor: Point; target: string | null; moved: boolean };

export const MapCanvas = forwardRef<MapCanvasHandle, MapCanvasProps>(function MapCanvas(props, forwardedRef) {
  const { map, translate: t } = props;
  const canvas = useRef<HTMLDivElement>(null);
  const [viewport, setViewport] = useState<Viewport>({ pan: { x: 0, y: 0 }, zoom: 1, width: 900, height: 640 });
  const viewportRef = useRef(viewport);
  const followsContent = useRef(true);
  const propsRef = useRef(props); propsRef.current = props;
  const gesture = useRef<Gesture | null>(null);
  const [liveGesture, setLiveGesture] = useState<Gesture | null>(null);
  const frame = useRef<number | null>(null);
  const suppressClickUntil = useRef(0);
  const gridId = useId().replace(/:/g, '');
  const cameraFrame = useRef<number | null>(null);
  const cancelCamera = useCallback(() => {
    if (cameraFrame.current !== null) cancelAnimationFrame(cameraFrame.current);
    cameraFrame.current = null;
  }, []);
  const publishViewport = useCallback((next: Viewport) => {
    cancelCamera();
    viewportRef.current = next; setViewport(next);
  }, [cancelCamera]);
  const applyViewport = useCallback((next: Viewport) => {
    const current = viewportRef.current;
    if (next.zoom === current.zoom && next.pan.x === current.pan.x && next.pan.y === current.pan.y) return;
    followsContent.current = false;
    // Integrate every input in order (including different wheel pivots and clamps).
    // Only the view update is coalesced, never the camera or pointer coordinates.
    viewportRef.current = next;
    if (cameraFrame.current === null) cameraFrame.current = requestAnimationFrame(() => {
      cameraFrame.current = null;
      setViewport(viewportRef.current);
    });
  }, []);
  const measure = useCallback((forceFit = false) => {
    const target = canvas.current;
    if (!target) return;
    const size = getComputedStyle(target);
    // Preserve fractional layout pixels so hit testing and drag increments use the painted scale.
    const width = parseFloat(size.width), height = parseFloat(size.height), current = viewportRef.current;
    if (width <= 0 || height <= 0 || (!forceFit && width === current.width && height === current.height)) return;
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
  useImperativeHandle(forwardedRef, () => ({
    fit, zoom: delta => applyViewport(zoomAround(viewportRef.current, viewportRef.current.zoom + delta)),
    center: () => viewportCenter(viewportRef.current), focus: () => canvas.current?.focus({ preventScroll: true }),
  }), [fit, applyViewport]);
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
  useEffect(() => {
    const target = canvas.current;
    if (!target) return;
    const wheel = (event: WheelEvent) => {
      if (isTextInput(event.target)) return;
      event.preventDefault();
      const current = viewportRef.current;
      if (event.ctrlKey || event.metaKey || event.altKey) {
        const bounds = target.getBoundingClientRect();
        if (![bounds.width, bounds.height, current.width, current.height, current.zoom].every(value => Number.isFinite(value) && value > 0)) return;
        // Pan and node projection use local CSS pixels, including a scaled canvas's layout size.
        const anchor = {
          x: (event.clientX - bounds.left) * current.width / bounds.width,
          y: (event.clientY - bounds.top) * current.height / bounds.height,
        };
        const delta = event.deltaY * (event.deltaMode === WheelEvent.DOM_DELTA_PIXEL ? 0.004 : 0.04);
        if (![anchor.x, anchor.y, delta, current.pan.x, current.pan.y].every(Number.isFinite)) return;
        applyViewport(zoomAround(current, current.zoom * Math.max(0.1, 1 - delta), anchor));
      } else {
        const scale = event.deltaMode === WheelEvent.DOM_DELTA_PIXEL ? 1 : 12;
        applyViewport({ ...current, pan: { x: current.pan.x - event.deltaX * scale, y: current.pan.y - event.deltaY * scale } });
      }
    };
    target.addEventListener('wheel', wheel, { passive: false });
    return () => {
      target.removeEventListener('wheel', wheel);
      cancelCamera();
      if (frame.current !== null) cancelAnimationFrame(frame.current);
      frame.current = null;
    };
  }, [applyViewport, cancelCamera]);

  const localPoint = useCallback((event: { clientX: number; clientY: number }): Point => {
    const bounds = canvas.current?.getBoundingClientRect();
    const current = viewportRef.current;
    return bounds && bounds.width > 0 && bounds.height > 0
      ? { x: (event.clientX - bounds.left) * current.width / bounds.width, y: (event.clientY - bounds.top) * current.height / bounds.height }
      : { x: 0, y: 0 };
  }, []);
  const beginGesture = useCallback((event: ReactPointerEvent, node?: MapNode, connecting = false) => {
    if (event.button !== 0 || isTextInput(event.target)) return;
    const editing = propsRef.current.editing;
    if (node && editing?.kind === 'node' && editing.id === node.id && !connecting) return;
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
  }, [localPoint]);
  const moveGesture = (event: ReactPointerEvent) => {
    const active = gesture.current;
    if (!active || active.pointerId !== event.pointerId) return;
    const point = localPoint(event), delta = { x: point.x - active.start.x, y: point.y - active.start.y };
    const moved = active.moved || Math.hypot(delta.x, delta.y) >= 3;
    if (active.kind === 'pan') {
      gesture.current = { ...active, moved };
      if (moved) applyViewport({ ...viewportRef.current, pan: { x: active.pan.x + delta.x, y: active.pan.y + delta.y } });
      if (moved && !active.moved) setLiveGesture(gesture.current);
      return;
    } else if (active.kind === 'node') {
      gesture.current = { ...active, moved, current: { x: active.node.x + delta.x / viewportRef.current.zoom, y: active.node.y + delta.y / viewportRef.current.zoom } };
    } else {
      const cursor = screenToWorld(point, viewportRef.current);
      gesture.current = { ...active, moved, cursor, target: hitTestNode(cursor, propsRef.current.map.nodes, active.node.id)?.id ?? null };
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
    if (final.kind === 'connect') {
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
  const cards = useMemo(() => displayNodes.map(node => <MapNodeCard key={node.id} node={node} translate={t}
      selected={props.selection?.kind === 'node' && props.selection.id === node.id}
      target={connectTarget === node.id}
      connecting={connectSource === node.id}
      editing={props.editing?.kind === 'node' && props.editing.id === node.id}
      bindingTitle={props.bindingTitles.get(node.id) ?? ''} noteOpen={props.openNoteNodeId === node.id}
      onSelect={() => propsRef.current.onSelect({ kind: 'node', id: node.id })} onEdit={() => propsRef.current.onEdit({ kind: 'node', id: node.id })}
      onCommit={title => propsRef.current.onRenameNode(node.id, title)} onCancel={() => propsRef.current.onEdit(null)}
      onDrag={event => beginGesture(event, node)} onConnect={event => beginGesture(event, node, true)}
      onOpenNote={() => propsRef.current.onOpenNote(node.id)} onContextMenu={point => propsRef.current.onContext(point, node.id)} />),
    [displayNodes, props.selection, props.editing, props.bindingTitles, props.openNoteNodeId, t, connectSource, connectTarget, beginGesture]);

  // The 3/5 pt clipping insets, arrow minimum and line widths are in screen space.
  // Pan translates the SVG; only zoom or content changes invalidate its geometry.
  const edgeSpace = useMemo<Viewport>(() => ({ pan: { x: 0, y: 0 }, zoom: viewport.zoom,
    width: viewport.width, height: viewport.height }), [viewport.zoom, viewport.width, viewport.height]);
  const links = useMemo(() => <MapEdgeLayer edges={map.edges} nodes={nodesById} viewport={edgeSpace}
    selection={props.selection} connection={connecting ? { sourceId: connecting.node.id, cursor: connecting.cursor } : null} />,
    [map.edges, nodesById, edgeSpace, props.selection, connecting]);
  const labels = useMemo(() => map.edges.map(edge => {
      const source = nodesById.get(edge.sourceNodeId), target = nodesById.get(edge.targetNodeId);
      const editing = props.editing?.kind === 'edge' && props.editing.id === edge.id;
      return source && target && (edge.label || editing) ? <MapEdgeLabel key={edge.id} edge={edge} source={source} target={target} viewport={edgeSpace}
        translate={t} selected={props.selection?.kind === 'edge' && props.selection.id === edge.id} editing={editing}
        onSelect={() => propsRef.current.onSelect({ kind: 'edge', id: edge.id })} onEdit={() => propsRef.current.onEdit({ kind: 'edge', id: edge.id })}
        onCommit={label => propsRef.current.onRenameEdge(edge.id, label)} onCancel={() => propsRef.current.onEdit(null)} /> : null;
    }), [map.edges, nodesById, props.editing, props.selection, t, edgeSpace]);
  const offset = 'translate(' + viewport.pan.x + 'px, ' + viewport.pan.y + 'px)';
  const selectAt = (point: Point, edit: boolean) => {
    const edge = hitTestEdge(point, map.edges, nodesById, viewportRef.current);
    if (edge) {
      props.onSelect({ kind: 'edge', id: edge.id });
      if (edit) props.onEdit({ kind: 'edge', id: edge.id });
    } else if (edit) props.onCreateNode(screenToWorld(point, viewportRef.current));
    else { props.onEdit(null); props.onSelect(null); }
  };
  const spacing = Math.max(20, 28 * viewport.zoom);
  return <div ref={canvas} className={'map-canvas ' + (liveGesture?.kind === 'pan' && liveGesture.moved ? 'is-panning' : '')}
    tabIndex={0} data-workspace-focus="canvas" aria-label={t('图谱画布', 'Map canvas')} onKeyDown={props.onKeyDown}
    onPointerDown={event => beginGesture(event)}
    onPointerMove={moveGesture} onPointerUp={event => endGesture(event)} onPointerCancel={event => endGesture(event, true)}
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
      width: 'calc(100% + ' + (2 * spacing) + 'px)', height: 'calc(100% + ' + (2 * spacing) + 'px)',
      transform: 'translate3d(' + (viewport.pan.x % spacing - spacing) + 'px, ' + (viewport.pan.y % spacing - spacing) + 'px, 0)',
    }}><defs>
      <pattern id={gridId} x={-spacing / 2} y={-spacing / 2} width={spacing} height={spacing} patternUnits="userSpaceOnUse">
        <rect x={spacing / 2 - 0.9} y={spacing / 2 - 0.9} width={1.8} height={1.8} fill="var(--map-grid)" />
      </pattern>
    </defs><rect width="100%" height="100%" fill={'url(#' + gridId + ')'} /></svg>
    <div className="map-links" style={{ transform: offset }}>{links}</div>
    <div className="map-labels" style={props.editing?.kind === 'edge'
      ? { left: viewport.pan.x, top: viewport.pan.y } : { transform: offset }}>{labels}</div>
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
