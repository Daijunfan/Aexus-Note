import { memo, useEffect, useMemo, useRef, useState } from 'react';
import { Link2 } from 'lucide-react';
import { formatForDisplay } from '../common/formulaDisplay';
import { MapNoteSymbol } from './MapSymbols';
import type { PointerEvent as ReactPointerEvent } from 'react';
import { arrowPath, bezierPath, edgeGeometry, worldToScreen } from './geometry';
import type { NodeSize } from './geometry';
import { canRenameNode } from './types';
import type { MapEdge, MapNode, NoteSummary, Point, Selection, Translate, Viewport } from './types';

interface InlineFieldProps { value: string; label: string; onCommit: (value: string) => void; onCancel: () => void }
export function MapInlineField({ value, label, onCommit, onCancel }: InlineFieldProps) {
  const [draft, setDraft] = useState(value);
  const field = useRef<HTMLInputElement>(null);
  const ended = useRef(false);
  useEffect(() => { field.current?.focus({ preventScroll: true }); field.current?.select(); }, []);
  const commit = () => { if (!ended.current) { ended.current = true; onCommit(draft.trim()); } };
  return <input ref={field} className="map-inline-field" value={draft} aria-label={label}
    onChange={event => setDraft(event.target.value)} onBlur={commit}
    onPointerDown={event => event.stopPropagation()} onDoubleClick={event => event.stopPropagation()}
    onKeyDown={event => {
      event.stopPropagation();
      if (event.nativeEvent.isComposing || event.keyCode === 229) return;
      if (event.key !== 'Enter' && event.key !== 'Escape') return;
      event.preventDefault();
      const canvas = event.currentTarget.closest<HTMLElement>('.map-canvas');
      if (event.key === 'Enter') commit();
      else { ended.current = true; onCancel(); }
      canvas?.focus({ preventScroll: true });
    }} />;
}
interface NodeCardProps {
  node: MapNode; pulsing: boolean; selected: boolean; target: boolean; connecting: boolean; editScale: number | null;
  bindingTitle?: Pick<NoteSummary, 'title' | 'path'>; noteOpen: boolean; translate: Translate;
  onSelect: () => void; onEdit: () => void; onCommit: (title: string) => void; onCancel: () => void;
  onDrag: (event: ReactPointerEvent<HTMLDivElement>) => void;
  onConnect: (event: ReactPointerEvent<HTMLButtonElement>) => void;
  onOpenLink: () => void; onOpenNote: () => void; onContextMenu: (point: Point) => void;
}
export const MapNodeCard = memo(function MapNodeCard(props: NodeCardProps) {
  const { node, translate: t } = props;
  const detached = node.noteBinding.kind === 'detachedMapNote';
  const label = detached ? t('独立笔记', 'Map-local') : t('笔记库', 'Workspace');
  const nodeTitle = formatForDisplay(node.title);
  const title = node.isRedacted ? '' : formatForDisplay(props.bindingTitle?.title.trim() || '');
  const detail = title.toLowerCase() !== nodeTitle.trim().toLowerCase() ? title : '';
  const editable = canRenameNode(node), editing = editable && props.editScale !== null;
  return <div className={['map-node', props.selected ? 'is-selected' : '', props.target ? 'is-target' : '',
    props.connecting ? 'is-connecting' : '', editing ? 'is-editing' : ''].join(' ')}
    data-node-id={node.id} data-link-pulse={props.pulsing || undefined} role="group" aria-label={nodeTitle}
    style={{ left: node.x, top: node.y, transform: editing ? 'translate(-50%, -50%) scale(' + props.editScale + ')' : 'translate(-50%, -50%)' }}
    onPointerDown={props.onDrag}
    onClick={event => { event.stopPropagation(); props.onSelect(); }}
    onDoubleClick={event => { event.stopPropagation(); if (node.targetMapId) props.onOpenLink(); else if (editable) props.onEdit(); }}
    onContextMenu={event => { event.preventDefault(); event.stopPropagation(); props.onContextMenu({ x: event.clientX, y: event.clientY }); }}>
    <div className="map-node-title">
      {node.targetMapId && <button className="map-node-binding is-link" type="button"
        title={t('打开链接', 'Open link')} aria-label={t('打开链接', 'Open link')}
        onPointerDown={event => event.stopPropagation()} onDoubleClick={event => event.stopPropagation()}
        onClick={event => { event.stopPropagation(); props.onOpenLink(); }}><Link2 size={13}/></button>}
      {node.colorHex && <span className="map-node-dot" style={{ background: node.colorHex }} />}
      {editing ? <MapInlineField value={node.title} label={t('节点标题', 'Node title')} onCommit={props.onCommit} onCancel={props.onCancel} />
        : <span>{nodeTitle}</span>}
    </div>
    {node.noteBinding.kind !== 'none' && <button type="button" className={'map-node-binding ' + (detached ? 'is-detached' : 'is-workspace ax-xview-chip') + (props.noteOpen ? ' is-open' : '')}
      onPointerDown={event => event.stopPropagation()} onDoubleClick={event => event.stopPropagation()}
      onClick={event => { event.stopPropagation(); props.onSelect(); props.onOpenNote(); }}
      title={title ? [formatForDisplay(props.bindingTitle?.path || ''), title].filter(Boolean).join(' / ') : t('打开绑定笔记', 'Open bound note')} aria-expanded={props.noteOpen}>
      <span className="map-binding-kind"><MapNoteSymbol size={13} aria-hidden="true" />{label}</span>
      {detail && <span> · {detail}</span>}
    </button>}
    {!editing && <button className="map-node-connector" onPointerDown={props.onConnect}
      onClick={event => event.stopPropagation()} onDoubleClick={event => event.stopPropagation()}
      aria-label={t('拖动连接节点', 'Drag to connect node')}
      title={t('拖到其他节点连线，或拖到空白处新建连接节点', 'Drag to connect to another node, or drop on canvas to spawn a connected node')} />}
  </div>;
});
interface EdgeLayerProps {
  edges: readonly MapEdge[]; nodes: ReadonlyMap<string, MapNode>; viewport: Viewport; selection: Selection;
  connection: { start: Point; cursor: Point } | null;
  nodeSizes?: ReadonlyMap<string, NodeSize>;
}
const MapEdgePath = memo(function MapEdgePath({ edge, source, target, viewport, selected, startSize, endSize }: {
  edge: MapEdge; source: MapNode; target: MapNode; viewport: Viewport; selected: boolean;
  startSize?: NodeSize; endSize?: NodeSize;
}) {
    const curve = edgeGeometry(worldToScreen(source, viewport), worldToScreen(target, viewport), viewport.zoom, true, startSize, endSize);
    if (Math.hypot(curve.end.x - curve.start.x, curve.end.y - curve.start.y) <= 6) return null;
    const color = selected ? 'var(--map-accent-ink)' : edge.colorHex || 'var(--map-edge)';
    return <g>
      <path d={bezierPath(curve)} stroke={color} fill="none" strokeWidth={selected ? 2.5 : 1.7}
        strokeDasharray={edge.style === 'dashed' ? '6 4' : undefined} strokeLinecap="round" />
      {edge.arrowStyle !== 'undirected' && <path d={arrowPath(curve.end, curve.control2, viewport.zoom)} fill={color} />}
      {edge.arrowStyle === 'bidirectional' && <path d={arrowPath(curve.start, curve.control1, viewport.zoom)} fill={color} />}
    </g>;
});
export function MapEdgeLayer({ edges, nodes, viewport, selection, connection, nodeSizes }: EdgeLayerProps) {
  const preview = connection ? edgeGeometry(worldToScreen(connection.start, viewport),
    worldToScreen(connection.cursor, viewport), viewport.zoom, false) : null;
  const paths = useMemo(() => edges.map(edge => {
    const source = nodes.get(edge.sourceNodeId), target = nodes.get(edge.targetNodeId);
    return source && target ? <MapEdgePath key={edge.id} edge={edge} source={source} target={target}
      startSize={nodeSizes?.get(source.id)} endSize={nodeSizes?.get(target.id)}
      viewport={viewport} selected={selection?.kind === 'edge' && selection.id === edge.id} /> : null;
  }), [edges, nodes, viewport, selection, nodeSizes]);
  return <svg className="map-edges" aria-hidden="true">
    {paths}
    {preview && Math.hypot(preview.end.x - preview.start.x, preview.end.y - preview.start.y) > 6 && <g>
      <path d={bezierPath(preview)} fill="none" stroke="var(--map-accent-ink)" strokeWidth={2.2} strokeDasharray="6 4" strokeLinecap="round" />
      <path d={arrowPath(preview.end, preview.control2, viewport.zoom)} fill="var(--map-accent-ink)" />
    </g>}
  </svg>;
}
interface EdgeLabelProps {
  edge: MapEdge; source: MapNode; target: MapNode; viewport: Viewport; selected: boolean; editing: boolean;
  translate: Translate; onSelect: () => void; onEdit: () => void; onCommit: (value: string) => void; onCancel: () => void;
}
export function MapEdgeLabel(props: EdgeLabelProps) {
  // The clipping offsets and control handles are centrally symmetric at t = 1/2.
  const point = worldToScreen({ x: (props.source.x + props.target.x) / 2, y: (props.source.y + props.target.y) / 2 }, props.viewport);
  return <div className={'map-edge-label ' + (props.selected ? 'is-selected ' : '') + (props.editing ? 'is-editing' : '')}
    style={{ left: point.x, top: point.y, fontSize: props.editing ? Math.max(11, 11.5 * props.viewport.zoom) : Math.max(10, 11 * props.viewport.zoom) }}
    onPointerDown={event => event.stopPropagation()}
    onClick={event => { event.stopPropagation(); props.onSelect(); }}
    onDoubleClick={event => { event.stopPropagation(); props.onEdit(); }}>
    {props.editing ? <MapInlineField value={props.edge.label} label={props.translate('连线标签', 'Edge label')}
      onCommit={props.onCommit} onCancel={props.onCancel} /> : formatForDisplay(props.edge.label)}
  </div>;
}
