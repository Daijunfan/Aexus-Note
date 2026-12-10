import { useEffect, useRef, useState } from 'react';
import { ArrowRight, FileText } from 'lucide-react';
import { MapNoteSymbol } from './MapSymbols';
import type { PointerEvent as ReactPointerEvent } from 'react';
import { arrowPath, bezierPath, edgeGeometry, worldToScreen } from './geometry';
import { canRenameNode } from './types';
import type { MapEdge, MapNode, Point, Selection, Translate, Viewport } from './types';

interface InlineFieldProps { value: string; label: string; onCommit: (value: string) => void; onCancel: () => void }
export function MapInlineField({ value, label, onCommit, onCancel }: InlineFieldProps) {
  const [draft, setDraft] = useState(value);
  const field = useRef<HTMLInputElement>(null);
  const ended = useRef(false);
  useEffect(() => { field.current?.focus(); field.current?.select(); }, []);
  const commit = () => { if (!ended.current) { ended.current = true; onCommit(draft.trim()); } };
  return <input ref={field} className="map-inline-field" value={draft} aria-label={label}
    onChange={event => setDraft(event.target.value)} onBlur={commit}
    onPointerDown={event => event.stopPropagation()} onDoubleClick={event => event.stopPropagation()}
    onKeyDown={event => {
      event.stopPropagation();
      if (event.nativeEvent.isComposing) return;
      if (event.key === 'Enter') { event.preventDefault(); commit(); }
      if (event.key === 'Escape') { event.preventDefault(); ended.current = true; onCancel(); }
    }} />;
}
interface NodeCardProps {
  node: MapNode; selected: boolean; target: boolean; connecting: boolean; editing: boolean;
  bindingTitle: string; noteOpen: boolean; translate: Translate;
  onSelect: () => void; onEdit: () => void; onCommit: (title: string) => void; onCancel: () => void;
  onDrag: (event: ReactPointerEvent<HTMLDivElement>) => void;
  onConnect: (event: ReactPointerEvent<HTMLButtonElement>) => void;
  onOpenNote: () => void; onContextMenu: (point: Point) => void;
}
export function MapNodeCard(props: NodeCardProps) {
  const { node, translate: t } = props;
  const detached = node.noteBinding.kind === 'detachedMapNote';
  const editable = canRenameNode(node), editing = editable && props.editing;
  return <div className={['map-node', props.selected ? 'is-selected' : '', props.target ? 'is-target' : '',
    props.connecting ? 'is-connecting' : '', editing ? 'is-editing' : ''].join(' ')}
    data-node-id={node.id} role="group" aria-label={node.title}
    style={{ left: node.x, top: node.y, transform: 'translate(-50%, -50%)' }}
    onPointerDown={props.onDrag}
    onClick={event => { event.stopPropagation(); props.onSelect(); }}
    onDoubleClick={event => { event.stopPropagation(); if (editable) props.onEdit(); }}
    onContextMenu={event => { event.preventDefault(); event.stopPropagation(); props.onContextMenu({ x: event.clientX, y: event.clientY }); }}>
    <div className="map-node-title">
      {node.colorHex && <span className="map-node-dot" style={{ background: node.colorHex }} />}
      {editing ? <MapInlineField value={node.title} label={t('节点标题', 'Node title')} onCommit={props.onCommit} onCancel={props.onCancel} />
        : <span>{node.title}</span>}
    </div>
    {node.noteBinding.kind !== 'none' && <button className={'map-node-binding ' + (detached ? 'is-detached ' : '') + (props.noteOpen ? 'is-open' : '')}
      onPointerDown={event => event.stopPropagation()} onDoubleClick={event => event.stopPropagation()}
      onClick={event => { event.stopPropagation(); props.onSelect(); props.onOpenNote(); }}
      title={t('打开绑定笔记', 'Open bound note')} aria-expanded={props.noteOpen}>
      {detached ? <MapNoteSymbol size={10} /> : <FileText size={10} />}
      <span>{props.bindingTitle || t(detached ? '独立笔记' : 'Notes 笔记', detached ? 'Map Note' : 'Linked Note')}</span>
    </button>}
    {!editing && <button className="map-node-connector" onPointerDown={props.onConnect}
      onClick={event => event.stopPropagation()} onDoubleClick={event => event.stopPropagation()}
      aria-label={t('拖动连接节点', 'Drag to connect node')}
      title={t('拖到其他节点连线，或拖到空白处新建连接节点', 'Drag to connect, or drop on canvas to create a connected node')}>
      <ArrowRight size={11} strokeWidth={3} />
    </button>}
  </div>;
}
interface EdgeLayerProps {
  edges: readonly MapEdge[]; nodes: ReadonlyMap<string, MapNode>; viewport: Viewport; selection: Selection;
  connection: { sourceId: string; cursor: Point } | null;
}
export function MapEdgeLayer({ edges, nodes, viewport, selection, connection }: EdgeLayerProps) {
  const previewSource = connection ? nodes.get(connection.sourceId) : undefined;
  const preview = previewSource && connection ? edgeGeometry(worldToScreen(previewSource, viewport), worldToScreen(connection.cursor, viewport), viewport.zoom, false) : null;
  return <svg className="map-edges" aria-hidden="true">
    {edges.map(edge => {
      const source = nodes.get(edge.sourceNodeId), target = nodes.get(edge.targetNodeId);
      if (!source || !target) return null;
      const curve = edgeGeometry(worldToScreen(source, viewport), worldToScreen(target, viewport), viewport.zoom);
      if (Math.hypot(curve.end.x - curve.start.x, curve.end.y - curve.start.y) <= 6) return null;
      const selected = selection?.kind === 'edge' && selection.id === edge.id;
      const color = selected ? 'var(--map-accent-ink)' : edge.colorHex || 'var(--map-edge)';
      return <g key={edge.id}>
        <path d={bezierPath(curve)} stroke={color} fill="none" strokeWidth={selected ? 2.5 : 1.7}
          strokeDasharray={edge.style === 'dashed' ? '6 4' : undefined} strokeLinecap="round" />
        {edge.arrowStyle !== 'undirected' && <path d={arrowPath(curve.end, curve.control2, viewport.zoom)} fill={color} />}
        {edge.arrowStyle === 'bidirectional' && <path d={arrowPath(curve.start, curve.control1, viewport.zoom)} fill={color} />}
      </g>;
    })}
    {preview && <g>
      <path d={bezierPath(preview)} fill="none" stroke="var(--map-accent-ink)" strokeWidth={2.2} strokeDasharray="6 4" />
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
    style={{ left: point.x, top: point.y, fontSize: Math.max(10, 11 * props.viewport.zoom) }}
    onPointerDown={event => event.stopPropagation()}
    onClick={event => { event.stopPropagation(); props.onSelect(); }}
    onDoubleClick={event => { event.stopPropagation(); props.onEdit(); }}>
    {props.editing ? <MapInlineField value={props.edge.label} label={props.translate('连线标签', 'Edge label')}
      onCommit={props.onCommit} onCancel={props.onCancel} /> : props.edge.label}
  </div>;
}
