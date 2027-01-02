import { useLayoutEffect, useRef, useState } from 'react';
import type { CSSProperties } from 'react';
import { ArrowLeft, ArrowRight, Redo2, CircleEllipsis, CircleX, ListChecks, Plus, Search, SquarePen, Table2, Paperclip, Link, PenTool, Mic, Sigma, Minus, List, Columns3, Workflow, Undo2 } from 'lucide-react';
import { AexusAiCompositeIcon } from '../ai/AiBrandIcon';
import { SidebarLeftSymbol } from '../sidebar/ui';
import { IconButton } from '../common/IconButton';
import { Dropdown } from '../common/Dropdown';
import type { MenuItem } from '../common/Dropdown';
import { shortcutLabel } from '../../api';
import { isMac, modifierLabel } from '../common/models';
import { useLanguage } from '../common/useLanguage';
import { formatForDisplay } from '../common/formulaDisplay';
import type { EditorCommandName, FormatAnchor } from '../editor/types';
import type { WorkspaceSection } from '../../types';

interface Props {
  activeSection?: WorkspaceSection;
  sidebarVisible: boolean; inspectorVisible: boolean; aiSidebarOpen?: boolean; aiActiveEngineId?: string; canEdit: boolean; showEditorTools: boolean; canGoBack: boolean; canGoForward: boolean;
  onForward: () => void; onEditHistory: (id: 'edit.undo' | 'edit.redo') => void;
  onCompileToPad: () => void;
  showInspectorToggle?: boolean; showNewNote: boolean; zoomScale?: number; searchOpen?: boolean;
  searchQuery: string; searchCount: number; onClearSearch: () => void;
  nodeFlowLabel?: string;
  onSidebar: () => void; onInspector: () => void; onToggleAiSidebar?: () => void; onBack: () => void; onNew: () => void; onSearch: () => void;
  onEditorCommand: (command: EditorCommandName, value?: unknown) => void; moreItems: MenuItem[];
}
type SearchSize = 'full' | 'compact' | 'minimal';

export function Toolbar({
  activeSection = 'notes', sidebarVisible, inspectorVisible, aiSidebarOpen = false, aiActiveEngineId, canEdit, showEditorTools, canGoBack, canGoForward,
  onCompileToPad, showInspectorToggle = showEditorTools, showNewNote, zoomScale = 1, searchOpen = false, searchQuery, searchCount, onClearSearch, nodeFlowLabel,
  onSidebar, onInspector, onToggleAiSidebar, onBack, onForward, onEditHistory, onNew, onSearch, onEditorCommand, moreItems,
}: Props) {
  const t = useLanguage(), modifier = modifierLabel(), mac = isMac();
  const toolbar = useRef<HTMLElement>(null), navigation = useRef<HTMLDivElement>(null), actions = useRef<HTMLDivElement>(null);
  const scale = Math.min(1.12, Math.max(.95, Number.isFinite(zoomScale) ? zoomScale : 1));
  const [formatOpen, setFormatOpen] = useState(false);
  const [searchLayout, setSearchLayout] = useState({ size: 'full' as SearchSize, minWidth: 218, maxWidth: 268 });
  useLayoutEffect(() => {
    const root = toolbar.current, left = navigation.current, right = actions.current;
    if (!root || !left || !right) return;
    const measure = () => {
      const style = getComputedStyle(root);
      const padding = Number.parseFloat(style.paddingLeft) + Number.parseFloat(style.paddingRight);
      const gap = Number.parseFloat(style.columnGap) || 0;
      const leftInset = Number.parseFloat(style.paddingLeft) + left.offsetWidth;
      const rightInset = Number.parseFloat(style.paddingRight) + right.offsetWidth;
      const occupied = window.innerWidth <= 600 ? padding : 2 * Math.max(leftInset, rightInset) + gap * 2;
      const available = Math.max(0, root.clientWidth - occupied);
      const size: SearchSize = available >= Math.round(218 * scale) ? 'full'
        : available >= Math.round(146 * scale) ? 'compact' : 'minimal';
      const minimum = Math.round((size === 'full' ? 218 : size === 'compact' ? 146 : 84) * scale);
      const maximum = Math.round((size === 'full' ? 268 : size === 'compact' ? 184 : 132) * scale);
      const maxWidth = Math.min(maximum, Math.max(minimum, Math.floor(available)));
      setSearchLayout(previous => previous.size === size && previous.minWidth === minimum && previous.maxWidth === maxWidth
        ? previous : { size, minWidth: minimum, maxWidth });
    };
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(root); observer.observe(left); observer.observe(right);
    return () => observer.disconnect();
  }, [showEditorTools, showInspectorToggle, showNewNote, scale]);
  const insert: MenuItem[] = [
    { id: 'media', section: t('内容与媒体', 'Content & Media') },
    { id: 'table', label: t('表格', 'Table'), icon: <Table2 size={12.5} />, shortcut: shortcutLabel('T', { alt: true }), onSelect: () => onEditorCommand('table') },
    { id: 'attachment', label: t('添加附件…', 'Attach File…'), icon: <Paperclip size={12.5} />, onSelect: () => onEditorCommand('attachment') },
    { id: 'link', label: t('添加链接…', 'Add Link…'), icon: <Link size={12.5} />, shortcut: shortcutLabel('K', { alt: true }), onSelect: () => onEditorCommand('link') },
    { id: 'sketch', label: t('手绘草图', 'Sketch'), icon: <PenTool size={12.5} />, onSelect: () => onEditorCommand('sketch') },
    { id: 'audio', label: t('语音录制', 'Audio Recording'), icon: <Mic size={12.5} />, onSelect: () => onEditorCommand('audio') },
    { id: 'latex', label: t('LaTeX 公式', 'LaTeX Equation'), icon: <Sigma size={12.5} />, onSelect: () => onEditorCommand('latex') },
    { id: 'divider', label: t('分隔线', 'Divider'), icon: <Minus size={12.5} />, onSelect: () => onEditorCommand('divider') },
    { id: 'd1', separator: true }, { id: 'tasks', section: t('任务与数据库', 'Tasks & Databases') },
    { id: 'checklist', label: t('待办事项', 'Checklist'), icon: <ListChecks size={12.5} className="ax-toolbar-insert-accent" />, shortcut: shortcutLabel('L', { shift: true }), onSelect: () => onEditorCommand('checklist') },
    { id: 'db-list', label: t('嵌入列表数据库', 'Inline List Database'), icon: <List size={12.5} />, shortcut: '/list', onSelect: () => onEditorCommand('database', 'list') },
    { id: 'db-board', label: t('嵌入看板视图', 'Inline Board View'), icon: <Columns3 size={12.5} />, shortcut: '/board', onSelect: () => onEditorCommand('database', 'board') },
    { id: 'db-table', label: t('嵌入数据表', 'Inline Table Database'), icon: <Table2 size={12.5} />, shortcut: '/database', onSelect: () => onEditorCommand('database', 'table') },
    { id: 'd2', separator: true }, { id: 'pad', section: t('Pad 与跨空间联动', 'Pad & Studios') },
    { id: 'compile-pad', label: t('编译为 Pad 节点流图…', 'Compile to Pad Diagram…'), icon: <Workflow size={12.5} />, disabled: !canEdit, onSelect: onCompileToPad },
  ];
  const searchLabel = searchLayout.size === 'full' ? t('搜索笔记、画板与图谱…', 'Search notes, Pad & Map…')
    : searchLayout.size === 'compact' ? t('搜索…', 'Search…') : t('搜索', 'Search');
  const searchHint = t('搜索笔记、画板与图谱', 'Search notes, Pad & Map')
    + ' (' + shortcutLabel('K') + ' / ' + shortcutLabel('O') + ' / ' + shortcutLabel('F', { shift: true }) + ')';
  const clearSearchLabel = t('清除当前搜索与筛选', 'Clear search and filters');
  // The search backdrop starts below this toolbar. Dismiss it before other toolbar actions run.
  return <header ref={toolbar} className="ax-toolbar" data-tauri-drag-region onPointerDownCapture={event => {
    if (searchOpen && event.target instanceof Element && !event.target.closest('.ax-toolbar-search-trigger')) onSearch();
  }}>
    <div ref={navigation} className="ax-toolbar-navigation">
      <IconButton label={(sidebarVisible ? t('隐藏侧边栏', 'Hide Sidebar') : t('显示侧边栏', 'Show Sidebar')) + ' (' + shortcutLabel('S', { alt: true }) + ')'}
        active={sidebarVisible} onClick={onSidebar}><SidebarLeftSymbol size={16.5} strokeWidth={sidebarVisible ? 1.7 : 1.45} /></IconButton>
      <div className="ax-toolbar-history" role="group" aria-label={t('导航', 'Navigation')}>
        <IconButton label={t('后退', 'Back') + (mac ? ' (⌘[)' : ' (Alt+←)') + (nodeFlowLabel ? ' · ' + formatForDisplay(nodeFlowLabel) : '')}
          disabled={!canGoBack} onClick={onBack}><ArrowLeft size={17} strokeWidth={1.75} /></IconButton>
        <IconButton label={t('前进', 'Forward') + (mac ? ' (⌘])' : ' (Alt+→)')}
          disabled={!canGoForward} onClick={onForward}><ArrowRight size={17} strokeWidth={1.75} /></IconButton>
      </div>
      <div className="ax-toolbar-history" role="group" aria-label={t('编辑', 'Editing')}>
        <IconButton preserveSelection label={t('撤销', 'Undo') + (mac ? ' (⌘Z)' : ' (Ctrl+Z)')}
          onClick={() => onEditHistory('edit.undo')}><Undo2 size={17} strokeWidth={1.75} /></IconButton>
        <IconButton preserveSelection label={t('重做', 'Redo') + (mac ? ' (⇧⌘Z)' : ' (Ctrl+Y)')}
          onClick={() => onEditHistory('edit.redo')}><Redo2 size={17} strokeWidth={1.75} /></IconButton>
      </div>
      <span className="ax-toolbar-window-title" data-tauri-drag-region>Aexus-Note</span>
    </div>
    <div className="ax-toolbar-search-slot">
      <div data-size={searchLayout.size} className={'ax-toolbar-search' + (searchOpen ? ' is-active' : '') + (searchQuery ? ' has-query' : '')}
        style={{ minWidth: searchLayout.minWidth, maxWidth: searchLayout.maxWidth, height: Math.round(28 * scale), '--ax-search-scale': scale } as CSSProperties}>
        <button type="button" className="ax-toolbar-search-trigger" onClick={onSearch} title={searchHint}
          aria-label={t('全局搜索', 'Global Search')} aria-haspopup="dialog" aria-expanded={searchOpen}
          aria-keyshortcuts={mac ? 'Meta+K Meta+O Meta+Shift+F' : 'Control+K Control+O Control+Shift+F'}>
          <Search size={12.5 * scale} aria-hidden="true" /><span>{searchQuery || searchLabel}</span>
          {searchQuery ? <output>{searchCount}</output> : searchLayout.size !== 'minimal' && <kbd>{modifier}K</kbd>}
        </button>
        {searchQuery && <button type="button" className="ax-toolbar-search-clear" title={clearSearchLabel} aria-label={clearSearchLabel} onClick={onClearSearch}><CircleX size={12.5 * scale} /></button>}
      </div>
    </div>
    <div ref={actions} className="ax-toolbar-actions">
      {showNewNote && <IconButton label={(activeSection === 'pad' ? t('新建画板', 'New Pad') : activeSection === 'map' ? t('新建图谱', 'New Map') : t('新建笔记', 'New Note')) + ' (' + modifier + 'N)'} onClick={onNew}><SquarePen size={16.5} strokeWidth={1.5} /></IconButton>}
      {showEditorTools && <>
        <IconButton className="ax-toolbar-format" label={t('文本样式与颜色 (Aa)', 'Typography & Color (Aa)')} disabled={!canEdit}
          active={formatOpen} aria-haspopup="dialog" aria-expanded={formatOpen} preserveSelection
          onClick={event => onEditorCommand('format', { element: event.currentTarget, onOpenChange: setFormatOpen } satisfies FormatAnchor)}>
          <span className="ax-format-symbol">Aa</span>
        </IconButton>
        <IconButton label={t('核对清单', 'Checklist') + ' (' + shortcutLabel('L', { shift: true }) + ')'} disabled={!canEdit}
          preserveSelection onClick={() => onEditorCommand('checklist')}><ListChecks size={17} strokeWidth={1.55} /></IconButton>
        <Dropdown label={t('插入', 'Insert')} disabled={!canEdit} trigger={<Plus size={17} strokeWidth={1.7} />} items={insert}
          help={t('插入待办、数据库、表格、附件、链接、手绘、语音、公式或编译为画板', 'Insert checklist, database, table, attachment, link, sketch, audio, math, or compile to Pad')}
          minWidth={288} maxWidth={340} maxHeight={640} resignFirstResponderOnOpen={false} />
      </>}
      {showInspectorToggle && <IconButton className="ax-toolbar-inspector" label={(activeSection === 'pad' ? t('切换笔记分屏', 'Toggle Split Note Pane') : t('切换右侧检查器', 'Toggle Inspector')) + ' (' + shortcutLabel('I', { alt: true }) + ')'}
        active={inspectorVisible} onClick={onInspector}><SidebarLeftSymbol size={17} strokeWidth={inspectorVisible ? 1.85 : 1.5} /></IconButton>}
      {onToggleAiSidebar && <IconButton className="ax-toolbar-ai" label={(aiSidebarOpen ? t('收起 AI 边栏', 'Hide AI Sidebar') : t('打开 AI 边栏', 'Open AI Sidebar')) + ' (' + shortcutLabel('J') + ')'}
        active={aiSidebarOpen} onClick={onToggleAiSidebar}><AexusAiCompositeIcon engineId={aiActiveEngineId} size={18.5} active={aiSidebarOpen} /></IconButton>}
      <Dropdown className="ax-toolbar-more" label={t('更多操作', 'More Actions')} trigger={<CircleEllipsis size={17.5} strokeWidth={1.5} />}
        help={t('更多操作（模板、画廊、专注模式、锁定、导出、删除）', 'More Actions (Templates, Gallery, Focus, Lock, Export, Delete)')} items={moreItems} minWidth={288} maxWidth={340} maxHeight={780} resignFirstResponderOnOpen />
    </div>
  </header>;
}
