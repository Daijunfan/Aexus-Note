import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import type { KeyboardEvent, MouseEvent } from 'react';
import {
  AlertCircle,
  ArrowUp,
  Check,
  ChevronDown,
  Copy,
  Cpu,
  Eye,
  EyeOff,
  FileText,
  GitBranch,
  LayoutGrid,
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
  Sparkles,
  Square,
  TextSelect,
  Trash2,
  Workflow,
  X,
} from 'lucide-react';
import { renderMarkdownToHtml } from '../workspace/studioRender';
import { useLanguage } from '../common/useLanguage';
import { isMac, message as errorMessage } from '../common/models';
import { shortcutLabel } from '../../api/platform';
import {
  aiApi,
  BUILT_IN_ENGINES_SEED,
  DEFAULT_PERMISSION_PROFILE,
  DEFAULT_PERMISSION_PROFILE_ID,
  extractEmbeddedEffort,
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
  AiStreamEvent,
  AiTimestamp,
  WorkspaceEntityItem,
} from './aiTypes';
import './ai.css';

const LAST_SESSION_KEY = 'aexus:ai-last-session-id';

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

function AssistantMarkdown({ content, copyLabel, copiedLabel }: {
  content: string;
  copyLabel: string;
  copiedLabel: string;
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
      className="ax-ai-markdown"
      onClick={handleClick}
      dangerouslySetInnerHTML={{ __html: html }}
    />
  );
}

export function AiSidebar({
  open,
  onClose,
  activeNoteTitle,
  activeNoteFolderId,
  workspaceRevision,
  onError,
}: Props) {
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
  const initializedRef = useRef(false);
  const stickToBottomRef = useRef(true);
  const previewReqIdRef = useRef(0);

  activeSessionIdRef.current = activeSession?.id ?? null;

  const {
    context: liveContext,
    attachPage,
    setAttachPage,
    attachSelection,
    setAttachSelection,
    clearSelection,
  } = useLiveWorkspaceContext({
    activeNoteTitle,
    activeNoteFolderId,
    entities,
  });

  const refreshEntities = useCallback(() => {
    void fetchWorkspaceEntities().then(setEntities).catch(() => undefined);
  }, []);

  useEffect(() => {
    if (!open) return;
    refreshEntities();
  }, [open, workspaceRevision, refreshEntities]);

  const refreshSessionsList = useCallback(async () => {
    const list = await aiApi.listSessions();
    setSessions(list);
    return list;
  }, []);

  const refreshEngines = useCallback(async () => {
    const list = await aiApi.listEngines();
    if (list.length > 0) setEngines(list);
    return list;
  }, []);

  const loadModelsForEngine = useCallback(async (engineId: string): Promise<AiModelListResponse> => {
    setModelsLoading(true);
    try {
      const result = await aiApi.listModels(engineId);
      const safeResult = result && Array.isArray(result.models) && result.models.length > 0
        ? result
        : getFallbackModelsForEngine(engineId);
      setModelCatalogs(prev => ({ ...prev, [engineId]: safeResult }));
      return safeResult;
    } catch {
      const fallback = getFallbackModelsForEngine(engineId);
      setModelCatalogs(prev => ({ ...prev, [engineId]: fallback }));
      return fallback;
    } finally {
      setModelsLoading(false);
    }
  }, []);

  const bootstrap = useCallback(async () => {
    setLoading(true);
    setInlineError('');
    try {
      const [engineList, permList, sessionList] = await Promise.all([
        aiApi.listEngines(),
        aiApi.listPermissions(),
        aiApi.listSessions(),
      ]);
      const finalEngines = engineList.length > 0 ? engineList : BUILT_IN_ENGINES_SEED;
      const finalPerms = permList.length > 0 ? permList : [DEFAULT_PERMISSION_PROFILE];
      setEngines(finalEngines);
      setPermissions(finalPerms);
      setSessions(sessionList);

      const savedId = window.localStorage.getItem(LAST_SESSION_KEY);
      const preferred = sessionList.find(s => s.id === savedId) ?? sessionList[0];
      if (preferred) {
        const detail = await aiApi.getSession(preferred.id);
        setActiveSession(detail);
      } else {
        const defaultEngine = finalEngines.find(e => e.available)?.id ?? finalEngines[0]?.id ?? 'codex';
        const catalog = await loadModelsForEngine(defaultEngine);
        const defaultModel = catalog.defaultModelId || undefined;
        const defaultEffort = resolveDefaultEffort(catalog, defaultModel);
        const created = await aiApi.createSession({
          title: isEn ? 'New Chat' : '新对话',
          engineId: defaultEngine,
          model: defaultModel,
          effort: defaultEffort,
          permissionProfileId: DEFAULT_PERMISSION_PROFILE_ID,
        });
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
      const msg = errorMessage(failure);
      setInlineError(msg);
      onError?.(msg);
    } finally {
      setLoading(false);
    }
  }, [isEn, loadModelsForEngine, onError]);

  useEffect(() => {
    if (open && !initializedRef.current) {
      void bootstrap();
    }
  }, [open, bootstrap]);

  const activeEngine = useMemo(
    () => engines.find(e => e.id === activeSession?.engineId) ?? engines[0] ?? BUILT_IN_ENGINES_SEED[0],
    [engines, activeSession?.engineId],
  );

  const activePermission = useMemo(
    () => permissions.find(p => p.id === activeSession?.permissionProfileId)
      ?? permissions.find(p => p.id === DEFAULT_PERMISSION_PROFILE_ID)
      ?? DEFAULT_PERMISSION_PROFILE,
    [permissions, activeSession?.permissionProfileId],
  );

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

  // Subscribe to real Tauri + browser-mock AI stream events.
  useEffect(() => {
    return aiApi.subscribeStream((event: AiStreamEvent) => {
      if (event.sessionId !== activeSessionIdRef.current) {
        if (event.kind === 'done' || event.kind === 'error') {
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
          if (event.kind === 'delta') {
            return {
              ...msg,
              content: msg.content + (event.text ?? ''),
              status: 'streaming' as const,
            };
          }
          if (event.kind === 'done') {
            return {
              ...msg,
              content: event.text ? (msg.content || event.text) : msg.content,
              status: msg.status === 'cancelled' ? ('cancelled' as const) : ('done' as const),
            };
          }
          if (event.kind === 'error') {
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
              status: 'error' as const,
            };
          }
          return msg;
        });

        if (!found && event.kind === 'delta') {
          nextMessages.push({
            id: event.messageId,
            role: 'assistant',
            content: event.text ?? '',
            engineId: prev.engineId,
            model: prev.model ?? null,
            status: 'streaming',
            createdAt: Date.now(),
          });
        } else if (!found && event.kind === 'error') {
          nextMessages.push({
            id: event.messageId || `err-${Date.now()}`,
            role: 'assistant',
            content: event.error || event.text || 'AI execution failed',
            engineId: prev.engineId,
            model: prev.model ?? null,
            status: 'error',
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

      if (event.kind === 'done' || event.kind === 'error') {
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
  const lastMsgContentLen = activeSession?.messages[messagesCount - 1]?.content.length ?? 0;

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
  }, [open, messagesCount, lastMsgContentLen, streamStatus]);

  const isStreaming = Boolean(
    activeSession?.messages.some(m => m.role === 'assistant' && m.status === 'streaming'),
  );

  // Derived Context Usage Meter values (synchronized with AiContextPopover).
  const activeContextWindow = Math.max(
    1,
    contextPreview?.contextWindow
      || activeModelOption?.contextWindow
      || activeSession?.usage?.contextWindow
      || 200_000,
  );
  const effectiveContextAllowed = contextPreview
    ? (contextPreview.allowed && permissionVerdict.allowed)
    : permissionVerdict.allowed;
  const livePageTokens = effectiveContextAllowed && attachPage ? (contextPreview?.pageTokens ?? 0) : 0;
  const liveSelectionTokens = effectiveContextAllowed && attachSelection ? (contextPreview?.selectionTokens ?? 0) : 0;
  const baseHistoryTokens = contextPreview?.historyTokens ?? 0;
  const effectiveReportedUsage = contextPreview?.reportedUsage ?? activeSession?.usage ?? null;
  const reportedTotalTokens = effectiveReportedUsage && !effectiveReportedUsage.estimated && effectiveReportedUsage.totalTokens > 0
    ? effectiveReportedUsage.totalTokens
    : 0;
  const liveHistoryTokens = Math.max(baseHistoryTokens, reportedTotalTokens);
  const displayContextTokens = liveHistoryTokens + livePageTokens + liveSelectionTokens;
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
    try {
      const detail = await aiApi.getSession(id);
      setActiveSession(detail);
      setStreamStatus('');
      setInlineError('');
      stickToBottomRef.current = true;
      window.localStorage.setItem(LAST_SESSION_KEY, detail.id);
    } catch (failure) {
      setInlineError(errorMessage(failure));
    }
  };

  const handleNewSession = async () => {
    closeAllPopovers();
    try {
      const created = await aiApi.createSession({
        title: isEn ? 'New Chat' : '新对话',
        engineId: activeEngine.id,
        model: activeModelId || undefined,
        effort: activeModelSupportsEffort && activeEffort ? activeEffort : undefined,
        permissionProfileId: activePermission.id,
      });
      setActiveSession(created);
      setStreamStatus('');
      setInlineError('');
      stickToBottomRef.current = true;
      window.localStorage.setItem(LAST_SESSION_KEY, created.id);
      await refreshSessionsList();
      composerRef.current?.focus({ preventScroll: true });
    } catch (failure) {
      setInlineError(errorMessage(failure));
    }
  };

  const handleCommitRename = async (id: string) => {
    const trimmed = renameDraft.trim();
    setRenamingSessionId(null);
    if (!trimmed) return;
    try {
      const updated = await aiApi.updateSession({ id, title: trimmed });
      if (activeSession?.id === id) setActiveSession(updated);
      await refreshSessionsList();
    } catch (failure) {
      setInlineError(errorMessage(failure));
    }
  };

  const handleDeleteSession = async (id: string) => {
    try {
      await aiApi.deleteSession(id);
      const nextList = await refreshSessionsList();
      if (activeSession?.id === id) {
        if (nextList[0]) {
          const detail = await aiApi.getSession(nextList[0].id);
          setActiveSession(detail);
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
    try {
      const catalog = modelCatalogs[engineId] ?? await loadModelsForEngine(engineId);
      const nextModel = catalog.defaultModelId || catalog.models[0]?.id || undefined;
      const nextEffort = resolveDefaultEffort(catalog, nextModel);
      const updated = await aiApi.updateSession({
        id: activeSession.id,
        engineId,
        model: nextModel,
        effort: nextEffort,
      });
      setActiveSession(updated);
      await refreshSessionsList();
    } catch (failure) {
      setInlineError(errorMessage(failure));
    }
  };

  const handleSelectModel = async (modelId: string) => {
    const trimmed = modelId.trim();
    if (!trimmed || !activeSession) return;
    try {
      const nextEffort = resolveEffortForSelectedModel(activeModelCatalog, trimmed, activeEffort);
      const updated = await aiApi.updateSession({
        id: activeSession.id,
        model: trimmed,
        effort: nextEffort,
      });
      setActiveSession(updated);
      await refreshSessionsList();
    } catch (failure) {
      setInlineError(errorMessage(failure));
    }
  };

  const handleSelectEffort = async (effort: string) => {
    if (!activeSession || !activeModelSupportsEffort) return;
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
        id: activeSession.id,
        model: targetModel,
        effort,
      });
      setActiveSession(updated);
      await refreshSessionsList();
    } catch (failure) {
      setInlineError(errorMessage(failure));
    }
  };

  const handleSelectPermissionForSession = async (permissionProfileId: string) => {
    if (!activeSession) return;
    const updated = await aiApi.updateSession({ id: activeSession.id, permissionProfileId });
    setActiveSession(updated);
    await refreshSessionsList();
  };

  const handleSavePermission = async (profile: AiPermissionProfile) => {
    const updatedList = await aiApi.savePermission(profile);
    setPermissions(updatedList);
    return updatedList;
  };

  const handleDeletePermission = async (id: string) => {
    const updatedList = await aiApi.deletePermission(id);
    setPermissions(updatedList);
    if (activeSession?.permissionProfileId === id) {
      const updatedSession = await aiApi.updateSession({
        id: activeSession.id,
        permissionProfileId: DEFAULT_PERMISSION_PROFILE_ID,
      });
      setActiveSession(updatedSession);
      await refreshSessionsList();
    }
    return updatedList;
  };

  const handleConfigureEngine = async (payload: AiEngineConfigurePayload) => {
    const updated = await aiApi.configureEngine(payload);
    setEngines(updated);
    return updated;
  };

  const handleSend = async (promptOverride?: string) => {
    const prompt = (promptOverride ?? draftPrompt).trim();
    if (!prompt || isStreaming) return;

    setInlineError('');
    closeAllPopovers();
    stickToBottomRef.current = true;

    let session = activeSession;
    if (!session) {
      session = await aiApi.createSession({
        title: prompt.slice(0, 28),
        engineId: activeEngine.id,
        model: activeModelId || undefined,
        effort: activeModelSupportsEffort && activeEffort ? activeEffort : undefined,
        permissionProfileId: activePermission.id,
      });
      setActiveSession(session);
      window.localStorage.setItem(LAST_SESSION_KEY, session.id);
    }

    // Enforce permission gate on outbound context payload!
    const safeAttachPage = permissionVerdict.allowed && attachPage && Boolean(liveContext.itemId);
    const safeAttachSelection = permissionVerdict.allowed && attachSelection && Boolean(liveContext.selectedText);
    const contextPayload: AiLiveContext = {
      ...liveContext,
      attachPage: safeAttachPage,
      attachSelection: safeAttachSelection,
      selectedText: safeAttachSelection ? liveContext.selectedText : '',
      selectedSummary: safeAttachSelection ? liveContext.selectedSummary : '',
    };

    if (promptOverride === undefined) {
      setDraftPrompt('');
      if (composerRef.current) composerRef.current.style.height = 'auto';
    }

    try {
      const res = await aiApi.sendMessage({
        sessionId: session.id,
        prompt,
        engineId: session.engineId,
        model: activeModelId || undefined,
        effort: activeModelSupportsEffort && activeEffort ? activeEffort : undefined,
        permissionProfileId: session.permissionProfileId,
        context: contextPayload,
      });

      setActiveSession(prev => {
        if (!prev || prev.id !== session!.id) return prev;
        const autoTitle = prev.messages.length === 0 && (prev.title === '新对话' || prev.title === 'New Chat')
          ? prompt.slice(0, 28)
          : prev.title;
        const existingIds = new Set(prev.messages.map(m => m.id));
        const additions: AiMessage[] = [];
        if (!existingIds.has(res.userMessage.id)) additions.push(res.userMessage);
        if (!existingIds.has(res.assistantMessage.id)) additions.push(res.assistantMessage);
        return {
          ...prev,
          title: autoTitle,
          model: activeModelId || prev.model,
          effort: activeModelSupportsEffort && activeEffort ? activeEffort : null,
          updatedAt: Date.now(),
          messages: [...prev.messages, ...additions],
        };
      });
      void refreshSessionsList().catch(() => undefined);
    } catch (failure) {
      const msg = errorMessage(failure);
      setInlineError(msg);
      if (promptOverride === undefined) setDraftPrompt(prompt);
    }
  };

  const handleRetryErrorMessage = (errorMsgIndex: number) => {
    if (!activeSession || isStreaming) return;
    for (let i = errorMsgIndex - 1; i >= 0; i--) {
      const candidate = activeSession.messages[i];
      if (candidate.role === 'user' && candidate.content.trim()) {
        void handleSend(candidate.content);
        return;
      }
    }
  };

  const handleCancel = async () => {
    if (!activeSession) return;
    try {
      await aiApi.cancelGeneration(activeSession.id);
      setStreamStatus('');
      setActiveSession(prev => {
        if (!prev) return prev;
        return {
          ...prev,
          messages: prev.messages.map(m => (
            m.status === 'streaming' ? { ...m, status: 'cancelled' as const } : m
          )),
        };
      });
    } catch (failure) {
      setInlineError(errorMessage(failure));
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
    switch (activePermission.mode) {
      case 'full':
        return {
          tone: 'is-full',
          icon: ShieldCheck,
          label: t('最高权限', 'Full Access'),
          title: t('当前为最高权限：可访问全部页面与完整 CLI 工具', 'Full Access: unrestricted pages & CLI tools'),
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
          title: `${activePermission.name} · ${t('禁止 CLI 写入', 'CLI mutations blocked')}`,
        };
    }
  }, [activePermission, t]);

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
    return [
      t('总结当前页面的核心要点与结构', 'Summarize the key points and structure of this page'),
      t('梳理当前内容中的逻辑漏洞或可补充之处', 'Identify logical gaps or improvements in this page'),
      t('将当前页面整理成一份精炼的行动提纲', 'Turn this page into a crisp structured outline'),
    ];
  }, [liveContext.selectedText, permissionVerdict.allowed, t]);

  return (
    <aside
      ref={sidebarRef}
      className="ax-ai-sidebar"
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
            aria-haspopup="listbox"
            aria-expanded={sessionMenuOpen}
            onClick={() => {
              const next = !sessionMenuOpen;
              closeAllPopovers();
              setSessionMenuOpen(next);
            }}
            title={t('切换或管理 AI 会话', 'Switch or manage AI sessions')}
          >
            <Sparkles size={13.5} className="ax-ai-brand-icon" />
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
                                <span className="ax-ai-badge">{eng?.name ?? item.engineId}</span>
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
            aria-haspopup="listbox"
            aria-expanded={engineMenuOpen}
            onClick={() => {
              const next = !engineMenuOpen;
              closeAllPopovers();
              setEngineMenuOpen(next);
            }}
            title={t('切换本地 AI CLI 引擎', 'Switch local AI CLI engine')}
          >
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
                      <span className={`ax-ai-dot ${engine.available ? 'is-online' : 'is-offline'}`} />
                      <div className="ax-ai-engine-option-text">
                        <div className="ax-ai-engine-option-head">
                          <strong>{engine.name}</strong>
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
          stickToBottomRef.current = el.scrollHeight - el.scrollTop - el.clientHeight < 48;
        }}
      >
        {loading && !activeSession ? (
          <div className="ax-ai-empty">
            <Sparkles size={22} className="ax-ai-empty-icon" />
            <p>{t('正在载入 AI 会话与本地引擎…', 'Loading AI sessions & local engines…')}</p>
          </div>
        ) : !activeSession || activeSession.messages.length === 0 ? (
          <div className="ax-ai-empty">
            <div className="ax-ai-empty-emblem">
              <Sparkles size={20} />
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
              const canRetry = isMsgError && activeSession.messages.slice(0, msgIndex).some(m => m.role === 'user');
              return (
                <article
                  key={msg.id}
                  className={`ax-ai-msg ${isUser ? 'is-user' : 'is-assistant'}${isMsgError ? ' is-error' : ''}`}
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
                          <span className="ax-ai-error-badge">{t('执行失败', 'Failed')}</span>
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
                      <div className="ax-ai-error-card-actions">
                        {canRetry && (
                          <button
                            type="button"
                            className="ax-ai-error-retry-btn"
                            disabled={isStreaming}
                            onClick={() => handleRetryErrorMessage(msgIndex)}
                          >
                            <RotateCcw size={11.5} />
                            <span>{t('重试', 'Retry')}</span>
                          </button>
                        )}
                      </div>
                    </div>
                  ) : (
                    <>
                      <div className="ax-ai-assistant-head">
                        <span className="ax-ai-assistant-engine">
                          <Sparkles size={11} />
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
                      {msg.content ? (
                        <AssistantMarkdown
                          content={msg.content}
                          copyLabel={t('复制', 'Copy')}
                          copiedLabel={t('已复制', 'Copied')}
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
                          <span>{streamStatus || t('正在生成…', 'Generating…')}</span>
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
            permissionAllowed={permissionVerdict.allowed}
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
          {!permissionVerdict.allowed ? (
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
                {t('当前页面受权限限制，不会发送给该 AI', 'Page restricted by policy — excluded from AI context')}
              </span>
              <Eye size={11.5} className="ax-ai-ctx-restricted-eye" />
            </button>
          ) : (
            <>
              <div className={`ax-ai-ctx-chip ax-ai-ctx-page-chip${attachPage && liveContext.itemId ? ' is-on' : ' is-off'}`}>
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
                      {t(
                        `已选 ${liveContext.selectedText.length} 字: "${liveContext.selectedSummary}"`,
                        `Selected ${liveContext.selectedText.length} chars: "${liveContext.selectedSummary}"`,
                      )}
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
                className={`ax-ai-ctx-usage-pill ax-ai-popover-trigger ${contextUsageTone}${contextPopoverOpen ? ' is-open' : ''}`}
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
                  {formatTokenCount(displayContextTokens)} / {formatContextWindow(activeContextWindow)} · {contextUsagePctLabel}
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
                disabled={!draftPrompt.trim()}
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
