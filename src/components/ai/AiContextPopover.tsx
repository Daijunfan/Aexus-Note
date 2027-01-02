import {
  FileText,
  GitBranch,
  LayoutGrid,
  Lock,
  Plus,
  RefreshCw,
  Shield,
  TextSelect,
  Workflow,
  X,
} from 'lucide-react';
import { useLanguage } from '../common/useLanguage';
import { countCodePoints, estimateTextTokens, formatContextPercent, formatContextWindow, formatTokenCount } from './aiApi';
import { sectionDisplayName } from './aiContext';
import type {
  AiContextPreview,
  AiItemKind,
  AiLiveContext,
  AiSessionUsage,
} from './aiTypes';

interface Props {
  preview: AiContextPreview | null;
  loading: boolean;
  liveContext: AiLiveContext;
  attachPage: boolean;
  attachSelection: boolean;
  permissionAllowed: boolean;
  contextWindow: number;
  reportedUsage?: AiSessionUsage | null;
  onToggleAttachPage: (next: boolean) => void;
  onToggleAttachSelection: (next: boolean) => void;
  onClearSelection: () => void;
  onRefresh: () => void;
  onNewSession: () => void;
  onOpenPermissions: () => void;
  onClose: () => void;
}

function KindIcon({ kind }: { kind: AiItemKind | string | null | undefined }) {
  switch (kind) {
    case 'pad':
      return <Workflow size={12.5} />;
    case 'map':
      return <GitBranch size={12.5} />;
    case 'page':
      return <LayoutGrid size={12.5} />;
    default:
      return <FileText size={12.5} />;
  }
}

export function ContextRing({
  percent,
  size = 14,
}: {
  percent: number;
  size?: number;
}) {
  const clamped = Math.max(0, Math.min(100, percent));
  const strokeWidth = 2.1;
  const radius = (size - strokeWidth) / 2;
  const circumference = 2 * Math.PI * radius;
  // Show a subtle minimum arc when > 0% so users can see active context usage.
  const visualPct = clamped > 0 && clamped < 3 ? 3 : clamped;
  const offset = circumference * (1 - visualPct / 100);
  const tone = clamped >= 88 ? 'is-danger' : clamped >= 70 ? 'is-warn' : 'is-normal';

  return (
    <svg
      className={`ax-ai-ctx-ring ${tone}`}
      width={size}
      height={size}
      viewBox={`0 0 ${size} ${size}`}
      aria-hidden="true"
    >
      <circle
        className="ax-ai-ctx-ring-track"
        cx={size / 2}
        cy={size / 2}
        r={radius}
        fill="none"
        strokeWidth={strokeWidth}
      />
      <circle
        className="ax-ai-ctx-ring-arc"
        cx={size / 2}
        cy={size / 2}
        r={radius}
        fill="none"
        strokeWidth={strokeWidth}
        strokeLinecap="round"
        strokeDasharray={circumference}
        strokeDashoffset={offset}
        transform={`rotate(-90 ${size / 2} ${size / 2})`}
      />
    </svg>
  );
}

export function AiContextPopover({
  preview,
  loading,
  liveContext,
  attachPage,
  attachSelection,
  permissionAllowed,
  contextWindow,
  reportedUsage,
  onToggleAttachPage,
  onToggleAttachSelection,
  onClearSelection,
  onRefresh,
  onNewSession,
  onOpenPermissions,
  onClose,
}: Props) {
  const t = useLanguage();
  const isEn = t('zh', 'en') === 'en';

  const effectiveAllowed = preview ? preview.allowed && permissionAllowed : permissionAllowed;
  const effectiveWindow = Math.max(1, contextWindow || preview?.contextWindow || 200_000);
  const usage = preview?.reportedUsage ?? reportedUsage ?? null;

  const pageTokens = effectiveAllowed && attachPage ? (preview?.pageTokens ?? 0) : 0;
  const selectionTokens = effectiveAllowed && attachSelection ? (preview?.selectionTokens ?? 0) : 0;
  const historyTokens = preview?.historyTokens ?? 0;
  const estimatedTotal = historyTokens + pageTokens + selectionTokens;
  const estimatedPct = Math.min(100, (estimatedTotal / effectiveWindow) * 100);
  const estimatedPctFormatted = formatContextPercent(estimatedPct);
  const estimatedTone = estimatedPct >= 88 ? 'is-danger' : estimatedPct >= 70 ? 'is-warn' : 'is-normal';

  // Compute Last-Turn reported usage strictly against its OWN reported contextWindow (never borrow next-turn window!).
  const lastTurnWindow = usage && Number.isFinite(usage.contextWindow) && usage.contextWindow > 0
    ? usage.contextWindow
    : 0;
  const lastTurnPct = usage && lastTurnWindow > 0
    ? Math.min(100, (usage.totalTokens / lastTurnWindow) * 100)
    : null;
  const lastTurnReadout = usage
    ? (lastTurnWindow > 0 && lastTurnPct !== null
      ? `${formatTokenCount(usage.totalTokens)} / ${formatContextWindow(lastTurnWindow)} · ${formatContextPercent(lastTurnPct)}`
      : `${formatTokenCount(usage.totalTokens)} / —`)
    : '';

  // Header ring reflects exclusively Next-Turn Estimated Context (matching the bottom composer pill 100%).
  const ringPct = estimatedPct;

  const toSegmentWidth = (tok: number) => {
    if (tok <= 0) return 0;
    const raw = (tok / effectiveWindow) * 100;
    return Math.min(100, Math.max(1.2, raw));
  };

  const historyWidth = toSegmentWidth(historyTokens);
  const pageWidth = toSegmentWidth(pageTokens);
  const selectionWidth = toSegmentWidth(selectionTokens);
  const sumWidth = historyWidth + pageWidth + selectionWidth;
  const scale = sumWidth > 100 ? 100 / sumWidth : 1;

  const sectionLabel = sectionDisplayName(liveContext.section, isEn);
  const rawPageTitle = (preview?.pageTitle || liveContext.itemTitle || '').trim();
  const pageHeaderLabel = rawPageTitle && rawPageTitle !== sectionLabel
    ? `${sectionLabel} · ${rawPageTitle}`
    : sectionLabel;
  const selectionText = preview?.selectionPreview || liveContext.selectedText;
  const selectionChars = preview?.selectionChars ?? countCodePoints(liveContext.selectedText);

  return (
    <div
      className="ax-ai-popover ax-ai-up-popover ax-ai-context-popover"
      role="dialog"
      aria-label={t('上下文检视器', 'Context Inspector')}
    >
      {/* Header */}
      <div className="ax-ai-ctx-pop-head">
        <div className="ax-ai-ctx-pop-title">
          <ContextRing percent={ringPct} size={15} />
          <strong>{t('上下文检视器', 'Context Inspector')}</strong>
          <span className="ax-ai-ctx-source-tag">
            {t('实时估算', 'Estimated')}
          </span>
        </div>
        <div className="ax-ai-ctx-pop-head-actions">
          <button
            type="button"
            className={`ax-ai-ctx-icon-btn${loading ? ' is-spinning' : ''}`}
            title={t('刷新上下文预览', 'Refresh context preview')}
            aria-label={t('刷新上下文预览', 'Refresh context preview')}
            onClick={onRefresh}
          >
            <RefreshCw size={12.5} />
          </button>
          <button
            type="button"
            className="ax-ai-ctx-icon-btn"
            title={t('关闭', 'Close')}
            aria-label={t('关闭上下文检视器', 'Close Context Inspector')}
            onClick={onClose}
          >
            <X size={13} />
          </button>
        </div>
      </div>

      <div className="ax-ai-ctx-pop-body">
        {/* Section A — Context Window Usage */}
        <section className="ax-ai-ctx-section">
          <div className="ax-ai-ctx-section-head">
            <span className="ax-ai-ctx-section-label">
              {t('本次发送估算（历史 + 附带上下文）', 'Next-Turn Estimated Context')}
            </span>
            <span className={`ax-ai-ctx-meter-readout ${estimatedTone}`}>
              {formatTokenCount(estimatedTotal)} / {formatContextWindow(effectiveWindow)} · {estimatedPctFormatted}
            </span>
          </div>

          <div
            className="ax-ai-ctx-bar-track"
            role="meter"
            aria-label={t('上下文使用比例', 'Context usage meter')}
            aria-valuemin={0}
            aria-valuemax={effectiveWindow}
            aria-valuenow={estimatedTotal}
          >
            {historyTokens > 0 && (
              <div
                className="ax-ai-ctx-bar-seg is-history"
                style={{ width: `${historyWidth * scale}%` }}
                title={`${t('历史窗口', 'History Window')}: ${formatTokenCount(historyTokens)}`}
              />
            )}
            {pageTokens > 0 && (
              <div
                className="ax-ai-ctx-bar-seg is-page"
                style={{ width: `${pageWidth * scale}%` }}
                title={`${t('当前页面', 'Current Page')}: ${formatTokenCount(pageTokens)}`}
              />
            )}
            {selectionTokens > 0 && (
              <div
                className="ax-ai-ctx-bar-seg is-selection"
                style={{ width: `${selectionWidth * scale}%` }}
                title={`${t('选中文本', 'Selection')}: ${formatTokenCount(selectionTokens)}`}
              />
            )}
          </div>

          <div className="ax-ai-ctx-legend">
            <span className="ax-ai-ctx-legend-item">
              <i className="is-history" />
              {t('历史窗口', 'History')} ({preview?.historyMessages ?? 0}): <b>{formatTokenCount(historyTokens)}</b>
            </span>
            <span className="ax-ai-ctx-legend-item">
              <i className="is-page" />
              {t('页面', 'Page')}: <b>{formatTokenCount(pageTokens)}</b>
            </span>
            <span className="ax-ai-ctx-legend-item">
              <i className="is-selection" />
              {t('选区', 'Selection')}: <b>{formatTokenCount(selectionTokens)}</b>
            </span>
          </div>

          {usage && usage.totalTokens > 0 && (
            <div className="ax-ai-ctx-reported-box">
              <div className="ax-ai-ctx-reported-head">
                <span className="ax-ai-ctx-reported-label">
                  {usage.estimated
                    ? t('上轮估算用量', 'Last Turn Estimated')
                    : t('上轮 CLI 实测总量', 'Last Turn CLI Reported')}
                  {!usage.estimated && (
                    <span className="ax-ai-ctx-source-tag is-reported">{t('实测', 'Reported')}</span>
                  )}
                </span>
                <strong>{lastTurnReadout}</strong>
              </div>
              <div className="ax-ai-ctx-reported-grid">
                <span>{t('输入', 'In')} <b>{formatTokenCount(usage.inputTokens)}</b></span>
                <span>{t('输出', 'Out')} <b>{formatTokenCount(usage.outputTokens)}</b></span>
                {usage.cacheReadTokens > 0 && (
                  <span>{t('缓存命中', 'Cache R')} <b>{formatTokenCount(usage.cacheReadTokens)}</b></span>
                )}
                {usage.cacheWriteTokens > 0 && (
                  <span>{t('缓存写入', 'Cache W')} <b>{formatTokenCount(usage.cacheWriteTokens)}</b></span>
                )}
              </div>
            </div>
          )}

          <div className="ax-ai-ctx-usage-actions">
            <button
              type="button"
              className="ax-ai-ctx-clear-session-btn"
              onClick={() => {
                onNewSession();
                onClose();
              }}
            >
              <Plus size={12} />
              <span>{t('新建会话 (清空上下文)', 'New Session (Clear Context)')}</span>
            </button>
          </div>
        </section>

        {/* Section B — Current Page Snapshot Preview */}
        <section className="ax-ai-ctx-section">
          <div className="ax-ai-ctx-section-head">
            <div className="ax-ai-ctx-item-title">
              <KindIcon kind={preview?.pageKind || liveContext.itemKind} />
              <span>{pageHeaderLabel}</span>
            </div>
            {effectiveAllowed && liveContext.itemId && (
              <label className="ax-ai-ctx-toggle">
                <input
                  type="checkbox"
                  checked={attachPage}
                  onChange={(event) => onToggleAttachPage(event.target.checked)}
                />
                <span>{attachPage ? t('已附带', 'Included') : t('已排除', 'Excluded')}</span>
              </label>
            )}
          </div>

          {!effectiveAllowed ? (
            <div className="ax-ai-ctx-blocked-card" role="status">
              <div className="ax-ai-ctx-blocked-head">
                <Lock size={13.5} />
                <strong>{t('当前页面受权限策略拦截', 'Blocked by Permission Policy')}</strong>
              </div>
              <p>
                {preview?.blockedReason || t(
                  '当前生效的权限方案禁止该 AI 读取此页面内容，发送消息时不会携带此页正文或选区。',
                  'Your active permission profile blocks this AI from reading this page. Neither page content nor selection will be sent.',
                )}
              </p>
              <button
                type="button"
                className="ax-ai-ctx-perm-action"
                onClick={() => {
                  onClose();
                  onOpenPermissions();
                }}
              >
                <Shield size={12} />
                <span>{t('调整权限策略…', 'Manage Permissions…')}</span>
              </button>
            </div>
          ) : !liveContext.itemId ? (
            <div className="ax-ai-ctx-empty-note">
              {t('当前未打开具体页面，仅发送对话消息与历史记录。', 'No active page open — only chat messages will be sent.')}
            </div>
          ) : !attachPage ? (
            <div className="ax-ai-ctx-empty-note">
              {t('已取消附带当前页面正文。勾选上方开关即可重新包含此页上下文。', 'Current page excluded. Toggle above to include it in your next prompt.')}
            </div>
          ) : (
            <>
              <div className="ax-ai-ctx-stats-row">
                <span>
                  {t(
                    `${(preview?.pageChars ?? 0).toLocaleString()} 字 · ~${formatTokenCount(preview?.pageTokens ?? 0)} tokens`,
                    `${(preview?.pageChars ?? 0).toLocaleString()} chars · ~${formatTokenCount(preview?.pageTokens ?? 0)} tokens`,
                  )}
                </span>
              </div>
              <pre className="ax-ai-ctx-preview-box">
                {loading && !preview?.pageContentPreview
                  ? t('正在加载当前页面快照…', 'Loading live page snapshot…')
                  : (preview?.pageContentPreview || t('（当前页面暂无正文内容）', '(Current page has no body content yet)'))}
              </pre>
            </>
          )}
        </section>

        {/* Section C — Selected Text Preview */}
        <section className="ax-ai-ctx-section">
          <div className="ax-ai-ctx-section-head">
            <div className="ax-ai-ctx-item-title">
              <TextSelect size={12.5} />
              <span>{t('选中文本片段', 'Selected Text')}</span>
            </div>
            {effectiveAllowed && liveContext.selectedText && (
              <div className="ax-ai-ctx-sel-controls">
                <label className="ax-ai-ctx-toggle">
                  <input
                    type="checkbox"
                    checked={attachSelection}
                    onChange={(event) => onToggleAttachSelection(event.target.checked)}
                  />
                  <span>{attachSelection ? t('已附带', 'Included') : t('已排除', 'Excluded')}</span>
                </label>
                <button
                  type="button"
                  className="ax-ai-ctx-link-clear"
                  onClick={onClearSelection}
                >
                  {t('清除', 'Clear')}
                </button>
              </div>
            )}
          </div>

          {!effectiveAllowed && liveContext.selectedText ? (
            <div className="ax-ai-ctx-empty-note">
              {t('由于当前页面受权限保护，选中文本同样已被拦截。', 'Selection is also withheld because this page is restricted.')}
            </div>
          ) : !liveContext.selectedText ? (
            <div className="ax-ai-ctx-empty-note">
              {t('在左侧编辑器中划选任意文本即可作为精准上下文附带。', 'Highlight any text in the workspace editor to attach it here.')}
            </div>
          ) : !attachSelection ? (
            <div className="ax-ai-ctx-empty-note">
              {(() => {
                const capturedChars = countCodePoints(liveContext.selectedText);
                const capturedTok = formatTokenCount(estimateTextTokens(liveContext.selectedText));
                return t(
                  `已捕获 ${capturedChars} 字选区（约 ~${capturedTok} tokens，当前已暂停附带，本轮计入 0 tokens）。`,
                  `Captured ${capturedChars} chars (~${capturedTok} tokens; currently excluded, 0 tokens counted this turn).`,
                );
              })()}
            </div>
          ) : (
            <>
              <div className="ax-ai-ctx-stats-row">
                <span>
                  {t(
                    `${selectionChars.toLocaleString()} 字 · ~${formatTokenCount(preview?.selectionTokens ?? 0)} tokens`,
                    `${selectionChars.toLocaleString()} chars · ~${formatTokenCount(preview?.selectionTokens ?? 0)} tokens`,
                  )}
                </span>
              </div>
              <pre className="ax-ai-ctx-preview-box is-selection">
                {selectionText}
              </pre>
            </>
          )}
        </section>
      </div>
    </div>
  );
}
