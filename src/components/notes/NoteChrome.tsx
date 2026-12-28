import { useMemo, useState } from 'react';
import { Network, ChevronLeft, Folder, Maximize2, Minimize2, Minus, Plus, Undo2, UnlockKeyhole, Workflow, X } from 'lucide-react';
import { ArrowTriangleBranchSymbol } from '../sidebar/ui';
import { request, shortcutLabel } from '../../api';
import { dispatchWorkspaceCommand, nodeFlowDisplayLabel, useWorkspaceStore, withWorkspaceWriteBarrier } from '../../store';
import type { NodeFlowOrigin } from '../../store';
import { documentCounts, readingMinutes } from '../common/documentMetrics';
import { formatForDisplay } from '../common/formulaDisplay';
import { dateValue, items, message } from '../common/models';
import type { NoteRecord } from '../common/models';
import { useLanguage } from '../common/useLanguage';
import { FloatingPanel } from '../editor/FloatingPanel';
import { useResource } from '../common/useResource';
import type { MapBindingRef, OpenEntity, PadCellRef, PadElement, PairedPad } from '../../types/cross-links';
import type { DrawioSummary } from '../../types/drawio';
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
  const title = formatForDisplay(nodeFlowDisplayLabel(origin)) || t('节点流图', 'Node Flow');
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
      onClick={() => invokeCommand('view.back', onError)}>
      <ChevronLeft size={11} /><span>{t(`上一篇：${previousTitle}`, `Previous: ${previousTitle}`)}</span>
    </button>}
    <button type="button" className="ax-note-flow-dismiss" aria-label={t('隐藏返回栏', 'Dismiss return bar')}
      title={t('隐藏返回栏', 'Dismiss return bar')} onClick={() => useWorkspaceStore.getState().dismissNodeFlowReturn()}><X size={11} /></button>
  </div>;
}

export function MapLinkButton({ bindings, onOpen, sidebar }: {
  bindings: MapBindingRef[]; onOpen: OpenEntity; sidebar?: boolean;
}) {
  const t = useLanguage();
  const [anchor, setAnchor] = useState<DOMRect | null>(null);
  const label = t('在导图中查看', 'Open in Map');
  const open = (ref: MapBindingRef) => {
    setAnchor(null);
    onOpen(ref.mapId, 'map', ref.nodeId);
  };
  const multi = bindings.length > 1;
  return <span className="ax-map-links" onPointerDown={e => e.stopPropagation()} onKeyDown={e => e.stopPropagation()}>
    <button type="button" className={'ax-xview-chip' + (sidebar ? ' ax-sidebar-map-link' : '')}
      title={label} aria-label={label} aria-haspopup={multi ? 'dialog' : undefined} aria-expanded={multi ? !!anchor : undefined}
      onClick={e => {
        e.stopPropagation();
        if (!multi) open(bindings[0]);
        else setAnchor(anchor ? null : e.currentTarget.getBoundingClientRect());
      }}>
      <Network size={13} />{!sidebar && <span>{multi ? t('导图', 'Maps') : formatForDisplay(bindings[0].mapTitle) || t('导图', 'Map')}</span>}{multi && bindings.length}
    </button>
    {anchor && <FloatingPanel anchor={anchor} label={label} className="ax-link-picker" onClose={() => setAnchor(null)}>
      {bindings.map(ref => <button type="button" key={ref.mapId + ':' + ref.nodeId} onClick={() => open(ref)}>
        <Network size={14} /><span>{formatForDisplay(ref.mapTitle)} → {formatForDisplay(ref.nodeLabel) || ref.nodeId}</span></button>)}
    </FloatingPanel>}
  </span>;
}

export interface PadPickerTarget { noteId: string; anchor: DOMRect; element?: PadElement }

export function PadLinkPicker({ target, note, pairedPad, onChanged, onClose, onOpen }: {
  target: PadPickerTarget; note: NoteRecord; pairedPad: PairedPad | null;
  onChanged: () => void; onClose: () => void; onOpen: OpenEntity;
}) {
  const t = useLanguage();
  const [newPair, setNewPair] = useState<string>();
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState('');
  const diagramId = newPair ?? pairedPad?.id;
  const pads = useResource<(DrawioSummary & { pairedNoteId?: string | null })[]>('canvas.list', {}, 0, !diagramId);
  const cells = useResource<PadCellRef[]>('canvas.cells.list', { diagramId }, 0, !!diagramId);
  const { element } = target;
  const label = diagramId ? t('绑定画板节点', 'Bind to Pad Node') : t('配对画板', 'Pair Pad');
  const run = async (action: () => Promise<void>) => {
    setBusy(true);
    setFailure('');
    try { await withWorkspaceWriteBarrier(action); onChanged(); }
    catch (error) { setFailure(message(error)); }
    finally { setBusy(false); }
  };
  const pair = (existing?: DrawioSummary) => run(async () => {
    const pad = existing ?? await request<DrawioSummary>('canvas.create', {
      title: note.title || t('新画板', 'New Pad'), folderId: note.folderId, padKind: 'drawio',
      autoBindNewNodes: false, syncEdgesToNoteLinks: false,
    });
    await request('canvas.pair.set', { diagramId: pad.id, noteId: note.id, expectedUpdatedAt: pad.updatedAt });
    if (element) setNewPair(pad.id);
    else onClose();
  });
  const bind = (cell: PadCellRef) => run(async () => {
    await request('canvas.elementBinding.set', {
      diagramId, noteId: note.id, pageId: cell.pageId, cellId: cell.cellId, cellLabel: cell.label,
      subDiagramId: cell.subDiagramId, ...element,
    });
    onClose();
  });
  const resource = diagramId ? cells : pads;
  return <FloatingPanel anchor={target.anchor} className="ax-link-picker" label={label} onClose={onClose}>
    <strong>{label}</strong>
    {resource.loading && <small>{t('正在读取…', 'Loading…')}</small>}
    {(failure || resource.error) && <span role="alert">{failure || resource.error}</span>}
    {!diagramId ? <>
      <button type="button" disabled={busy} onClick={() => void pair()}><Plus size={14} />{t('新建并配对画板', 'New Paired Pad')}</button>
      {pads.data?.filter(p => p.padKind !== 'code').map(p => {
        const taken = !!p.pairedNoteId && p.pairedNoteId.toUpperCase() !== note.id.toUpperCase();
        return <button key={p.id} type="button" disabled={busy || taken} onClick={() => void pair(p)}>
          <Workflow size={14} /><span>{formatForDisplay(p.title) || t('无标题画板', 'Untitled Pad')}</span>{taken && <small>{t('已配对', 'Paired')}</small>}
        </button>;
      })}
    </> : <>
      {cells.data?.map(cell => {
        const occupied = !!cell.boundElementId;
        const boundLabel = occupied && formatForDisplay(cell.boundElementLabel?.trim() ?? '');
        return <button key={JSON.stringify([cell.pageId, cell.cellId])} type="button" disabled={busy || occupied}
          title={boundLabel || undefined} onClick={() => void bind(cell)}>
          {cell.subDiagramId ? <b>{cell.subDiagramType || t('图表', 'Diagram')}</b> : <Workflow size={14} />}
          <span>{formatForDisplay(cell.subDiagramTitle || cell.label) || cell.cellId}</span>
          <small>{occupied ? t('已绑定', 'Bound') + (boundLabel ? ' · ' + boundLabel : '') : formatForDisplay(cell.pageName)}</small>
        </button>;
      })}
      {cells.data?.length === 0 && <button type="button" onClick={() => { onClose(); onOpen(diagramId, 'drawio'); }}>
        {t('暂无节点，打开画板添加', 'No nodes yet. Open Pad to add one')}
      </button>}
    </>}
  </FloatingPanel>;
}

export function NoteTimestamp({ note, zoomScale, onError, folder, bindings, pairedPad, onPair, onOpen }: ChromeProps & {
  folder?: string; bindings?: MapBindingRef[] | null; pairedPad?: PairedPad | null;
  onPair?: (anchor: DOMRect) => void; onOpen: OpenEntity;
}) {
  const t = useLanguage();
  const focus = useWorkspaceStore((state) => state.focusMode);
  const [timestamp, setTimestamp] = useState<'initial' | 'created' | 'edited'>('initial');
  const created = timestamp === 'created';
  const date = dateValue(created ? note.createdAt : note.updatedAt);
  const locale = t('zh-CN', 'en-US');
  const formatter = useMemo(() => new Intl.DateTimeFormat(locale, { dateStyle: 'medium', timeStyle: 'short' }), [locale]);
  const formatted = date ? formatter.format(date) : '';
  const padTitle = formatForDisplay(pairedPad?.title ?? '') || t('画板', 'Pad');
  return <div className="ax-note-date" style={{ fontSize: 12 * Math.max(.85, Math.min(1.25, zoomScale)) }}>
    <button type="button" title={t('切换创建时间与编辑时间', 'Toggle created / edited timestamp')}
      onClick={() => setTimestamp(created ? 'edited' : 'created')}>
      <span key={timestamp} data-changed={timestamp !== 'initial' || undefined}>{created ? t('创建于 ', 'Created ') : t('编辑于 ', 'Edited ')}{formatted}</span>
    </button>
    {focus && folder && <span className="ax-note-folder"><Folder size={12} />{formatForDisplay(folder)}</span>}
    {note.isLocked && note.isUnlocked && <span className="ax-note-unlocked"><UnlockKeyhole size={12} />{t('已解锁', 'Unlocked')}
      <button type="button" onClick={() => invokeCommand('file.closeLocked', onError)}>{t('立即锁定', 'Lock Now')}</button>
    </span>}
    <div className="ax-note-linkage">
      {!!bindings?.length && <MapLinkButton bindings={bindings} onOpen={onOpen} />}
      {pairedPad ? <button type="button" className="ax-xview-chip" title={padTitle}
        onClick={() => onOpen(pairedPad.id, 'drawio')}><Workflow size={13} /><span>{padTitle}</span></button>
        : onPair && <button type="button" className="ax-pair-pad" onClick={e => onPair(e.currentTarget.getBoundingClientRect())}>
          <Plus size={13} />{t('配对画板', 'Pair Pad')}</button>}
    </div>
  </div>;
}

interface StripProps extends ChromeProps {
  saveState: string;
  onSelectTag: (tag: string) => void;
}

export function NoteStatsStrip({ note, zoomScale, saveState, onSelectTag, onError }: StripProps) {
  const t = useLanguage();
  const focus = useWorkspaceStore((state) => state.focusMode);
  const zoom = Math.round(zoomScale * 100);
  const { wordCount, characterCount } = useMemo(() => documentCounts(note.document), [note.document]);
  const count = items(note.backlinks).length, outgoing = items(note.outgoingLinks).length;
  const backlinks = t('笔记反链 ', 'Backlinks ') + count;
  const toggleFocus = focus ? t('退出专注', 'Exit Focus') : t('专注', 'Focus');
  const command = (id: string) => invokeCommand(id, onError);
  return <footer className="ax-note-status">
    <div className="ax-note-stats">
      <span>{wordCount}{t(' 词', wordCount === 1 ? ' word' : ' words')}</span>
      <span className="ax-stats-characters">· {characterCount}{t(' 字符', characterCount === 1 ? ' char' : ' chars')}</span>
      {wordCount >= 30 && <span className="ax-stats-minutes">· {t('约 ', '~')}{readingMinutes(wordCount)}{t(' 分钟', ' min read')}</span>}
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
        disabled={note.isDeleted} title={t('笔记反链与关联内容', 'Backlinks & Related Items') + ' (' + shortcutLabel('I', { alt: true }) + ')'}
        onClick={() => {
          const state = useWorkspaceStore.getState();
          if (!state.inspectorVisible) state.setInspectorVisible(true);
        }}>
        <ArrowTriangleBranchSymbol size={12} /><span className="ax-stats-wide">{backlinks}</span>
        <span className="ax-stats-short">{count}</span>
        {outgoing > 0 && <span className="ax-stats-outgoing">· {outgoing}{t(' 条出链', ' out')}</span>}
      </button>
      <button type="button" aria-label={toggleFocus} className="ax-stats-focus" aria-pressed={focus} onClick={() => command('view.focus')}
        title={t('切换专注模式', 'Toggle Focus Mode') + ' (' + shortcutLabel('D', { alt: true }) + ')'}>
        {focus ? <Minimize2 size={11} strokeWidth={2} style={{ transform: 'rotate(90deg)' }} aria-hidden="true" /> : <Maximize2 size={11} strokeWidth={2} style={{ transform: 'rotate(90deg)' }} aria-hidden="true" />}<span>{toggleFocus}</span>
      </button>
    </div>
  </footer>;
}
