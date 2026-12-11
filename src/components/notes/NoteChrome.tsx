import { useMemo, useState } from 'react';
import { ChevronLeft, Folder, Maximize2, Minimize2, Minus, Plus, Undo2, UnlockKeyhole, Workflow, X } from 'lucide-react';
import { ArrowTriangleBranchSymbol } from '../sidebar/ui';
import { shortcutLabel } from '../../api';
import { dispatchWorkspaceCommand, nodeFlowDisplayLabel, useWorkspaceStore, withWorkspaceWriteBarrier } from '../../store';
import type { NodeFlowOrigin } from '../../store';
import { documentCounts } from '../common/documentMetrics';
import { dateValue, message } from '../common/models';
import type { NoteRecord } from '../common/models';
import { useLanguage } from '../common/useLanguage';
import { useResource } from '../common/useResource';
import './note-chrome.css';

interface ChromeProps {
  note: NoteRecord;
  zoomScale: number;
  onError: (detail: string) => void;
}

function invokeCommand(id: string, onError: ChromeProps['onError']) {
  void dispatchWorkspaceCommand(id).catch((failure: unknown) => onError(message(failure)));
}

export function NodeFlowReturnBanner({ origin, previousTitle, onError }: { origin: NodeFlowOrigin; previousTitle?: string; onError: ChromeProps['onError'] }) {
  const t = useLanguage();
  const title = nodeFlowDisplayLabel(origin) || t('节点流图', 'Node Flow');
  const go = (action: () => void) => { void withWorkspaceWriteBarrier(action).catch((failure: unknown) => onError(message(failure))); };
  const shortcut = shortcutLabel('[');
  const label = t(`返回「节点流图 · ${title}」`, `Back to Node Flow · ${title}`);
  return <div className="ax-note-flow-return">
    <button type="button" className="ax-note-flow-origin" aria-label={label}
      title={t('返回来源节点流图并重新聚焦原形状', 'Return to origin Node Flow diagram and highlight shape') + ` (${shortcut})`}
      onClick={() => go(useWorkspaceStore.getState().returnToNodeFlowOrigin)}>
      <Undo2 size={12} /><Workflow size={12} /><span>{label}</span><kbd>{shortcut}</kbd>
    </button>
    {previousTitle && <button type="button" className="ax-note-flow-previous" title={t('返回上一篇浏览的笔记', 'Step back to previous note')}
      onClick={() => go(useWorkspaceStore.getState().navigateBack)}>
      <ChevronLeft size={11} /><span>{t(`上一篇：${previousTitle}`, `Previous: ${previousTitle}`)}</span>
    </button>}
    <button type="button" className="ax-note-flow-dismiss" aria-label={t('隐藏返回栏', 'Dismiss return bar')}
      title={t('隐藏返回栏', 'Dismiss return bar')} onClick={() => useWorkspaceStore.getState().dismissNodeFlowReturn()}><X size={11} /></button>
  </div>;
}

export function NoteTimestamp({ note, zoomScale, onError, folder }: ChromeProps & { folder?: string }) {
  const t = useLanguage();
  const focus = useWorkspaceStore((state) => state.focusMode);
  const [timestamp, setTimestamp] = useState<'initial' | 'created' | 'edited'>('initial');
  const created = timestamp === 'created';
  const date = dateValue(created ? note.createdAt : note.updatedAt);
  const formatted = date ? new Intl.DateTimeFormat(t('zh-CN', 'en-US'), { dateStyle: 'medium', timeStyle: 'short' }).format(date) : '';
  return <div className="ax-note-date" style={{ fontSize: 12 * Math.max(.85, Math.min(1.25, zoomScale)) }}>
    <button type="button" title={t('切换创建时间与编辑时间', 'Toggle created / edited timestamp')}
      onClick={() => setTimestamp(created ? 'edited' : 'created')}>
      <span key={timestamp} data-changed={timestamp !== 'initial' || undefined}>{created ? t('创建于 ', 'Created ') : t('编辑于 ', 'Edited ')}{formatted}</span>
    </button>
    {focus && folder && <span className="ax-note-folder"><Folder size={12} />{folder}</span>}
    {note.isLocked && note.isUnlocked && <span className="ax-note-unlocked"><UnlockKeyhole size={12} />{t('已解锁', 'Unlocked')}
      <button type="button" onClick={() => invokeCommand('file.closeLocked', onError)}>{t('立即锁定', 'Lock Now')}</button>
    </span>}
  </div>;
}

interface StripProps extends ChromeProps {
  revision: number;
  saveState: string;
  onSelectTag: (tag: string) => void;
}

export function NoteStatsStrip({ note, zoomScale, revision, saveState, onSelectTag, onError }: StripProps) {
  const t = useLanguage();
  const focus = useWorkspaceStore((state) => state.focusMode);
  const zoom = Math.round(zoomScale * 100);
  const { wordCount, characterCount } = useMemo(() => documentCounts(note.document), [note.document]);
  const incoming = useResource<unknown[]>('note.backlinks', { id: note.id }, revision);
  const outgoing = useResource<unknown[]>('note.links', { id: note.id }, revision);
  const count = incoming.data?.length;
  const backlinks = t('笔记反链 ', 'Backlinks ') + (count ?? '–');
  const linksError = incoming.error ?? outgoing.error;
  const toggleFocus = focus ? t('退出专注', 'Exit Focus') : t('专注', 'Focus');
  const command = (id: string) => invokeCommand(id, onError);
  return <footer className="ax-note-status">
    <div className="ax-note-stats">
      <span>{wordCount}{t(' 词', ' words')}</span>
      <span className="ax-stats-characters">· {characterCount}{t(' 字符', ' chars')}</span>
      {wordCount >= 30 && <span className="ax-stats-minutes">· {t('约 ', '~')}{Math.ceil(wordCount / 220)}{t(' 分钟', ' min read')}</span>}
    </div>
    {note.tags.length > 0 && <div className="ax-status-tags">{note.tags.slice(0, 4).map((tag) =>
      <button type="button" key={tag} onClick={() => onSelectTag(tag)}>#{tag}</button>)}</div>}
    <span className="ax-save-status" data-state={saveState} role="status">
      {saveState === 'saving' ? t('正在保存…', 'Saving…') : saveState === 'pending' ? t('待保存', 'Unsaved')
        : saveState === 'error' ? t('保存失败', 'Save failed') : t('已保存', 'Saved')}
    </span>
    <div className="ax-stats-actions">
      {zoom !== 100 && <div className="ax-note-zoom">
        <button type="button" aria-label={t('缩小', 'Zoom Out')} disabled={zoom <= 70} onClick={() => command('view.zoomOut')}><Minus size={10} strokeWidth={2.5} /></button>
        <button type="button" className="ax-note-zoom-pct" aria-label={t('重置缩放至 100%', 'Reset Zoom to 100%')} onClick={() => command('view.actualSize')}>{zoom}%</button>
        <button type="button" aria-label={t('放大', 'Zoom In')} disabled={zoom >= 200} onClick={() => command('view.zoomIn')}><Plus size={10} strokeWidth={2.5} /></button>
      </div>}
      <button type="button" className="ax-backlinks-button" data-active={!!count} aria-label={backlinks}
        disabled={note.isDeleted} title={linksError || t('笔记反链与关联内容', 'Backlinks & Related Items') + ' (' + shortcutLabel('I', { alt: true }) + ')'}
        onClick={() => {
          if (linksError) { incoming.reload(); outgoing.reload(); }
          const state = useWorkspaceStore.getState();
          if (!state.inspectorVisible) state.setInspectorVisible(true);
        }}>
        <ArrowTriangleBranchSymbol size={12} /><span className="ax-stats-wide">{backlinks}</span>
        <span className="ax-stats-short">{count ?? '–'}</span>
        {!!outgoing.data?.length && <span className="ax-stats-outgoing">· {outgoing.data.length}{t(' 条出链', ' out')}</span>}
      </button>
      <button type="button" aria-label={toggleFocus} className="ax-stats-focus" aria-pressed={focus} onClick={() => command('view.focus')}
        title={t('切换专注模式', 'Toggle Focus Mode') + ' (' + shortcutLabel('D', { alt: true }) + ')'}>
        {focus ? <Minimize2 size={11} strokeWidth={2} style={{ transform: 'rotate(90deg)' }} aria-hidden="true" /> : <Maximize2 size={11} strokeWidth={2} style={{ transform: 'rotate(90deg)' }} aria-hidden="true" />}<span>{toggleFocus}</span>
      </button>
    </div>
  </footer>;
}
