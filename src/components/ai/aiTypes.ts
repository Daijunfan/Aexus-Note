export interface AiEngineInfo {
  id: string;
  name: string;
  command: string;
  resolvedPath: string | null;
  available: boolean;
  customCommand?: string | null;
  extraArgs?: string[] | null;
  builtIn: boolean;
  description: string;
}

export interface AiEngineConfigurePayload {
  id: string;
  name?: string;
  customCommand?: string | null;
  extraArgs?: string[] | null;
  delete?: boolean;
}

export type AiPermissionMode = 'full' | 'allowlist' | 'denylist' | 'readonly';

export interface AiPermissionProfile {
  id: string;
  name: string;
  mode: AiPermissionMode;
  allowedIds: string[];
  deniedIds: string[];
  allowCliWrite: boolean;
  isDefault?: boolean;
}

export type AiItemKind =
  | 'note'
  | 'page'
  | 'pad'
  | 'map'
  | 'folder'
  | 'attachment'
  | 'trash'
  | 'workspace';

export interface AiLiveContext {
  section: string;
  itemId: string | null;
  itemTitle: string;
  itemKind: AiItemKind;
  selectedText: string;
  selectedSummary: string;
  attachPage: boolean;
  attachSelection: boolean;
  folderId?: string | null;
}

export type AiTimestamp = number | string;

export type AiMessageRole = 'user' | 'assistant' | 'system';
export type AiMessageStatus = 'streaming' | 'done' | 'error' | 'cancelled';

export interface AiMessage {
  id: string;
  role: AiMessageRole;
  content: string;
  engineId?: string | null;
  context?: Partial<AiLiveContext> | null;
  status?: AiMessageStatus;
  createdAt: AiTimestamp;
}

export interface AiSessionSummary {
  id: string;
  title: string;
  engineId: string;
  permissionProfileId: string;
  updatedAt: AiTimestamp;
  createdAt: AiTimestamp;
  messageCount: number;
}

export interface AiSessionDetail {
  id: string;
  title: string;
  engineId: string;
  permissionProfileId: string;
  externalSessionId?: string | null;
  createdAt: AiTimestamp;
  updatedAt: AiTimestamp;
  messages: AiMessage[];
}

export interface AiSendResponse {
  userMessage: AiMessage;
  assistantMessage: AiMessage;
}

export interface AiStreamEvent {
  sessionId: string;
  messageId: string;
  kind: 'delta' | 'status' | 'done' | 'error';
  text?: string;
  error?: string;
  externalSessionId?: string;
}

export type WorkspaceEntityKind = 'note' | 'folder' | 'page' | 'pad' | 'map';

export interface WorkspaceEntityItem {
  id: string;
  title: string;
  kind: WorkspaceEntityKind;
  parentId?: string | null;
  parentIds?: string[];
  subtitle?: string;
  updatedAt?: AiTimestamp;
}

export interface PagePermissionVerdict {
  allowed: boolean;
  readOnly: boolean;
  reason: 'full' | 'readonly' | 'not-in-allowlist' | 'in-denylist' | null;
}
