import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import type { CSSProperties, KeyboardEvent, MouseEvent } from 'react';
import {
  AlertCircle,
  ArrowDown,
  ArrowUp,
  Check,
  ChevronDown,
  ChevronRight,
  Copy,
  Cpu,
  Eye,
  EyeOff,
  FileText,
  GitBranch,
  LayoutGrid,
  Loader2,
  Lock,
  MessageSquare,
  Pencil,
  Plus,
  RotateCcw,
  Search,
  Settings2,
  Shield,
  ShieldAlert,
  ShieldCheck,
  Square,
  Terminal,
  TextSelect,
  Trash2,
  Workflow,
  X,
} from 'lucide-react';
import { renderMarkdownToHtml } from '../../utils/studioRender';
import { useLanguage } from '../common/useLanguage';
import { isMac, message as errorMessage } from '../common/models';
import { shortcutLabel } from '../../api/platform';
import { useWorkspaceStore } from '../../store';
import { AexusAiCompositeIcon, AiEngineGlyph } from './AiBrandIcon';
import {
  aiApi,
  BUILT_IN_ENGINES_SEED,
  countCodePoints,
  DEFAULT_PERMISSION_PROFILE,
  DEFAULT_PERMISSION_PROFILE_ID,
  estimateTextTokens,
  extractEmbeddedEffort,
  FAIL_CLOSED_PERMISSION_PROFILE,
  fetchWorkspaceEntities,
  formatContextPercent,
  formatContextWindow,
  formatTokenCount,
  getFallbackModelsForEngine,
  isEffortUnsupportedModel,
  parseAiTimestampMs,
  stripEmbeddedEffort,
} from './aiApi';
import {
  evaluatePagePermission,
  sectionDisplayName,
  useLiveWorkspaceContext,
} from './aiContext';
import { AiPermissionModal } from './AiPermissionModal';
import { AiEngineConfigModal } from './AiEngineConfigModal';
import { AiModelPopover, formatEffortLabel } from './AiModelPopover';
import { AiContextPopover, ContextRing } from './AiContextPopover';
import type {
  AiContextPreview,
  AiEngineConfigurePayload,
  AiEngineInfo,
  AiItemKind,
  AiLiveContext,
  AiMessage,
  AiModelListResponse,
  AiPermissionProfile,
  AiSessionDetail,
  AiSessionSummary,
  AiSessionUsage,
  AiStreamEvent,
  AiTimestamp,
  WorkspaceEntityItem,
} from './aiTypes';

interface PendingStreamBuffer {
  deltaText: string;
  thinkingText: string;
  toolEvents: AiStreamEvent[];
  terminal?: AiStreamEvent;
  externalSessionId?: string;
  usage?: AiSessionUsage | null;
}
import './ai.css';

const LAST_SESSION_KEY = 'aexus:ai-last-session-id';

function applyStreamEventToMessage(msg: AiMessage, event: AiStreamEvent): AiMessage {
  if (event.kind === 'thinking') {
    return {
      ...msg,
      thinking: (msg.thinking ?? '') + (event.text ?? ''),
      status: 'streaming',
    };
  }
  if (event.kind === 'tool') {
    const toolId = event.toolId || `tool-${(msg.toolCalls?.length ?? 0) + 1}`;
    const prevTools = msg.toolCalls ? [...msg.toolCalls] : [];
    const idx = prevTools.findIndex(t => t.id === toolId);
    const nextStatus = event.toolStatus ?? 'running';
    if (idx >= 0) {
      const existing = prevTools[idx];
      prevTools[idx] = {
        ...existing,
        name: event.toolName || existing.name,
        input: event.toolInput !== undefined ? event.toolInput : existing.input,
        status: nextStatus,
      };
    } else {
      prevTools.push({
        id: toolId,
        name: event.toolName || 'Tool',
        input: event.toolInput ?? event.text ?? null,
        status: nextStatus,
      });
    }
    return {
      ...msg,
      toolCalls: prevTools,
      status: 'streaming',
    };
  }
  if (event.kind === 'delta') {
    return {
      ...msg,
      content: msg.content + (event.text ?? ''),
      status: 'streaming',
    };
  }
  if (event.kind === 'done') {
    const finalizedTools = msg.toolCalls?.map(t => (t.status === 'running' ? { ...t, status: 'done' as const } : t));
    return {
      ...msg,
      // Prefer authoritative full text from backend on completion so reconnected sessions never lose the first half.
      content: event.text ? event.text : msg.content,
      toolCalls: finalizedTools ?? msg.toolCalls,
      status: msg.status === 'cancelled' ? 'cancelled' : 'done',
    };
  }
  if (event.kind === 'cancelled') {
    const finalizedTools = msg.toolCalls?.map(t => (t.status === 'running' ? { ...t, status: 'error' as const } : t));
    return {
      ...msg,
      content: event.text ? event.text : msg.content,
      toolCalls: finalizedTools ?? msg.toolCalls,
      status: 'cancelled',
    };
  }
  if (event.kind === 'error') {
    const finalizedTools = msg.toolCalls?.map(t => (t.status === 'running' ? { ...t, status: 'error' as const } : t));
    const errText = (event.error || event.text || 'AI execution failed').trim();
    const existing = msg.content.trim();
    const nextContent = !existing
      ? errText
      : existing.includes(errText)
        ? msg.content
        : `${msg.content}\n\n${errText}`;
    return {
      ...msg,
      content: nextContent,
      toolCalls: finalizedTools ?? msg.toolCalls,
      status: 'error',
    };
  }
  return msg;
}

function resolveDefaultEffort(
  catalog: AiModelListResponse,
  modelId?: string | null,
): string | undefined {
  if (!catalog.supportsEffort || catalog.effortLevels.length === 0 || isEffortUnsupportedModel(modelId)) {
    return undefined;
  }
  const embedded = extractEmbeddedEffort(modelId);
  if (embedded && catalog.effortLevels.some(l => l.toLowerCase() === embedded)) {
    return embedded;
  }
  return catalog.effortLevels.includes('medium') ? 'medium' : catalog.effortLevels[0];
}

function resolveEffortForSelectedModel(
  catalog: AiModelListResponse,
  modelId: string,
  currentEffort: string,
): string | undefined {
  if (!catalog.supportsEffort || catalog.effortLevels.length === 0 || isEffortUnsupportedModel(modelId)) {
    return undefined;
  }
  const embedded = extractEmbeddedEffort(modelId);
  if (embedded && catalog.effortLevels.some(l => l.toLowerCase() === embedded)) {
    return embedded;
  }
  if (currentEffort && catalog.effortLevels.some(l => l.toLowerCase() === currentEffort.toLowerCase())) {
    return currentEffort;
  }
  return catalog.effortLevels.includes('medium') ? 'medium' : catalog.effortLevels[0];
}

interface Props {
  open: boolean;
  onClose: () => void;
  zoomScale?: number;
  activeNoteTitle?: string | null;
  activeNoteFolderId?: string | null;
  workspaceRevision: number;
  onError?: (msg: string) => void;
}

function formatRelativeTime(ts: AiTimestamp, english: boolean): string {
  const ms = parseAiTimestampMs(ts);
  if (!Number.isFinite(ms)) return '';
  const diffSec = Math.max(0, Math.floor((Date.now() - ms) / 1000));
  if (diffSec < 45) return english ? 'Just now' : '刚刚';
  if (diffSec < 3600) {
    const mins = Math.floor(diffSec / 60);
    return english ? `${mins}m ago` : `${mins}分钟前`;
  }
  if (diffSec < 86400) {
    const hrs = Math.floor(diffSec / 3600);
    return english ? `${hrs}h ago` : `${hrs}小时前`;
  }
  const days = Math.floor(diffSec / 86400);
  if (days < 7) return english ? `${days}d ago` : `${days}天前`;
  return new Date(ms).toLocaleDateString();
}

function PageKindIcon({ kind }: { kind: AiItemKind }) {
  switch (kind) {
    case 'pad':
      return <Workflow size={12} />;
    case 'map':
      return <GitBranch size={12} />;
    case 'page':
      return <LayoutGrid size={12} />;
    default:
      return <FileText size={12} />;
  }
}

function enhanceCodeBlocks(html: string, copyLabel: string): string {
  // Inject a clean header bar with copy button into rendered <pre><code> blocks.
  return html.replace(/<pre><code([^>]*)>/g, (_match, attrs: string) => {
    const langMatch = attrs.match(/class="[^"]*language-([a-zA-Z0-9_+-]+)/);
    const lang = langMatch ? langMatch[1] : 'code';
    return `<div class="ax-ai-code-wrap"><div class="ax-ai-code-head"><span>${lang}</span><button type="button" class="ax-ai-code-copy" data-ai-copy-code="1">${copyLabel}</button></div><pre><code${attrs}>`;
  }).replace(/<\/code><\/pre>/g, '</code></pre></div>');
}

function AssistantMarkdown({ content, copyLabel, copiedLabel, streaming = false }: {
  content: string;
  copyLabel: string;
  copiedLabel: string;
  streaming?: boolean;
}) {
  const html = useMemo(() => {
    if (!content.trim()) return '';
    return enhanceCodeBlocks(renderMarkdownToHtml(content), copyLabel);
  }, [content, copyLabel]);

  const handleClick = useCallback((event: MouseEvent<HTMLDivElement>) => {
    const target = event.target instanceof HTMLElement ? event.target.closest<HTMLButtonElement>('[data-ai-copy-code]') : null;
    if (!target) return;
    const codeEl = target.closest('.ax-ai-code-wrap')?.querySelector('pre code');
    const codeText = codeEl?.textContent ?? '';
    if (!codeText) return;
    void navigator.clipboard?.writeText(codeText).then(() => {
      const previous = target.textContent;
      target.textContent = copiedLabel;
      target.dataset.copied = 'true';
      window.setTimeout(() => {
        target.textContent = previous || copyLabel;
        delete target.dataset.copied;
      }, 1500);
    }).catch(() => undefined);
  }, [copiedLabel, copyLabel]);

  return (
    <div
      className={`ax-ai-markdown${streaming ? ' is-streaming' : ''}`}
      onClick={handleClick}
      dangerouslySetInnerHTML={{ __html: html }}
    />
  );
}

export function AiSidebar({
  open,
  onClose,
  zoomScale = 1,
  activeNoteTitle,
  activeNoteFolderId,
  workspaceRevision,
  onError,
}: Props) {
  const clampedZoom = Number.isFinite(zoomScale) ? Math.max(0.7, Math.min(2, zoomScale)) : 1;
  const t = useLanguage();
  const isEn = t('zh', 'en') === 'en';
  const [engines, setEngines] = useState<AiEngineInfo[]>(BUILT_IN_ENGINES_SEED);
  const [permissions, setPermissions] = useState<AiPermissionProfile[]>([DEFAULT_PERMISSION_PROFILE]);
  const [sessions, setSessions] = useState<AiSessionSummary[]>([]);
  const [activeSession, setActiveSession] = useState<AiSessionDetail | null>(null);
  const [entities, setEntities] = useState<WorkspaceEntityItem[]>([]);
  const [loading, setLoading] = useState(false);
  const [draftPrompt, setDraftPrompt] = useState('');
  const [streamStatus, setStreamStatus] = useState<string>('');
  const [inlineError, setInlineError] = useState<string>('');
  const [copiedMsgId, setCopiedMsgId] = useState<string | null>(null);
  const [retriedErrorIds, setRetriedErrorIds] = useState<Record<string, true>>({});
  const [expandedThinkingIds, setExpandedThinkingIds] = useState<Record<string, boolean>>({});
  const [expandedToolIds, setExpandedToolIds] = useState<Record<string, boolean>>({});
  const [expandedToolItemIds, setExpandedToolItemIds] = useState<Record<string, boolean>>({});
  const [showScrollToBottom, setShowScrollToBottom] = useState(false);
  const [sendingSessionId, setSendingSessionId] = useState<string | null>(null);
  const [sidebarWidth, setSidebarWidth] = useState<number>(390);

  // Model catalogs & Context preview state
  const [modelCatalogs, setModelCatalogs] = useState<Record<string, AiModelListResponse>>({});
  const [modelsLoading, setModelsLoading] = useState(false);
  const [contextPreview, setContextPreview] = useState<AiContextPreview | null>(null);
  const [contextPreviewLoading, setContextPreviewLoading] = useState(false);
  const [previewRefreshTick, setPreviewRefreshTick] = useState(0);

  // Popovers & Modals
  const [sessionMenuOpen, setSessionMenuOpen] = useState(false);
  const [sessionQuery, setSessionQuery] = useState('');
  const [renamingSessionId, setRenamingSessionId] = useState<string | null>(null);
  const [renameDraft, setRenameDraft] = useState('');
  const [engineMenuOpen, setEngineMenuOpen] = useState(false);
  const [modelMenuOpen, setModelMenuOpen] = useState(false);
  const [contextPopoverOpen, setContextPopoverOpen] = useState(false);
  const [permModalOpen, setPermModalOpen] = useState(false);
  const [engineModalOpen, setEngineModalOpen] = useState(false);

  const sidebarRef = useRef<HTMLElement>(null);
  const messagesEndRef = useRef<HTMLDivElement>(null);
  const feedRef = useRef<HTMLDivElement>(null);
  const composerRef = useRef<HTMLTextAreaElement>(null);
  const activeSessionIdRef = useRef<string | null>(null);
  const knownMessageIdsRef = useRef<Set<string>>(new Set());
  const inFlightSendSessionsRef = useRef<Set<string>>(new Set());
  const creatingSendSessionRef = useRef(false);
  const pendingStreamBuffersRef = useRef<Map<string, PendingStreamBuffer>>(new Map());
  const sessionSwitchGenRef = useRef(0);
  const sessionMutationGenRef = useRef(0);
  const initializedRef = useRef(false);
  const stickToBottomRef = useRef(true);
  const previewReqIdRef = useRef(0);
  const bootstrapSeqRef = useRef(0);
  const entitiesSeqRef = useRef(0);
  const sessionsSeqRef = useRef(0);
  const modelsSeqByEngineRef = useRef<Map<string, number>>(new Map());

  activeSessionIdRef.current = activeSession?.id ?? null;
  knownMessageIdsRef.current = new Set((activeSession?.messages ?? []).map(m => m.id));

  const {
    context: liveContext,
    attachPage,
    setAttachPage,
    attachSelection,
    setAttachSelection,
    clearSelection,
  } = useLiveWorkspaceContext({
    open,
    activeNoteTitle,
    activeNoteFolderId,
    entities,
  });

  const refreshEntities = useCallback(() => {
    const seq = ++entitiesSeqRef.current;
    void fetchWorkspaceEntities()
      .then((list) => { if (entitiesSeqRef.current === seq) setEntities(list); })
      .catch(() => undefined);
  }, []);

  useEffect(() => {
    if (!open) return;
    refreshEntities();
  }, [open, workspaceRevision, refreshEntities]);

  const refreshSessionsList = useCallback(async () => {
    const seq = ++sessionsSeqRef.current;
    const list = await aiApi.listSessions();
    if (sessionsSeqRef.current === seq) setSessions(list);
    return list;
  }, []);

  const refreshEngines = useCallback(async () => {
    const list = await aiApi.listEngines();
    if (list.length > 0) setEngines(list);
    return list;
  }, []);

  const loadModelsForEngine = useCallback(async (engineId: string): Promise<AiModelListResponse> => {
    const seq = (modelsSeqByEngineRef.current.get(engineId) ?? 0) + 1;
    modelsSeqByEngineRef.current.set(engineId, seq);
    setModelsLoading(true);
    try {
      const result = await aiApi.listModels(engineId);
      const safeResult = result && Array.isArray(result.models) && result.models.length > 0
        ? result
        : getFallbackModelsForEngine(engineId);
      if (modelsSeqByEngineRef.current.get(engineId) === seq) {
        setModelCatalogs(prev => ({ ...prev, [engineId]: safeResult }));
      }
      return safeResult;
    } catch {
      const fallback = getFallbackModelsForEngine(engineId);
      if (modelsSeqByEngineRef.current.get(engineId) === seq) {
        setModelCatalogs(prev => ({ ...prev, [engineId]: fallback }));
      }
      return fallback;
    } finally {
      if (modelsSeqByEngineRef.current.get(engineId) === seq) {
        setModelsLoading(false);
      }
    }
  }, []);

  const bootstrap = useCallback(async () => {
    const seq = ++bootstrapSeqRef.current;
    setLoading(true);
    setInlineError('');
    try {
      const [engineList, permList, sessionList] = await Promise.all([
        aiApi.listEngines(),
        aiApi.listPermissions(),
        aiApi.listSessions(),
      ]);
      if (bootstrapSeqRef.current !== seq) return;
      const finalEngines = engineList.length > 0 ? engineList : BUILT_IN_ENGINES_SEED;
      setEngines(finalEngines);
      setPermissions(permList);
      setSessions(sessionList);

      const savedId = window.localStorage.getItem(LAST_SESSION_KEY);
      const preferred = sessionList.find(s => s.id === savedId) ?? sessionList[0];
      if (preferred) {
        const detail = await aiApi.getSession(preferred.id);
        if (bootstrapSeqRef.current !== seq) return;
        setActiveSession(detail);
      } else {
        const defaultEngine = finalEngines.find(e => e.available)?.id ?? finalEngines[0]?.id ?? 'codex';
        const catalog = await loadModelsForEngine(defaultEngine);
        if (bootstrapSeqRef.current !== seq) return;
        const defaultModel = catalog.defaultModelId || undefined;
        const defaultEffort = resolveDefaultEffort(catalog, defaultModel);
        const created = await aiApi.createSession({
          title: isEn ? 'New Chat' : '新对话',
          engineId: defaultEngine,
          model: defaultModel,
          effort: defaultEffort,
          permissionProfileId: DEFAULT_PERMISSION_PROFILE_ID,
        });
        if (bootstrapSeqRef.current !== seq) return;
        setActiveSession(created);
        setSessions([
          {
            id: created.id,
            title: created.title,
            engineId: created.engineId,
            model: created.model ?? null,
            effort: created.effort ?? null,
            permissionProfileId: created.permissionProfileId,
            createdAt: created.createdAt,
            updatedAt: created.updatedAt,
            messageCount: created.messages.length,
            usage: created.usage ?? null,
          },
        ]);
        window.localStorage.setItem(LAST_SESSION_KEY, created.id);
      }
      initializedRef.current = true;
    } catch (failure) {
      if (bootstrapSeqRef.current !== seq) return;
      const msg = errorMessage(failure);
      setInlineError(msg);
      onError?.(msg);
    } finally {
      if (bootstrapSeqRef.current === seq) setLoading(false);
    }
  }, [isEn, loadModelsForEngine, onError]);

  useEffect(() => {
    if (open && !initializedRef.current) {
      void bootstrap();
    }
  }, [open, bootstrap]);

  useEffect(() => {
    const node = sidebarRef.current;
    if (!node || typeof ResizeObserver === 'undefined') return;
    const update = (w: number) => { if (w > 0) setSidebarWidth(Math.round(w)); };
    update(node.clientWidth);
    const observer = new ResizeObserver((entries) => {
      const w = entries[0]?.contentRect.width;
      if (w) update(w);
    });
    observer.observe(node);
    return () => observer.disconnect();
  }, []);

  const activeEngine = useMemo(
    () => engines.find(e => e.id === activeSession?.engineId) ?? engines[0] ?? BUILT_IN_ENGINES_SEED[0],
    [engines, activeSession?.engineId],
  );

  useEffect(() => {
    if (!activeEngine.id) return;
    if (!activeSession?.engineId && !initializedRef.current) return;
    useWorkspaceStore.getState().setAiActiveEngineId(activeEngine.id);
  }, [activeSession?.engineId, activeEngine.id]);

  const resolvedPermission = useMemo(
    () => (activeSession?.permissionProfileId
      ? permissions.find(p => p.id === activeSession.permissionProfileId) ?? null
      : null),
    [permissions, activeSession?.permissionProfileId],
  );

  const isPermissionUnresolved = Boolean(
    activeSession?.permissionProfileId && !resolvedPermission,
  );

  // Fail-closed: NEVER silently grant Full Access when a session's permissionProfileId cannot be resolved.
  const activePermission = useMemo(() => {
    if (resolvedPermission) return resolvedPermission;
    if (isPermissionUnresolved) return FAIL_CLOSED_PERMISSION_PROFILE;
    return permissions.find(p => p.id === DEFAULT_PERMISSION_PROFILE_ID) ?? FAIL_CLOSED_PERMISSION_PROFILE;
  }, [resolvedPermission, isPermissionUnresolved, permissions]);

  const permissionVerdict = useMemo(
    () => evaluatePagePermission(activePermission, liveContext.itemId, liveContext.folderId, entities),
    [activePermission, liveContext.itemId, liveContext.folderId, entities],
  );

  // Auto-load models list whenever the active engine changes.
  useEffect(() => {
    if (!open || !activeEngine.id) return;
    void loadModelsForEngine(activeEngine.id);
  }, [open, activeEngine.id, loadModelsForEngine]);

  const activeModelCatalog = useMemo(
    () => modelCatalogs[activeEngine.id] ?? getFallbackModelsForEngine(activeEngine.id),
    [modelCatalogs, activeEngine.id],
  );

  const activeModelId = useMemo(
    () => activeSession?.model?.trim()
      || activeModelCatalog.defaultModelId
      || activeModelCatalog.models[0]?.id
      || '',
    [activeSession?.model, activeModelCatalog],
  );

  const activeModelOption = useMemo(
    () => activeModelCatalog.models.find(m => m.id === activeModelId) ?? null,
    [activeModelCatalog, activeModelId],
  );

  const activeModelLabel = activeModelOption?.label || activeModelId || t('默认模型', 'Default');

  const activeModelSupportsEffort = Boolean(
    activeModelCatalog.supportsEffort
    && activeModelCatalog.effortLevels.length > 0
    && !isEffortUnsupportedModel(activeModelId),
  );

  const activeEffort = useMemo(() => {
    if (!activeModelSupportsEffort) return '';
    const embedded = extractEmbeddedEffort(activeModelId);
    const saved = activeSession?.effort?.trim();
    if (embedded && activeModelCatalog.effortLevels.some(l => l.toLowerCase() === embedded)) {
      if (!saved || saved.toLowerCase() === embedded) return embedded;
    }
    if (saved && activeModelCatalog.effortLevels.some(l => l.toLowerCase() === saved.toLowerCase())) {
      return saved;
    }
    if (embedded && activeModelCatalog.effortLevels.some(l => l.toLowerCase() === embedded)) {
      return embedded;
    }
    return activeModelCatalog.effortLevels.includes('medium')
      ? 'medium'
      : (activeModelCatalog.effortLevels[0] ?? '');
  }, [activeModelSupportsEffort, activeModelId, activeModelCatalog, activeSession?.effort]);

  const showEffortPillOnTrigger = Boolean(
    activeModelSupportsEffort
    && activeEffort
    && !new RegExp(`\\(${formatEffortLabel(activeEffort)}\\)$`, 'i').test(activeModelLabel.trim()),
  );

  // Focus composer smoothly when opening the sidebar (unless a modal is open).
  useEffect(() => {
    if (!open) {
      setSessionMenuOpen(false);
      setEngineMenuOpen(false);
      setModelMenuOpen(false);
      setContextPopoverOpen(false);
      return;
    }
    const timer = window.setTimeout(() => {
      if (!document.querySelector('[aria-modal="true"]')) {
        composerRef.current?.focus({ preventScroll: true });
      }
    }, 60);
    return () => window.clearTimeout(timer);
  }, [open]);

  // Close all floating popovers on outside pointerdown or Escape.
  const anyPopoverOpen = sessionMenuOpen || engineMenuOpen || modelMenuOpen || contextPopoverOpen;
  useEffect(() => {
    if (!anyPopoverOpen) return;
    const onPointerDown = (event: PointerEvent) => {
      const target = event.target instanceof Element ? event.target : null;
      if (!target?.closest('.ax-ai-popover, .ax-ai-popover-trigger')) {
        setSessionMenuOpen(false);
        setEngineMenuOpen(false);
        setModelMenuOpen(false);
        setContextPopoverOpen(false);
        setRenamingSessionId(null);
      }
    };
    const onKeyDown = (event: globalThis.KeyboardEvent) => {
      if (event.key === 'Escape') {
        setSessionMenuOpen(false);
        setEngineMenuOpen(false);
        setModelMenuOpen(false);
        setContextPopoverOpen(false);
        setRenamingSessionId(null);
      }
    };
    document.addEventListener('pointerdown', onPointerDown);
    window.addEventListener('keydown', onKeyDown);
    return () => {
      document.removeEventListener('pointerdown', onPointerDown);
      window.removeEventListener('keydown', onKeyDown);
    };
  }, [anyPopoverOpen]);

  // Subscribe to real Tauri + browser-mock AI stream events (coalescing early deltas & preserving terminal slots).
  useEffect(() => {
    return aiApi.subscribeStream((event: AiStreamEvent) => {
      const eventKey = `${event.sessionId}:${event.messageId}`;
      const isSendInFlight = inFlightSendSessionsRef.current.has(event.sessionId);

      const isTerminal = event.kind === 'done' || event.kind === 'error' || event.kind === 'cancelled';

      // Buffer early events arriving before ai.session.send ACK: coalesce deltas & dedicate terminal slot so done/error/cancelled is NEVER dropped!
      if (
        event.kind !== 'status'
        && event.messageId
        && (
          (isSendInFlight && (!knownMessageIdsRef.current.has(event.messageId) || event.sessionId !== activeSessionIdRef.current))
          || ((event.kind === 'done' || event.kind === 'cancelled') && event.sessionId === activeSessionIdRef.current && !knownMessageIdsRef.current.has(event.messageId))
        )
      ) {
        const entry = pendingStreamBuffersRef.current.get(eventKey) ?? { deltaText: '', thinkingText: '', toolEvents: [] };
        if (event.kind === 'delta') {
          entry.deltaText += event.text ?? '';
        } else if (event.kind === 'thinking') {
          entry.thinkingText += event.text ?? '';
        } else if (event.kind === 'tool') {
          entry.toolEvents.push(event);
        } else if (isTerminal) {
          entry.terminal = event;
        }
        if (event.externalSessionId) entry.externalSessionId = event.externalSessionId;
        if (event.usage !== undefined && event.usage !== null) entry.usage = event.usage;
        pendingStreamBuffersRef.current.set(eventKey, entry);

        if (pendingStreamBuffersRef.current.size > 64) {
          const oldestKey = pendingStreamBuffersRef.current.keys().next().value;
          if (oldestKey && oldestKey !== eventKey) pendingStreamBuffersRef.current.delete(oldestKey);
        }
        if (isTerminal) {
          if (event.sessionId === activeSessionIdRef.current) setStreamStatus('');
          void refreshSessionsList().catch(() => undefined);
        }
        return;
      }

      if (event.sessionId !== activeSessionIdRef.current) {
        if (isTerminal) {
          void refreshSessionsList().catch(() => undefined);
        }
        return;
      }

      if (event.kind === 'status') {
        setStreamStatus(event.text ?? '');
        return;
      }

      setActiveSession(prev => {
        if (!prev || prev.id !== event.sessionId) return prev;
        let found = false;
        const nextMessages = prev.messages.map(msg => {
          if (msg.id !== event.messageId) return msg;
          found = true;
          return applyStreamEventToMessage(msg, event);
        });

        if (!found && (event.kind === 'delta' || event.kind === 'thinking' || event.kind === 'tool')) {
          const seed: AiMessage = {
            id: event.messageId,
            role: 'assistant',
            content: '',
            engineId: prev.engineId,
            model: prev.model ?? null,
            status: 'streaming',
            createdAt: Date.now(),
          };
          nextMessages.push(applyStreamEventToMessage(seed, event));
        } else if (!found && event.kind === 'error') {
          nextMessages.push({
            id: event.messageId || `err-${Date.now()}`,
            role: 'assistant',
            content: (event.error || event.text || 'AI execution failed').trim(),
            engineId: prev.engineId,
            model: prev.model ?? null,
            status: 'error',
            createdAt: Date.now(),
          });
        } else if (!found && event.kind === 'cancelled') {
          nextMessages.push({
            id: event.messageId || `cancel-${Date.now()}`,
            role: 'assistant',
            content: (event.text ?? '').trim(),
            engineId: prev.engineId,
            model: prev.model ?? null,
            status: 'cancelled',
            createdAt: Date.now(),
          });
        }

        return {
          ...prev,
          externalSessionId: event.externalSessionId ?? prev.externalSessionId,
          usage: event.usage !== undefined ? (event.usage ?? prev.usage) : prev.usage,
          updatedAt: Date.now(),
          messages: nextMessages,
        };
      });

      if (isTerminal) {
        setStreamStatus('');
        // In-thread assistant error card already shows the error cleanly with a Retry button;
        // do NOT duplicate it in the bottom inline alert banner.
        if (event.kind === 'error') {
          setInlineError('');
        }
        setPreviewRefreshTick(n => n + 1);
        void refreshSessionsList().catch(() => undefined);
      }
    });
  }, [refreshSessionsList]);

  // Live Context Preview sync (powers both the Context Usage Ring Pill and Context Inspector Popover).
  const messagesCount = activeSession?.messages.length ?? 0;
  const lastMsg = activeSession?.messages[messagesCount - 1];
  const lastMsgContentLen = lastMsg?.content.length ?? 0;
  const lastMsgThinkingLen = lastMsg?.thinking?.length ?? 0;
  const lastMsgToolCount = lastMsg?.toolCalls?.length ?? 0;

  useEffect(() => {
    if (!open) return;
    const reqId = ++previewReqIdRef.current;
    const delay = contextPopoverOpen ? 30 : 180;
    const timer = window.setTimeout(() => {
      setContextPreviewLoading(true);
      const snapshotPayload: Partial<AiLiveContext> = {
        ...liveContext,
        attachPage: attachPage && Boolean(liveContext.itemId),
        attachSelection: attachSelection && Boolean(liveContext.selectedText),
      };
      void aiApi.previewContext({
        sessionId: activeSession?.id,
        engineId: activeEngine.id,
        model: activeModelId || undefined,
        permissionProfileId: activePermission.id,
        context: snapshotPayload,
      }).then((result) => {
        if (previewReqIdRef.current !== reqId) return;
        setContextPreview(result);
      }).catch(() => {
        // Keep last valid preview if transient failure occurs.
      }).finally(() => {
        if (previewReqIdRef.current === reqId) {
          setContextPreviewLoading(false);
        }
      });
    }, delay);
    return () => window.clearTimeout(timer);
  }, [
    open,
    activeSession?.id,
    activeEngine.id,
    activeModelId,
    activePermission.id,
    messagesCount,
    liveContext.section,
    liveContext.itemId,
    liveContext.itemTitle,
    liveContext.itemKind,
    liveContext.selectedText,
    liveContext.folderId,
    attachPage,
    attachSelection,
    permissionVerdict.allowed,
    workspaceRevision,
    contextPopoverOpen,
    previewRefreshTick,
  ]);

  // Auto-scroll message feed when pinned to bottom.
  useEffect(() => {
    if (!open || !stickToBottomRef.current) return;
    messagesEndRef.current?.scrollIntoView({ block: 'end' });
  }, [open, messagesCount, lastMsgContentLen, lastMsgThinkingLen, lastMsgToolCount, streamStatus]);

  const isStreaming = Boolean(
    activeSession?.messages.some(m => m.role === 'assistant' && m.status === 'streaming'),
  );
  const isSendingActive = Boolean(
    sendingSessionId && (!activeSession || sendingSessionId === activeSession.id),
  );
  const isBusyTurn = isStreaming || isSendingActive;

  // Derived Context Usage Meter values — bottom pill, SVG ring, and warning tone reflect
  // EXCLUSIVELY Next-Turn Estimated Context (estimatedTotal / currentWindow). Last-Turn CLI Reported
  // is displayed strictly in its own separate row inside Context Inspector.
  const activeContextWindow = Math.max(
    1,
    activeModelOption?.contextWindow
      || contextPreview?.contextWindow
      || activeSession?.usage?.contextWindow
      || 200_000,
  );
  const effectiveContextAllowed = !isPermissionUnresolved && (
    contextPreview
      ? (contextPreview.allowed && permissionVerdict.allowed)
      : permissionVerdict.allowed
  );
  const livePageTokens = effectiveContextAllowed && attachPage ? (contextPreview?.pageTokens ?? 0) : 0;
  const liveSelectionTokens = effectiveContextAllowed && attachSelection ? (contextPreview?.selectionTokens ?? 0) : 0;
  const liveHistoryTokens = contextPreview?.historyTokens ?? 0;
  const estimatedContextTokens = liveHistoryTokens + livePageTokens + liveSelectionTokens;
  const effectiveReportedUsage = contextPreview?.reportedUsage ?? activeSession?.usage ?? null;
  const displayContextTokens = estimatedContextTokens;
  const contextUsagePct = Math.min(100, (displayContextTokens / activeContextWindow) * 100);
  const contextUsagePctLabel = formatContextPercent(contextUsagePct);
  const contextUsageTone = contextUsagePct >= 88
    ? 'is-danger'
    : contextUsagePct >= 70
      ? 'is-warn'
      : 'is-normal';

  const closeAllPopovers = () => {
    setSessionMenuOpen(false);
    setEngineMenuOpen(false);
    setModelMenuOpen(false);
    setContextPopoverOpen(false);
    setRenamingSessionId(null);
  };

  const handleSelectSession = async (id: string) => {
    closeAllPopovers();
    if (id === activeSession?.id) return;
    const switchGen = ++sessionSwitchGenRef.current;
    try {
      const detail = await aiApi.getSession(id);
      if (sessionSwitchGenRef.current !== switchGen) return;
      setActiveSession(detail);
      setStreamStatus('');
      setInlineError('');
      setRetriedErrorIds({});
      stickToBottomRef.current = true;
      window.localStorage.setItem(LAST_SESSION_KEY, detail.id);
    } catch (failure) {
      if (sessionSwitchGenRef.current === switchGen) {
        setInlineError(errorMessage(failure));
      }
    }
  };

  const handleNewSession = async () => {
    closeAllPopovers();
    // Fail-closed: never silently grant full-access when recovering from an unresolved permission policy.
    if (isPermissionUnresolved) {
      setInlineError(t(
        '当前权限方案未解析（已启用保护拦截）。请先在权限方案管理中明确选择一个有效方案，再新建会话。',
        'Active permission policy is unresolved (fail-closed). Explicitly select a valid permission profile before creating a new session.',
      ));
      setPermModalOpen(true);
      return;
    }
    const switchGen = ++sessionSwitchGenRef.current;
    try {
      const created = await aiApi.createSession({
        title: isEn ? 'New Chat' : '新对话',
        engineId: activeEngine.id,
        model: activeModelId || undefined,
        effort: activeModelSupportsEffort && activeEffort ? activeEffort : undefined,
        permissionProfileId: activePermission.id,
      });
      if (sessionSwitchGenRef.current !== switchGen) return;
      setActiveSession(created);
      setStreamStatus('');
      setInlineError('');
      setRetriedErrorIds({});
      stickToBottomRef.current = true;
      window.localStorage.setItem(LAST_SESSION_KEY, created.id);
      await refreshSessionsList();
      composerRef.current?.focus({ preventScroll: true });
    } catch (failure) {
      if (sessionSwitchGenRef.current === switchGen) {
        setInlineError(errorMessage(failure));
      }
    }
  };

  const handleCommitRename = async (id: string) => {
    const trimmed = renameDraft.trim();
    setRenamingSessionId(null);
    if (!trimmed) return;
    const switchGen = sessionSwitchGenRef.current;
    try {
      const updated = await aiApi.updateSession({ id, title: trimmed });
      if (activeSessionIdRef.current === id && sessionSwitchGenRef.current === switchGen) {
        setActiveSession(updated);
      }
      await refreshSessionsList();
    } catch (failure) {
      setInlineError(errorMessage(failure));
    }
  };

  const handleDeleteSession = async (id: string) => {
    const isDeletingActive = activeSessionIdRef.current === id;
    const switchGen = isDeletingActive ? ++sessionSwitchGenRef.current : sessionSwitchGenRef.current;
    try {
      await aiApi.deleteSession(id);
      const nextList = await refreshSessionsList();
      if (isDeletingActive && sessionSwitchGenRef.current === switchGen) {
        if (nextList[0]) {
          const detail = await aiApi.getSession(nextList[0].id);
          if (sessionSwitchGenRef.current !== switchGen) return;
          setActiveSession(detail);
          setRetriedErrorIds({});
          window.localStorage.setItem(LAST_SESSION_KEY, detail.id);
        } else {
          await handleNewSession();
        }
      }
    } catch (failure) {
      setInlineError(errorMessage(failure));
    }
  };

  const handleSwitchEngine = async (engineId: string) => {
    setEngineMenuOpen(false);
    if (!activeSession || activeSession.engineId === engineId) return;
    const targetSessionId = activeSession.id;
    const switchGen = sessionSwitchGenRef.current;
    const mutGen = ++sessionMutationGenRef.current;
    try {
      const catalog = modelCatalogs[engineId] ?? await loadModelsForEngine(engineId);
      if (
        sessionSwitchGenRef.current !== switchGen
        || activeSessionIdRef.current !== targetSessionId
        || sessionMutationGenRef.current !== mutGen
      ) {
        return;
      }
      const nextModel = catalog.defaultModelId || catalog.models[0]?.id || undefined;
      const nextEffort = resolveDefaultEffort(catalog, nextModel);
      const updated = await aiApi.updateSession({
        id: targetSessionId,
        engineId,
        model: nextModel,
        effort: nextEffort,
      });
      if (
        sessionSwitchGenRef.current === switchGen
        && activeSessionIdRef.current === targetSessionId
        && sessionMutationGenRef.current === mutGen
      ) {
        setActiveSession(updated);
      }
      await refreshSessionsList();
    } catch (failure) {
      if (activeSessionIdRef.current === targetSessionId && sessionSwitchGenRef.current === switchGen) {
        setInlineError(errorMessage(failure));
      }
    }
  };

  const handleSelectModel = async (modelId: string) => {
    const trimmed = modelId.trim();
    if (!trimmed || !activeSession) return;
    const targetSessionId = activeSession.id;
    const switchGen = sessionSwitchGenRef.current;
    const mutGen = ++sessionMutationGenRef.current;
    try {
      const nextEffort = resolveEffortForSelectedModel(activeModelCatalog, trimmed, activeEffort);
      const updated = await aiApi.updateSession({
        id: targetSessionId,
        engineId: activeEngine.id,
        model: trimmed,
        effort: nextEffort,
      });
      if (
        sessionSwitchGenRef.current === switchGen
        && activeSessionIdRef.current === targetSessionId
        && sessionMutationGenRef.current === mutGen
      ) {
        setActiveSession(updated);
      }
      await refreshSessionsList();
    } catch (failure) {
      if (activeSessionIdRef.current === targetSessionId && sessionSwitchGenRef.current === switchGen) {
        setInlineError(errorMessage(failure));
      }
    }
  };

  const handleSelectEffort = async (effort: string) => {
    if (!activeSession || !activeModelSupportsEffort) return;
    const targetSessionId = activeSession.id;
    const switchGen = sessionSwitchGenRef.current;
    const mutGen = ++sessionMutationGenRef.current;
    try {
      // If active model uses an effort suffix (e.g. gemini-4-neon-high) and a matching sibling variant
      // exists in the catalog (e.g. gemini-4-neon-low), keep model & effort cleanly aligned.
      let targetModel = activeModelId || undefined;
      if (activeModelId && extractEmbeddedEffort(activeModelId)) {
        const baseId = stripEmbeddedEffort(activeModelId);
        const sibling = activeModelCatalog.models.find(
          m => m.id.toLowerCase() === `${baseId}-${effort}`.toLowerCase(),
        );
        if (sibling) targetModel = sibling.id;
      }
      const updated = await aiApi.updateSession({
        id: targetSessionId,
        engineId: activeEngine.id,
        model: targetModel,
        effort,
      });
      if (
        sessionSwitchGenRef.current === switchGen
        && activeSessionIdRef.current === targetSessionId
        && sessionMutationGenRef.current === mutGen
      ) {
        setActiveSession(updated);
      }
      await refreshSessionsList();
    } catch (failure) {
      if (activeSessionIdRef.current === targetSessionId && sessionSwitchGenRef.current === switchGen) {
        setInlineError(errorMessage(failure));
      }
    }
  };

  const handleSelectPermissionForSession = async (permissionProfileId: string) => {
    if (!activeSession) return;
    const targetSessionId = activeSession.id;
    const switchGen = sessionSwitchGenRef.current;
    const mutGen = ++sessionMutationGenRef.current;
    const updated = await aiApi.updateSession({ id: targetSessionId, permissionProfileId });
    if (
      sessionSwitchGenRef.current === switchGen
      && activeSessionIdRef.current === targetSessionId
      && sessionMutationGenRef.current === mutGen
    ) {
      setActiveSession(updated);
      setInlineError('');
    }
    await refreshSessionsList();
  };

  const handleSavePermission = async (profile: AiPermissionProfile) => {
    const updatedList = await aiApi.savePermission(profile);
    setPermissions(updatedList);
    return updatedList;
  };

  const handleDeletePermission = async (id: string) => {
    // Fail-closed: never silently upgrade an active session to Full Access when deleting its profile.
    if (activeSession?.permissionProfileId === id) {
      throw new Error(t(
        '当前会话正在使用该权限方案，请先为当前会话切换到其他方案后再删除。',
        'Cannot delete the permission profile active on the current session. Switch profiles first.',
      ));
    }
    const updatedList = await aiApi.deletePermission(id);
    setPermissions(updatedList);
    return updatedList;
  };

  const handleConfigureEngine = async (payload: AiEngineConfigurePayload) => {
    const updated = await aiApi.configureEngine(payload);
    setEngines(updated);
    return updated;
  };

  const handleSend = async (
    promptOverride?: string,
    retryOpts?: {
      engineId?: string;
      model?: string;
      effort?: string | null;
      context?: Partial<AiLiveContext> | null;
      supersededErrorId?: string;
    },
  ) => {
    const prompt = (promptOverride ?? draftPrompt).trim();
    if (!prompt || isBusyTurn || creatingSendSessionRef.current) return;

    if (isPermissionUnresolved) {
      setInlineError(t(
        '当前会话引用的权限方案不存在或已损坏，已启用保护拦截。请点击上方权限胶囊重新选择有效方案后再发送。',
        'Active permission profile could not be resolved (fail-closed). Select a valid permission profile above before sending.',
      ));
      return;
    }

    // Synchronously reserve the session BEFORE any await so overlapping sends can never slip in!
    let session = activeSession;
    const switchGen = sessionSwitchGenRef.current;
    if (session && inFlightSendSessionsRef.current.has(session.id)) return;

    if (session) {
      inFlightSendSessionsRef.current.add(session.id);
      setSendingSessionId(session.id);
    } else {
      creatingSendSessionRef.current = true;
      setSendingSessionId('__creating__');
    }

    setInlineError('');
    closeAllPopovers();
    stickToBottomRef.current = true;

    let targetSessionId = session?.id ?? '';
    try {
      if (!session) {
        session = await aiApi.createSession({
          title: prompt.slice(0, 28),
          engineId: activeEngine.id,
          model: activeModelId || undefined,
          effort: activeModelSupportsEffort && activeEffort ? activeEffort : undefined,
          permissionProfileId: activePermission.id,
        });
        targetSessionId = session.id;
        inFlightSendSessionsRef.current.add(targetSessionId);
        setSendingSessionId(targetSessionId);
        creatingSendSessionRef.current = false;
        if (sessionSwitchGenRef.current !== switchGen) {
          inFlightSendSessionsRef.current.delete(targetSessionId);
          setSendingSessionId(prev => (prev === targetSessionId ? null : prev));
          return;
        }
        setActiveSession(session);
        window.localStorage.setItem(LAST_SESSION_KEY, session.id);
      }

      const targetEngineId = retryOpts?.engineId || session.engineId;
      const isCrossEngineRetry = Boolean(retryOpts?.engineId && retryOpts.engineId !== activeEngine.id);
      // Ensure the target engine's real model catalog is loaded before resolving defaults
      // on a cross-engine retry (e.g. immediately after page reload before visiting that engine).
      let targetCatalog = modelCatalogs[targetEngineId];
      if (!targetCatalog && isCrossEngineRetry && !retryOpts?.model) {
        try {
          const fetched = await aiApi.listModels(targetEngineId);
          targetCatalog = fetched;
          setModelCatalogs(prev => ({ ...prev, [targetEngineId]: fetched }));
        } catch {
          targetCatalog = getFallbackModelsForEngine(targetEngineId);
        }
        if (sessionSwitchGenRef.current !== switchGen || activeSessionIdRef.current !== targetSessionId) {
          return;
        }
      }
      if (!targetCatalog) {
        targetCatalog = getFallbackModelsForEngine(targetEngineId);
      }
      const targetModel = retryOpts?.model !== undefined
        ? (retryOpts.model || undefined)
        : (isCrossEngineRetry ? (targetCatalog.defaultModelId || undefined) : (activeModelId || undefined));
      const targetSupportsEffort = Boolean(
        targetCatalog.supportsEffort
        && targetCatalog.effortLevels.length > 0
        && !isEffortUnsupportedModel(targetModel),
      );
      const targetEffort = targetSupportsEffort
        ? (retryOpts?.effort !== undefined
          ? (retryOpts.effort || undefined)
          : (isCrossEngineRetry
            ? resolveDefaultEffort(targetCatalog, targetModel)
            : (activeEffort || undefined)))
        : undefined;

      // Enforce permission gate on outbound context payload while ALWAYS preserving source itemId for backend lock/permission re-verification!
      let contextPayload: AiLiveContext;
      if (retryOpts?.context !== undefined) {
        const orig = retryOpts.context;
        const origItemId = orig?.itemId ?? null;
        const origVerdict = origItemId
          ? evaluatePagePermission(activePermission, origItemId, orig?.folderId, entities)
          : { allowed: false, readOnly: true, reason: null };
        const allowOrigPage = Boolean(origItemId) && origVerdict.allowed && Boolean(orig?.attachPage);
        const allowOrigSel = Boolean(origItemId) && origVerdict.allowed && Boolean(orig?.attachSelection) && Boolean(orig?.selectedText);
        const keepSourceIdentity = allowOrigPage || allowOrigSel;
        contextPayload = {
          section: orig?.section ?? liveContext.section,
          itemId: keepSourceIdentity ? origItemId : null,
          itemTitle: keepSourceIdentity ? (orig?.itemTitle ?? '') : '',
          itemKind: orig?.itemKind ?? liveContext.itemKind,
          selectedText: allowOrigSel ? (orig?.selectedText ?? '') : '',
          selectedSummary: allowOrigSel ? (orig?.selectedSummary ?? '') : '',
          attachPage: allowOrigPage,
          attachSelection: allowOrigSel,
          folderId: keepSourceIdentity ? (orig?.folderId ?? null) : null,
        };
      } else {
        const hasSourceId = Boolean(liveContext.itemId);
        const safeAttachPage = hasSourceId && permissionVerdict.allowed && attachPage;
        const safeAttachSelection = hasSourceId && permissionVerdict.allowed && attachSelection && Boolean(liveContext.selectedText);
        contextPayload = {
          ...liveContext,
          attachPage: safeAttachPage,
          attachSelection: safeAttachSelection,
          selectedText: safeAttachSelection ? liveContext.selectedText : '',
          selectedSummary: safeAttachSelection ? liveContext.selectedSummary : '',
        };
      }

      if (promptOverride === undefined) {
        setDraftPrompt('');
        if (composerRef.current) composerRef.current.style.height = 'auto';
      }

      const sendMutGen = sessionMutationGenRef.current;
      const res = await aiApi.sendMessage({
        sessionId: targetSessionId,
        prompt,
        engineId: targetEngineId,
        model: targetModel,
        effort: targetEffort,
        retryOfMessageId: retryOpts?.supersededErrorId,
        permissionProfileId: session.permissionProfileId,
        context: contextPayload,
      });

      // Mark superseded error card as retried ONLY after backend accepts the replacement turn!
      if (retryOpts?.supersededErrorId) {
        setRetriedErrorIds(prev => ({ ...prev, [retryOpts.supersededErrorId!]: true }));
      }

      // Reconcile any coalesced early deltas + dedicated terminal event that arrived before send ACK!
      const eventKey = `${targetSessionId}:${res.assistantMessage.id}`;
      const buffered = pendingStreamBuffersRef.current.get(eventKey);
      pendingStreamBuffersRef.current.delete(eventKey);

      let reconciledAssistant: AiMessage = {
        ...res.assistantMessage,
        effort: res.assistantMessage.effort ?? targetEffort ?? null,
        retryOfMessageId: res.assistantMessage.retryOfMessageId ?? retryOpts?.supersededErrorId ?? null,
      };
      const reconciledUser: AiMessage = {
        ...res.userMessage,
        effort: res.userMessage.effort ?? targetEffort ?? null,
        retryOfMessageId: res.userMessage.retryOfMessageId ?? retryOpts?.supersededErrorId ?? null,
      };
      let reconciledExternalId: string | undefined;
      let reconciledUsage = undefined as AiSessionDetail['usage'];
      let reachedTerminal = false;

      if (buffered) {
        if (buffered.thinkingText) {
          reconciledAssistant = applyStreamEventToMessage(reconciledAssistant, {
            sessionId: targetSessionId,
            messageId: reconciledAssistant.id,
            kind: 'thinking',
            text: buffered.thinkingText,
          });
        }
        for (const toolEv of buffered.toolEvents) {
          reconciledAssistant = applyStreamEventToMessage(reconciledAssistant, toolEv);
        }
        if (buffered.deltaText) {
          reconciledAssistant = applyStreamEventToMessage(reconciledAssistant, {
            sessionId: targetSessionId,
            messageId: reconciledAssistant.id,
            kind: 'delta',
            text: buffered.deltaText,
          });
        }
        if (buffered.terminal) {
          reconciledAssistant = applyStreamEventToMessage(reconciledAssistant, buffered.terminal);
          reachedTerminal = true;
        }
        if (buffered.externalSessionId) reconciledExternalId = buffered.externalSessionId;
        if (buffered.usage !== undefined && buffered.usage !== null) reconciledUsage = buffered.usage;
      }

      if (reachedTerminal && activeSessionIdRef.current === targetSessionId && sessionSwitchGenRef.current === switchGen) {
        setStreamStatus('');
        setPreviewRefreshTick(n => n + 1);
      }

      if (activeSessionIdRef.current === targetSessionId && sessionSwitchGenRef.current === switchGen) {
        knownMessageIdsRef.current.add(reconciledUser.id);
        knownMessageIdsRef.current.add(reconciledAssistant.id);
        setActiveSession(prev => {
          if (!prev || prev.id !== targetSessionId) return prev;
          const autoTitle = prev.messages.length === 0 && (prev.title === '新对话' || prev.title === 'New Chat')
            ? prompt.slice(0, 28)
            : prev.title;
          const baseMessages = retryOpts?.supersededErrorId
            ? prev.messages.map(m => (
              m.id === retryOpts.supersededErrorId
                ? { ...m, retriedByMessageId: reconciledAssistant.id }
                : m
            ))
            : prev.messages;
          const existingIds = new Set(baseMessages.map(m => m.id));
          const hasEarlyAssistant = existingIds.has(reconciledAssistant.id);
          let nextMessages: AiMessage[];
          if (hasEarlyAssistant) {
            // Reconcile into existing early assistant placeholder AND guarantee user prompt precedes it!
            nextMessages = [];
            for (const m of baseMessages) {
              if (m.id === reconciledAssistant.id) {
                if (!existingIds.has(reconciledUser.id)) nextMessages.push(reconciledUser);
                const isReconciledTerminal = reconciledAssistant.status === 'done'
                  || reconciledAssistant.status === 'error'
                  || reconciledAssistant.status === 'cancelled';
                const isExistingTerminal = m.status === 'done'
                  || m.status === 'error'
                  || m.status === 'cancelled';
                nextMessages.push({
                  ...m,
                  ...reconciledAssistant,
                  content: reconciledAssistant.content.length >= m.content.length ? reconciledAssistant.content : m.content,
                  status: isReconciledTerminal
                    ? reconciledAssistant.status
                    : (isExistingTerminal ? m.status : reconciledAssistant.status),
                });
              } else {
                nextMessages.push(m);
              }
            }
          } else {
            nextMessages = [...baseMessages];
            if (!existingIds.has(reconciledUser.id)) nextMessages.push(reconciledUser);
            nextMessages.push(reconciledAssistant);
          }
          const configChangedDuringSend = sessionMutationGenRef.current !== sendMutGen;
          const nextEngineId = configChangedDuringSend ? prev.engineId : targetEngineId;
          const engineSwitched = nextEngineId !== prev.engineId;
          return {
            ...prev,
            // Preserve any newer title/engine/model/effort/permission updates made while send ACK was in flight;
            // when no concurrent edit occurred, sync effective engine/model/effort (e.g. cross-engine Retry)
            // with backend persisted state immediately so UI & context window stay consistent across reloads!
            title: configChangedDuringSend ? prev.title : autoTitle,
            engineId: nextEngineId,
            model: configChangedDuringSend ? prev.model : (targetModel ?? (engineSwitched ? null : prev.model)),
            effort: configChangedDuringSend ? prev.effort : (targetEffort ?? (engineSwitched ? null : prev.effort)),
            externalSessionId: configChangedDuringSend
              ? prev.externalSessionId
              : (reconciledExternalId ?? (engineSwitched ? null : prev.externalSessionId)),
            usage: reconciledUsage ?? prev.usage,
            updatedAt: Date.now(),
            messages: nextMessages,
          };
        });
        if (sessionMutationGenRef.current === sendMutGen && (targetEngineId !== session.engineId || (targetModel ?? null) !== (session.model ?? null))) {
          setPreviewRefreshTick(n => n + 1);
        }
      }
      void refreshSessionsList().catch(() => undefined);
    } catch (failure) {
      // Guard error restoration so a delayed failure from Session A never pollutes newly switched Session B!
      if ((!targetSessionId || activeSessionIdRef.current === targetSessionId) && sessionSwitchGenRef.current === switchGen) {
        const msg = errorMessage(failure);
        setInlineError(msg);
        if (promptOverride === undefined) setDraftPrompt(prompt);
      }
    } finally {
      creatingSendSessionRef.current = false;
      if (targetSessionId) {
        inFlightSendSessionsRef.current.delete(targetSessionId);
      }
      setSendingSessionId(prev => (prev === targetSessionId || prev === '__creating__' ? null : prev));
    }
  };

  const handleRetryErrorMessage = (errorMsgIndex: number) => {
    if (!activeSession || isBusyTurn) return;
    const failedMsg = activeSession.messages[errorMsgIndex];
    if (!failedMsg) return;
    for (let i = errorMsgIndex - 1; i >= 0; i--) {
      const candidate = activeSession.messages[i];
      if (candidate.role === 'user' && candidate.content.trim()) {
        // Do NOT mark is-retried optimistically before preflight & backend acceptance!
        // Leave missing legacy model/effort undefined so handleSend loads target engine's real catalog
        // and resolves its defaultModelId & effort uniformly (never leaking current engine's model).
        const retryEngineId = failedMsg.engineId || candidate.engineId || activeSession.engineId;
        const retryCrossEngine = retryEngineId !== activeSession.engineId;
        const retryModel = failedMsg.model
          || candidate.model
          || (retryCrossEngine ? undefined : (activeModelId || undefined));
        const retryEffort = failedMsg.effort
          ?? candidate.effort
          ?? undefined;
        void handleSend(candidate.content, {
          engineId: retryEngineId,
          model: retryModel,
          effort: retryEffort,
          context: candidate.context ?? null,
          supersededErrorId: failedMsg.id,
        });
        return;
      }
    }
  };

  const handleCancel = async () => {
    if (!activeSession) return;
    const targetSessionId = activeSession.id;
    const switchGen = sessionSwitchGenRef.current;
    const streamingMsgIds = new Set(
      activeSession.messages.filter(m => m.status === 'streaming').map(m => m.id),
    );
    try {
      await aiApi.cancelGeneration(targetSessionId);
      // Guard cancel ACK so Session A's delayed cancel never stops streaming UI in newly switched Session B!
      if (activeSessionIdRef.current !== targetSessionId || sessionSwitchGenRef.current !== switchGen) {
        return;
      }
      setStreamStatus('');
      setActiveSession(prev => {
        if (!prev || prev.id !== targetSessionId) return prev;
        return {
          ...prev,
          messages: prev.messages.map(m => (
            m.status === 'streaming' && (streamingMsgIds.size === 0 || streamingMsgIds.has(m.id))
              ? { ...m, status: 'cancelled' as const }
              : m
          )),
        };
      });
    } catch (failure) {
      if (activeSessionIdRef.current === targetSessionId && sessionSwitchGenRef.current === switchGen) {
        // Reconcile orphaned streaming UI cleanly even if backend reports no active run.
        setStreamStatus('');
        setActiveSession(prev => {
          if (!prev || prev.id !== targetSessionId) return prev;
          return {
            ...prev,
            messages: prev.messages.map(m => (
              m.status === 'streaming' && (streamingMsgIds.size === 0 || streamingMsgIds.has(m.id))
                ? { ...m, status: 'cancelled' as const }
                : m
            )),
          };
        });
        setInlineError(errorMessage(failure));
      }
    }
  };

  const handleComposerKeyDown = (event: KeyboardEvent<HTMLTextAreaElement>) => {
    if (event.nativeEvent.isComposing || event.keyCode === 229) return;
    if (event.key === 'Enter' && !event.shiftKey) {
      event.preventDefault();
      void handleSend();
    }
  };

  const handleComposerInput = (value: string) => {
    setDraftPrompt(value);
    const el = composerRef.current;
    if (!el) return;
    el.style.height = 'auto';
    el.style.height = `${Math.min(160, Math.max(36, el.scrollHeight))}px`;
  };

  const handleCopyMessage = (msg: AiMessage) => {
    void navigator.clipboard?.writeText(msg.content).then(() => {
      setCopiedMsgId(msg.id);
      window.setTimeout(() => setCopiedMsgId(curr => (curr === msg.id ? null : curr)), 1400);
    }).catch(() => undefined);
  };

  const filteredSessions = useMemo(() => {
    const term = sessionQuery.trim().toLowerCase();
    if (!term) return sessions;
    return sessions.filter(s =>
      s.title.toLowerCase().includes(term)
      || s.engineId.toLowerCase().includes(term)
      || (s.model?.toLowerCase().includes(term) ?? false),
    );
  }, [sessions, sessionQuery]);

  const permissionPillMeta = useMemo(() => {
    if (isPermissionUnresolved) {
      return {
        tone: 'is-unresolved',
        icon: ShieldAlert,
        label: t('策略缺失 · 已拦截', 'Policy Missing'),
        title: t(
          '当前会话引用的权限方案无法解析，已自动启用 fail-closed 保护拦截。点击重新选择有效方案。',
          'Referenced permission profile is missing (fail-closed protection active). Click to select a valid profile.',
        ),
      };
    }
    switch (activePermission.mode) {
      case 'full':
        return {
          tone: 'is-full',
          icon: ShieldCheck,
          label: t('最高权限', 'Full Access'),
          title: t('当前为最高权限：可访问全部未锁定页面与 aexus CLI 读写', 'Full Access: unlocked pages & aexus CLI read/write'),
        };
      case 'allowlist':
        return {
          tone: 'is-allowlist',
          icon: Shield,
          label: t(`仅允许 ${activePermission.allowedIds.length} 页`, `Allow ${activePermission.allowedIds.length}`),
          title: `${activePermission.name} · ${t('白名单限制', 'Allowlist policy')}`,
        };
      case 'denylist':
        return {
          tone: 'is-denylist',
          icon: ShieldAlert,
          label: t(`禁止 ${activePermission.deniedIds.length} 页`, `Deny ${activePermission.deniedIds.length}`),
          title: `${activePermission.name} · ${t('黑名单限制', 'Denylist policy')}`,
        };
      case 'readonly':
        return {
          tone: 'is-readonly',
          icon: Lock,
          label: t('只读', 'Read-Only'),
          title: `${activePermission.name} · ${t('禁止 aexus CLI 写入', 'aexus CLI mutations blocked')}`,
        };
    }
  }, [activePermission, isPermissionUnresolved, t]);

  // Deduplicate error banner: never show a bottom banner if the latest assistant message already displays it in-thread.
  const latestMessage = activeSession?.messages[activeSession.messages.length - 1];
  const shouldShowInlineAlert = Boolean(
    inlineError.trim()
    && !(
      latestMessage?.role === 'assistant'
      && latestMessage.status === 'error'
      && latestMessage.content.includes(inlineError.trim())
    ),
  );

  const PermIcon = permissionPillMeta.icon;
  const pageSectionLabel = sectionDisplayName(liveContext.section, isEn);
  const pageChipLabel = liveContext.itemTitle
    ? `${pageSectionLabel} · ${liveContext.itemTitle}`
    : pageSectionLabel;

  const starterPrompts = useMemo(() => {
    if (!permissionVerdict.allowed) {
      return [
        t('列出当前权限方案允许访问的页面与笔记', 'List workspace pages permitted under my current policy'),
        t('不读取当前受限页面，帮我拟一份通用安全审计清单', 'Without reading this restricted page, draft a general audit checklist'),
        t('解释当前权限边界配置与只读/黑白名单规则', 'Explain my current permission boundary & allowlist/denylist rules'),
      ];
    }
    if (liveContext.selectedText && permissionVerdict.allowed) {
      return [
        t('深入解释我刚才选中的这段内容，并指出关键细节', 'Explain my selected text in depth and highlight key details'),
        t('帮我润色并重构选中的内容，使其更清晰专业', 'Refine and restructure the selected passage for clarity'),
        t('根据当前页面和选中内容，列出下一步行动清单', 'Generate an action checklist from the current page and selection'),
      ];
    }
    if (liveContext.section === 'pad') {
      return [
        t('审查当前 Pad 画板的节点结构与连线逻辑，指出可优化处', 'Review the current Pad diagram structure and suggest improvements'),
        t('为当前 Pad 节点流图生成配对的详细笔记大纲与关键元素说明', 'Generate a paired note outline with key element explanations for this Pad'),
        t('将当前 Pad 核心流程提炼为可执行的里程碑检查清单', 'Distill this Pad workflow into an actionable milestone checklist'),
      ];
    }
    if (liveContext.section === 'map') {
      return [
        t('分析当前 Map 知识图谱的拓扑结构，找出孤立节点与缺失关联', 'Analyze this Map topology to spot isolated nodes and missing links'),
        t('基于当前图谱主题，规划下一批值得补充的知识节点与连线', 'Suggest new knowledge nodes and edges to expand this Map'),
        t('将当前 Map 知识网络总结为一份结构化综述文档', 'Synthesize this Map into a structured executive summary'),
      ];
    }
    return [
      t('把当前笔记拆解为配对 Pad 图解并绑定关键元素', 'Decompose this note into a paired Pad diagram with key element bindings'),
      t('为当前笔记与关联页构建 Map 知识图谱', 'Build a Topology Map connecting this note and its related pages'),
      t('提炼当前笔记中的关键事项为内嵌任务数据库', 'Extract key action items from this note into an inline task database'),
    ];
  }, [liveContext.section, liveContext.selectedText, permissionVerdict.allowed, t]);

  const compactContextPill = sidebarWidth < 360 || isStreaming;

  return (
    <aside
      ref={sidebarRef}
      className="ax-ai-sidebar"
      style={{ '--ax-ai-zoom': String(clampedZoom) } as CSSProperties}
      aria-label={t('AI 助手右侧边栏', 'AI Assistant Right Sidebar')}
      data-workspace-focus="sidebar"
      data-ai-open={open ? 'true' : 'false'}
    >
      {/* Top Session Bar */}
      <header className="ax-ai-header">
        <div className="ax-ai-session-wrap">
          <button
            type="button"
            className={`ax-ai-session-trigger ax-ai-popover-trigger${sessionMenuOpen ? ' is-open' : ''}`}
            disabled={isBusyTurn}
            aria-haspopup="listbox"
            aria-expanded={sessionMenuOpen}
            onClick={() => {
              if (isBusyTurn) return;
              const next = !sessionMenuOpen;
              closeAllPopovers();
              setSessionMenuOpen(next);
            }}
            title={isBusyTurn ? t('正在生成回复，请等待完成或停止后再切换会话', 'Wait or stop generation before switching sessions') : t('切换或管理 AI 会话', 'Switch or manage AI sessions')}
          >
            <AexusAiCompositeIcon engineId={activeEngine.id} size={18} active className="ax-ai-brand-icon" />
            <span className="ax-ai-session-title">
              {activeSession?.title || t('新对话', 'New Chat')}
            </span>
            <span className="ax-ai-session-count">{activeSession?.messages.length ?? 0}</span>
            <ChevronDown size={13} className="ax-ai-chevron" />
          </button>

          {sessionMenuOpen && (
            <div className="ax-ai-popover ax-ai-session-popover" role="dialog" aria-label={t('会话列表', 'Sessions')}>
              <div className="ax-ai-popover-search">
                <Search size={12.5} />
                <input
                  value={sessionQuery}
                  onChange={(event) => setSessionQuery(event.target.value)}
                  placeholder={t('搜索历史会话…', 'Search sessions…')}
                  autoFocus
                />
                <button
                  type="button"
                  className="ax-ai-mini-primary"
                  onClick={() => void handleNewSession()}
                >
                  <Plus size={12} />
                  <span>{t('新建', 'New')}</span>
                </button>
              </div>
              <div className="ax-ai-session-list" role="listbox">
                {filteredSessions.length === 0 ? (
                  <div className="ax-ai-popover-empty">{t('没有匹配的会话', 'No matching sessions')}</div>
                ) : (
                  filteredSessions.map(item => {
                    const isCurrent = item.id === activeSession?.id;
                    const isRenaming = renamingSessionId === item.id;
                    const eng = engines.find(e => e.id === item.engineId);
                    const perm = permissions.find(p => p.id === item.permissionProfileId);
                    return (
                      <div
                        key={item.id}
                        role="option"
                        aria-selected={isCurrent}
                        className={`ax-ai-session-row${isCurrent ? ' is-active' : ''}`}
                        onClick={() => { if (!isRenaming) void handleSelectSession(item.id); }}
                      >
                        {isRenaming ? (
                          <input
                            className="ax-ai-rename-input"
                            value={renameDraft}
                            autoFocus
                            onClick={(event) => event.stopPropagation()}
                            onChange={(event) => setRenameDraft(event.target.value)}
                            onBlur={() => void handleCommitRename(item.id)}
                            onKeyDown={(event) => {
                              if (event.key === 'Enter') {
                                event.preventDefault();
                                void handleCommitRename(item.id);
                              } else if (event.key === 'Escape') {
                                setRenamingSessionId(null);
                              }
                            }}
                          />
                        ) : (
                          <>
                            <div className="ax-ai-session-row-main">
                              <div className="ax-ai-session-row-top">
                                <span className="ax-ai-session-row-title">{item.title}</span>
                                <span className="ax-ai-session-row-time">
                                  {formatRelativeTime(item.updatedAt, isEn)}
                                </span>
                              </div>
                              <div className="ax-ai-session-row-meta">
                                <span className="ax-ai-badge is-engine">
                                  <AiEngineGlyph engineId={item.engineId} size={11} />
                                  <span>{eng?.name ?? item.engineId}</span>
                                </span>
                                {item.model && (
                                  <span className="ax-ai-badge is-model">{item.model}</span>
                                )}
                                {perm && perm.mode !== 'full' && (
                                  <span className="ax-ai-badge is-restricted">
                                    <Lock size={9.5} />
                                    {perm.name}
                                  </span>
                                )}
                                <span className="ax-ai-meta-count">
                                  <MessageSquare size={10} />
                                  {item.messageCount}
                                </span>
                              </div>
                            </div>
                            <div className="ax-ai-session-row-actions">
                              <button
                                type="button"
                                aria-label={t('重命名会话', 'Rename session')}
                                title={t('重命名', 'Rename')}
                                onClick={(event) => {
                                  event.stopPropagation();
                                  setRenamingSessionId(item.id);
                                  setRenameDraft(item.title);
                                }}
                              >
                                <Pencil size={11.5} />
                              </button>
                              <button
                                type="button"
                                className="is-danger"
                                aria-label={t('删除会话', 'Delete session')}
                                title={t('删除', 'Delete')}
                                onClick={(event) => {
                                  event.stopPropagation();
                                  void handleDeleteSession(item.id);
                                }}
                              >
                                <Trash2 size={11.5} />
                              </button>
                            </div>
                          </>
                        )}
                      </div>
                    );
                  })
                )}
              </div>
            </div>
          )}
        </div>

        <div className="ax-ai-header-actions">
          <button
            type="button"
            className="ax-icon-button"
            aria-label={t('新建会话', 'New Session')}
            title={t('新建会话', 'New Session')}
            onClick={() => void handleNewSession()}
          >
            <Plus size={15} />
          </button>
          <button
            type="button"
            className="ax-icon-button"
            aria-label={t('收起 AI 边栏', 'Close AI Sidebar')}
            title={`${t('收起 AI 边栏', 'Close AI Sidebar')} (${shortcutLabel('J')})`}
            onClick={onClose}
          >
            <X size={15} />
          </button>
        </div>
      </header>

      {/* Engine Selector + Permission Pill Strip */}
      <div className="ax-ai-controls">
        <div className="ax-ai-engine-wrap">
          <button
            type="button"
            className={`ax-ai-engine-trigger ax-ai-popover-trigger${engineMenuOpen ? ' is-open' : ''}`}
            disabled={isBusyTurn}
            aria-haspopup="listbox"
            aria-expanded={engineMenuOpen}
            onClick={() => {
              if (isBusyTurn) return;
              const next = !engineMenuOpen;
              closeAllPopovers();
              setEngineMenuOpen(next);
            }}
            title={isBusyTurn ? t('正在生成回复，请等待完成或停止后再切换引擎', 'Wait or stop generation before switching engines') : t('切换本地 AI CLI 引擎', 'Switch local AI CLI engine')}
          >
            <AiEngineGlyph engineId={activeEngine.id} size={14} className="ax-ai-engine-glyph" />
            <span className={`ax-ai-dot ${activeEngine.available ? 'is-online' : 'is-offline'}`} />
            <span className="ax-ai-engine-name">{activeEngine.name}</span>
            <ChevronDown size={12} className="ax-ai-chevron" />
          </button>

          {engineMenuOpen && (
            <div className="ax-ai-popover ax-ai-engine-popover" role="listbox" aria-label={t('选择 AI 引擎', 'Select AI Engine')}>
              <div className="ax-ai-popover-label">{t('本地 CLI 引擎', 'Local CLI Engines')}</div>
              <div className="ax-ai-engine-options">
                {engines.map(engine => {
                  const selected = engine.id === activeEngine.id;
                  return (
                    <button
                      key={engine.id}
                      type="button"
                      role="option"
                      aria-selected={selected}
                      className={`ax-ai-engine-option${selected ? ' is-selected' : ''}`}
                      onClick={() => void handleSwitchEngine(engine.id)}
                    >
                      <span className="ax-ai-engine-option-glyph">
                        <AiEngineGlyph engineId={engine.id} size={14} />
                      </span>
                      <div className="ax-ai-engine-option-text">
                        <div className="ax-ai-engine-option-head">
                          <strong>{engine.name}</strong>
                          <span className={`ax-ai-dot ${engine.available ? 'is-online' : 'is-offline'}`} />
                          <code>{engine.command}</code>
                        </div>
                        <span>{engine.available ? (engine.resolvedPath || engine.description) : t('未检测到 · 点击下方配置路径', 'Not detected · configure path below')}</span>
                      </div>
                      {selected && <Check size={13} className="ax-ai-option-check" />}
                    </button>
                  );
                })}
              </div>
              <div className="ax-ai-popover-footer">
                <button
                  type="button"
                  className="ax-ai-config-btn"
                  onClick={() => {
                    setEngineMenuOpen(false);
                    setEngineModalOpen(true);
                  }}
                >
                  <Settings2 size={12.5} />
                  <span>{t('配置引擎与路径…', 'Configure Engines…')}</span>
                </button>
              </div>
            </div>
          )}
        </div>

        <button
          type="button"
          className={`ax-ai-perm-pill ${permissionPillMeta.tone}`}
          title={permissionPillMeta.title}
          onClick={() => {
            closeAllPopovers();
            setPermModalOpen(true);
          }}
        >
          <PermIcon size={12} />
          <span>{permissionPillMeta.label}</span>
        </button>
      </div>

      {/* Messages Feed */}
      <div
        ref={feedRef}
        className="ax-ai-feed"
        onScroll={() => {
          const el = feedRef.current;
          if (!el) return;
          const distFromBottom = el.scrollHeight - el.scrollTop - el.clientHeight;
          stickToBottomRef.current = distFromBottom < 48;
          setShowScrollToBottom(distFromBottom > 120);
        }}
      >
        {loading && !activeSession ? (
          <div className="ax-ai-empty">
            <div className="ax-ai-empty-emblem is-loading">
              <AexusAiCompositeIcon engineId={activeEngine.id} size={42} active />
            </div>
            <p>{t('正在载入 AI 会话与本地引擎…', 'Loading AI sessions & local engines…')}</p>
          </div>
        ) : !activeSession || activeSession.messages.length === 0 ? (
          <div className="ax-ai-empty">
            <div className="ax-ai-empty-emblem">
              <AexusAiCompositeIcon engineId={activeEngine.id} size={42} active />
            </div>
            <h3>{t('Aexus AI 助手', 'Aexus AI Workspace')}</h3>
            <p>
              {t(
                `当前引擎：${activeEngine.name} · ${activeModelLabel}。实时感知当前页面与选中文本，可随时点选下方上下文检视器核对发送内容。`,
                `Engine: ${activeEngine.name} · ${activeModelLabel}. Live page & selection awareness with full Context Inspector.`,
              )}
            </p>
            <div className="ax-ai-starters">
              {starterPrompts.map(prompt => (
                <button
                  key={prompt}
                  type="button"
                  className="ax-ai-starter-chip"
                  onClick={() => void handleSend(prompt)}
                >
                  <span>{prompt}</span>
                </button>
              ))}
            </div>
          </div>
        ) : (
          <div className="ax-ai-messages">
            {activeSession.messages.map((msg, msgIndex) => {
              const isUser = msg.role === 'user';
              const msgEngine = engines.find(e => e.id === msg.engineId)?.name ?? msg.engineId;
              const isMsgStreaming = msg.status === 'streaming';
              const isMsgError = !isUser && msg.status === 'error';
              const isRetriedError = isMsgError && (
                Boolean(msg.retriedByMessageId)
                || Boolean(retriedErrorIds[msg.id])
                || activeSession.messages.some(m => m.retryOfMessageId === msg.id)
              );
              const canRetry = isMsgError && !isRetriedError && activeSession.messages.slice(0, msgIndex).some(m => m.role === 'user');
              return (
                <article
                  key={msg.id}
                  className={`ax-ai-msg ${isUser ? 'is-user' : 'is-assistant'}${isMsgError ? ' is-error' : ''}${isRetriedError ? ' is-retried' : ''}`}
                >
                  {isUser ? (
                    <>
                      {msg.context && (msg.context.attachPage || msg.context.attachSelection) && (
                        <div className="ax-ai-msg-ctx-pills">
                          {msg.context.attachPage && msg.context.itemTitle && (
                            <span className="ax-ai-msg-ctx-pill">
                              <FileText size={10.5} />
                              <span>{msg.context.itemTitle}</span>
                            </span>
                          )}
                          {msg.context.attachSelection && msg.context.selectedSummary && (
                            <span className="ax-ai-msg-ctx-pill">
                              <TextSelect size={10.5} />
                              <span>“{msg.context.selectedSummary}”</span>
                            </span>
                          )}
                        </div>
                      )}
                      <div className="ax-ai-user-bubble">{msg.content}</div>
                    </>
                  ) : isMsgError ? (
                    <div className="ax-ai-error-card" role="alert">
                      <div className="ax-ai-error-card-head">
                        <span className="ax-ai-error-title">
                          <AlertCircle size={13} />
                          <span>{msgEngine || activeEngine.name}</span>
                          {msg.model && <code className="ax-ai-assistant-model-tag">{msg.model}</code>}
                          <span className="ax-ai-error-badge">
                            {isRetriedError ? t('已重试', 'Retried') : t('执行失败', 'Failed')}
                          </span>
                        </span>
                        <button
                          type="button"
                          className="ax-ai-msg-copy"
                          title={t('复制错误信息', 'Copy error')}
                          onClick={() => handleCopyMessage(msg)}
                        >
                          {copiedMsgId === msg.id ? <Check size={11.5} /> : <Copy size={11.5} />}
                        </button>
                      </div>
                      <div className="ax-ai-error-card-body">{msg.content}</div>
                      {canRetry && (
                        <div className="ax-ai-error-card-actions">
                          <button
                            type="button"
                            className="ax-ai-error-retry-btn"
                            disabled={isBusyTurn}
                            title={t(
                              `使用原轮次配置（${msgEngine || activeEngine.name}${msg.model ? ` · ${msg.model}` : ''}）重试`,
                              `Retry with original turn settings (${msgEngine || activeEngine.name}${msg.model ? ` · ${msg.model}` : ''})`,
                            )}
                            onClick={() => handleRetryErrorMessage(msgIndex)}
                          >
                            <RotateCcw size={11.5} />
                            <span>{t('重试', 'Retry')}</span>
                          </button>
                        </div>
                      )}
                    </div>
                  ) : (
                    <>
                      <div className="ax-ai-assistant-head">
                        <span className="ax-ai-assistant-engine">
                          <AiEngineGlyph engineId={msg.engineId || activeEngine.id} size={13} className="ax-ai-assistant-engine-glyph" />
                          <span>{msgEngine || activeEngine.name}</span>
                          {msg.model && <code className="ax-ai-assistant-model-tag">{msg.model}</code>}
                        </span>
                        {!isMsgStreaming && msg.content && (
                          <button
                            type="button"
                            className="ax-ai-msg-copy"
                            title={t('复制回复', 'Copy response')}
                            onClick={() => handleCopyMessage(msg)}
                          >
                            {copiedMsgId === msg.id ? <Check size={11.5} /> : <Copy size={11.5} />}
                          </button>
                        )}
                      </div>
                      {msg.thinking && msg.thinking.trim().length > 0 && (() => {
                        const manualToggle = expandedThinkingIds[msg.id];
                        const isThinkingOpen = manualToggle !== undefined
                          ? manualToggle
                          : (isMsgStreaming && !msg.content);
                        const thoughtChars = countCodePoints(msg.thinking.trim());
                        return (
                          <div className={`ax-ai-thinking-card${isThinkingOpen ? ' is-open' : ''}`}>
                            <button
                              type="button"
                              className="ax-ai-thinking-card-head"
                              aria-expanded={isThinkingOpen}
                              onClick={() => setExpandedThinkingIds(prev => ({ ...prev, [msg.id]: !isThinkingOpen }))}
                            >
                              {isThinkingOpen ? <ChevronDown size={11.5} /> : <ChevronRight size={11.5} />}
                              {isMsgStreaming && !msg.content && <span className="ax-ai-pulse-dot" />}
                              <span>
                                {isMsgStreaming && !msg.content
                                  ? t(`正在深度思考… (${thoughtChars} 字)`, `Thinking… (${thoughtChars} chars)`)
                                  : t(`思考过程 (${thoughtChars} 字)`, `Thought process (${thoughtChars} chars)`)}
                              </span>
                            </button>
                            {isThinkingOpen && (
                              <pre className="ax-ai-thinking-card-body">{msg.thinking.trim()}</pre>
                            )}
                          </div>
                        );
                      })()}
                      {msg.toolCalls && msg.toolCalls.length > 0 && (() => {
                        const tools = msg.toolCalls;
                        const canCollapseTools = !isMsgStreaming && tools.length >= 3;
                        const manualToolsOpen = expandedToolIds[msg.id];
                        const isToolsExpanded = canCollapseTools
                          ? (manualToolsOpen ?? false)
                          : true;
                        const failedCount = tools.filter(item => item.status === 'error').length;
                        return (
                          <div className="ax-ai-tool-group">
                            {canCollapseTools && (
                              <button
                                type="button"
                                className={`ax-ai-tool-summary-btn${failedCount > 0 ? ' has-error' : ''}`}
                                aria-expanded={isToolsExpanded}
                                onClick={() => setExpandedToolIds(prev => ({ ...prev, [msg.id]: !isToolsExpanded }))}
                              >
                                {isToolsExpanded ? <ChevronDown size={11.5} /> : <ChevronRight size={11.5} />}
                                <Terminal size={11} />
                                <span>
                                  {failedCount > 0
                                    ? t(`已执行 ${tools.length} 项工具操作（${failedCount} 项异常）`, `Executed ${tools.length} tool calls (${failedCount} failed)`)
                                    : t(`已执行 ${tools.length} 项工具操作`, `Executed ${tools.length} tool calls`)}
                                </span>
                              </button>
                            )}
                            {isToolsExpanded && (
                              <div className="ax-ai-tool-list" role="list" aria-label={t('工具执行记录', 'Tool activity')}>
                                {tools.map(tool => {
                                  const toolKey = `${msg.id}:${tool.id}`;
                                  const hasDetail = Boolean(tool.input || tool.output || tool.error);
                                  const detailOpen = Boolean(expandedToolItemIds[toolKey]);
                                  return (
                                    <div key={tool.id} role="listitem" className={`ax-ai-tool-item is-${tool.status}`}>
                                      <button
                                        type="button"
                                        className={`ax-ai-tool-row is-${tool.status}`}
                                        aria-expanded={hasDetail ? detailOpen : undefined}
                                        title={tool.error || tool.output || tool.input || tool.name}
                                        onClick={() => {
                                          if (!hasDetail) return;
                                          setExpandedToolItemIds(prev => ({ ...prev, [toolKey]: !prev[toolKey] }));
                                        }}
                                      >
                                        <span className="ax-ai-tool-icon" aria-hidden="true">
                                          {tool.status === 'running'
                                            ? <Loader2 size={11} className="ax-ai-tool-spinner" />
                                            : tool.status === 'error'
                                              ? <AlertCircle size={11} />
                                              : <Check size={11} />}
                                        </span>
                                        <Terminal size={10.5} className="ax-ai-tool-kind" aria-hidden="true" />
                                        <span className="ax-ai-tool-name">{tool.name}</span>
                                        {tool.input && <code className="ax-ai-tool-input">{tool.input}</code>}
                                      </button>
                                      {hasDetail && detailOpen && (
                                        <div className="ax-ai-tool-detail">
                                          {tool.input && <pre className="ax-ai-tool-detail-pre">{tool.input}</pre>}
                                          {tool.output && <pre className="ax-ai-tool-detail-pre">{tool.output}</pre>}
                                          {tool.error && <pre className="ax-ai-tool-detail-pre is-error">{tool.error}</pre>}
                                        </div>
                                      )}
                                    </div>
                                  );
                                })}
                              </div>
                            )}
                          </div>
                        );
                      })()}
                      {msg.content ? (
                        <AssistantMarkdown
                          content={msg.content}
                          copyLabel={t('复制', 'Copy')}
                          copiedLabel={t('已复制', 'Copied')}
                          streaming={isMsgStreaming}
                        />
                      ) : isMsgStreaming ? (
                        <div className="ax-ai-thinking">
                          <span className="ax-ai-pulse-dot" />
                          <span>{streamStatus || t(`${activeEngine.name} 正在思考…`, `${activeEngine.name} is thinking…`)}</span>
                        </div>
                      ) : null}
                      {isMsgStreaming && msg.content && (
                        <div className="ax-ai-streaming-bar">
                          <span className="ax-ai-pulse-dot" />
                          <span>{streamStatus || t('正在流式输出…', 'Streaming…')}</span>
                        </div>
                      )}
                      {msg.status === 'cancelled' && (
                        <div className="ax-ai-msg-status">{t('已停止生成', 'Generation stopped')}</div>
                      )}
                    </>
                  )}
                </article>
              );
            })}
            <div ref={messagesEndRef} />
          </div>
        )}
        {showScrollToBottom && (
          <button
            type="button"
            className="ax-ai-scroll-bottom-btn"
            onClick={() => {
              stickToBottomRef.current = true;
              setShowScrollToBottom(false);
              messagesEndRef.current?.scrollIntoView({ behavior: 'smooth', block: 'end' });
            }}
          >
            <ArrowDown size={12} />
            <span>{isStreaming ? t('跟随流式输出', 'Follow stream') : t('回到最新', 'Jump to latest')}</span>
          </button>
        )}
      </div>

      {shouldShowInlineAlert && (
        <div className="ax-ai-inline-alert" role="alert">
          <span>{inlineError}</span>
          <button type="button" aria-label={t('关闭错误提示', 'Dismiss error')} onClick={() => setInlineError('')}>
            <X size={12} />
          </button>
        </div>
      )}

      {/* Live Context Bar + Composer */}
      <footer className="ax-ai-composer-shell">
        {/* Floating Upward Popovers: Model & Effort Selector / Context Inspector */}
        {modelMenuOpen && (
          <AiModelPopover
            engineId={activeEngine.id}
            engineName={activeEngine.name}
            catalog={activeModelCatalog}
            loading={modelsLoading}
            activeModelId={activeModelId}
            activeEffort={activeEffort}
            effortSupportedForActiveModel={activeModelSupportsEffort}
            onSelectModel={(modelId) => void handleSelectModel(modelId)}
            onSelectEffort={(effort) => void handleSelectEffort(effort)}
            onClose={() => setModelMenuOpen(false)}
          />
        )}

        {contextPopoverOpen && (
          <AiContextPopover
            preview={contextPreview}
            loading={contextPreviewLoading}
            liveContext={liveContext}
            attachPage={attachPage}
            attachSelection={attachSelection}
            permissionAllowed={!isPermissionUnresolved && permissionVerdict.allowed}
            contextWindow={activeContextWindow}
            reportedUsage={effectiveReportedUsage}
            onToggleAttachPage={setAttachPage}
            onToggleAttachSelection={setAttachSelection}
            onClearSelection={clearSelection}
            onRefresh={() => setPreviewRefreshTick(n => n + 1)}
            onNewSession={() => void handleNewSession()}
            onOpenPermissions={() => setPermModalOpen(true)}
            onClose={() => setContextPopoverOpen(false)}
          />
        )}

        <div className="ax-ai-context-bar" aria-label={t('当前实时上下文', 'Live Page & Selection Context')}>
          {!effectiveContextAllowed ? (
            <button
              type="button"
              className="ax-ai-ctx-restricted ax-ai-popover-trigger"
              aria-expanded={contextPopoverOpen}
              onClick={() => {
                const next = !contextPopoverOpen;
                closeAllPopovers();
                setContextPopoverOpen(next);
              }}
              title={t('点击查看受限原因与上下文详情', 'Inspect blocked page & permission policy')}
            >
              <Lock size={12} />
              <span className="ax-ai-ctx-restricted-text">
                {isPermissionUnresolved
                  ? t('权限方案未解析，已自动拦截页面与选区上下文', 'Permission policy unresolved — context blocked (fail-closed)')
                  : t('当前页面受权限限制或已锁定，不会发送给该 AI', 'Page restricted or locked — excluded from AI context')}
              </span>
              <Eye size={11.5} className="ax-ai-ctx-restricted-eye" />
            </button>
          ) : (
            <>
              <div className={`ax-ai-ctx-chip ax-ai-ctx-page-chip${!liveContext.itemId ? ' is-idle' : attachPage ? ' is-on' : ' is-off'}`}>
                <button
                  type="button"
                  className="ax-ai-ctx-chip-main ax-ai-popover-trigger"
                  aria-expanded={contextPopoverOpen}
                  title={t('点击打开上下文检视器，查看将发送给 AI 的实际页面正文与 Token 占比', 'Open Context Inspector to preview exact page content & tokens')}
                  onClick={() => {
                    const next = !contextPopoverOpen;
                    closeAllPopovers();
                    setContextPopoverOpen(next);
                  }}
                >
                  <PageKindIcon kind={liveContext.itemKind} />
                  <span className="ax-ai-ctx-chip-label">{pageChipLabel}</span>
                  {liveContext.itemId && (
                    attachPage
                      ? <Eye size={11} className="ax-ai-ctx-eye" />
                      : <EyeOff size={11} className="ax-ai-ctx-eye" />
                  )}
                </button>
                {liveContext.itemId && (
                  <button
                    type="button"
                    className="ax-ai-ctx-clear"
                    aria-label={attachPage ? t('移除当前页面上下文', 'Detach current page') : t('重新附带当前页面上下文', 'Re-attach current page')}
                    title={attachPage ? t('快速移除当前页面', 'Detach page') : t('重新附带当前页面', 'Attach page')}
                    onClick={(event) => {
                      event.stopPropagation();
                      setAttachPage(v => !v);
                    }}
                  >
                    {attachPage ? <X size={10.5} /> : <Plus size={10.5} />}
                  </button>
                )}
              </div>

              {liveContext.selectedText && (
                <div className={`ax-ai-ctx-chip ax-ai-ctx-selection${attachSelection ? ' is-on' : ' is-off'}`}>
                  <button
                    type="button"
                    className="ax-ai-ctx-selection-btn ax-ai-popover-trigger"
                    title={t('点击检视完整选中文本上下文', 'Inspect full selected text in Context Inspector')}
                    onClick={() => {
                      const next = !contextPopoverOpen;
                      closeAllPopovers();
                      setContextPopoverOpen(next);
                    }}
                  >
                    <TextSelect size={11.5} />
                    <span className="ax-ai-ctx-chip-label">
                      {(() => {
                        const selChars = countCodePoints(liveContext.selectedText);
                        const selTok = formatTokenCount(estimateTextTokens(liveContext.selectedText));
                        return attachSelection
                          ? t(
                            `已选 ${selChars} 字 · ~${selTok} tokens: "${liveContext.selectedSummary}"`,
                            `Selected ${selChars} chars · ~${selTok} tokens: "${liveContext.selectedSummary}"`,
                          )
                          : t(
                            `已选 ${selChars} 字 (~${selTok} tokens · 本轮计入 0): "${liveContext.selectedSummary}"`,
                            `Selected ${selChars} chars (~${selTok} tokens · 0 counted): "${liveContext.selectedSummary}"`,
                          );
                      })()}
                    </span>
                  </button>
                  <button
                    type="button"
                    className="ax-ai-ctx-clear"
                    aria-label={t('清除选中上下文', 'Clear captured selection')}
                    title={t('清除选中文本', 'Clear selection')}
                    onClick={(event) => {
                      event.stopPropagation();
                      clearSelection();
                    }}
                  >
                    <X size={10.5} />
                  </button>
                </div>
              )}
            </>
          )}
        </div>

        <div className="ax-ai-composer-box">
          <textarea
            ref={composerRef}
            className="ax-ai-composer-input"
            rows={1}
            value={draftPrompt}
            placeholder={t(
              isMac()
                ? `向 ${activeEngine.name} 提问… (Enter 发送 · ⇧Enter 换行)`
                : `向 ${activeEngine.name} 提问… (Enter 发送 · Shift+Enter 换行)`,
              isMac()
                ? `Ask ${activeEngine.name}… (Enter send · ⇧Enter newline)`
                : `Ask ${activeEngine.name}… (Enter send · Shift+Enter newline)`,
            )}
            aria-label={t('向 AI 发送消息', 'Message AI Assistant')}
            onChange={(event) => handleComposerInput(event.target.value)}
            onKeyDown={handleComposerKeyDown}
          />
          <div className="ax-ai-composer-footer">
            <div className="ax-ai-composer-tools">
              {/* Model & Effort Selector Pill */}
              <button
                type="button"
                className={`ax-ai-model-trigger ax-ai-popover-trigger${modelMenuOpen ? ' is-open' : ''}`}
                aria-haspopup="dialog"
                aria-expanded={modelMenuOpen}
                title={t(
                  `当前模型：${activeModelLabel}${activeEffort ? ` (${formatEffortLabel(activeEffort)})` : ''} · 点击切换模型与推理强度`,
                  `Model: ${activeModelLabel}${activeEffort ? ` (${formatEffortLabel(activeEffort)})` : ''} · Click to switch`,
                )}
                onClick={() => {
                  const next = !modelMenuOpen;
                  closeAllPopovers();
                  setModelMenuOpen(next);
                }}
              >
                <Cpu size={11.5} className="ax-ai-model-trigger-icon" />
                <span className="ax-ai-model-pill-label">{activeModelLabel}</span>
                {showEffortPillOnTrigger && (
                  <span className="ax-ai-model-effort-pill">{formatEffortLabel(activeEffort)}</span>
                )}
                <ChevronDown size={11} className="ax-ai-chevron" />
              </button>

              {/* Context Usage Ring Pill */}
              <button
                type="button"
                className={`ax-ai-ctx-usage-pill ax-ai-popover-trigger ${contextUsageTone}${compactContextPill ? ' is-compact' : ''}${contextPopoverOpen ? ' is-open' : ''}`}
                aria-haspopup="dialog"
                aria-expanded={contextPopoverOpen}
                title={t(
                  `查看上下文 (${formatTokenCount(displayContextTokens)} / ${formatContextWindow(activeContextWindow)} · ${contextUsagePctLabel})`,
                  `Inspect Context (${formatTokenCount(displayContextTokens)} / ${formatContextWindow(activeContextWindow)} · ${contextUsagePctLabel})`,
                )}
                onClick={() => {
                  const next = !contextPopoverOpen;
                  closeAllPopovers();
                  setContextPopoverOpen(next);
                }}
              >
                <ContextRing percent={contextUsagePct} size={14} />
                <span className="ax-ai-ctx-usage-text">
                  {compactContextPill
                    ? contextUsagePctLabel
                    : `${formatTokenCount(displayContextTokens)} / ${formatContextWindow(activeContextWindow)} · ${contextUsagePctLabel}`}
                </span>
              </button>
            </div>

            {isStreaming ? (
              <button
                type="button"
                className="ax-ai-stop-btn"
                onClick={() => void handleCancel()}
                title={t('停止生成', 'Stop generation')}
              >
                <Square size={11} fill="currentColor" />
                <span>{t('停止', 'Stop')}</span>
              </button>
            ) : (
              <button
                type="button"
                className="ax-ai-send-btn"
                disabled={!draftPrompt.trim() || isSendingActive}
                aria-label={t('发送消息', 'Send message')}
                title={t('发送 (Enter)', 'Send (Enter)')}
                onClick={() => void handleSend()}
              >
                <ArrowUp size={14} strokeWidth={2.2} />
              </button>
            )}
          </div>
        </div>
      </footer>

      {permModalOpen && (
        <AiPermissionModal
          profiles={permissions}
          activeProfileId={activePermission.id}
          entities={entities}
          onRefreshEntities={refreshEntities}
          onSaveProfile={handleSavePermission}
          onDeleteProfile={handleDeletePermission}
          onSelectForSession={handleSelectPermissionForSession}
          onClose={() => setPermModalOpen(false)}
        />
      )}

      {engineModalOpen && (
        <AiEngineConfigModal
          engines={engines}
          onConfigure={handleConfigureEngine}
          onRefresh={async () => { await refreshEngines(); }}
          onClose={() => setEngineModalOpen(false)}
        />
      )}
    </aside>
  );
}
