import type { NoteActionTarget } from '../common/models';
import type { MindSheet } from './mindmapTypes';

export type MapKind = 'topology' | 'mindmap';

export interface Point { x: number; y: number }
export interface Viewport { pan: Point; zoom: number; width: number; height: number }
export type NoteBinding =
  | { kind: 'none' }
  | { kind: 'linkedNote'; noteId: string }
  | { kind: 'detachedMapNote'; mapNoteId: string };

export interface MapNode {
  id: string;
  code: string;
  title: string;
  x: number;
  y: number;
  colorHex: string | null;
  noteBinding: NoteBinding;
  targetMapId?: string;
  isRedacted?: boolean;
}

/** Call with the projected node. An unbound node may retain a historical mask. */
export function canRenameNode(node: MapNode): boolean {
  return node.noteBinding.kind !== 'linkedNote' || !node.isRedacted;
}
export type EdgeStyle = 'solid' | 'dashed';
export type ArrowStyle = 'directed' | 'bidirectional' | 'undirected';
export interface MapEdge {
  id: string;
  sourceNodeId: string;
  targetNodeId: string;
  label: string;
  style: EdgeStyle;
  arrowStyle: ArrowStyle;
  colorHex: string | null;
}
export interface MapDocument {
  id: string;
  title: string;
  folderId: string | null;
  parentMapId: string | null;
  mapKind: MapKind;
  prunedDetachedNoteIds?: string[];
  nodes: MapNode[];
  edges: MapEdge[];
  mindmap?: MindSheet | null;
  sortOrder: number;
  createdAt: number;
  updatedAt: number;
}
export interface MapSummary extends Omit<MapDocument, 'nodes' | 'edges' | 'mindmap'> {
  nodeCount: number;
  edgeCount: number;
}
export interface MapFolder {
  id: string;
  name: string;
  parentId: string | null;
  sortOrder: number;
  createdAt: number;
  updatedAt: number;
}
export interface NoteSummary {
  path?: string;
  id: string;
  title: string;
  isLocked: boolean;
  isUnlocked?: boolean;
  isDeleted: boolean;
  isRedacted?: boolean;
}
export interface DetachedNote {
  id: string;
  mapId: string;
  title: string;
  document: unknown;
  createdAt: number;
  updatedAt: number;
}
export interface TopologyDiagnostic { line: number; message: string }
export interface ParsedTopology {
  title: string | null;
  nodes: MapNode[];
  edges: MapEdge[];
  nodeIdsNeedingDetachedNote: string[];
}
export interface MapWorkspaceProps {
  selectedId?: string | null;
  onSelect?: (id: string | null) => void;
  onOpenNote?: (noteId: string) => void;
  onActionNoteChange?: (note: NoteActionTarget | null) => void;
}
export type Selection = { kind: 'node'; id: string } | { kind: 'edge'; id: string } | null;
export type Translate = (zh: string, en: string) => string;
export const NODE_WIDTH = 176;
export const NODE_MIN_HEIGHT = 52;
export const NODE_COLORS = [
  { name: 'Blue', hex: '#007AFF' },
  { name: 'Green', hex: '#34C759' },
  { name: 'Amber', hex: '#E5A900' },
  { name: 'Orange', hex: '#FF9500' },
  { name: 'Purple', hex: '#AF52DE' },
  { name: 'Pink', hex: '#FF2D55' },
  { name: 'Teal', hex: '#30B0C7' },
] as const;

export function newMapNode(nodes: readonly MapNode[], title: string, point: Point): MapNode {
  const used = new Set(nodes.map(node => node.code.toLowerCase()));
  let index = Math.max(1, nodes.length + 1);
  while (used.has('n' + index)) index += 1;
  return {
    id: crypto.randomUUID().toUpperCase(), code: 'n' + index, title,
    x: point.x, y: point.y, colorHex: null, noteBinding: { kind: 'none' },
  };
}
export function newMapEdge(sourceNodeId: string, targetNodeId: string): MapEdge {
  return {
    id: crypto.randomUUID().toUpperCase(), sourceNodeId, targetNodeId,
    label: '', style: 'solid', arrowStyle: 'directed', colorHex: null,
  };
}
export function bindingId(binding: NoteBinding): string | null {
  if (binding.kind === 'linkedNote') return binding.noteId;
  if (binding.kind === 'detachedMapNote') return binding.mapNoteId;
  return null;
}
