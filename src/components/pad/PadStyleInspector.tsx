import type { CSSProperties } from 'react';
import {
  AlignHorizontalDistributeCenter, AlignHorizontalJustifyCenter, AlignHorizontalJustifyEnd, AlignHorizontalJustifyStart,
  AlignVerticalDistributeCenter, AlignVerticalJustifyCenter, AlignVerticalJustifyEnd, AlignVerticalJustifyStart,
  Brush, BringToFront, CopyPlus, Copy, CornerDownRight, FileText, GitBranch, Group, Layers, Link2, Minus, MoveUpRight, SendToBack, Sigma, Slash, Ungroup,
  SlidersHorizontal, Spline, Square, SquareArrowDown, SquareArrowRight,
} from 'lucide-react';
import type { LucideIcon } from 'lucide-react';
import { formatForDisplay } from '../common/formulaDisplay';
import { isPrivateNote } from './types';
import type { DrawioMethod, PadNoteSummary, PadSelection, Translate } from './types';
import './padStyleInspector.css';

export interface PadStyleInspectorProps {
  selection: PadSelection;
  t: Translate;
  run: (method: DrawioMethod, args?: unknown[]) => void;
  disabled?: boolean;
  note?: PadNoteSummary | null;
  detached?: boolean;
  onDismiss: () => void;
  onOpenNote: () => void;
  onBindNote: () => void;
  onNewNote: () => void;
  onProjectNote: () => void;
  onExpandOutline: () => void;
}

// DrawioCanvasWebView.swift 68–91: preserve native curated values and display names.
const semanticPresets = [
  { id: 'paper', zh: '纯白', en: 'Paper', fill: '#FFFFFF', stroke: '#CBD5E1', font: '#1E293B' },
  { id: 'ocean', zh: '晴蓝', en: 'Ocean', fill: '#EFF6FF', stroke: '#2563EB', font: '#1E3A8A' },
  { id: 'iris', zh: '鸢紫', en: 'Iris', fill: '#F5F3FF', stroke: '#7C3AED', font: '#4C1D95' },
  { id: 'emerald', zh: '翠绿', en: 'Emerald', fill: '#ECFDF5', stroke: '#059669', font: '#064E3B' },
  { id: 'amber', zh: '琥珀', en: 'Amber', fill: '#FFFBEB', stroke: '#D97706', font: '#78350F' },
  { id: 'coral', zh: '绯红', en: 'Coral', fill: '#FFF1F2', stroke: '#E11D48', font: '#881337' },
  { id: 'teal', zh: '青碧', en: 'Teal', fill: '#F0FDFA', stroke: '#0D9488', font: '#134E4A' },
  { id: 'slate', zh: '石墨', en: 'Slate', fill: '#F1F5F9', stroke: '#475569', font: '#0F172A' },
] as const;

const strokeWeights = [
  { width: 1.2, zh: '细', en: 'Thin' },
  { width: 1.8, zh: '标准', en: 'Med' },
  { width: 2.8, zh: '粗', en: 'Bold' },
] as const;

const arrangeActions = [
  ['group', Group, '组合', 'Group'],
  ['ungroup', Ungroup, '取消组合', 'Ungroup'],
  ['removeFromGroup', MoveUpRight, '移出容器', 'Remove from Container'],
  ['toFront', BringToFront, '置于顶层', 'Bring to Front'],
  ['toBack', SendToBack, '置于底层', 'Send to Back'],
  ['duplicate', Copy, '创建副本', 'Duplicate'],
  ['layers', Layers, '图层', 'Layers'],
] as const;

const routingOptions = [
  { value: 'orthogonal', zh: '正交折线', en: 'Orthogonal', icon: CornerDownRight },
  { value: 'curved', zh: '平滑曲线', en: 'Curved', icon: Spline },
  { value: 'straight', zh: '直线', en: 'Straight', icon: MoveUpRight },
] as const;

const alignments: ReadonlyArray<{value: string; zh: string; en: string; icon: LucideIcon}> = [
  { value: 'left', zh: '左对齐', en: 'Align Left', icon: AlignHorizontalJustifyStart },
  { value: 'center', zh: '水平居中', en: 'Align Center', icon: AlignHorizontalJustifyCenter },
  { value: 'right', zh: '右对齐', en: 'Align Right', icon: AlignHorizontalJustifyEnd },
  { value: 'top', zh: '顶对齐', en: 'Align Top', icon: AlignVerticalJustifyStart },
  { value: 'middle', zh: '垂直居中', en: 'Align Middle', icon: AlignVerticalJustifyCenter },
  { value: 'bottom', zh: '底对齐', en: 'Align Bottom', icon: AlignVerticalJustifyEnd },
  { value: 'distributeH', zh: '水平等距分布', en: 'Distribute Horizontally', icon: AlignHorizontalDistributeCenter },
  { value: 'distributeV', zh: '垂直等距分布', en: 'Distribute Vertically', icon: AlignVerticalDistributeCenter },
];

type SwatchStyle = CSSProperties & { '--pad-style-fill': string; '--pad-style-stroke': string };

function selectionTitle(selection: PadSelection, note: PadNoteSummary | null, t: Translate): string {
  if (selection.selectionCount === 0) return t('画布排版与样式', 'Canvas Style & Layout');
  if (selection.selectionCount > 1) return t(`已选中 ${selection.selectionCount} 个元素`, `${selection.selectionCount} Selected`);
  if (selection.isEdge) return t('已选中连线', 'Selected Connector');
  if (note && isPrivateNote(note)) return note.isDeleted ? t('已删除笔记', 'Deleted Note') : t('已锁定笔记', 'Locked Note');
  return selection.plainTitle.trim() || t('已选中形状', 'Selected Shape');
}

/** Content only: the caller owns the anchored, screen-constrained popover and focus. */
export function PadStyleInspector({
  selection, t, run, disabled = false, note, detached = false, onDismiss,
  onOpenNote, onBindNote, onNewNote, onProjectNote, onExpandOutline,
}: PadStyleInspectorProps) {
  const hasSelection = selection.selectionCount > 0;
  const canStyle = hasSelection && !disabled;
  const weight = strokeWeights.reduce((a, b) =>
    Math.abs(a.width - selection.strokeWidth) <= Math.abs(b.width - selection.strokeWidth) ? a : b);
  const canRoute = selection.isEdge && canStyle;
  const canAlign = selection.selectionCount >= 2 && !disabled;
  const selectedNote = note && selection.noteId && note.id.trim().toUpperCase() === selection.noteId.trim().toUpperCase() ? note : null;
  const boundNote = selectedNote && !selectedNote.isDeleted ? selectedNote : null;
  const title = selectionTitle(selection, selectedNote, t);
  const noteTitle = boundNote
    ? isPrivateNote(boundNote) ? t('已锁定笔记', 'Locked Note')
      : formatForDisplay(boundNote.title).trim() || (detached ? t('Pad 独立笔记', 'Pad Note') : t('无标题笔记', 'Untitled Note'))
    : '';
  const HeadingIcon = hasSelection ? SlidersHorizontal : Brush;
  const DashedIcon = selection.isDashed ? Slash : Minus;
  const dismissAfter = (action: () => void) => { if (disabled) return; action(); onDismiss(); };
  const alignmentButton = (item: typeof alignments[number]) => {
    const Icon = item.icon;
    const label = t(item.zh, item.en);
    return <button key={item.value} type="button" className="pad-style-align-button" title={label} aria-label={label} disabled={!canAlign} onClick={() => run('alignOrDistributeSelection', [item.value])}><Icon size={12.5} aria-hidden="true"/></button>;
  };

  return <section className="pad-style-inspector" aria-label={t('画布排版与样式', 'Canvas Style & Layout')}>
    <header className="pad-style-heading">
      <HeadingIcon size={12.5} aria-hidden="true"/><strong title={title}>{title}</strong>
      {!hasSelection && <span>{t('请先选中图形以应用样式', 'Select a shape to style')}</span>}
    </header>

    <section className="pad-style-section pad-style-palette-section" data-disabled={!canStyle}>
      <h3>{t('精选语义配色', 'Semantic Palettes')}</h3>
      <div className="pad-style-palettes" role="group" aria-label={t('精选语义配色', 'Semantic Palettes')}>
        {semanticPresets.map((preset) => {
          const selected = hasSelection && selection.strokeColor.toLowerCase() === preset.stroke.toLowerCase();
          const swatchStyle: SwatchStyle = { '--pad-style-fill': preset.fill, '--pad-style-stroke': preset.stroke };
          const name = t(preset.zh, preset.en);
          return <button key={preset.id} type="button" className="pad-style-swatch" style={swatchStyle} aria-pressed={selected} title={name} disabled={!canStyle} onClick={() => run('applyStylePreset', [{ fillColor: preset.fill, strokeColor: preset.stroke, fontColor: preset.font }])}>
            <span className="pad-style-swatch-circle" aria-hidden="true"/><span>{name}</span>
          </button>;
        })}
      </div>
    </section>

    <hr/>
    <section className="pad-style-section pad-style-stroke-section" data-disabled={!canStyle}>
      <h3>{t('线条与形态', 'Stroke & Shape')}</h3>
      <div className="pad-style-stroke-row">
        <div className="pad-style-weights" role="group" aria-label={t('线条粗细', 'Stroke weight')}>
          {strokeWeights.map((item) => <button key={item.width} type="button" className="pad-style-weight" disabled={!canStyle} aria-pressed={canStyle && weight === item} onClick={() => run('updateSelectionStyle', [{ strokeWidth: item.width }])}>{t(item.zh, item.en)}</button>)}
        </div>
        <span className="pad-style-spacer"/>
        <button type="button" className="pad-style-toggle" disabled={!canStyle} aria-pressed={selection.isDashed} onClick={() => run('updateSelectionStyle', [{ isDashed: !selection.isDashed }])}><DashedIcon size={10.5} aria-hidden="true"/><span>{selection.isDashed ? t('虚线', 'Dashed') : t('实线', 'Solid')}</span></button>
        <button type="button" className="pad-style-toggle" disabled={!canStyle} aria-pressed={selection.isRounded} onClick={() => run('updateSelectionStyle', [{ isRounded: !selection.isRounded }])}><Square size={10.5} aria-hidden="true"/><span>{t('圆角', 'Rounded')}</span></button>
      </div>
      <div className="pad-style-routing" data-disabled={!canRoute} role="group" aria-label={t('连线路由', 'Connector routing')}>
        {routingOptions.map((item) => {
          const Icon = item.icon;
          return <button key={item.value} type="button" className="pad-style-route" disabled={!canRoute} aria-pressed={canRoute && selection.edgeRouting === item.value} onClick={() => run('updateSelectionStyle', [{ edgeRouting: item.value }])}><Icon size={11} aria-hidden="true"/><span>{t(item.zh, item.en)}</span></button>;
        })}
      </div>
    </section>

    <hr/>
    <section className="pad-style-section pad-style-layout-section">
      <h3>{t('组合与层级', 'Group & Arrange')}</h3>
      <div className="pad-style-align-row" role="group" aria-label={t('组合与层级', 'Group & Arrange')}>
        {arrangeActions.map(([command, Icon, zh, en]) => <button key={command} type="button" className="pad-style-align-button"
          title={t(zh, en)} aria-label={t(zh, en)} disabled={disabled || !selection.arrange.includes(command)}
          onClick={() => dismissAfter(() => run('performCommand', [command]))}><Icon size={14} aria-hidden="true"/></button>)}
      </div>
      <h3>{t('对齐分布与自动排版', 'Align & Auto-Layout')}</h3>
      <div className="pad-style-align-row" data-disabled={!canAlign} role="group" aria-label={t('对齐与分布', 'Align and distribute')}>
        {alignments.slice(0, 6).map(alignmentButton)}<span className="pad-style-spacer"/>{alignments.slice(6).map(alignmentButton)}
      </div>
      <div className="pad-style-layout-row">
        <button type="button" className="pad-style-action pad-style-layout" disabled={disabled} onClick={() => dismissAfter(() => run('runAutoLayout', ['LR']))}><SquareArrowRight size={12} aria-hidden="true"/><span>{t('横向自动排版 (LR)', 'Auto-Layout (LR)')}</span></button>
        <button type="button" className="pad-style-action pad-style-layout" disabled={disabled} onClick={() => dismissAfter(() => run('runAutoLayout', ['TB']))}><SquareArrowDown size={12} aria-hidden="true"/><span>{t('纵向自动排版 (TB)', 'Auto-Layout (TB)')}</span></button>
      </div>
    </section>

    {hasSelection && selection.isVertex && !selection.aexusLinkTarget && <><hr/><section className="pad-style-section pad-style-note-section">
      <h3>{t('形状关联笔记', 'Bound Note')}</h3>
      {boundNote ? <>
        <div className={`pad-style-bound-note${detached ? ' is-detached' : ''}`}>
          <FileText size={12} aria-hidden="true"/><strong title={noteTitle}>{noteTitle}</strong>
          <button type="button" disabled={disabled} onClick={() => dismissAfter(onOpenNote)}>{t('打开笔记', 'Open')}</button>
        </div>
        <div className="pad-style-note-actions">
          <button type="button" className="pad-style-action" disabled={disabled} onClick={() => dismissAfter(onProjectNote)}><Sigma size={11} aria-hidden="true"/><span>{t('投射公式/摘要', 'Project Spec')}</span></button>
          {!detached && selection.cellId && <button type="button" className="pad-style-action" disabled={disabled} onClick={() => dismissAfter(onExpandOutline)}><GitBranch size={11} aria-hidden="true"/><span>{t('展开大纲子节点', 'Expand Outline')}</span></button>}
        </div>
      </> : <div className="pad-style-note-actions is-unbound">
        <button type="button" className="pad-style-action" disabled={disabled} onClick={() => dismissAfter(onNewNote)}><CopyPlus size={11} aria-hidden="true"/><span>{t('新建到 Notes', 'New in Notes')}</span></button>
        <button type="button" className="pad-style-action" disabled={disabled} onClick={() => dismissAfter(onBindNote)}><Link2 size={11} aria-hidden="true"/><span>{t('绑定已有笔记…', 'Bind Note…')}</span></button>
      </div>}
    </section></>}
  </section>;
}
