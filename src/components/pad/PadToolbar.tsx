import { useId, useLayoutEffect, useRef, useState } from 'react';
import { AppWindow, Circle, CircleEllipsis, CopyPlus, Database, Diamond, MousePointer2, RectangleHorizontal, Type, createLucideIcon } from 'lucide-react';
import type { LucideIcon } from 'lucide-react';
import { CurvedConnectorSymbol, HandRaisedSymbol, PaintbrushPointedSymbol } from '../sidebar/ui';
import { PadMenu, PadMenuDivider, PadMenuItem } from './PadMenu';
import { PadStencil } from './PadStencil';
import { PadStyleInspector } from './PadStyleInspector';
import { PadViewControls } from './PadViewControls';
import type { DrawioMethod, PadNoteSummary, PadPage, PadSelection, PadShape, PadTool, Translate } from './types';

const CapsuleSymbol = createLucideIcon('CapsuleSymbol', [
  ['rect', { x: '2.5', y: '6', width: '19', height: '12', rx: '6', key: 'capsule' }],
]);

function SquareOnCircleSymbol({ size = 14.5, strokeWidth = 1.75 }: { size?: number; strokeWidth?: number }) {
  const maskId = useId();
  return <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={strokeWidth} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <defs>
      <mask id={maskId}>
        <rect x="0" y="0" width="24" height="24" fill="white" />
        <rect x="8.2" y="8.2" width="14.1" height="14.1" rx="3.1" fill="black" />
      </mask>
    </defs>
    <circle cx="9.5" cy="9.5" r="6" mask={`url(#${maskId})`} />
    <rect x="9.5" y="9.5" width="11.5" height="11.5" rx="2.2" />
  </svg>;
}

const TemplateStackSymbol = createLucideIcon('TemplateStackSymbol', [
  ['path', { d: 'M7 3.5h10M5 6.8h14', key: 'stack' }],
  ['rect', { x: '3.5', y: '10', width: '17', height: '10.8', rx: '2.2', key: 'card' }],
  ['path', { d: 'M12 12.6l.65 1.9 1.9.65-1.9.65-.65 1.9-.65-1.9-1.9-.65 1.9-.65Z', fill: 'currentColor', strokeWidth: '0.6', key: 'sparkle' }],
]);

const shapes: Array<{kind: PadShape; icon: LucideIcon; zh: string; en: string}> = [
  { kind: 'roundedCard', icon: RectangleHorizontal, zh: '圆角卡片', en: 'Rounded Card' },
  { kind: 'pill', icon: CapsuleSymbol, zh: '胶囊', en: 'Pill' },
  { kind: 'diamond', icon: Diamond, zh: '菱形', en: 'Decision' },
  { kind: 'circle', icon: Circle, zh: '圆形', en: 'Circle' },
  { kind: 'database', icon: Database, zh: '数据库', en: 'Database' },
  { kind: 'text', icon: Type, zh: '文本', en: 'Text' },
  { kind: 'container', icon: AppWindow, zh: '容器', en: 'Container' },
];

interface Props {
  tool: PadTool;
  advancedShapesOpen: boolean;
  walkthrough: boolean;
  zoom: number;
  selection: PadSelection;
  pages: PadPage[];
  pageId: string;
  disabled: boolean;
  t: Translate;
  run: (method: DrawioMethod, args?: unknown[]) => void;
  onTemplates: () => void;
  onRenamePage: (page: PadPage) => void;
  onDeletePage: (page: PadPage) => void;
  note?: PadNoteSummary;
  detached?: boolean;
  onOpenNote: () => void;
  onBindNote: () => void;
  onNewNote: () => void;
  onProjectNote: () => void;
  onExpandOutline: () => void;
}

// Match the Swift dock thresholds against the actual canvas pane.
function dockTier(available: number) {
  available -= 240; // Reserve the page and zoom controls, including their margins.
  if (available >= 960) return 'labels';
  if (available >= 820) return 'icons';
  if (available >= 700) return 'compact';
  return available >= 460 ? 'narrow' : 'minimal';
}

export function PadToolbar(props: Props) {
  const { tool, zoom, selection, pages, pageId, disabled, t, run, onTemplates, onRenamePage, onDeletePage,
    note, detached, onOpenNote, onBindNote, onNewNote, onProjectNote, onExpandOutline, advancedShapesOpen, walkthrough } = props;
  const dock = useRef<HTMLDivElement>(null);
  const [tier, setTier] = useState(() => dockTier(0));
  const [panel, setPanel] = useState<'stencil' | 'style' | null>(null);
  useLayoutEffect(() => {
    const element = dock.current;
    if (!element) return;
    const measure = () => setTier(dockTier(element.clientWidth));
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(element);
    return () => observer.disconnect();
  }, []);

  const minimal = tier === 'minimal', labels = tier === 'labels';
  const visibleCount = minimal || tier === 'narrow' ? 0 : tier === 'compact' ? 4 : shapes.length;
  const insert = (kind: PadShape | 'smartEdge') => run('insertQuickShape', [kind, {}]);
  const connector = selection.selectionCount >= 2
    ? t('一键正交连线选中的多个节点', 'Connect Selected Shapes')
    : t('智能连线模式 (C — 依次点击两个形状即可连线)', 'Smart Connect Mode (C — Click Two Shapes)');
  const stencil = (close: () => void) => <PadStencil t={t} run={run} advancedShapesOpen={advancedShapesOpen} onDismiss={close}/>;
  const style = (close: () => void) => <PadStyleInspector selection={selection} t={t} run={run} disabled={disabled} note={note} detached={detached} onDismiss={close}
    onOpenNote={onOpenNote} onBindNote={onBindNote} onNewNote={onNewNote} onProjectNote={onProjectNote} onExpandOutline={onExpandOutline}/>;
  const libraryTitle = t('图形库', 'Shapes'), styleTitle = t('样式排版', 'Style'), templateTitle = t('模板', 'Templates');
  return <div ref={dock} className="pad-canvas-controls">
    {!walkthrough && <div className="pad-floating-tools" data-tier={tier} role="toolbar" aria-label={t('画布工具', 'Canvas tools')}>
      <div className="pad-dock-modes" data-tool={tool}>
        <button type="button" className={tool === 'select' ? 'is-active' : ''} aria-pressed={tool === 'select'} disabled={disabled} title={t('选择与移动工具 (V)', 'Select & Move Tool (V)')} aria-label={t('选择', 'Select')} onClick={() => run('setToolMode', ['select'])}><MousePointer2 size={14} strokeWidth={1.8} fill={tool === 'select' ? 'currentColor' : 'none'}/></button>
        <button type="button" className={tool === 'pan' ? 'is-active' : ''} aria-pressed={tool === 'pan'} disabled={disabled} title={t('抓手平移画布 (H / 按住空格 Space)', 'Hand Pan Tool (H / Hold Space)')} aria-label={t('平移', 'Pan')} onClick={() => run('setToolMode', ['pan'])}><HandRaisedSymbol size={15} strokeWidth={tool === 'pan' ? 1.75 : 1.55}/></button>
      </div>
      {!minimal && <span className="pad-tool-divider"/>}
      <div className="pad-primary-shapes">
        {shapes.slice(0, visibleCount).map(shape => <button type="button" key={shape.kind} disabled={disabled} title={t(shape.zh, shape.en)}
          aria-label={t(shape.zh, shape.en)} onClick={() => insert(shape.kind)}>
          {shape.kind === 'text' ? 'Aa' : <shape.icon size={15} strokeWidth={1.7}/>}
        </button>)}
        {visibleCount < shapes.length && <PadMenu title={t('插入形状', 'Insert shape')} label={<CopyPlus size={14.5} strokeWidth={1.7}/>} width={230} className="pad-shapes-menu" disabled={disabled}>{close => <>
          {shapes.slice(visibleCount).map(shape => <PadMenuItem key={shape.kind} icon={<shape.icon size={14.5} strokeWidth={1.7}/>} onClick={() => { close(); insert(shape.kind); }}>{t(shape.zh, shape.en)}</PadMenuItem>)}
          {!visibleCount && <><PadMenuDivider/><PadMenuItem icon={<CurvedConnectorSymbol size={15} strokeWidth={1.55}/>} checked={tool === 'connect'} onClick={() => { close(); insert('smartEdge'); }}>{t('智能正交连线', 'Smart Connector')}</PadMenuItem></>}
        </>}</PadMenu>}
        {visibleCount > 0 && <button type="button" className={tool === 'connect' ? 'is-active' : ''} aria-pressed={tool === 'connect'}
          disabled={disabled} title={connector} aria-label={t('连接', 'Connect')} onClick={() => insert('smartEdge')}><CurvedConnectorSymbol size={15} strokeWidth={tool === 'connect' ? 1.75 : 1.55}/></button>}
      </div>
      {minimal ? <PadMenu title={t('图形库、样式与模板', 'Shapes, Style & Templates')} className="pad-dock-overflow" label={<CircleEllipsis size={14.5} strokeWidth={1.7}/>}
        width={panel === 'stencil' ? 334 : panel === 'style' ? 364 : 200} mode={panel ? 'popover' : 'menu'} onPresent={() => setPanel(null)} disabled={disabled}>
        {close => panel === 'stencil' ? stencil(close) : panel === 'style' ? style(close) : <>
          <PadMenuItem icon={<SquareOnCircleSymbol size={14.5} strokeWidth={1.75}/>} checked={advancedShapesOpen} onClick={() => setPanel('stencil')}>{libraryTitle}</PadMenuItem>
          <PadMenuItem icon={<PaintbrushPointedSymbol size={14.5} strokeWidth={1.55}/>} onClick={() => setPanel('style')}>{styleTitle}</PadMenuItem>
          <PadMenuItem icon={<TemplateStackSymbol size={14.5} strokeWidth={1.75}/>} onClick={() => { close(); onTemplates(); }}>{templateTitle}</PadMenuItem>
        </>}
      </PadMenu> : <>
        <span className="pad-tool-divider"/>
        <div className="pad-dock-pills">
          <PadMenu title={libraryTitle} label={<><SquareOnCircleSymbol size={labels ? 13.5 : 14.5} strokeWidth={1.75}/>{labels && libraryTitle}{advancedShapesOpen && <span className="pad-dock-dot"/>}</>}
            className={advancedShapesOpen ? 'is-active' : ''} width={334} mode="popover" disabled={disabled}>{stencil}</PadMenu>
          <PadMenu title={styleTitle} label={<><PaintbrushPointedSymbol size={labels ? 13.5 : 14.5} strokeWidth={1.55}/>{labels && styleTitle}{selection.selectionCount > 0 && <span className="pad-dock-dot"/>}</>} width={364} mode="popover" disabled={disabled}>{style}</PadMenu>
          <button type="button" title={templateTitle} aria-label={templateTitle} disabled={disabled} onClick={onTemplates}><TemplateStackSymbol size={labels ? 13.5 : 14.5} strokeWidth={1.75}/>{labels && templateTitle}</button>
        </div>
      </>}
    </div>}
    <PadViewControls zoom={zoom} pages={pages} pageId={pageId} disabled={disabled} t={t} run={run} onRenamePage={onRenamePage} onDeletePage={onDeletePage}/>
  </div>;
}
