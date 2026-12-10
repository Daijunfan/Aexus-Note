import type { EpochSeconds, HexColor, UUID } from './common';
import type { NoteDocument } from './document';

/** AexusCore/Models/TopologyMapModels.swift. Map folders are independent of Notes folders. */
export interface TopologyFolder {
  id: UUID;
  name: string;
  parentId?: UUID | null;
  sortOrder: number;
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
}

/** Custom native Codable discriminator, unlike DocumentSegment's external tags. */
export type TopologyNodeNoteBinding =
  | { kind: 'none' }
  | { kind: 'linkedNote'; noteId: UUID }
  | { kind: 'detachedMapNote'; mapNoteId: UUID };

export interface TopologyNode {
  id: UUID;
  /** Stable DSL name; independent of the node's UUID and user-facing title. */
  code: string;
  title: string;
  x: number;
  y: number;
  colorHex?: HexColor | null;
  noteBinding: TopologyNodeNoteBinding;
}
export type TopologyEdgeStyle = 'solid' | 'dashed';
export type TopologyEdgeArrowStyle = 'directed' | 'bidirectional' | 'undirected';
export interface TopologyEdge {
  id: UUID;
  sourceNodeId: UUID;
  targetNodeId: UUID;
  label: string;
  style: TopologyEdgeStyle;
  arrowStyle: TopologyEdgeArrowStyle;
  colorHex?: HexColor | null;
}
export interface TopologyMapDocument {
  id: UUID;
  title: string;
  folderId?: UUID | null;
  nodes: TopologyNode[];
  edges: TopologyEdge[];
  sortOrder: number;
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
}

/** Owned by a Map, independent from the ordinary notes table. */
export interface TopologyDetachedNote {
  id: UUID;
  mapId: UUID;
  title: string;
  document: NoteDocument;
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
}

export interface TopologyCodeDiagnostic {
  /** One-based source line. */
  line: number;
  message: string;
}
export interface TopologyCodeParseResult {
  title?: string | null;
  nodes: TopologyNode[];
  edges: TopologyEdge[];
  nodeIdsNeedingDetachedNote: UUID[];
}
