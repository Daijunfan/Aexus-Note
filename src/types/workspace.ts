import type { EpochSeconds, HexColor, LegacyDatabaseViewType, UUID } from './common';
import type { TaskPriority } from './document';
import type { DatabaseAdvancedConfig } from './database-advanced';

/** AexusCore/Models/WorkspaceModels.swift. */
export interface KanbanColumn {
  id: UUID;
  name: string;
  colorHex: HexColor;
  sortOrder: number;
  wipLimit?: number | null;
  isCompletedStage: boolean;
  isDefaultNewItemStage: boolean;
}
export type DatabaseColumn = KanbanColumn;

export type PropertyType = 'text' | 'number' | 'select' | 'multiSelect' | 'date' | 'checkbox' | 'url';
export interface PropertyOption {
  id: UUID;
  label: string;
  colorHex: HexColor;
}
export interface DatabasePropertySchema {
  id: UUID;
  name: string;
  type: PropertyType;
  options: PropertyOption[];
  isVisibleInTable: boolean;
  isVisibleInCard: boolean;
}
export type DatabaseProperty = DatabasePropertySchema;

/** These are Swift associated-value cases, never flattened primitive values. */
export type PropertyValue =
  | { text: { _0: string } }
  | { number: { _0: number } }
  | { select: { _0?: UUID | null } }
  | { multiSelect: { _0: UUID[] } }
  | { date: { _0?: EpochSeconds | null } }
  | { checkbox: { _0: boolean } }
  | { url: { _0: string } };

export interface DatabaseViewConfig {
  id: UUID;
  name: string;
  type: LegacyDatabaseViewType;
  filterPropertyId?: UUID | null;
  filterValue?: string | null;
  sortKey?: string | null;
  sortAscending: boolean;
  showCompleted: boolean;
}

export interface WorkspaceDatabase {
  id: UUID;
  title: string;
  icon: string;
  colorHex: HexColor;
  folderId?: UUID | null;
  columns: KanbanColumn[];
  properties: DatabasePropertySchema[];
  views: DatabaseViewConfig[];
  defaultViewType: LegacyDatabaseViewType;
  /** Core API alias for the native defaultViewType; both exclude Timeline. */
  defaultView?: LegacyDatabaseViewType;
  /** Separate SQL advanced_config_json, hydrated by the core API. */
  advancedConfig?: DatabaseAdvancedConfig;
  parentPageId?: UUID | null;
  parentNoteId?: UUID | null;
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
}

/** A fully hydrated workspace.database.get/list result. */
export interface WorkspaceDatabaseDetails extends WorkspaceDatabase {
  defaultView: LegacyDatabaseViewType;
  advancedConfig: DatabaseAdvancedConfig;
}

export interface TaskSubtask {
  id: UUID;
  title: string;
  isCompleted: boolean;
  sortOrder: number;
}

export interface WorkspaceItem {
  id: UUID;
  databaseId: UUID;
  title: string;
  notes: string;
  columnId: UUID;
  sortOrder: number;
  isCompleted: boolean;
  completedAt?: EpochSeconds | null;
  dueDate?: EpochSeconds | null;
  hasTime: boolean;
  priority: TaskPriority;
  isFlagged: boolean;
  tags: string[];
  coverColorHex?: HexColor | null;
  subtasks: TaskSubtask[];
  /** Canonical repository JSON uses UUID string keys, not a Swift dictionary pair array. */
  propertyValues: Record<UUID, PropertyValue>;
  linkedNoteId?: UUID | null;
  linkedChecklistItemId?: UUID | null;
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
}
