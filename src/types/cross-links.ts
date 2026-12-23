import type { VisualLinkKind } from './document';
import type { EpochSeconds, UUID } from './common';

/** Persisted relation vocabulary, distinct from the five sidebar EntityKind values. */
export type CrossLinkEntityKind =
  | 'note' | 'blockPage' | 'workspaceDatabase' | 'workspaceItem'
  | 'mindMap' | 'mindMapNode' | 'drawioDiagram';
export type CrossLinkRelationType =
  | 'reference' | 'derivedFrom' | 'excerptSource' | 'embed'
  | 'synced' | 'compiledTo' | 'taskSync';
export interface CrossLinkEndpoint {
  kind: CrossLinkEntityKind;
  entityId: UUID;
  subId?: string | null;
}
export interface EntityCrossLink {
  id: UUID;
  sourceKind: CrossLinkEntityKind;
  sourceId: UUID;
  sourceSubId?: string | null;
  targetKind: CrossLinkEntityKind;
  targetId: UUID;
  targetSubId?: string | null;
  /** Native storage retains custom relation names as well as the known enum values. */
  relationType: string;
  createdAt: EpochSeconds;
}
export type CrossLinkDirection = 'outgoing' | 'incoming';
export interface ResolvedCrossLinkSummary {
  link: EntityCrossLink;
  direction: CrossLinkDirection;
  counterpart: CrossLinkEndpoint;
  title: string;
  subtitle: string;
  iconName: string;
  isRedactedLocked: boolean;
}

/** Parsed aexus:// navigation target; never stored as extra entity fields. */
export interface AexusEntityURI {
  kind: CrossLinkEntityKind;
  entityId: UUID;
  subId?: string | null;
  pageIndex?: number | null;
  drawioPageId?: string | null;
  title?: string | null;
}

export interface EntityPreviewRequest { kind: VisualLinkKind; id: UUID }
export interface EntityPreview extends EntityPreviewRequest {
  title: string;
  subtitle: string;
  badge: string;
  pageKind?: string;
  padKind?: 'drawio' | 'code';
  mapKind?: 'topology' | 'mindmap';
  skeletonKey?: string;
  previewSvg?: string;
  deleted: boolean;
}
export type MapNoteBinding =
  | { kind: 'none' }
  | { kind: 'note' | 'linkedNote'; noteId: UUID }
  | { kind: 'detachedMapNote'; mapNoteId: UUID };
export interface TopologyUpdateOptions { retainDetachedIds?: UUID[] }
export interface TopologyUpdateResult { prunedDetachedNoteIds: UUID[] }
