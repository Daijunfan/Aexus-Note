import type { DatabaseViewTypeV2, EmptyEnumPayload, EpochSeconds, HexColor, UUID } from './common';
import type { TaskPriority } from './document';
import type { PropertyValue } from './workspace';

/** Models/DatabaseV2Models.swift; field targets encode as a single storage-key string. */
export type DatabaseBuiltinField =
  | 'title' | 'status' | 'priority' | 'dueDate' | 'isCompleted'
  | 'isFlagged' | 'tags' | 'createdAt' | 'updatedAt';
export type FilterFieldTarget =
  | `builtin:${DatabaseBuiltinField}`
  | `prop:${UUID}` | `formula:${UUID}` | `relation:${UUID}` | `rollup:${UUID}`;
export type FilterConjunction = 'and' | 'or';
export type DatabaseFilterOperator =
  | 'is' | 'is_not' | 'contains' | 'not_contains' | 'starts_with' | 'ends_with'
  | 'empty' | 'not_empty' | 'gt' | 'gte' | 'lt' | 'lte'
  | 'before' | 'after' | 'on_or_before' | 'on_or_after';

export interface FilterRule {
  id: UUID;
  field: FilterFieldTarget;
  op: DatabaseFilterOperator;
  value: string;
  isEnabled: boolean;
}
export interface FilterGroup {
  id: UUID;
  conjunction: FilterConjunction;
  rules: FilterRule[];
  subgroups: FilterGroup[];
}
export interface SortRule {
  id: UUID;
  field: FilterFieldTarget;
  ascending: boolean;
}
export type DateGroupGranularity = 'relative' | 'day' | 'week' | 'month' | 'year';
export type GroupByField =
  | 'none' | 'status' | 'priority' | 'isCompleted' | 'tags'
  | `dueDate:${DateGroupGranularity}` | `prop:${UUID}`;
export interface GroupBySpec {
  field: GroupByField;
  ascending: boolean;
  hideEmptyGroups: boolean;
  /** Native Set<String> is encoded as a JSON array. */
  collapsedGroupKeys: string[];
}
export type DatabaseSummaryFunction =
  | 'none' | 'count' | 'count_values' | 'count_unique' | 'empty'
  | 'percent_filled' | 'percent_empty' | 'checked' | 'unchecked'
  | 'checked_percent' | 'sum' | 'average' | 'median' | 'min' | 'max' | 'range';
export interface ColumnSummaryResult {
  field: FilterFieldTarget;
  function: DatabaseSummaryFunction;
  numericValue?: number | null;
  formattedValue: string;
}

/** Models/DatabaseComputedPropertyModels.swift; associated labels are significant. */
export type FormulaResultFormat =
  | { automatic: EmptyEnumPayload }
  | { number: { decimals: number } }
  | { currency: { symbol: string } }
  | { percent: EmptyEnumPayload }
  | { progressBar: EmptyEnumPayload }
  | { plainText: EmptyEnumPayload }
  | { isoDate: EmptyEnumPayload };
export interface FormulaPropertySpec {
  id: UUID;
  name: string;
  expression: string;
  format: FormulaResultFormat;
  isVisibleInTable: boolean;
  isVisibleInCard: boolean;
}
export interface RelationPropertySpec {
  id: UUID;
  name: string;
  targetDatabaseId: UUID;
  allowMultiple: boolean;
  isBidirectional: boolean;
  reversePropertyName?: string | null;
  isVisibleInTable: boolean;
  isVisibleInCard: boolean;
}
export interface RollupPropertySpec {
  id: UUID;
  name: string;
  relationPropertyId: UUID;
  targetField: FilterFieldTarget;
  aggregation: DatabaseSummaryFunction;
  isVisibleInTable: boolean;
  isVisibleInCard: boolean;
}

export type TimelineZoomScale = 'day' | 'week' | 'month' | 'quarter';
export interface TimelineScheduleSpan {
  startDate: EpochSeconds;
  endDate: EpochSeconds;
}
export interface TimelineDependencyEdge {
  id: UUID;
  fromItemId: UUID;
  toItemId: UUID;
  label?: string | null;
}
export interface DatabaseRowTemplate {
  id: UUID;
  name: string;
  icon: string;
  colorHex: HexColor;
  defaultTitle: string;
  defaultNotes: string;
  defaultColumnId?: UUID | null;
  defaultPriority: TaskPriority;
  defaultIsFlagged: boolean;
  defaultTags: string[];
  defaultSubtasks: string[];
  defaultPropertyValuesByKey: Record<string, PropertyValue>;
  dueDateOffsetDays?: number | null;
  defaultDurationDays?: number | null;
}

/** Each saved view owns its filter, sorting, grouping, summaries and column layout. */
export interface SavedDatabaseViewTab {
  id: UUID;
  name: string;
  viewType: DatabaseViewTypeV2;
  filterGroup: FilterGroup;
  sortRules: SortRule[];
  groupBy: GroupBySpec;
  columnSummaries: Record<string, DatabaseSummaryFunction>;
  timelineScale: TimelineZoomScale;
  showCompleted: boolean;
  hiddenPropertyKeys: string[];
  columnWidths: Record<string, number>;
}

/** Models/DatabaseAdvancedConfig.swift, persisted in advanced_config_json. */
export interface DatabaseAdvancedConfig {
  activeViewTabId?: UUID | null;
  activeViewType: DatabaseViewTypeV2;
  viewTabs: SavedDatabaseViewTab[];
  filterGroup: FilterGroup;
  sortRules: SortRule[];
  groupBy: GroupBySpec;
  columnSummaries: Record<string, DatabaseSummaryFunction>;
  formulas: FormulaPropertySpec[];
  relations: RelationPropertySpec[];
  rollups: RollupPropertySpec[];
  itemRelationsByKey: Record<string, Record<string, string[]>>;
  timelineScale: TimelineZoomScale;
  timelineStartPropertyId?: UUID | null;
  timelineEndPropertyId?: UUID | null;
  timelineSpansByKey: Record<string, TimelineScheduleSpan>;
  dependencies: TimelineDependencyEdge[];
  templates: DatabaseRowTemplate[];
  defaultTemplateId?: UUID | null;
  columnWidths: Record<string, number>;
  wrapTableCells: boolean;
  updatedAt: EpochSeconds;
}
