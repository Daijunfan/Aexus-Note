import { useEffect, useRef, useState } from 'react';
import { formatForDisplay } from '../common/formulaDisplay';
import { registerWorkspaceFlush } from '../../store';
import { FileText, Link2, Workflow, Flame, Grid2X2, PanelRight, Pencil, Play, Plus, Redo2, Undo2, Upload } from 'lucide-react';
import { EllipsisSymbol } from '../sidebar/ui';
import { PadMenu, PadMenuDivider, PadMenuItem } from './PadMenu';
import type { PadController, PadState } from './PadController';
import { isPadUnavailable } from './types';
import type { DrawioMethod, Translate } from './types';

interface Props {
  controller: PadController;
  state: PadState;
  t: Translate;
  shortcut: string;
  noteVisible: boolean;
  heatmap: boolean;
  walkthrough: boolean;
  onRename: () => void;
  onCreate: () => void;
  onImport: () => void;
  onPair: () => void;
  onOpenNote: (id: string) => void;
  onPlace: () => void;
  onNote: () => void;
  onHeatmap: () => void;
  onWalkthrough: () => void;
  onSynthesize: () => void;
  run: (method: DrawioMethod, args?: unknown[]) => void;
}

export function PadHeader({ controller, state, t, shortcut, noteVisible, heatmap, walkthrough, onRename, onCreate, onImport, onPair, onOpenNote, onPlace, onNote, onHeatmap, onWalkthrough, onSynthesize, run }: Props) {
  const diagram = state.diagram;
  const pairedId = diagram?.pairedNoteId?.trim();
  const pairedTitle = formatForDisplay(diagram?.pairedNoteTitle || t('配对笔记', 'Paired Note'));
  const unavailable = isPadUnavailable(diagram) || state.privacyPending;
  const disabled = unavailable || !state.visualReady || state.loading;
  const [renaming, setRenaming] = useState(false);
  const [titleDraft, setTitleDraft] = useState('');
  const draft = useRef({ active: false, title: '', id: '' });
  const pendingRename = useRef<Promise<void> | null>(null);
  const commitRename = (): Promise<void> => {
    if (pendingRename.current) return pendingRename.current;
    const value = draft.current;
    if (!value.active) return Promise.resolve();
    const operation = (async () => {
      while (draft.current === value && value.active) {
        if (value.id !== controller.getSnapshot().diagram?.id) throw new Error(t('画板已切换，请重新打开后重命名。', 'The Pad changed. Reopen it before renaming.'));
        const title = value.title.trim();
        if (!title) {
          const fallback = controller.getSnapshot().diagram?.title ?? '';
          value.title = fallback;
          value.active = false;
          setTitleDraft(fallback);
          setRenaming(false);
          return;
        }
        if (title !== controller.getSnapshot().diagram?.title) await controller.update({ title });
        if (draft.current !== value || !value.active) return;
        if (value.title.trim() === title) { value.active = false; setRenaming(false); }
      }
    })();
    const pending: Promise<void> = operation.finally(() => { if (pendingRename.current === pending) pendingRename.current = null; });
    pendingRename.current = pending;
    return pending;
  };
  const commitRef = useRef(commitRename); commitRef.current = commitRename;
  useEffect(() => {
    const unregister = registerWorkspaceFlush(() => {
      if (!pendingRename.current && !draft.current.active) return;
      return commitRef.current();
    }, { priority: 100 });
    const replaced = () => { draft.current.active = false; pendingRename.current = null; setRenaming(false); setTitleDraft(''); };
    window.addEventListener('aexus:store-replaced', replaced);
    return () => { unregister(); window.removeEventListener('aexus:store-replaced', replaced); draft.current.active = false; };
  }, []);
  useEffect(() => {
    if (draft.current.active && draft.current.id !== (diagram?.id ?? '')) {
      draft.current.active = false;
      setRenaming(false);
    }
  }, [diagram?.id]);
  const startRename = () => { if (!diagram || unavailable) return; draft.current = { active: true, title: diagram.title, id: diagram.id }; setTitleDraft(diagram.title); setRenaming(true); };
  const displayTitle = formatForDisplay(diagram?.title || '');
  return <header className="pad-workspace-header">
    {renaming ? <input className="pad-header-title-input" autoFocus aria-label={t('画板名称', 'Pad title')} value={titleDraft} onFocus={(event) => event.target.select()}
      onChange={(event) => { draft.current.title = event.target.value; setTitleDraft(event.target.value); }}
      onBlur={() => { void commitRename().catch(controller.report); }}
      onKeyDown={(event) => { event.stopPropagation(); if (event.nativeEvent.isComposing || event.keyCode === 229) return; if (event.key === 'Enter') { event.preventDefault(); void commitRename().catch(controller.report); } else if (event.key === 'Escape') { event.preventDefault(); draft.current.active = false; setRenaming(false); } }}/>
      : <h2 title={displayTitle || undefined} onDoubleClick={startRename}>{displayTitle || t('画板', 'Pad')}</h2>}
    {diagram && !unavailable && <div className="pad-pair-control">
      {pairedId ? <>
        <button type="button" className="ax-xview-chip" title={pairedTitle}
          onClick={() => onOpenNote(pairedId)}><FileText size={13}/><span>{pairedTitle}</span></button>
        <button type="button" className="pad-icon-button" onClick={onPair} title={t('更换或解除配对', 'Change or remove pairing')}><Link2 size={14}/></button>
      </> : <button type="button" className="pad-header-action" onClick={onPair}><Plus size={13}/>{t('配对笔记', 'Pair Note…')}</button>}
    </div>}
    {state.saving && <span className="pad-saving" role="status">{t('保存中…', 'Saving…')}</span>}
    <div className="pad-header-spacer"/>
    <button type="button" className="pad-header-action" disabled={disabled || !diagram || diagram.padKind === 'code' || walkthrough} onClick={onPlace}
      title={t('插入子图节点', 'Place Sub-Page Mini-Node')}><Workflow size={14}/>{t('子图节点', 'Sub-Diagram')}</button>
    <button type="button" className={`pad-icon-button ${noteVisible ? 'is-active' : ''}`} disabled={!diagram || unavailable || diagram.padKind === 'code'} title={t('笔记分屏', 'Split Note Pane')} aria-label={t('笔记分屏', 'Split Note Pane')} aria-pressed={noteVisible} onClick={onNote}><PanelRight size={14} strokeWidth={1.75}/></button>
    <PadMenu title={t('更多画板操作', 'More Pad Actions')} label={<EllipsisSymbol size={14.5}/>}>{(close) => <>
      <PadMenuItem icon={<Plus size={14}/>} onClick={() => { close(); onCreate(); }}>{t('新建画板', 'New Pad')}</PadMenuItem>
      <PadMenuItem icon={<Upload size={14}/>} onClick={() => { close(); onImport(); }}>{t('导入画板…', 'Import Pad…')}</PadMenuItem>
      <PadMenuItem icon={<Pencil size={14}/>} disabled={!diagram || unavailable} onClick={() => { close(); onRename(); }}>{t('重命名…', 'Rename…')}</PadMenuItem>
      <PadMenuDivider/>
      <PadMenuItem icon={<Undo2 size={14}/>} shortcut={`${shortcut}Z`} disabled={disabled} onClick={() => { close(); run('performCommand', ['undo']); }}>{t('撤销', 'Undo')}</PadMenuItem>
      <PadMenuItem icon={<Redo2 size={14}/>} shortcut={shortcut === '⌘' ? '⇧⌘Z' : 'Ctrl+Shift+Z'} disabled={disabled} onClick={() => { close(); run('performCommand', ['redo']); }}>{t('重做', 'Redo')}</PadMenuItem>
      <PadMenuDivider/>
      <PadMenuItem icon={<Flame size={14}/>} checked={heatmap} disabled={disabled} onClick={() => { close(); onHeatmap(); }}>{heatmap ? t('隐藏节点状态', 'Hide Node Status') : t('显示节点状态', 'Show Node Status')}</PadMenuItem>
      <PadMenuItem icon={<Play size={14}/>} checked={walkthrough} disabled={disabled} onClick={() => { close(); onWalkthrough(); }}>{walkthrough ? t('退出演示', 'Exit Walkthrough') : t('演示流程', 'Start Walkthrough')}</PadMenuItem>
      <PadMenuItem icon={<Grid2X2 size={14}/>} checked={state.showGrid} disabled={disabled} onClick={() => { close(); run('setGridPreferences', [!state.showGrid, 10]); }}>{state.showGrid ? t('隐藏网格', 'Hide Grid') : t('显示网格', 'Show Grid')}</PadMenuItem>
      <PadMenuDivider/>
      <div className="pad-menu-section">{t('导出', 'Export')}</div>
      <PadMenuItem disabled={disabled} onClick={() => { close(); run('performCommand', ['exportDrawio']); }}>{t('画板 (.drawio)…', 'Pad (.drawio)…')}</PadMenuItem>
      <PadMenuItem disabled={disabled} onClick={() => { close(); run('performCommand', ['exportSvg']); }}>SVG…</PadMenuItem>
      <PadMenuItem disabled={disabled} onClick={() => { close(); run('performCommand', ['exportPdf']); }}>PDF…</PadMenuItem>
      <PadMenuItem disabled={disabled} onClick={() => { close(); run('exportRasterPng', [2, false]); }}>PNG…</PadMenuItem>
      <PadMenuItem disabled={disabled} onClick={() => { close(); onSynthesize(); }}>{t('生成综合笔记', 'Synthesize to Note')}</PadMenuItem>
    </>}</PadMenu>
  </header>;
}
