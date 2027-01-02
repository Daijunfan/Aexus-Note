import { useMemo, useState } from 'react';
import { Check, ChevronDown, Network, ChevronLeft, Folder, Maximize2, Minimize2, Minus, Plus, RefreshCw, Undo2, Unlink, UnlockKeyhole, Workflow, X } from 'lucide-react';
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

export interface PadPickerTarget { noteId: string; anchor: DOMRect; element?: PadElement; replacePair?: boolean }

async function unpairPadWithConfirmation(
  diagramId: string,
  t: (zh: string, en: string) => string,
): Promise<boolean> {
  try {
    await request('canvas.pair.set', { diagramId, noteId: null });
    return true;
  } catch (error) {
    const detail = message(error);
    const match = detail.match(/PAD_PAIR_HAS_BINDINGS:(\d+)/);
    if (!match) throw error;
    const count = Number(match[1]) || 0;
    const confirmed = window.confirm(t(
      `该配对画板包含 ${count} 处元素绑定。解除配对将一并清除这些绑定，是否继续？`,
      `This paired Pad has ${count} element binding(s). Unpairing will clear them. Continue?`,
    ));
    if (!confirmed) return false;
    await request('canvas.pair.set', { diagramId, noteId: null, clearBindings: true });
    return true;
  }
}

export function PadLinkPicker({ target, note, pairedPad, onChanged, onClose, onOpen }: {
  target: PadPickerTarget; note: NoteRecord; pairedPad: PairedPad | null;
  onChanged: () => void; onClose: () => void; onOpen: OpenEntity;
}) {
  const t = useLanguage();
  const [newPair, setNewPair] = useState<string>();
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState('');
  const diagramId = target.replacePair ? undefined : (newPair ?? pairedPad?.id);
  const pads = useResource<(DrawioSummary & { pairedNoteId?: string | null })[]>('canvas.list', {}, 0, !diagramId);
  const cells = useResource<PadCellRef[]>('canvas.cells.list', { diagramId }, 0, !!diagramId);
  const { element } = target;
  const label = diagramId
    ? t('绑定画板节点', 'Bind to Pad Node')
    : target.replacePair
      ? t('更换配对画板', 'Switch Paired Pad')
      : t('配对画板', 'Pair Pad');
  const run = async <R,>(action: () => Promise<R>): Promise<R | undefined> => {
    setBusy(true);
    setFailure('');
    try {
      const result = await withWorkspaceWriteBarrier(action);
      onChanged();
      return result;
    } catch (error) {
      setFailure(message(error));
      return undefined;
    } finally {
      setBusy(false);
    }
  };
  const pair = async (existing?: DrawioSummary) => {
    const isNew = !existing;
    const targetPadId = await run(async () => {
      // Unpair existing pad FIRST before creating any new pad so cancellation or error never leaves an orphan Pad.
      if (pairedPad && (!existing || pairedPad.id !== existing.id)) {
        const unpaired = await unpairPadWithConfirmation(pairedPad.id, t);
        if (!unpaired) return null;
      }
      const pad = existing ?? await request<DrawioSummary>('canvas.create', {
        title: note.title || t('新画板', 'New Pad'), folderId: note.folderId, padKind: 'drawio',
        autoBindNewNodes: false, syncEdgesToNoteLinks: false,
      });
      await request('canvas.pair.set', { diagramId: pad.id, noteId: note.id, expectedUpdatedAt: pad.updatedAt });
      return pad.id;
    });
    if (!targetPadId) return;
    if (element) {
      setNewPair(targetPadId);
    } else {
      onClose();
      // Navigate strictly OUTSIDE withWorkspaceWriteBarrier to avoid re-entrant barrier contention.
      if (isNew) onOpen(targetPadId, 'drawio');
    }
  };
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
      <button type="button" disabled={busy} onClick={() => void pair()}><Plus size={14} />{t('新建并配对画板（直达）', 'New Paired Pad & Open')}</button>
      {pads.data?.filter(p => p.padKind !== 'code').map(p => {
        const isCurrent = !!pairedPad && p.id.toUpperCase() === pairedPad.id.toUpperCase();
        const taken = !!p.pairedNoteId && p.pairedNoteId.toUpperCase() !== note.id.toUpperCase();
        return <button key={p.id} type="button" disabled={busy || taken || isCurrent} onClick={() => void pair(p)}>
          <Workflow size={14} /><span>{formatForDisplay(p.title) || t('无标题画板', 'Untitled Pad')}</span>
          {isCurrent ? <small>{t('当前配对', 'Current')}</small> : taken && <small>{t('已配对', 'Paired')}</small>}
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

interface TopologyMapSummaryItem {
  id: string;
  title: string;
  mapKind?: string;
  updatedAt?: number;
}

interface TopologyMapDoc {
  id: string;
  title: string;
  updatedAt: number;
  nodes?: Array<{
    id: string;
    code: string;
    title: string;
    x: number;
    y: number;
    colorHex: string | null;
    noteBinding: { kind: string; noteId?: string; mapNoteId?: string };
  }>;
  edges?: unknown[];
}

function nextNodePosition(nodes: ReadonlyArray<{ x: number; y: number }>): { x: number; y: number } {
  if (nodes.length === 0) return { x: 0, y: 0 };
  const maxX = Math.max(...nodes.map(n => (Number.isFinite(n.x) ? n.x : 0)));
  const avgY = nodes.reduce((sum, n) => sum + (Number.isFinite(n.y) ? n.y : 0), 0) / nodes.length;
  return { x: Math.round(maxX + 240), y: Math.round(avgY) };
}

function nextNodeCode(nodes: ReadonlyArray<{ code?: string }>): string {
  const used = new Set(nodes.map(n => (n.code ?? '').toLowerCase()));
  let index = Math.max(1, nodes.length + 1);
  while (used.has(`n${index}`)) index += 1;
  return `n${index}`;
}

export function MapAddPicker({ anchor, note, bindings, onChanged, onClose, onOpen }: {
  anchor: DOMRect;
  note: NoteRecord;
  bindings?: MapBindingRef[] | null;
  onChanged?: () => void;
  onClose: () => void;
  onOpen: OpenEntity;
}) {
  const t = useLanguage();
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState('');
  const maps = useResource<TopologyMapSummaryItem[]>('topology.list', {}, 0, true);
  const boundByMap = useMemo(() => {
    const map = new Map<string, MapBindingRef>();
    for (const ref of bindings ?? []) map.set(ref.mapId.toUpperCase(), ref);
    return map;
  }, [bindings]);
  const noteTitle = formatForDisplay(note.title).trim() || t('无标题笔记', 'Untitled Note');

  const run = async <R,>(action: () => Promise<R>): Promise<R | undefined> => {
    setBusy(true);
    setFailure('');
    try {
      const result = await withWorkspaceWriteBarrier(action);
      onChanged?.();
      return result;
    } catch (error) {
      setFailure(message(error));
      return undefined;
    } finally {
      setBusy(false);
    }
  };

  const addToNewMap = async () => {
    const createdTarget = await run(async () => {
      const nodeId = crypto.randomUUID().toUpperCase();
      const created = await request<TopologyMapDoc>('topology.create', {
        title: noteTitle,
        folderId: null,
        mapKind: 'topology',
        nodes: [{
          id: nodeId,
          code: 'n1',
          title: noteTitle,
          x: 0,
          y: 0,
          colorHex: null,
          noteBinding: { kind: 'linkedNote', noteId: note.id },
        }],
        edges: [],
      });
      return { mapId: created.id, nodeId };
    });
    if (!createdTarget) return;
    onClose();
    // Navigate strictly OUTSIDE withWorkspaceWriteBarrier; openEntity sets pendingMapFocus after navigation succeeds.
    onOpen(createdTarget.mapId, 'map', createdTarget.nodeId);
  };

  const addToExistingMap = (summary: TopologyMapSummaryItem) => {
    const existingBinding = boundByMap.get(summary.id.toUpperCase());
    if (existingBinding) {
      onClose();
      onOpen(existingBinding.mapId, 'map', existingBinding.nodeId);
      return;
    }
    void run(async () => {
      const doc = await request<TopologyMapDoc>('topology.get', { id: summary.id });
      const existingNodes = Array.isArray(doc.nodes) ? doc.nodes : [];
      const pos = nextNodePosition(existingNodes);
      const nodeId = crypto.randomUUID().toUpperCase();
      const newNode = {
        id: nodeId,
        code: nextNodeCode(existingNodes),
        title: noteTitle,
        x: pos.x,
        y: pos.y,
        colorHex: null,
        noteBinding: { kind: 'linkedNote', noteId: note.id },
      };
      await request('topology.update', {
        id: doc.id,
        nodes: [...existingNodes, newNode],
        expectedUpdatedAt: doc.updatedAt,
      });
      return { mapId: doc.id, nodeId };
    }).then((target) => {
      if (!target) return;
      onClose();
      onOpen(target.mapId, 'map', target.nodeId);
    });
  };

  const topologyMaps = (maps.data ?? []).filter(m => m.mapKind !== 'mindmap');
  const label = t('加入知识图谱', 'Add to Topology Map');
  return <FloatingPanel anchor={anchor} className="ax-link-picker" label={label} onClose={onClose}>
    <strong>{label}</strong>
    {maps.loading && <small>{t('正在读取图谱…', 'Loading maps…')}</small>}
    {(failure || maps.error) && <span role="alert">{failure || maps.error}</span>}
    <button type="button" disabled={busy} onClick={() => void addToNewMap()}>
      <Plus size={14} /><span>{t('新建图谱并添加此笔记', 'New Map with This Note')}</span>
    </button>
    {topologyMaps.map(item => {
      const bound = boundByMap.has(item.id.toUpperCase());
      return <button key={item.id} type="button" disabled={busy} onClick={() => addToExistingMap(item)}>
        {bound ? <Check size={14} /> : <Network size={14} />}
        <span>{formatForDisplay(item.title) || t('无标题图谱', 'Untitled Map')}</span>
        {bound && <small>{t('已加入 · 查看', 'Added · Open')}</small>}
      </button>;
    })}
  </FloatingPanel>;
}

export function NoteTimestamp({ note, zoomScale, onError, folder, bindings, pairedPad, onPair, onReplacePair, onChanged, onOpen }: ChromeProps & {
  folder?: string; bindings?: MapBindingRef[] | null; pairedPad?: PairedPad | null;
  onPair?: (anchor: DOMRect) => void; onReplacePair?: (anchor: DOMRect) => void; onChanged?: () => void; onOpen: OpenEntity;
}) {
  const t = useLanguage();
  const focus = useWorkspaceStore((state) => state.focusMode);
  const [timestamp, setTimestamp] = useState<'initial' | 'created' | 'edited'>('initial');
  const [padMenuAnchor, setPadMenuAnchor] = useState<DOMRect | null>(null);
  const [mapAddAnchor, setMapAddAnchor] = useState<DOMRect | null>(null);
  const [unpairing, setUnpairing] = useState(false);
  const created = timestamp === 'created';
  const date = dateValue(created ? note.createdAt : note.updatedAt);
  const locale = t('zh-CN', 'en-US');
  const formatter = useMemo(() => new Intl.DateTimeFormat(locale, { dateStyle: 'medium', timeStyle: 'short' }), [locale]);
  const formatted = date ? formatter.format(date) : '';
  const padTitle = formatForDisplay(pairedPad?.title ?? '') || t('画板', 'Pad');
  const hasMaps = !!bindings?.length;

  const handleUnpairPad = () => {
    if (!pairedPad || unpairing) return;
    setUnpairing(true);
    setPadMenuAnchor(null);
    void withWorkspaceWriteBarrier(async () => {
      const unpaired = await unpairPadWithConfirmation(pairedPad.id, t);
      if (unpaired) onChanged?.();
    }).catch((failure: unknown) => onError(message(failure)))
      .finally(() => setUnpairing(false));
  };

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
      {pairedPad ? <span className="ax-pad-split-chip">
        <button type="button" className="ax-xview-chip ax-pad-jump-chip" title={padTitle}
          onClick={() => onOpen(pairedPad.id, 'drawio')}><Workflow size={13} /><span>{padTitle}</span></button>
        {!note.isDeleted && <button type="button" className="ax-xview-chip ax-pad-menu-trigger"
          aria-label={t('配对画板操作', 'Paired Pad options')} title={t('更换或解除配对', 'Switch or unpair Pad')}
          aria-haspopup="dialog" aria-expanded={!!padMenuAnchor}
          onClick={e => setPadMenuAnchor(padMenuAnchor ? null : e.currentTarget.getBoundingClientRect())}>
          <ChevronDown size={11.5} />
        </button>}
        {padMenuAnchor && <FloatingPanel anchor={padMenuAnchor} className="ax-link-picker ax-pad-pair-menu" label={t('配对画板操作', 'Paired Pad options')} onClose={() => setPadMenuAnchor(null)}>
          <button type="button" onClick={() => { setPadMenuAnchor(null); onOpen(pairedPad.id, 'drawio'); }}>
            <Workflow size={14} /><span>{t('打开配对画板', 'Open Paired Pad')}</span>
          </button>
          {onReplacePair && <button type="button" onClick={() => { const a = padMenuAnchor; setPadMenuAnchor(null); onReplacePair(a); }}>
            <RefreshCw size={14} /><span>{t('更换配对画板…', 'Switch Paired Pad…')}</span>
          </button>}
          <button type="button" className="is-danger" disabled={unpairing} onClick={handleUnpairPad}>
            <Unlink size={14} /><span>{t('解除配对', 'Unpair Pad')}</span>
          </button>
        </FloatingPanel>}
      </span>
        : onPair && <button type="button" className="ax-pair-pad" onClick={e => onPair(e.currentTarget.getBoundingClientRect())}>
          <Plus size={13} /><span>{t('配对画板', 'Pair Pad')}</span></button>}
      {hasMaps && <MapLinkButton bindings={bindings} onOpen={onOpen} />}
      {!note.isDeleted && <button type="button" className={hasMaps ? 'ax-add-map-compact' : 'ax-pair-pad'}
        title={t('将当前笔记加入知识图谱', 'Add this note to a Topology Map')}
        aria-label={t('加入图谱', 'Add to Map')}
        aria-haspopup="dialog" aria-expanded={!!mapAddAnchor}
        onClick={e => setMapAddAnchor(mapAddAnchor ? null : e.currentTarget.getBoundingClientRect())}>
        <Plus size={13} />{!hasMaps && <span>{t('加入图谱', 'Add to Map')}</span>}
      </button>}
      {mapAddAnchor && <MapAddPicker anchor={mapAddAnchor} note={note} bindings={bindings} onChanged={onChanged} onClose={() => setMapAddAnchor(null)} onOpen={onOpen} />}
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
