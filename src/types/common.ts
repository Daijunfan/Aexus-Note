/** Shared wire primitives. IDs preserve the spelling stored by the native app. */
export type UUID = string;
/** Unix seconds, including fractional seconds. Convert to milliseconds only for Date/UI APIs. */
export type EpochSeconds = number;
/** Foundation Data is base64 when encoded by the native JSONEncoder. */
export type Base64Data = string;
export type HexColor = string;

export type EntityKind = 'notes' | 'notion' | 'drawio' | 'topology' | 'database';
export type WorkspaceSection =
  | 'notes' | 'pad' | 'map' | 'pages' | 'tags' | 'smart-folders'
  | 'attachments' | 'trash' | 'templates' | 'settings';

export interface EntityRef {
  kind: EntityKind;
  id: UUID;
}

/** UI and advanced configuration support six views. */
export type DatabaseViewType = 'table' | 'board' | 'timeline' | 'list' | 'calendar' | 'gallery';
export type DatabaseViewTypeV2 = DatabaseViewType;
/** The native legacy default_view and inline document enum exclude Timeline. */
export type LegacyDatabaseViewType = Exclude<DatabaseViewType, 'timeline'>;

export type JsonPrimitive = null | boolean | number | string;
export type JsonValue = JsonPrimitive | JsonValue[] | { [key: string]: JsonValue };
export type JsonObject = { [key: string]: JsonValue };
/** Payload for a Swift associated-value enum case without associated values. */
export type EmptyEnumPayload = Record<string, never>;
