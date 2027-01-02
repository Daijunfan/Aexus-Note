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

export interface AiModelOption {
  id: string;
  label: string;
  contextWindow: number;
  provider?: string;
  description?: string;
}

export interface AiModelListResponse {
  engineId: string;
  models: AiModelOption[];
  defaultModelId: string;
  supportsEffort: boolean;
  effortLevels: string[];
}

export interface AiSessionUsage {
  inputTokens: number;
  outputTokens: number;
  cacheReadTokens: number;
  cacheWriteTokens: number;
  totalTokens: number;
  contextWindow: number;
  estimated: boolean;
  model?: string | null;
}

export interface AiContextPreview {
  allowed: boolean;
  blockedReason?: string | null;
  pageTitle?: string | null;
  pageKind?: string | null;
  pageContentPreview: string;
  pageChars: number;
  pageTokens: number;
  selectionPreview: string;
  selectionChars: number;
  selectionTokens: number;
  historyMessages: number;
  historyTokens: number;
  totalEstimatedTokens: number;
  contextWindow: number;
  reportedUsage?: AiSessionUsage | null;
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

export interface AiToolCallEntry {
  id: string;
  name: string;
  input?: string | null;
  output?: string | null;
  error?: string | null;
  status: 'running' | 'done' | 'error';
}

export interface AiMessage {
  id: string;
  role: AiMessageRole;
  content: string;
  thinking?: string | null;
  toolCalls?: AiToolCallEntry[] | null;
  engineId?: string | null;
  model?: string | null;
  effort?: string | null;
  retryOfMessageId?: string | null;
  retriedByMessageId?: string | null;
  context?: Partial<AiLiveContext> | null;
  status?: AiMessageStatus;
  createdAt: AiTimestamp;
}

export interface AiSessionSummary {
  id: string;
  title: string;
  engineId: string;
  model?: string | null;
  effort?: string | null;
  permissionProfileId: string;
  updatedAt: AiTimestamp;
  createdAt: AiTimestamp;
  messageCount: number;
  usage?: AiSessionUsage | null;
}

export interface AiSessionDetail {
  id: string;
  title: string;
  engineId: string;
  model?: string | null;
  effort?: string | null;
  permissionProfileId: string;
  externalSessionId?: string | null;
  transcriptStartIndex?: number | null;
  createdAt: AiTimestamp;
  updatedAt: AiTimestamp;
  messages: AiMessage[];
  usage?: AiSessionUsage | null;
}

export interface AiSendResponse {
  userMessage: AiMessage;
  assistantMessage: AiMessage;
}

export interface AiStreamEvent {
  sessionId: string;
  messageId: string;
  kind: 'delta' | 'thinking' | 'tool' | 'status' | 'done' | 'error' | 'cancelled';
  text?: string;
  error?: string;
  toolId?: string;
  toolName?: string;
  toolInput?: string;
  toolStatus?: 'running' | 'done' | 'error';
  externalSessionId?: string;
  usage?: AiSessionUsage | null;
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
