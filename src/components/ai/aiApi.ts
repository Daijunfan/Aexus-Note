import { isTauri } from '@tauri-apps/api/core';
import { listen } from '@tauri-apps/api/event';
import { request } from '../../api/request';
import { WorkspaceRequestError } from '../../api/errors';
import type {
  AiEngineConfigurePayload,
  AiEngineInfo,
  AiLiveContext,
  AiMessage,
  AiPermissionProfile,
  AiSendResponse,
  AiSessionDetail,
  AiSessionSummary,
  AiStreamEvent,
  AiTimestamp,
  WorkspaceEntityItem,
} from './aiTypes';

export function parseAiTimestampMs(value: AiTimestamp | null | undefined): number {
  if (typeof value === 'number' && Number.isFinite(value)) {
    // Handle Unix seconds (< 1e12) vs milliseconds cleanly.
    return value > 0 && value < 1e12 ? value * 1000 : value;
  }
  if (typeof value === 'string') {
    const trimmed = value.trim();
    if (!trimmed) return Number.NaN;
    if (/^\d+(\.\d+)?$/.test(trimmed)) {
      const numeric = Number(trimmed);
      if (Number.isFinite(numeric)) return numeric > 0 && numeric < 1e12 ? numeric * 1000 : numeric;
    }
    return Date.parse(trimmed);
  }
  return Number.NaN;
}

const MOCK_STORAGE_KEY = 'aexus:ai-browser-mock:v1';
const STREAM_EVENT_NAME = 'aexus:ai-stream';

export const DEFAULT_PERMISSION_PROFILE_ID = 'full-access';

export const BUILT_IN_ENGINES_SEED: AiEngineInfo[] = [
  {
    id: 'codex',
    name: 'Codex',
    command: 'codex',
    resolvedPath: '/usr/local/bin/codex',
    available: true,
    builtIn: true,
    description: 'OpenAI Codex CLI — autonomous local coding & workspace agent',
  },
  {
    id: 'claude-code',
    name: 'Claude Code',
    command: 'claude',
    resolvedPath: '/usr/local/bin/claude',
    available: true,
    builtIn: true,
    description: 'Anthropic Claude Code CLI — deep reasoning & full-repo editing',
  },
  {
    id: 'antigravity',
    name: 'Antigravity',
    command: 'agy',
    resolvedPath: '/usr/local/bin/agy',
    available: true,
    builtIn: true,
    description: 'Google Antigravity CLI — agentic engineering & multi-modal workflows',
  },
  {
    id: 'deepseek-harness',
    name: 'DeepSeek Harness',
    command: 'deepseek-harness',
    resolvedPath: null,
    available: false,
    builtIn: true,
    description: 'DeepSeek Harness CLI — fast reasoning & automated tool execution',
  },
  {
    id: 'pi',
    name: 'Pi',
    command: 'pi',
    resolvedPath: '/usr/local/bin/pi',
    available: true,
    builtIn: true,
    description: 'Pi Coding Agent CLI — lightweight extensible terminal agent',
  },
  {
    id: 'cline',
    name: 'Cline',
    command: 'cline',
    resolvedPath: null,
    available: false,
    builtIn: true,
    description: 'Cline CLI — autonomous coding assistant with MCP & shell tools',
  },
  {
    id: 'kilocode',
    name: 'Kilo Code',
    command: 'kilocode',
    resolvedPath: '/usr/local/bin/kilocode',
    available: true,
    builtIn: true,
    description: 'Kilo Code CLI — multi-mode agentic development engine',
  },
];

export const DEFAULT_PERMISSION_PROFILE: AiPermissionProfile = {
  id: DEFAULT_PERMISSION_PROFILE_ID,
  name: '最高权限 (Full Access)',
  mode: 'full',
  allowedIds: [],
  deniedIds: [],
  allowCliWrite: true,
  isDefault: true,
};

interface MockAiState {
  engines: AiEngineInfo[];
  permissions: AiPermissionProfile[];
  sessions: AiSessionDetail[];
}

const activeMockTimers = new Map<string, number[]>();
let browserMockActivated = false;

function newId(prefix: string): string {
  const rand = typeof crypto !== 'undefined' && 'randomUUID' in crypto
    ? crypto.randomUUID().slice(0, 8)
    : Math.random().toString(36).slice(2, 10);
  return `${prefix}-${Date.now().toString(36)}-${rand}`;
}

function loadMockState(): MockAiState {
  try {
    const raw = window.localStorage.getItem(MOCK_STORAGE_KEY);
    if (raw) {
      const parsed = JSON.parse(raw) as Partial<MockAiState>;
      const engines = Array.isArray(parsed.engines) && parsed.engines.length > 0
        ? parsed.engines
        : BUILT_IN_ENGINES_SEED.map(item => ({ ...item }));
      const permissions = Array.isArray(parsed.permissions) && parsed.permissions.length > 0
        ? parsed.permissions
        : [{ ...DEFAULT_PERMISSION_PROFILE }];
      const sessions = Array.isArray(parsed.sessions) ? parsed.sessions : [];
      return { engines, permissions, sessions };
    }
  } catch {
    // Ignore corrupt localStorage and recreate clean state.
  }
  const initial: MockAiState = {
    engines: BUILT_IN_ENGINES_SEED.map(item => ({ ...item })),
    permissions: [{ ...DEFAULT_PERMISSION_PROFILE }],
    sessions: [],
  };
  saveMockState(initial);
  return initial;
}

function saveMockState(state: MockAiState): void {
  try {
    window.localStorage.setItem(MOCK_STORAGE_KEY, JSON.stringify(state));
  } catch {
    // Ignore quota errors in private browsing.
  }
}

function shouldFallbackToBrowserMock(error: unknown): boolean {
  if (isTauri()) return false;
  if (error instanceof WorkspaceRequestError) {
    if (error.code === 'BRIDGE_UNAVAILABLE') return true;
    const msg = error.message.toLowerCase();
    return (
      msg.includes('unknown operation')
      || msg.includes('unsupported operation')
      || msg.includes('unrecognized operation')
      || msg.includes('not implemented')
      || msg.includes('bridge is unavailable')
      || msg.includes('failed to fetch')
    );
  }
  const msg = String(error).toLowerCase();
  return (
    msg.includes('bridge')
    || msg.includes('unknown operation')
    || msg.includes('unsupported operation')
    || msg.includes('failed to fetch')
  );
}

function emitBrowserStreamEvent(event: AiStreamEvent): void {
  window.dispatchEvent(new CustomEvent<AiStreamEvent>(STREAM_EVENT_NAME, { detail: event }));
}

function clearMockStream(sessionId: string): void {
  const timers = activeMockTimers.get(sessionId);
  if (!timers) return;
  for (const timer of timers) window.clearTimeout(timer);
  activeMockTimers.delete(sessionId);
}

function toSessionSummary(detail: AiSessionDetail): AiSessionSummary {
  return {
    id: detail.id,
    title: detail.title,
    engineId: detail.engineId,
    permissionProfileId: detail.permissionProfileId,
    updatedAt: detail.updatedAt,
    createdAt: detail.createdAt,
    messageCount: detail.messages.length,
  };
}

function buildMockAssistantText(
  engine: AiEngineInfo | undefined,
  profile: AiPermissionProfile,
  prompt: string,
  context?: Partial<AiLiveContext> | null,
): string {
  const engineLabel = engine?.name ?? 'Codex';
  const modeLabel = profile.mode === 'full'
    ? 'full'
    : profile.mode === 'allowlist'
      ? `allowlist · ${profile.allowedIds.length} items`
      : profile.mode === 'denylist'
        ? `denylist · ${profile.deniedIds.length} blocked`
        : 'readonly';
  const ctxLines: string[] = [];
  if (context?.attachPage && context.itemTitle) {
    ctxLines.push(`- **当前页面**: \`${context.section ?? 'notes'}\` · ${context.itemTitle}`);
  } else if (context?.itemId && !context.attachPage) {
    ctxLines.push('- **上下文策略**: 当前页面未附加或受权限策略限制');
  }
  if (context?.attachSelection && context.selectedText) {
    const snippet = context.selectedText.length > 140
      ? `${context.selectedText.slice(0, 140)}…`
      : context.selectedText;
    ctxLines.push(`- **选中内容**: “${snippet.replace(/\n+/g, ' ')}”`);
  }
  return [
    `### ${engineLabel} 预览响应`,
    '',
    `已收到你的请求：**${prompt.trim()}**`,
    '',
    ...ctxLines,
    `- **权限方案**: ${profile.name} (\`${modeLabel}\`)`,
    '',
    '```bash',
    `${engine?.customCommand || engine?.command || 'codex'} # 浏览器预览模式（桌面端将直接调用本机 CLI 引擎）`,
    '```',
  ].join('\n');
}

async function callAiRpc<T>(operation: string, payload: Record<string, unknown>, fallback: () => T): Promise<T> {
  if (!isTauri() && browserMockActivated) {
    return fallback();
  }
  try {
    return await request<T>(operation, payload);
  } catch (error) {
    if (shouldFallbackToBrowserMock(error)) {
      browserMockActivated = true;
      return fallback();
    }
    throw error;
  }
}

export const aiApi = {
  async listEngines(): Promise<AiEngineInfo[]> {
    return callAiRpc('ai.engines.list', {}, () => loadMockState().engines);
  },

  async configureEngine(payload: AiEngineConfigurePayload): Promise<AiEngineInfo[]> {
    return callAiRpc('ai.engines.configure', payload as unknown as Record<string, unknown>, () => {
      const state = loadMockState();
      if (payload.delete) {
        state.engines = state.engines.filter(e => e.builtIn || e.id !== payload.id);
      } else {
        const idx = state.engines.findIndex(e => e.id === payload.id);
        const customCmd = payload.customCommand?.trim() || null;
        const extraArgs = payload.extraArgs?.filter(Boolean) ?? null;
        if (idx >= 0) {
          const existing = state.engines[idx];
          state.engines[idx] = {
            ...existing,
            name: payload.name?.trim() || existing.name,
            customCommand: customCmd,
            extraArgs,
            resolvedPath: customCmd || existing.resolvedPath,
            available: Boolean(customCmd || existing.resolvedPath),
          };
        } else {
          state.engines.push({
            id: payload.id,
            name: payload.name?.trim() || payload.id,
            command: customCmd || payload.id,
            resolvedPath: customCmd || null,
            available: Boolean(customCmd),
            customCommand: customCmd,
            extraArgs,
            builtIn: false,
            description: 'Custom local CLI engine',
          });
        }
      }
      saveMockState(state);
      return state.engines;
    });
  },

  async listSessions(): Promise<AiSessionSummary[]> {
    return callAiRpc('ai.sessions.list', {}, () => {
      const state = loadMockState();
      return [...state.sessions]
        .sort((a, b) => (parseAiTimestampMs(b.updatedAt) || 0) - (parseAiTimestampMs(a.updatedAt) || 0))
        .map(toSessionSummary);
    });
  },

  async getSession(id: string): Promise<AiSessionDetail> {
    return callAiRpc('ai.session.get', { id }, () => {
      const state = loadMockState();
      const found = state.sessions.find(s => s.id === id);
      if (!found) throw new Error(`Session not found: ${id}`);
      return { ...found, messages: [...found.messages] };
    });
  },

  async createSession(payload: {
    title?: string;
    engineId?: string;
    permissionProfileId?: string;
  } = {}): Promise<AiSessionDetail> {
    return callAiRpc('ai.session.create', payload, () => {
      const state = loadMockState();
      const now = Date.now();
      const defaultEngine = state.engines.find(e => e.available)?.id ?? state.engines[0]?.id ?? 'codex';
      const detail: AiSessionDetail = {
        id: newId('ai-sess'),
        title: payload.title?.trim() || '新对话',
        engineId: payload.engineId || defaultEngine,
        permissionProfileId: payload.permissionProfileId || DEFAULT_PERMISSION_PROFILE_ID,
        createdAt: now,
        updatedAt: now,
        messages: [],
      };
      state.sessions.unshift(detail);
      saveMockState(state);
      return detail;
    });
  },

  async updateSession(payload: {
    id: string;
    title?: string;
    engineId?: string;
    permissionProfileId?: string;
  }): Promise<AiSessionDetail> {
    return callAiRpc('ai.session.update', payload, () => {
      const state = loadMockState();
      const idx = state.sessions.findIndex(s => s.id === payload.id);
      if (idx < 0) throw new Error(`Session not found: ${payload.id}`);
      const current = state.sessions[idx];
      const updated: AiSessionDetail = {
        ...current,
        title: payload.title !== undefined ? payload.title.trim() || current.title : current.title,
        engineId: payload.engineId ?? current.engineId,
        permissionProfileId: payload.permissionProfileId ?? current.permissionProfileId,
        updatedAt: Date.now(),
      };
      state.sessions[idx] = updated;
      saveMockState(state);
      return updated;
    });
  },

  async deleteSession(id: string): Promise<{ deleted: true }> {
    return callAiRpc('ai.session.delete', { id }, () => {
      clearMockStream(id);
      const state = loadMockState();
      state.sessions = state.sessions.filter(s => s.id !== id);
      saveMockState(state);
      return { deleted: true };
    });
  },

  async listPermissions(): Promise<AiPermissionProfile[]> {
    return callAiRpc('ai.permissions.list', {}, () => loadMockState().permissions);
  },

  async savePermission(profile: AiPermissionProfile): Promise<AiPermissionProfile[]> {
    return callAiRpc('ai.permissions.save', profile as unknown as Record<string, unknown>, () => {
      const state = loadMockState();
      const idx = state.permissions.findIndex(p => p.id === profile.id);
      if (idx >= 0) {
        state.permissions[idx] = { ...profile };
      } else {
        state.permissions.push({ ...profile });
      }
      saveMockState(state);
      return state.permissions;
    });
  },

  async deletePermission(id: string): Promise<AiPermissionProfile[]> {
    return callAiRpc('ai.permissions.delete', { id }, () => {
      if (id === DEFAULT_PERMISSION_PROFILE_ID) {
        throw new Error('Cannot delete the default Full Access profile.');
      }
      const state = loadMockState();
      state.permissions = state.permissions.filter(p => p.id !== id);
      for (const session of state.sessions) {
        if (session.permissionProfileId === id) {
          session.permissionProfileId = DEFAULT_PERMISSION_PROFILE_ID;
        }
      }
      saveMockState(state);
      return state.permissions;
    });
  },

  async sendMessage(payload: {
    sessionId: string;
    prompt: string;
    engineId?: string;
    permissionProfileId?: string;
    context?: Partial<AiLiveContext> | null;
  }): Promise<AiSendResponse> {
    return callAiRpc('ai.session.send', payload, () => {
      const state = loadMockState();
      const idx = state.sessions.findIndex(s => s.id === payload.sessionId);
      if (idx < 0) throw new Error(`Session not found: ${payload.sessionId}`);
      const session = state.sessions[idx];
      const engineId = payload.engineId || session.engineId;
      const permissionProfileId = payload.permissionProfileId || session.permissionProfileId;
      const now = Date.now();
      const userMessage: AiMessage = {
        id: newId('msg-u'),
        role: 'user',
        content: payload.prompt,
        engineId,
        context: payload.context ?? null,
        status: 'done',
        createdAt: now,
      };
      const assistantMessage: AiMessage = {
        id: newId('msg-a'),
        role: 'assistant',
        content: '',
        engineId,
        status: 'streaming',
        createdAt: now + 1,
      };
      if (session.messages.length === 0 && (session.title === '新对话' || session.title === 'New Chat')) {
        session.title = payload.prompt.trim().slice(0, 28) || session.title;
      }
      session.engineId = engineId;
      session.permissionProfileId = permissionProfileId;
      session.updatedAt = now;
      session.messages.push(userMessage, assistantMessage);
      saveMockState(state);

      const engine = state.engines.find(e => e.id === engineId);
      const profile = state.permissions.find(p => p.id === permissionProfileId) ?? DEFAULT_PERMISSION_PROFILE;
      const fullText = buildMockAssistantText(engine, profile, payload.prompt, payload.context);
      const chunks = fullText.match(/[\s\S]{1,28}/g) ?? [fullText];

      clearMockStream(session.id);
      const timers: number[] = [];
      timers.push(window.setTimeout(() => {
        emitBrowserStreamEvent({
          sessionId: session.id,
          messageId: assistantMessage.id,
          kind: 'status',
          text: `${engine?.name ?? engineId} 正在分析上下文…`,
        });
      }, 45));

      chunks.forEach((chunk, step) => {
        timers.push(window.setTimeout(() => {
          const latest = loadMockState();
          const targetSession = latest.sessions.find(s => s.id === session.id);
          const targetMsg = targetSession?.messages.find(m => m.id === assistantMessage.id);
          if (targetMsg) {
            targetMsg.content += chunk;
            saveMockState(latest);
          }
          emitBrowserStreamEvent({
            sessionId: session.id,
            messageId: assistantMessage.id,
            kind: 'delta',
            text: chunk,
          });
        }, 120 + step * 35));
      });

      timers.push(window.setTimeout(() => {
        const latest = loadMockState();
        const targetSession = latest.sessions.find(s => s.id === session.id);
        const targetMsg = targetSession?.messages.find(m => m.id === assistantMessage.id);
        if (targetMsg) {
          targetMsg.status = 'done';
          if (targetSession) targetSession.updatedAt = Date.now();
          saveMockState(latest);
        }
        activeMockTimers.delete(session.id);
        emitBrowserStreamEvent({
          sessionId: session.id,
          messageId: assistantMessage.id,
          kind: 'done',
        });
      }, 160 + chunks.length * 35));

      activeMockTimers.set(session.id, timers);
      return { userMessage, assistantMessage };
    });
  },

  async cancelGeneration(sessionId: string): Promise<{ cancelled: true }> {
    return callAiRpc('ai.session.cancel', { sessionId }, () => {
      clearMockStream(sessionId);
      const state = loadMockState();
      const session = state.sessions.find(s => s.id === sessionId);
      const last = session?.messages[session.messages.length - 1];
      if (last && last.role === 'assistant' && last.status === 'streaming') {
        last.status = 'cancelled';
        saveMockState(state);
        emitBrowserStreamEvent({
          sessionId,
          messageId: last.id,
          kind: 'done',
        });
      }
      return { cancelled: true };
    });
  },

  subscribeStream(handler: (event: AiStreamEvent) => void): () => void {
    const onBrowserEvent = (event: Event) => {
      const detail = (event as CustomEvent<AiStreamEvent>).detail;
      if (detail) handler(detail);
    };
    window.addEventListener(STREAM_EVENT_NAME, onBrowserEvent);

    let disposed = false;
    let unlistenTauri: (() => void) | null = null;
    if (isTauri()) {
      void listen<AiStreamEvent>(STREAM_EVENT_NAME, (event) => {
        if (!disposed && event.payload) handler(event.payload);
      }).then((fn) => {
        if (disposed) fn();
        else unlistenTauri = fn;
      }).catch(() => undefined);
    }

    return () => {
      disposed = true;
      window.removeEventListener(STREAM_EVENT_NAME, onBrowserEvent);
      unlistenTauri?.();
    };
  },
};

function extractArray(value: unknown, keys: string[]): Record<string, unknown>[] {
  if (Array.isArray(value)) return value.filter((v): v is Record<string, unknown> => !!v && typeof v === 'object');
  if (value && typeof value === 'object') {
    for (const key of keys) {
      const candidate = (value as Record<string, unknown>)[key];
      if (Array.isArray(candidate)) {
        return candidate.filter((v): v is Record<string, unknown> => !!v && typeof v === 'object');
      }
    }
  }
  return [];
}

function str(value: unknown): string {
  return typeof value === 'string' ? value : '';
}

function num(value: unknown): number | undefined {
  return typeof value === 'number' && Number.isFinite(value) ? value : undefined;
}

const FALLBACK_ENTITIES: WorkspaceEntityItem[] = [
  { id: 'folder-research', title: '安全研究目录', kind: 'folder', subtitle: 'Folder' },
  { id: 'note-sec-plan', title: '个人安全研究计划', kind: 'note', parentId: 'folder-research', subtitle: 'Note' },
  { id: 'note-private-keys', title: '私密备忘与凭证', kind: 'note', subtitle: 'Note' },
  { id: 'pad-arch-01', title: 'System Architecture Diagram', kind: 'pad', subtitle: 'Pad' },
  { id: 'map-topo-01', title: 'Research Knowledge Topology', kind: 'map', subtitle: 'Map' },
];

function collectParentIds(...values: unknown[]): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const val of values) {
    const clean = str(val).trim();
    if (clean && !seen.has(clean)) {
      seen.add(clean);
      out.push(clean);
    }
  }
  return out;
}

export async function fetchWorkspaceEntities(): Promise<WorkspaceEntityItem[]> {
  const results = await Promise.allSettled([
    request<unknown>('folder.list', {}),
    request<unknown>('note.list', { projection: 'sidebar' }),
    request<unknown>('pages.list', { includeTemplates: false, summaryOnly: true }),
    request<unknown>('canvas.list', {}),
    request<unknown>('topology.list', {}),
    request<unknown>('topology.folder.list', {}),
  ]);

  const entities: WorkspaceEntityItem[] = [];
  const seen = new Set<string>();
  const push = (item: WorkspaceEntityItem) => {
    if (!item.id || seen.has(item.id)) return;
    seen.add(item.id);
    entities.push(item);
  };

  if (results[0].status === 'fulfilled') {
    for (const raw of extractArray(results[0].value, ['folders', 'items'])) {
      const id = str(raw.id);
      const title = str(raw.name) || str(raw.title) || 'Untitled Folder';
      const parentIds = collectParentIds(raw.parentId);
      push({ id, title, kind: 'folder', parentId: parentIds[0] ?? null, parentIds, updatedAt: num(raw.updatedAt) });
    }
  }
  if (results[5].status === 'fulfilled') {
    for (const raw of extractArray(results[5].value, ['folders', 'items'])) {
      const id = str(raw.id);
      const title = str(raw.name) || str(raw.title) || 'Map Folder';
      const parentIds = collectParentIds(raw.parentId);
      push({ id, title, kind: 'folder', parentId: parentIds[0] ?? null, parentIds, updatedAt: num(raw.updatedAt) });
    }
  }
  if (results[1].status === 'fulfilled') {
    for (const raw of extractArray(results[1].value, ['notes', 'items'])) {
      if (raw.isDeleted === true) continue;
      const id = str(raw.id);
      const title = str(raw.title) || '无标题笔记';
      const parentIds = collectParentIds(raw.parentNoteId, raw.parentPageId, raw.folderId);
      push({
        id,
        title,
        kind: 'note',
        parentId: parentIds[0] ?? null,
        parentIds,
        subtitle: str(raw.snippet) || undefined,
        updatedAt: num(raw.updatedAt),
      });
    }
  }
  if (results[2].status === 'fulfilled') {
    for (const raw of extractArray(results[2].value, ['pages', 'items'])) {
      if (raw.isDeleted === true) continue;
      const id = str(raw.id);
      const title = str(raw.title) || 'Untitled Page';
      const parentIds = collectParentIds(raw.parentId, raw.parentPageId, raw.folderId);
      push({ id, title, kind: 'page', parentId: parentIds[0] ?? null, parentIds, updatedAt: num(raw.updatedAt) });
    }
  }
  if (results[3].status === 'fulfilled') {
    for (const raw of extractArray(results[3].value, ['canvases', 'diagrams', 'items'])) {
      const id = str(raw.id);
      const title = str(raw.title) || str(raw.name) || 'Untitled Pad';
      const parentIds = collectParentIds(raw.parentDiagramId, raw.padFolderId, raw.folderId);
      push({ id, title, kind: 'pad', parentId: parentIds[0] ?? null, parentIds, updatedAt: num(raw.updatedAt) });
    }
  }
  if (results[4].status === 'fulfilled') {
    for (const raw of extractArray(results[4].value, ['maps', 'topologies', 'items'])) {
      const id = str(raw.id);
      const title = str(raw.title) || str(raw.name) || 'Untitled Map';
      const parentIds = collectParentIds(raw.parentMapId, raw.folderId);
      push({ id, title, kind: 'map', parentId: parentIds[0] ?? null, parentIds, updatedAt: num(raw.updatedAt) });
    }
  }

  const allFailed = results.slice(0, 5).every(r => r.status === 'rejected');
  if (allFailed && !isTauri()) {
    return FALLBACK_ENTITIES;
  }
  return entities;
}
