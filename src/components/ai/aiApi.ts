import { isTauri } from '@tauri-apps/api/core';
import { listen } from '@tauri-apps/api/event';
import { request } from '../../api/request';
import { WorkspaceRequestError } from '../../api/errors';
import {
  countCodePoints,
  evaluatePagePermission,
  sliceCodePoints,
  trimUnicodeWhitespace,
} from './aiContext';
export { countCodePoints, sliceCodePoints, trimUnicodeWhitespace };
import type {
  AiContextPreview,
  AiEngineConfigurePayload,
  AiEngineInfo,
  AiLiveContext,
  AiMessage,
  AiModelListResponse,
  AiPermissionProfile,
  AiSendResponse,
  AiSessionDetail,
  AiSessionSummary,
  AiSessionUsage,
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

function truncatePreviewCodePoints(text: string, maxChars: number): string {
  const trimmed = trimUnicodeWhitespace(text);
  if (countCodePoints(trimmed) <= maxChars) return trimmed;
  return `${sliceCodePoints(trimmed, maxChars)}\n...[truncated]...`;
}

function isCjkCodePoint(code: number): boolean {
  return (
    (code >= 0x2e80 && code <= 0x9fff)
    || (code >= 0xac00 && code <= 0xd7af)
    || (code >= 0xf900 && code <= 0xfaff)
    || (code >= 0xfe30 && code <= 0xfe4f)
    || (code >= 0xff00 && code <= 0xffef)
    || (code >= 0x20000 && code <= 0x2fa1f)
  );
}

/**
 * Exact 1:1 parity with Rust `runner.rs::estimate_tokens` (Unicode scalar values + CJK ranges + Unicode White_Space trim).
 */
export function estimateTextTokens(text: string): number {
  const trimmed = trimUnicodeWhitespace(text);
  if (!trimmed) return 0;
  let cjkCount = 0;
  let nonCjkCount = 0;
  for (const ch of trimmed) {
    const code = ch.codePointAt(0) ?? 0;
    if (isCjkCodePoint(code)) {
      cjkCount += 1;
    } else {
      nonCjkCount += 1;
    }
  }
  return Math.max(1, Math.ceil(cjkCount * 0.75 + nonCjkCount / 3.8));
}

export function formatTokenCount(tokens: number): string {
  const safe = Math.max(0, Math.round(Number.isFinite(tokens) ? tokens : 0));
  if (safe < 1000) return `${safe}`;
  if (safe < 10_000) {
    const val = (safe / 1000).toFixed(1);
    return `${val.endsWith('.0') ? val.slice(0, -2) : val}k`;
  }
  if (safe < 1_000_000) return `${Math.round(safe / 1000)}k`;
  const mVal = (safe / 1_000_000).toFixed(safe % 1_000_000 === 0 ? 0 : 1);
  return `${mVal.endsWith('.0') ? mVal.slice(0, -2) : mVal}M`;
}

export function formatContextWindow(tokens: number): string {
  const safe = Math.max(0, Math.round(Number.isFinite(tokens) ? tokens : 0));
  if (safe >= 1_000_000) {
    const m = safe / 1_000_000;
    return `${Number.isInteger(m) ? m : m.toFixed(1)}M`;
  }
  if (safe >= 1000) return `${Math.round(safe / 1000)}K`;
  return `${safe}`;
}

export function formatContextPercent(percent: number): string {
  if (!Number.isFinite(percent) || percent <= 0) return '0%';
  if (percent < 0.1) return '<0.1%';
  if (percent < 1) return `${percent.toFixed(1)}%`;
  return `${Math.round(percent)}%`;
}

const EMBEDDED_EFFORT_RE = /-(minimal|low|medium|high|xhigh|max)$/i;

export function extractEmbeddedEffort(modelId: string | null | undefined): string | null {
  if (!modelId) return null;
  const match = modelId.trim().match(EMBEDDED_EFFORT_RE);
  return match ? match[1].toLowerCase() : null;
}

export function stripEmbeddedEffort(modelId: string): string {
  return modelId.trim().replace(EMBEDDED_EFFORT_RE, '');
}

export function isEffortUnsupportedModel(modelId: string | null | undefined): boolean {
  if (!modelId) return false;
  return /orchestrator/i.test(modelId);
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

export const MOCK_MODELS_BY_ENGINE: Record<string, AiModelListResponse> = {
  antigravity: {
    engineId: 'antigravity',
    defaultModelId: 'gemini-4-neon',
    supportsEffort: true,
    effortLevels: ['low', 'medium', 'high', 'xhigh', 'max'],
    models: [
      {
        id: 'gemini-4-neon',
        label: 'Gemini 4 Neon',
        contextWindow: 1_000_000,
        provider: 'Google',
        description: 'Flagship multi-modal reasoning & long-context workspace synthesis',
      },
      {
        id: 'gemini-3-flash',
        label: 'Gemini 3 Flash',
        contextWindow: 1_000_000,
        provider: 'Google',
        description: 'Ultra-fast responsive assistant with full 1M context window',
      },
      {
        id: 'claude-opus-4-6',
        label: 'Claude Opus 4.6',
        contextWindow: 200_000,
        provider: 'Anthropic',
        description: 'Deep architectural reasoning & intricate writing craft',
      },
      {
        id: 'claude-sonnet-4-6',
        label: 'Claude Sonnet 4.6',
        contextWindow: 200_000,
        provider: 'Anthropic',
        description: 'Balanced speed and precision for everyday coding & notes',
      },
    ],
  },
  codex: {
    engineId: 'codex',
    defaultModelId: 'gpt-5.4',
    supportsEffort: true,
    effortLevels: ['low', 'medium', 'high', 'xhigh'],
    models: [
      {
        id: 'gpt-5.4',
        label: 'GPT-5.4',
        contextWindow: 272_000,
        provider: 'OpenAI',
        description: 'Primary autonomous coding & technical reasoning model',
      },
      {
        id: 'gpt-5.4-mini',
        label: 'GPT-5.4 Mini',
        contextWindow: 272_000,
        provider: 'OpenAI',
        description: 'Lightweight high-throughput edits and summaries',
      },
      {
        id: 'gpt-5.3-codex',
        label: 'GPT-5.3 Codex',
        contextWindow: 272_000,
        provider: 'OpenAI',
        description: 'Specialized repository engineering & CLI execution',
      },
      {
        id: 'o3',
        label: 'o3',
        contextWindow: 200_000,
        provider: 'OpenAI',
        description: 'Extended chain-of-thought mathematical & algorithmic solver',
      },
    ],
  },
  'claude-code': {
    engineId: 'claude-code',
    defaultModelId: 'claude-sonnet-4-6',
    supportsEffort: true,
    effortLevels: ['low', 'medium', 'high', 'xhigh', 'max'],
    models: [
      {
        id: 'claude-sonnet-4-6',
        label: 'Claude Sonnet 4.6',
        contextWindow: 200_000,
        provider: 'Anthropic',
        description: 'Best all-round coding, research & structured editing',
      },
      {
        id: 'claude-opus-4-6',
        label: 'Claude Opus 4.6',
        contextWindow: 200_000,
        provider: 'Anthropic',
        description: 'Maximum reasoning depth for complex design reviews',
      },
      {
        id: 'claude-haiku-4-5',
        label: 'Claude Haiku 4.5',
        contextWindow: 200_000,
        provider: 'Anthropic',
        description: 'Instant Q&A, tagging, and quick note formatting',
      },
    ],
  },
  pi: {
    engineId: 'pi',
    defaultModelId: 'claude-sonnet-4-6',
    supportsEffort: true,
    effortLevels: ['low', 'medium', 'high', 'xhigh', 'max'],
    models: [
      {
        id: 'claude-sonnet-4-6',
        label: 'Claude Sonnet 4.6',
        contextWindow: 200_000,
        provider: 'Anthropic',
        description: 'Default Pi agent model for fast iterative work',
      },
      {
        id: 'gpt-5.4',
        label: 'GPT-5.4',
        contextWindow: 272_000,
        provider: 'OpenAI',
        description: 'OpenAI flagship via Pi provider bridge',
      },
      {
        id: 'gemini-2.5-pro',
        label: 'Gemini 2.5 Pro',
        contextWindow: 1_000_000,
        provider: 'Google',
        description: 'Long-document synthesis & repository analysis',
      },
      {
        id: 'deepseek-r1',
        label: 'DeepSeek R1',
        contextWindow: 128_000,
        provider: 'DeepSeek',
        description: 'Open-weights reasoning model via Pi',
      },
    ],
  },
  kilocode: {
    engineId: 'kilocode',
    defaultModelId: 'anthropic/claude-sonnet-4-6',
    supportsEffort: true,
    effortLevels: ['low', 'medium', 'high'],
    models: [
      {
        id: 'anthropic/claude-sonnet-4-6',
        label: 'Claude Sonnet 4.6',
        contextWindow: 200_000,
        provider: 'OpenRouter',
        description: 'Balanced agentic coding via Kilo Code',
      },
      {
        id: 'openai/gpt-5.4',
        label: 'GPT-5.4',
        contextWindow: 272_000,
        provider: 'OpenRouter',
        description: 'High-precision code generation & refactoring',
      },
      {
        id: 'google/gemini-2.5-pro',
        label: 'Gemini 2.5 Pro',
        contextWindow: 1_000_000,
        provider: 'OpenRouter',
        description: '1M context multi-file architecture reasoning',
      },
      {
        id: 'deepseek/deepseek-reasoner',
        label: 'DeepSeek Reasoner',
        contextWindow: 128_000,
        provider: 'DeepSeek',
        description: 'Cost-efficient deep analytical reasoning',
      },
    ],
  },
  'deepseek-harness': {
    engineId: 'deepseek-harness',
    defaultModelId: 'deepseek-reasoner',
    supportsEffort: true,
    effortLevels: ['low', 'medium', 'high'],
    models: [
      {
        id: 'deepseek-reasoner',
        label: 'DeepSeek Reasoner',
        contextWindow: 128_000,
        provider: 'DeepSeek',
        description: 'Deep reasoning & formal proofs',
      },
      {
        id: 'deepseek-chat',
        label: 'DeepSeek Chat (V3)',
        contextWindow: 128_000,
        provider: 'DeepSeek',
        description: 'Fast general-purpose coding and writing',
      },
    ],
  },
  cline: {
    engineId: 'cline',
    defaultModelId: 'claude-sonnet-4-6',
    supportsEffort: false,
    effortLevels: [],
    models: [
      {
        id: 'claude-sonnet-4-6',
        label: 'Claude Sonnet 4.6',
        contextWindow: 200_000,
        provider: 'Anthropic',
        description: 'Recommended default for Cline autonomous tools',
      },
      {
        id: 'gpt-5.4',
        label: 'GPT-5.4',
        contextWindow: 272_000,
        provider: 'OpenAI',
        description: 'OpenAI reasoning & shell automation',
      },
      {
        id: 'deepseek-chat',
        label: 'DeepSeek Chat',
        contextWindow: 128_000,
        provider: 'DeepSeek',
        description: 'Fast budget-friendly coding assistant',
      },
    ],
  },
};

export function getFallbackModelsForEngine(engineId: string): AiModelListResponse {
  const existing = MOCK_MODELS_BY_ENGINE[engineId];
  if (existing) {
    return {
      ...existing,
      models: existing.models.map(m => ({ ...m })),
      effortLevels: [...existing.effortLevels],
    };
  }
  return {
    engineId,
    defaultModelId: 'default',
    supportsEffort: false,
    effortLevels: [],
    models: [
      {
        id: 'default',
        label: 'Engine Default',
        contextWindow: 200_000,
        provider: 'Local CLI',
        description: 'Uses the default model configured in this local CLI',
      },
    ],
  };
}

function resolveModelContextWindow(engineId: string, modelId?: string | null): number {
  const catalog = getFallbackModelsForEngine(engineId);
  const found = catalog.models.find(m => m.id === modelId) ?? catalog.models[0];
  return found?.contextWindow ?? 200_000;
}

export const DEFAULT_PERMISSION_PROFILE: AiPermissionProfile = {
  id: DEFAULT_PERMISSION_PROFILE_ID,
  name: '最高权限 (Full Access)',
  mode: 'full',
  allowedIds: [],
  deniedIds: [],
  allowCliWrite: true,
  isDefault: true,
};

export const FAIL_CLOSED_PERMISSION_PROFILE: AiPermissionProfile = {
  id: '__unresolved_fail_closed__',
  name: '受限保护 (策略未解析)',
  mode: 'allowlist',
  allowedIds: [],
  deniedIds: [],
  allowCliWrite: false,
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
    model: detail.model ?? null,
    effort: detail.effort ?? null,
    permissionProfileId: detail.permissionProfileId,
    updatedAt: detail.updatedAt,
    createdAt: detail.createdAt,
    messageCount: detail.messages.length,
    usage: detail.usage ?? null,
  };
}

function extractLiveDomPagePreview(context?: Partial<AiLiveContext> | null): string {
  if (!context?.itemId) return '';
  if (typeof document !== 'undefined') {
    const editorEl = document.querySelector<HTMLElement>(
      '.ax-detail .ProseMirror, .ax-detail .ax-note-editor, .ax-detail .bp-editor, .ax-detail textarea.pad-code-textarea, .ax-detail textarea.pad-code-editor',
    );
    if (editorEl) {
      const raw = editorEl instanceof HTMLTextAreaElement
        ? editorEl.value
        : (editorEl.innerText || editorEl.textContent || '');
      const clean = trimUnicodeWhitespace(raw);
      if (clean.length > 0) {
        const title = trimUnicodeWhitespace(context.itemTitle ?? '');
        const hasLeadingTitle = Boolean(title && (clean.startsWith(`# ${title}`) || clean.startsWith(`${title}\n`) || clean === title));
        return hasLeadingTitle || !title ? clean : `# ${title}\n\n${clean}`;
      }
    }
  }
  const title = context.itemTitle || context.itemId;
  const kind = context.itemKind || 'note';
  if (kind === 'pad') {
    return [
      `# ${title} (Pad Diagram)`,
      '',
      '```mermaid',
      'flowchart LR',
      '  Client[Aexus Client] --> Core[Local Core RPC]',
      '  Core --> Guard[Permission Guard]',
      '  Guard --> Runner[Local CLI Runner]',
      '```',
    ].join('\n');
  }
  if (kind === 'map') {
    return [
      `# ${title} (Knowledge Topology)`,
      '',
      '- Root: Workspace Knowledge Graph',
      '  - Node A: Architecture & Storage',
      '  - Node B: Multi-Engine AI Sidebar',
      '  - Node C: Permission & Context Inspector',
    ].join('\n');
  }
  return [
    `# ${title}`,
    '',
    '## 核心摘要',
    '- 当前文档已实时载入本地工作区快照，发送提问时将以结构化 Markdown 上下文传递给本地 CLI 引擎。',
    '- 支持随时在上下文检视器中核对完整正文、选中文本及 Token 占用比例。',
  ].join('\n');
}

function buildMockAssistantText(
  engine: AiEngineInfo | undefined,
  profile: AiPermissionProfile,
  prompt: string,
  model?: string | null,
  effort?: string | null,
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
  if (model) {
    ctxLines.push(`- **当前模型**: \`${model}\`${effort ? ` · Reasoning Effort: \`${effort}\`` : ''}`);
  }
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
    `${engine?.customCommand || engine?.command || 'codex'}${model ? ` --model ${model}` : ''}${effort ? ` --effort ${effort}` : ''} # 浏览器预览模式`,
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

const MAX_PAGE_SNAPSHOT_CHARS = 16_000;

function buildCappedPageSnapshot(context?: Partial<AiLiveContext> | null): string {
  const raw = extractLiveDomPagePreview(context);
  return raw ? truncatePreviewCodePoints(raw, MAX_PAGE_SNAPSHOT_CHARS) : '';
}

function computeRollingTranscriptSummary(session: AiSessionDetail | null | undefined): { keptMessages: number; historyTokens: number } {
  const startIdx = Math.max(0, Math.min(session?.transcriptStartIndex ?? 0, session?.messages.length ?? 0));
  const completed = (session?.messages ?? [])
    .slice(startIdx)
    .filter(m => trimUnicodeWhitespace(m.content).length > 0 && m.status !== 'streaming');
  const MAX_TURNS = 12;
  const MAX_CHARS = 14_000;
  const SEP_CHARS = 2; // "\n\n"
  const windowMsgs = completed.slice(-MAX_TURNS);
  const keptRev: string[] = [];
  let usedChars = 0;
  for (let i = windowMsgs.length - 1; i >= 0; i--) {
    const msg = windowMsgs[i];
    const speaker = msg.role === 'user' ? 'User' : msg.role === 'assistant' ? 'Assistant' : 'System';
    const chunk = `${speaker}: ${trimUnicodeWhitespace(msg.content)}`;
    const chunkChars = Array.from(chunk);
    const sepCost = keptRev.length === 0 ? 0 : SEP_CHARS;
    if (usedChars + sepCost + chunkChars.length <= MAX_CHARS) {
      keptRev.push(chunk);
      usedChars += sepCost + chunkChars.length;
    } else {
      const budget = Math.max(0, MAX_CHARS - (usedChars + sepCost));
      if (budget >= 2 && (keptRev.length === 0 || budget > 32)) {
        keptRev.push(`${chunkChars.slice(0, budget - 1).join('')}…`);
      }
      break;
    }
  }
  keptRev.reverse();
  const joinedTranscript = trimUnicodeWhitespace(keptRev.join('\n\n'));
  const keptMessages = joinedTranscript ? keptRev.length : 0;
  const historyTokens = joinedTranscript ? estimateTextTokens(joinedTranscript) : 0;
  return { keptMessages, historyTokens };
}

export const aiApi = {
  async listEngines(): Promise<AiEngineInfo[]> {
    return callAiRpc('ai.engines.list', {}, () => loadMockState().engines);
  },

  async listModels(engineId: string): Promise<AiModelListResponse> {
    return callAiRpc('ai.models.list', { engineId }, () => getFallbackModelsForEngine(engineId));
  },

  async previewContext(payload: {
    sessionId?: string;
    engineId?: string;
    model?: string;
    permissionProfileId?: string;
    context?: Partial<AiLiveContext> | null;
  }): Promise<AiContextPreview> {
    return callAiRpc('ai.context.preview', payload as unknown as Record<string, unknown>, () => {
      const state = loadMockState();
      const explicitSessionId = payload.sessionId?.trim() || '';
      const session = explicitSessionId
        ? state.sessions.find(s => s.id === explicitSessionId)
        : undefined;
      const isEnglishUi = typeof document !== 'undefined' && document.documentElement.lang.toLowerCase().startsWith('en');
      const engineId = payload.engineId || session?.engineId || 'antigravity';
      const modelId = payload.model || session?.model || getFallbackModelsForEngine(engineId).defaultModelId;
      const contextWindow = resolveModelContextWindow(engineId, modelId);

      // Fail closed if an explicit sessionId was requested but cannot be loaded.
      if (explicitSessionId && !session) {
        return {
          allowed: false,
          blockedReason: isEnglishUi
            ? `Session "${explicitSessionId}" could not be loaded (fail-closed). Context preview withheld.`
            : `会话「${explicitSessionId}」无法读取（已启用 fail-closed 保护），上下文预览已拦截。`,
          pageTitle: payload.context?.itemTitle || null,
          pageKind: payload.context?.itemKind || null,
          pageContentPreview: '',
          pageChars: 0,
          pageTokens: 0,
          selectionPreview: '',
          selectionChars: 0,
          selectionTokens: 0,
          historyMessages: 0,
          historyTokens: 0,
          totalEstimatedTokens: 0,
          contextWindow,
          reportedUsage: null,
        };
      }

      const profileId = payload.permissionProfileId || session?.permissionProfileId || DEFAULT_PERMISSION_PROFILE_ID;
      const resolvedProfile = state.permissions.find(p => p.id === profileId) ?? null;
      const profile = resolvedProfile ?? FAIL_CLOSED_PERMISSION_PROFILE;
      const ctx = payload.context ?? null;

      const verdict = evaluatePagePermission(profile, ctx?.itemId ?? null, ctx?.folderId ?? null, FALLBACK_ENTITIES);
      const allowed = Boolean(resolvedProfile) && verdict.allowed;
      let blockedReason: string | null = null;
      if (!resolvedProfile) {
        blockedReason = isEnglishUi
          ? `Permission profile "${profileId}" is missing or unreadable. Fail-closed protection is active — neither page content nor selection will be sent.`
          : `权限方案「${profileId}」不存在或无法读取，已自动启用 fail-closed 保护拦截，不会向 AI 发送任何页面正文或选区。`;
      } else if (!allowed) {
        if (verdict.reason === 'not-in-allowlist') {
          blockedReason = isEnglishUi
            ? `Profile "${profile.name}" only allows ${profile.allowedIds.length} allowlisted item(s). This page is not in the allowlist.`
            : `权限方案「${profile.name}」仅允许访问白名单内的 ${profile.allowedIds.length} 个页面，当前页面不在允许列表中。`;
        } else if (verdict.reason === 'in-denylist') {
          blockedReason = isEnglishUi
            ? `Profile "${profile.name}" denies access to this page or its parent folder. Page content and selection are withheld.`
            : `权限方案「${profile.name}」已将当前页面或其所属目录列入黑名单，正文与选区均不会发送给 AI。`;
        } else {
          blockedReason = isEnglishUi
            ? `This page is restricted by permission profile "${profile.name}" and excluded from AI context.`
            : `当前页面受权限方案「${profile.name}」限制，无法附加到 AI 上下文。`;
        }
      }

      const includePage = allowed && Boolean(ctx?.itemId) && Boolean(ctx?.attachPage);
      // Match Rust `runner.rs::fetch_page_snapshot_with_meta` (16,000 code-point send cap + `\n...[truncated]...`)
      // BEFORE computing chars/tokens, then separately cap display preview to 6,000 / 3,000 code points.
      const cappedPageSnapshot = includePage ? buildCappedPageSnapshot(ctx) : '';
      const pageChars = cappedPageSnapshot ? countCodePoints(cappedPageSnapshot) : 0;
      const pageTokens = pageChars > 0 ? estimateTextTokens(cappedPageSnapshot) : 0;
      const pageContentPreview = cappedPageSnapshot ? truncatePreviewCodePoints(cappedPageSnapshot, 6_000) : '';

      // Selection requires a verifiable, permitted source itemId (fail closed on missing itemId).
      const trimmedSelection = trimUnicodeWhitespace(ctx?.selectedText ?? '');
      const includeSelection = allowed
        && Boolean(ctx?.itemId)
        && Boolean(ctx?.attachSelection)
        && trimmedSelection.length > 0;
      const selectionFull = includeSelection ? trimmedSelection : '';
      const selectionChars = selectionFull ? countCodePoints(selectionFull) : 0;
      const selectionTokens = selectionChars > 0 ? estimateTextTokens(selectionFull) : 0;
      const selectionPreview = selectionFull ? truncatePreviewCodePoints(selectionFull, 3_000) : '';

      // Exact 1:1 parity with Rust sessions.rs::format_rolling_transcript_with_count (12 turns / 14,000 Unicode chars, newest-first, '…' truncation, joined token estimate).
      const { keptMessages, historyTokens } = computeRollingTranscriptSummary(session);

      return {
        allowed,
        blockedReason,
        pageTitle: ctx?.itemTitle || null,
        pageKind: ctx?.itemKind || null,
        pageContentPreview,
        pageChars,
        pageTokens,
        selectionPreview,
        selectionChars,
        selectionTokens,
        historyMessages: keptMessages,
        historyTokens,
        totalEstimatedTokens: historyTokens + pageTokens + selectionTokens,
        contextWindow,
        reportedUsage: session?.usage ?? null,
      };
    });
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
      // Reconcile any orphaned `status: "streaming"` messages when no live browser mock timer
      // exists for this session (e.g. after a mid-generation page reload), matching Rust behavior.
      if (!activeMockTimers.has(found.id) && found.messages.some(m => m.status === 'streaming')) {
        for (const msg of found.messages) {
          if (msg.status === 'streaming') {
            msg.status = 'error';
            if (!msg.content.trim()) {
              msg.content = 'Previous generation was interrupted before completing (no active run). You can retry this turn.';
            }
          }
        }
        found.updatedAt = Date.now();
        saveMockState(state);
      }
      return { ...found, messages: found.messages.map(m => ({ ...m })) };
    });
  },

  async createSession(payload: {
    title?: string;
    engineId?: string;
    model?: string;
    effort?: string;
    permissionProfileId?: string;
  } = {}): Promise<AiSessionDetail> {
    return callAiRpc('ai.session.create', payload, () => {
      const state = loadMockState();
      const now = Date.now();
      const defaultEngine = state.engines.find(e => e.available)?.id ?? state.engines[0]?.id ?? 'codex';
      const engineId = payload.engineId || defaultEngine;
      const catalog = getFallbackModelsForEngine(engineId);
      const detail: AiSessionDetail = {
        id: newId('ai-sess'),
        title: payload.title?.trim() || '新对话',
        engineId,
        model: payload.model?.trim() || catalog.defaultModelId || null,
        effort: payload.effort?.trim() || (catalog.supportsEffort ? 'medium' : null),
        permissionProfileId: payload.permissionProfileId || DEFAULT_PERMISSION_PROFILE_ID,
        createdAt: now,
        updatedAt: now,
        messages: [],
        usage: null,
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
    model?: string;
    effort?: string;
    permissionProfileId?: string;
  }): Promise<AiSessionDetail> {
    return callAiRpc('ai.session.update', payload, () => {
      const state = loadMockState();
      const idx = state.sessions.findIndex(s => s.id === payload.id);
      if (idx < 0) throw new Error(`Session not found: ${payload.id}`);
      const current = state.sessions[idx];
      const engineChanged = payload.engineId !== undefined && payload.engineId !== current.engineId;
      const permissionChanged = payload.permissionProfileId !== undefined && payload.permissionProfileId !== current.permissionProfileId;
      const updated: AiSessionDetail = {
        ...current,
        title: payload.title !== undefined ? payload.title.trim() || current.title : current.title,
        engineId: payload.engineId ?? current.engineId,
        model: payload.model !== undefined
          ? (payload.model.trim() || null)
          : (engineChanged ? null : (current.model ?? null)),
        effort: payload.effort !== undefined
          ? (payload.effort.trim() || null)
          : (engineChanged ? null : (current.effort ?? null)),
        permissionProfileId: payload.permissionProfileId ?? current.permissionProfileId,
        externalSessionId: (engineChanged || permissionChanged) ? null : current.externalSessionId,
        transcriptStartIndex: permissionChanged ? current.messages.length : (current.transcriptStartIndex ?? null),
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
        const prev = state.permissions[idx];
        const rulesChanged = prev.mode !== profile.mode
          || prev.allowCliWrite !== profile.allowCliWrite
          || JSON.stringify(prev.allowedIds) !== JSON.stringify(profile.allowedIds)
          || JSON.stringify(prev.deniedIds) !== JSON.stringify(profile.deniedIds);
        state.permissions[idx] = { ...profile };
        if (rulesChanged) {
          for (const sess of state.sessions) {
            if (sess.permissionProfileId === profile.id) {
              sess.externalSessionId = null;
              sess.transcriptStartIndex = sess.messages.length;
            }
          }
        }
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
      const inUse = state.sessions.some(s => s.permissionProfileId === id);
      if (inUse) {
        throw new Error('Cannot delete a permission profile while active sessions still reference it. Switch those sessions to another profile first.');
      }
      state.permissions = state.permissions.filter(p => p.id !== id);
      saveMockState(state);
      return state.permissions;
    });
  },

  async sendMessage(payload: {
    sessionId: string;
    prompt: string;
    engineId?: string;
    model?: string;
    effort?: string;
    retryOfMessageId?: string;
    permissionProfileId?: string;
    context?: Partial<AiLiveContext> | null;
  }): Promise<AiSendResponse> {
    return callAiRpc('ai.session.send', payload, () => {
      const state = loadMockState();
      const idx = state.sessions.findIndex(s => s.id === payload.sessionId);
      if (idx < 0) throw new Error(`Session not found: ${payload.sessionId}`);
      const session = state.sessions[idx];
      const engineId = payload.engineId || session.engineId;
      const engineChanged = engineId !== session.engineId;
      const model = payload.model ?? (engineChanged ? getFallbackModelsForEngine(engineId).defaultModelId : (session.model ?? getFallbackModelsForEngine(engineId).defaultModelId));
      const rawEffort = payload.effort !== undefined
        ? (payload.effort.trim() || null)
        : (engineChanged ? null : (session.effort ?? null));
      const effort = isEffortUnsupportedModel(model) ? null : rawEffort;
      const permissionProfileId = payload.permissionProfileId || session.permissionProfileId;
      // Fail closed: reject send if referenced permission profile does not exist.
      const profile = state.permissions.find(p => p.id === permissionProfileId);
      if (!profile) {
        throw new Error(`Permission profile "${permissionProfileId}" not found (fail-closed). Select a valid profile first.`);
      }
      // Enforce permission gate on mock context payload too (including selection without itemId).
      const rawCtx = payload.context ?? null;
      const verdict = evaluatePagePermission(profile, rawCtx?.itemId ?? null, rawCtx?.folderId ?? null, FALLBACK_ENTITIES);
      const safeCtx: Partial<AiLiveContext> | null = rawCtx
        ? {
          ...rawCtx,
          attachPage: verdict.allowed && Boolean(rawCtx.attachPage) && Boolean(rawCtx.itemId),
          attachSelection: verdict.allowed && Boolean(rawCtx.attachSelection) && Boolean(rawCtx.itemId) && Boolean(rawCtx.selectedText),
          selectedText: (verdict.allowed && Boolean(rawCtx.attachSelection) && Boolean(rawCtx.itemId)) ? (rawCtx.selectedText ?? '') : '',
          selectedSummary: (verdict.allowed && Boolean(rawCtx.attachSelection) && Boolean(rawCtx.itemId)) ? (rawCtx.selectedSummary ?? '') : '',
        }
        : null;

      // Freeze rolling history tokens BEFORE pushing this turn + freeze exact 16,000-codepoint page snapshot & selection
      // so completion usage matches previewContext and Rust 1:1 (never re-reading uncapped DOM or uncapped history!).
      const { historyTokens: frozenHistoryTokens } = computeRollingTranscriptSummary(session);
      const frozenPromptTokens = estimateTextTokens(payload.prompt);
      const frozenPageSnapshot = safeCtx?.attachPage ? buildCappedPageSnapshot(safeCtx) : '';
      const frozenSelectionSnapshot = safeCtx?.attachSelection ? trimUnicodeWhitespace(safeCtx.selectedText ?? '') : '';

      const now = Date.now();
      const userMessage: AiMessage = {
        id: newId('msg-u'),
        role: 'user',
        content: payload.prompt,
        engineId,
        model,
        effort,
        retryOfMessageId: payload.retryOfMessageId ?? null,
        context: safeCtx,
        status: 'done',
        createdAt: now,
      };
      const assistantMessage: AiMessage = {
        id: newId('msg-a'),
        role: 'assistant',
        content: '',
        engineId,
        model,
        effort,
        retryOfMessageId: payload.retryOfMessageId ?? null,
        status: 'streaming',
        createdAt: now + 1,
      };
      if (payload.retryOfMessageId) {
        const failedTarget = session.messages.find(m => m.id === payload.retryOfMessageId);
        if (failedTarget) {
          failedTarget.retriedByMessageId = assistantMessage.id;
        }
      }
      if (session.messages.length === 0 && (session.title === '新对话' || session.title === 'New Chat')) {
        session.title = payload.prompt.trim().slice(0, 28) || session.title;
      }
      session.engineId = engineId;
      session.model = model;
      session.effort = effort;
      session.permissionProfileId = permissionProfileId;
      session.updatedAt = now;
      session.messages.push(userMessage, assistantMessage);
      saveMockState(state);

      const engine = state.engines.find(e => e.id === engineId);
      const fullText = buildMockAssistantText(engine, profile, payload.prompt, model, effort, safeCtx);
      const chunks = fullText.match(/[\s\S]{1,28}/g) ?? [fullText];

      clearMockStream(session.id);
      const timers: number[] = [];
      timers.push(window.setTimeout(() => {
        emitBrowserStreamEvent({
          sessionId: session.id,
          messageId: assistantMessage.id,
          kind: 'status',
          text: `${engine?.name ?? engineId} (${model}) 正在分析上下文…`,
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
        const inputTokens = frozenHistoryTokens
          + frozenPromptTokens
          + estimateTextTokens(frozenPageSnapshot)
          + estimateTextTokens(frozenSelectionSnapshot);
        const outputTokens = estimateTextTokens(fullText);
        const cacheReadTokens = Math.floor(inputTokens * 0.35);
        const usage: AiSessionUsage = {
          inputTokens,
          outputTokens,
          cacheReadTokens,
          cacheWriteTokens: Math.floor(inputTokens * 0.1),
          totalTokens: inputTokens + outputTokens,
          contextWindow: resolveModelContextWindow(engineId, model),
          estimated: true,
          model,
        };
        if (targetMsg) {
          targetMsg.status = 'done';
          if (targetSession) {
            targetSession.updatedAt = Date.now();
            targetSession.usage = usage;
          }
          saveMockState(latest);
        }
        activeMockTimers.delete(session.id);
        emitBrowserStreamEvent({
          sessionId: session.id,
          messageId: assistantMessage.id,
          kind: 'done',
          usage,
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
    request<unknown>('tree.list', { projection: 'sidebar' }),
  ]);

  const entities: WorkspaceEntityItem[] = [];
  const byId = new Map<string, WorkspaceEntityItem>();
  const push = (item: WorkspaceEntityItem) => {
    if (!item.id) return;
    const existing = byId.get(item.id);
    if (existing) {
      const mergedParents = collectParentIds(
        existing.parentId,
        ...(existing.parentIds ?? []),
        item.parentId,
        ...(item.parentIds ?? []),
      );
      existing.parentId = mergedParents[0] ?? null;
      existing.parentIds = mergedParents;
      return;
    }
    byId.set(item.id, item);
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
      const parentObj = raw.parent && typeof raw.parent === 'object' ? (raw.parent as Record<string, unknown>) : null;
      const parentIds = collectParentIds(
        parentObj ? str(parentObj.id) : str(raw.parent),
        raw.parentId,
        raw.parentPageId,
        raw.parentNoteId,
        raw.folderId,
      );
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
  if (results[6].status === 'fulfilled') {
    for (const raw of extractArray(results[6].value, ['items', 'nodes', 'tree'])) {
      if (raw.isDeleted === true) continue;
      const id = str(raw.id);
      const rawKind = str(raw.kind).toLowerCase();
      const kind: WorkspaceEntityItem['kind'] = rawKind.includes('folder')
        ? 'folder'
        : rawKind.includes('page') || rawKind === 'notion'
          ? 'page'
          : rawKind.includes('pad') || rawKind.includes('canvas') || rawKind.includes('diagram')
            ? 'pad'
            : rawKind.includes('map') || rawKind.includes('topology')
              ? 'map'
              : 'note';
      const title = str(raw.title) || str(raw.name) || 'Untitled';
      const parentObj = raw.parent && typeof raw.parent === 'object' ? (raw.parent as Record<string, unknown>) : null;
      const nestedParentId = parentObj ? str(parentObj.id) : str(raw.parent);
      const parentIds = collectParentIds(
        nestedParentId,
        raw.parentId,
        raw.parentNoteId,
        raw.parentPageId,
        raw.folderId,
      );
      push({ id, title, kind, parentId: parentIds[0] ?? null, parentIds, updatedAt: num(raw.updatedAt) });
    }
  }

  const allFailed = results.slice(0, 5).every(r => r.status === 'rejected');
  if (allFailed && !isTauri()) {
    return FALLBACK_ENTITIES;
  }
  return entities;
}
