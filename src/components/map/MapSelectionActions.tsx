import { useEffect, useState } from 'react';
import { ArrowLeftRight, ArrowRight, FileText, Link, Minus, Pencil, Trash2 } from 'lucide-react';
import { MapNoteSymbol } from './MapSymbols';
import { canRenameNode } from './types';
import type { ArrowStyle, MapEdge, MapNode, Translate } from './types';

interface SelectionActionProps {
  node: MapNode | null; edge: MapEdge | null; openNoteNodeId: string | null; translate: Translate;
  onOpenNote: () => void; onBinding: (anchor: HTMLElement) => void; onColor: (anchor: HTMLElement) => void;
  onRename: () => void; onDelete: () => void;
  onEdgeChange: (patch: Partial<Pick<MapEdge, 'label' | 'style' | 'arrowStyle'>>) => void; onReverse: () => void;
}
export function MapSelectionActions(props: SelectionActionProps) {
  const { node, edge, translate: t } = props;
  if (node) return <div className="map-actions" role="toolbar" aria-label={t('节点操作', 'Node actions')}>
    {node.noteBinding.kind !== 'none' && <button className="map-pill is-accent" onClick={props.onOpenNote}>
      {node.noteBinding.kind === 'detachedMapNote' ? <MapNoteSymbol size={14} /> : <FileText size={14} />}
      <span>{props.openNoteNodeId === node.id ? t('收起笔记', 'Close Note') : t('打开笔记', 'Open Note')}</span>
    </button>}
    <button className="map-pill" onClick={event => props.onBinding(event.currentTarget)}><Link size={13} />
      <span>{node.noteBinding.kind === 'none' ? t('绑定笔记', 'Bind Note') : t('更改绑定', 'Binding')}</span></button>
    <button className="map-color-button" onClick={event => props.onColor(event.currentTarget)} title={t('节点颜色', 'Node Color')} aria-label={t('节点颜色', 'Node Color')}>
      <span style={{ background: node.colorHex || 'var(--map-text-tertiary)' }} />
    </button>
    {canRenameNode(node) && <button className="map-icon-button" onClick={props.onRename} title={t('重命名节点', 'Rename Node')} aria-label={t('重命名节点', 'Rename Node')}><Pencil size={13} /></button>}
    <span className="map-action-divider" />
    <button className="map-icon-button is-destructive" onClick={props.onDelete} title={t('删除节点', 'Delete Node')} aria-label={t('删除节点', 'Delete Node')}><Trash2 size={13} /></button>
  </div>;
  if (edge) return <EdgeActions key={edge.id} {...props} edge={edge} />;
  return null;
}
function EdgeActions({ edge, translate: t, onEdgeChange, onColor, onDelete, onReverse }: SelectionActionProps & { edge: MapEdge }) {
  const [label, setLabel] = useState(edge.label);
  useEffect(() => setLabel(edge.label), [edge.label]);
  const commit = () => { if (label.trim() !== edge.label) onEdgeChange({ label: label.trim() }); };
  const nextArrow: ArrowStyle = edge.arrowStyle === 'directed' ? 'bidirectional' : edge.arrowStyle === 'bidirectional' ? 'undirected' : 'directed';
  return <div className="map-actions map-edge-actions" role="toolbar" aria-label={t('连线操作', 'Edge actions')}>
    <input value={label} aria-label={t('连线标签', 'Edge label')} placeholder={t('输入连线说明…', 'Edge label…')}
      onChange={event => setLabel(event.target.value)} onBlur={commit} onKeyDown={event => {
        event.stopPropagation();
        if (event.nativeEvent.isComposing || event.keyCode === 229) return;
        if (event.key === 'Enter') { event.preventDefault(); commit(); }
        if (event.key === 'Escape') { event.preventDefault(); setLabel(edge.label); }
      }} />
    <span className="map-action-divider" />
    <button className="map-icon-button map-control-fill" onClick={onReverse} title={t('反转连线方向', 'Reverse Direction')} aria-label={t('反转连线方向', 'Reverse Direction')}><ArrowLeftRight size={13} /></button>
    <button className="map-icon-button map-control-fill" onClick={() => onEdgeChange({ arrowStyle: nextArrow })}
      title={t('切换箭头样式（单向 / 双向 / 无箭头）', 'Cycle arrow style (Directed / Bidirectional / Line)')}
      aria-label={t('切换箭头样式', 'Cycle arrow style')}>
      {edge.arrowStyle === 'directed' ? <ArrowRight size={13} /> : edge.arrowStyle === 'bidirectional' ? <ArrowLeftRight size={13} /> : <Minus size={13} />}
    </button>
    <button className="map-line-style" onClick={() => onEdgeChange({ style: edge.style === 'solid' ? 'dashed' : 'solid' })}
      title={t('切换实线 / 虚线', 'Toggle Solid / Dashed')}>{edge.style === 'solid' ? t('实线', 'Solid') : t('虚线', 'Dashed')}</button>
    <button className="map-color-button" onClick={event => onColor(event.currentTarget)} title={t('连线颜色', 'Edge Color')} aria-label={t('连线颜色', 'Edge Color')}>
      <span style={{ background: edge.colorHex || 'var(--map-text-tertiary)' }} />
    </button>
    <span className="map-action-divider" />
    <button className="map-icon-button is-destructive" onClick={onDelete} title={t('删除连线', 'Delete Edge')} aria-label={t('删除连线', 'Delete Edge')}><Trash2 size={13} /></button>
  </div>;
}
