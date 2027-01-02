import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import type { KeyboardEvent, MouseEvent } from 'react';
import {
  ArrowUp,
  Check,
  ChevronDown,
  Copy,
  Eye,
  EyeOff,
  FileText,
  GitBranch,
  LayoutGrid,
  Lock,
  MessageSquare,
  Pencil,
  Plus,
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
  fetchWorkspaceEntities,
  parseAiTimestampMs,
} from './aiApi';
import {
  evaluatePagePermission,
  sectionDisplayName,
  useLiveWorkspaceContext,
} from './aiContext';
import { AiPermissionModal } from './AiPermissionModal';
import { AiEngineConfigModal } from './AiEngineConfigModal';
import type {
  AiEngineConfigurePayload,
  AiEngineInfo,
  AiItemKind,
  AiLiveContext,
  AiMessage,
  AiPermissionProfile,
  AiSessionDetail,
  AiSessionSummary,
  AiStreamEvent,
  AiTimestamp,
  WorkspaceEntityItem,
} from './aiTypes';
import './ai.css';

const LAST_SESSION_KEY = 'aexus:ai-last-session-id';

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

  // Popovers & Modals
  const [sessionMenuOpen, setSessionMenuOpen] = useState(false);
  const [sessionQuery, setSessionQuery] = useState('');
  const [renamingSessionId, setRenamingSessionId] = useState<string | null>(null);
  const [renameDraft, setRenameDraft] = useState('');
  const [engineMenuOpen, setEngineMenuOpen] = useState(false);
  const [permModalOpen, setPermModalOpen] = useState(false);
  const [engineModalOpen, setEngineModalOpen] = useState(false);

  const sidebarRef = useRef<HTMLElement>(null);
  const messagesEndRef = useRef<HTMLDivElement>(null);
  const feedRef = useRef<HTMLDivElement>(null);
  const composerRef = useRef<HTMLTextAreaElement>(null);
  const activeSessionIdRef = useRef<string | null>(null);
  const initializedRef = useRef(false);
  const stickToBottomRef = useRef(true);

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
        const created = await aiApi.createSession({
          title: isEn ? 'New Chat' : '新对话',
          engineId: defaultEngine,
          permissionProfileId: DEFAULT_PERMISSION_PROFILE_ID,
        });
        setActiveSession(created);
        setSessions([
          {
            id: created.id,
            title: created.title,
            engineId: created.engineId,
            permissionProfileId: created.permissionProfileId,
            createdAt: created.createdAt,
            updatedAt: created.updatedAt,
            messageCount: created.messages.length,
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
  }, [isEn, onError]);

  useEffect(() => {
    if (open && !initializedRef.current) {
      void bootstrap();
    }
  }, [open, bootstrap]);

  // Focus composer smoothly when opening the sidebar (unless a modal is open).
  useEffect(() => {
    if (!open) {
      setSessionMenuOpen(false);
      setEngineMenuOpen(false);
      return;
    }
    const timer = window.setTimeout(() => {
      if (!document.querySelector('[aria-modal="true"]')) {
        composerRef.current?.focus({ preventScroll: true });
      }
    }, 60);
    return () => window.clearTimeout(timer);
  }, [open]);

  // Close popovers on outside pointerdown or Escape.
  useEffect(() => {
    if (!sessionMenuOpen && !engineMenuOpen) return;
    const onPointerDown = (event: PointerEvent) => {
      const target = event.target instanceof Element ? event.target : null;
      if (!target?.closest('.ax-ai-popover, .ax-ai-popover-trigger')) {
        setSessionMenuOpen(false);
        setEngineMenuOpen(false);
        setRenamingSessionId(null);
      }
    };
    const onKeyDown = (event: globalThis.KeyboardEvent) => {
      if (event.key === 'Escape') {
        setSessionMenuOpen(false);
        setEngineMenuOpen(false);
        setRenamingSessionId(null);
      }
    };
    document.addEventListener('pointerdown', onPointerDown);
    window.addEventListener('keydown', onKeyDown);
    return () => {
      document.removeEventListener('pointerdown', onPointerDown);
      window.removeEventListener('keydown', onKeyDown);
    };
  }, [sessionMenuOpen, engineMenuOpen]);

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
            const errText = event.error || event.text || 'AI execution failed';
            return {
              ...msg,
              content: msg.content ? `${msg.content}\n\n> ${errText}` : errText,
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
            status: 'streaming',
            createdAt: Date.now(),
          });
        }

        return {
          ...prev,
          externalSessionId: event.externalSessionId ?? prev.externalSessionId,
          updatedAt: Date.now(),
          messages: nextMessages,
        };
      });

      if (event.kind === 'done' || event.kind === 'error') {
        setStreamStatus('');
        if (event.kind === 'error' && event.error) {
          setInlineError(event.error);
        }
        void refreshSessionsList().catch(() => undefined);
      }
    });
  }, [refreshSessionsList]);

  // Auto-scroll message feed when pinned to bottom.
  const messagesCount = activeSession?.messages.length ?? 0;
  const lastMsgContentLen = activeSession?.messages[messagesCount - 1]?.content.length ?? 0;
  useEffect(() => {
    if (!open || !stickToBottomRef.current) return;
    messagesEndRef.current?.scrollIntoView({ block: 'end' });
  }, [open, messagesCount, lastMsgContentLen, streamStatus]);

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

  const isStreaming = Boolean(
    activeSession?.messages.some(m => m.role === 'assistant' && m.status === 'streaming'),
  );

  const handleSelectSession = async (id: string) => {
    setSessionMenuOpen(false);
    setRenamingSessionId(null);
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
    setSessionMenuOpen(false);
    setRenamingSessionId(null);
    try {
      const created = await aiApi.createSession({
        title: isEn ? 'New Chat' : '新对话',
        engineId: activeEngine.id,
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
      const updated = await aiApi.updateSession({ id: activeSession.id, engineId });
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
    stickToBottomRef.current = true;

    let session = activeSession;
    if (!session) {
      session = await aiApi.createSession({
        title: prompt.slice(0, 28),
        engineId: activeEngine.id,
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
    return sessions.filter(s => s.title.toLowerCase().includes(term) || s.engineId.toLowerCase().includes(term));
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
              setEngineMenuOpen(false);
              setSessionMenuOpen(v => !v);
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
              setSessionMenuOpen(false);
              setEngineMenuOpen(v => !v);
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
            setSessionMenuOpen(false);
            setEngineMenuOpen(false);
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
                `当前引擎：${activeEngine.name} · ${activePermission.name}。实时感知当前页面与选中文本，直接联动本机 CLI。`,
                `Engine: ${activeEngine.name} · ${activePermission.name}. Live page & selection awareness powered by local CLI.`,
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
            {activeSession.messages.map(msg => {
              const isUser = msg.role === 'user';
              const msgEngine = engines.find(e => e.id === msg.engineId)?.name ?? msg.engineId;
              const isMsgStreaming = msg.status === 'streaming';
              return (
                <article
                  key={msg.id}
                  className={`ax-ai-msg ${isUser ? 'is-user' : 'is-assistant'}${msg.status === 'error' ? ' is-error' : ''}`}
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
                  ) : (
                    <>
                      <div className="ax-ai-assistant-head">
                        <span className="ax-ai-assistant-engine">
                          <Sparkles size={11} />
                          <span>{msgEngine || activeEngine.name}</span>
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

      {inlineError && (
        <div className="ax-ai-inline-alert" role="alert">
          <span>{inlineError}</span>
          <button type="button" aria-label={t('关闭错误提示', 'Dismiss error')} onClick={() => setInlineError('')}>
            <X size={12} />
          </button>
        </div>
      )}

      {/* Live Context Bar + Composer */}
      <footer className="ax-ai-composer-shell">
        <div className="ax-ai-context-bar" aria-label={t('当前实时上下文', 'Live Page & Selection Context')}>
          {!permissionVerdict.allowed ? (
            <button
              type="button"
              className="ax-ai-ctx-restricted"
              onClick={() => setPermModalOpen(true)}
              title={t('点击调整当前 AI 员工的页面权限', 'Click to adjust AI page permissions')}
            >
              <Lock size={12} />
              <span>
                {t('当前页面受权限限制，不会发送给该 AI', 'Page restricted by policy — excluded from AI context')}
              </span>
            </button>
          ) : (
            <>
              <button
                type="button"
                className={`ax-ai-ctx-chip${attachPage && liveContext.itemId ? ' is-on' : ' is-off'}`}
                disabled={!liveContext.itemId}
                aria-pressed={attachPage && Boolean(liveContext.itemId)}
                title={liveContext.itemId
                  ? (attachPage
                    ? t('发送消息时将附带当前页面上下文（点击关闭）', 'Current page context attached (click to exclude)')
                    : t('当前页面上下文已暂停附带（点击开启）', 'Current page excluded (click to attach)'))
                  : t('当前未打开具体页面', 'No active item selected')}
                onClick={() => setAttachPage(v => !v)}
              >
                <PageKindIcon kind={liveContext.itemKind} />
                <span className="ax-ai-ctx-chip-label">{pageChipLabel}</span>
                {liveContext.itemId && (attachPage ? <Eye size={11} className="ax-ai-ctx-eye" /> : <EyeOff size={11} className="ax-ai-ctx-eye" />)}
              </button>

              {liveContext.selectedText && (
                <div className={`ax-ai-ctx-chip ax-ai-ctx-selection${attachSelection ? ' is-on' : ' is-off'}`}>
                  <button
                    type="button"
                    className="ax-ai-ctx-selection-btn"
                    aria-pressed={attachSelection}
                    title={liveContext.selectedText}
                    onClick={() => setAttachSelection(v => !v)}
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
                    onClick={clearSelection}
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
              `向 ${activeEngine.name} 提问，或让它直接操作当前工作区…`,
              `Ask ${activeEngine.name} anything about this workspace…`,
            )}
            aria-label={t('向 AI 发送消息', 'Message AI Assistant')}
            onChange={(event) => handleComposerInput(event.target.value)}
            onKeyDown={handleComposerKeyDown}
          />
          <div className="ax-ai-composer-footer">
            <span className="ax-ai-composer-hint">
              {t(
                isMac() ? 'Enter 发送 · ⇧Enter 换行 · ⌘J 收起' : 'Enter 发送 · Shift+Enter 换行 · Ctrl+J 收起',
                isMac() ? 'Enter Send · ⇧Enter Newline · ⌘J Hide' : 'Enter Send · Shift+Enter Newline · Ctrl+J Hide',
              )}
            </span>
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
