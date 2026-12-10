import { ChevronsUpDown, Copy, Maximize, Minus, Pencil, Plus, Scan, Search, SquarePlus, Trash2, createLucideIcon } from 'lucide-react';
import { PadMenu, PadMenuDivider, PadMenuItem } from './PadMenu';
import type { DrawioMethod, PadPage, Translate } from './types';
import './pad-view-controls.css';

interface PadViewControlsProps {
  zoom: number;
  pages: PadPage[];
  pageId: string;
  disabled: boolean;
  t: Translate;
  run: (method: DrawioMethod, args?: unknown[]) => void;
  onRenamePage: (page: PadPage) => void;
  onDeletePage: (page: PadPage) => void;
}

const pageNames = new Map<string, [string, string]>([
  ['architecture', ['系统架构', 'Architecture']], ['overview', ['总览', 'Overview']],
  ['backend', ['后端', 'Backend']], ['frontend', ['前端', 'Frontend']],
  ['pipeline', ['管线', 'Pipeline']], ['flowchart', ['流程图', 'Flowchart']],
]);
const zoomLevels = [50, 75, 100, 125, 150, 200];

const PageStack = createLucideIcon('PadPageStack', [
  ['rect', { x: '4', y: '8', width: '16', height: '14', rx: '2.3', key: 'front' }],
  ['path', { d: 'M6 5h12M8 2h8', key: 'stack' }],
]);

/** Localize the standard Draw.io names at display time. Rename still edits the stored name. */
function pageLabel(raw: string, t: Translate): string {
  const name = raw.trim();
  if (!name) return t('第 1 页', 'Page 1');
  const preset = pageNames.get(name.toLowerCase());
  if (preset) return t(...preset);
  const match = /^(?:[Pp]age[\s-]+(\d+)|第\s*(\d+)\s*页)$/.exec(name);
  if (!match) return raw;
  const index = match[1] ?? match[2];
  return t(`第 ${index} 页`, `Page ${index}`);
}

export function PadViewControls({ zoom, pages, pageId, disabled, t, run, onRenamePage, onDeletePage }: PadViewControlsProps) {
  const current = pages.find((page) => page.id === pageId);
  const label = pageLabel(current?.name ?? '', t);
  const isMac = /Mac|iPhone|iPad/.test(navigator.platform);
  const primary = isMac ? '⌘' : 'Ctrl+';
  const fitShortcut = isMac ? '⇧⌘H' : 'Ctrl+Shift+H';
  const fit = () => run('performCommand', ['fitWindow']);

  return <div className="pad-view-controls" role="group" aria-label={t('画布页面与缩放', 'Canvas pages and zoom')} data-multiple={pages.length > 1}>
    <PadMenu className="pad-page-switcher" title={t(`切换或管理画布页面 · ${label}`, `Switch or manage pages · ${label}`)}
      label={<><PageStack size={13}/><span className="pad-current-page">{label}</span><ChevronsUpDown size={11} strokeWidth={2.4}/></>}
      disabled={disabled} width={230} maxHeight={360}>
      {(close) => <>
        {pages.length > 0 && <>
          <div className="pad-menu-section">{t(`画布页面 (${pages.length})`, `Canvas Pages (${pages.length})`)}</div>
          {pages.map((page) => <PadMenuItem key={page.id} checked={page.id === pageId}
            onClick={() => { close(); run('selectPageById', [page.id]); }}>{pageLabel(page.name, t)}</PadMenuItem>)}
          <PadMenuDivider/>
        </>}
        <PadMenuItem icon={<SquarePlus size={14}/>} onClick={() => { close(); run('insertNewPage'); }}>{t('新建页面', 'New Page')}</PadMenuItem>
        <PadMenuItem icon={<Copy size={14}/>} disabled={!current} onClick={() => { close(); run('duplicateCurrentPage'); }}>{t('复制当前页', 'Duplicate Page')}</PadMenuItem>
        <PadMenuItem icon={<Pencil size={14}/>} disabled={!current} onClick={() => { close(); if (current) onRenamePage(current); }}>{t('重命名当前页…', 'Rename Page…')}</PadMenuItem>
        {pages.length > 1 && <>
          <PadMenuDivider/>
          <PadMenuItem icon={<Trash2 size={14}/>} danger disabled={!current} onClick={() => { close(); if (current) onDeletePage(current); }}>{t('删除当前页', 'Delete Page')}</PadMenuItem>
        </>}
      </>}
    </PadMenu>
    <span className="pad-page-divider" aria-hidden="true"/>
    <button type="button" className="pad-zoom-step" disabled={disabled} title={`${t('缩小画布', 'Zoom Out')} (${primary}-)`}
      aria-label={t('缩小画布', 'Zoom Out')} onClick={() => run('performCommand', ['zoomOut'])}><Minus size={13} strokeWidth={2.7}/></button>
    <PadMenu className="pad-zoom-value" title={t('调整缩放比例或适应屏幕', 'Zoom level & fit to screen')} label={`${zoom}%`} width={218} maxHeight={340} disabled={disabled}>
      {(close) => <>
        {zoomLevels.map((value) => <PadMenuItem key={value} checked={value === zoom}
          onClick={() => { close(); run('setZoomScale', [value / 100]); }}>{value}%</PadMenuItem>)}
        <PadMenuDivider/>
        <PadMenuItem icon={<Maximize size={14}/>} shortcut={fitShortcut} onClick={() => { close(); fit(); }}>{t('适应窗口大小', 'Fit to Window')}</PadMenuItem>
        <PadMenuItem icon={<Search size={14}/>} shortcut={`${primary}0`} onClick={() => { close(); run('performCommand', ['resetZoom']); }}>{t('重置为 100%', 'Reset to 100%')}</PadMenuItem>
      </>}
    </PadMenu>
    <button type="button" className="pad-zoom-step" disabled={disabled} title={`${t('放大画布', 'Zoom In')} (${primary}+)`}
      aria-label={t('放大画布', 'Zoom In')} onClick={() => run('performCommand', ['zoomIn'])}><Plus size={13} strokeWidth={2.7}/></button>
    <button type="button" className="pad-zoom-fit" disabled={disabled} title={`${t('适应窗口全览', 'Fit Canvas to Window')} (${fitShortcut})`}
      aria-label={t('适应窗口全览', 'Fit Canvas to Window')} onClick={fit}><Scan size={14}/></button>
  </div>;
}
