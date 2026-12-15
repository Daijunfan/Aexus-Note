import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import type { CSSProperties, RefObject } from 'react';
import { createPortal } from 'react-dom';
import { AlignLeft, BookOpen, Bookmark, Braces, CheckSquare2, ChevronRight, Columns3, FileText, PanelTop, AlignJustify, Lightbulb, List, ListOrdered, Minus, Network, Quote, RefreshCw, Sigma, Table2 } from 'lucide-react';
import type { LucideIcon } from 'lucide-react';
import type { BlockType } from './domain';
import { t } from './ui';

export const slashCategories = ['all', 'basic', 'layout', 'database', 'embeds', 'advanced'] as const;
export type SlashCategory = typeof slashCategories[number];
function categoryLabel(category: SlashCategory) {
  return {
    all: t('全部', 'All'), basic: t('基础', 'Basic'), layout: t('分栏', 'Columns'),
    database: t('数据库', 'Database'), embeds: t('链接与嵌入', 'Links & Embeds'), advanced: t('高级', 'Advanced'),
  }[category];
}
export interface BlockCommand {
  type: BlockType; label: string; description: string; category: SlashCategory;
  aliases: string; icon: LucideIcon; badge?: string; columnCount?: 2 | 3;
}
export function blockCommands(): BlockCommand[] {
  return [
    { type: 'paragraph', label: t('正文', 'Text'), description: t('普通或富文本正文段落', 'Plain or styled body paragraph'), category: 'basic', aliases: 'text p body paragraph 正文 文本', icon: AlignLeft },
    { type: 'heading1', label: t('一级标题', 'Heading 1'), description: t('大号章节标题 (#)', 'Large section heading (#)'), category: 'basic', aliases: 'h1 heading1 title 标题1 一级标题', icon: PanelTop, badge: '#' },
    { type: 'heading2', label: t('二级标题', 'Heading 2'), description: t('中号小节标题 (##)', 'Medium section heading (##)'), category: 'basic', aliases: 'h2 heading2 subtitle 标题2 二级标题', icon: AlignJustify, badge: '##' },
    { type: 'heading3', label: t('三级标题', 'Heading 3'), description: t('紧凑子标题 (###)', 'Compact subsection heading (###)'), category: 'basic', aliases: 'h3 heading3 标题3 三级标题', icon: FileText, badge: '###' },
    { type: 'todo', label: t('待办事项', 'To-do List'), description: t('使用复选框跟踪待办任务 ([])', 'Track actionable tasks with checkboxes ([])'), category: 'basic', aliases: 'todo task check checkbox 待办 任务', icon: CheckSquare2, badge: '[]' },
    { type: 'bulletList', label: t('无序列表', 'Bulleted List'), description: t('创建简洁的项目符号列表 (-)', 'Create a simple bulleted list (-)'), category: 'basic', aliases: 'bullet ul list 无序列表 列表', icon: List, badge: '-' },
    { type: 'numberedList', label: t('有序列表', 'Numbered List'), description: t('创建有序编号列表 (1.)', 'Create an ordered numbered list (1.)'), category: 'basic', aliases: 'number ol ordered 有序列表 编号', icon: ListOrdered, badge: '1.' },
    { type: 'toggle', label: t('折叠列表', 'Toggle List'), description: t('可展开和收起的嵌套折叠块', 'Collapsible header with nested child blocks'), category: 'basic', aliases: 'toggle collapse fold 折叠 展开', icon: ChevronRight, badge: '>>' },
    { type: 'callout', label: t('标注块', 'Callout'), description: t('带自定义图标与配色的高亮提示框', 'Highlighted box with custom icon & tint'), category: 'basic', aliases: 'callout tip info alert 提示 高亮框', icon: Lightbulb },
    { type: 'quote', label: t('引用', 'Quote'), description: t('引用或摘录内容 (>)', 'Editorial block quotation (>)'), category: 'basic', aliases: 'quote blockquote 引用', icon: Quote, badge: '>' },
    { type: 'divider', label: t('分割线', 'Divider'), description: t('插入简洁的水平分割线 (---)', 'Crisp horizontal rule (---)'), category: 'basic', aliases: 'divider hr line 分割线', icon: Minus, badge: '---' },
    { type: 'simpleTable', label: t('简易表格', 'Table'), description: t('可编辑的行列表格（支持表头）', 'Editable simple table with header row'), category: 'basic', aliases: 'table grid rows 表格 简易表格', icon: Table2 },
    { type: 'columnList', label: t('多栏布局', 'Columns'), description: t('并排的 2 栏或 3 栏布局', 'Side-by-side 2 or 3 column layout'), category: 'layout', aliases: 'columns 2col 3col split grid 分栏 两列 三列', icon: Columns3 },
    { type: 'inlineDatabase', label: t('内嵌数据库', 'Inline Database'), description: t('嵌入多视图表格 / 看板 / 时间线数据库', 'Embed a multi-view Table / Board / Timeline database'), category: 'database', aliases: 'database db table board kanban timeline 数据库 看板 表格', icon: Table2 },
    { type: 'subpageLink', label: t('子页面链接', 'Subpage Link'), description: t('新建或关联嵌套子页面', 'Create or link a nested child page'), category: 'embeds', aliases: 'page subpage child 子页面 页面', icon: FileText },
    { type: 'mindMapEmbed', label: t('思维导图', 'Mind Map'), description: t('嵌入思维导图引用卡片', 'Embed a mind map reference card'), category: 'embeds', aliases: 'mindmap xmind map 思维导图 导图', icon: Network },
    { type: 'bookmark', label: t('网页书签', 'Web Bookmark'), description: t('带标题与链接的网页书签卡片', 'Rich link card with title and URL'), category: 'embeds', aliases: 'bookmark url link 书签 链接', icon: Bookmark },
    { type: 'codeBlock', label: t('代码块', 'Code Block'), description: t('支持语言标识与行号的代码片段 (```)', 'Syntax-labeled code snippet with line numbers (```)'), category: 'advanced', aliases: 'code snippet swift python 代码', icon: Braces, badge: '```' },
    { type: 'equation', label: t('数学公式', 'Math Equation'), description: t('展示 LaTeX 数学公式 ($$)', 'Display LaTeX mathematical expression ($$)'), category: 'advanced', aliases: 'math latex equation formula 公式', icon: Sigma, badge: '$$' },
    { type: 'syncedBlock', label: t('同步块', 'Synced Block'), description: t('在多个页面间实时镜像同步内容', 'Mirror blocks live across multiple pages'), category: 'advanced', aliases: 'sync synced mirror 同步块', icon: RefreshCw },
    { type: 'tableOfContents', label: t('页面目录', 'Table of Contents'), description: t('根据页面标题自动生成实时目录', 'Live auto-generated outline of page headings'), category: 'advanced', aliases: 'toc outline contents 目录 大纲', icon: BookOpen },
  ];
}
export const blockTones: ReadonlyArray<readonly [string, string, string, string, string]> = [
  ['default', '默认', 'Default', 'transparent', 'var(--ws-ink)'],
  ['gray', '灰色', 'Gray', 'var(--tone-gray)', 'var(--ink-gray)'],
  ['brown', '棕色', 'Brown', 'var(--tone-brown)', 'var(--ink-brown)'],
  ['orange', '橙色', 'Orange', 'var(--tone-orange)', 'var(--ink-orange)'],
  ['yellow', '黄色', 'Yellow', 'var(--tone-yellow)', 'var(--ink-yellow)'],
  ['green', '绿色', 'Green', 'var(--tone-green)', 'var(--ink-green)'],
  ['blue', '蓝色', 'Blue', 'var(--tone-blue)', 'var(--ink-blue)'],
  ['purple', '紫色', 'Purple', 'var(--tone-purple)', 'var(--ink-purple)'],
  ['pink', '粉色', 'Pink', 'var(--tone-pink)', 'var(--ink-pink)'],
  ['red', '红色', 'Red', 'var(--tone-red)', 'var(--ink-red)'],
];

export function slashCommands(query: string, category: SlashCategory): BlockCommand[] {
  const term = query.trim().toLowerCase();
  const commands: BlockCommand[] = [];
  for (const command of blockCommands()) {
    // Legacy Mind Map links remain renderable, but are no longer an insertion target.
    if (command.type === 'mindMapEmbed' || (category !== 'all' && category !== command.category)) continue;
    if (command.type === 'columnList') {
      commands.push(
        { ...command, columnCount: 2, label: t('两栏布局', '2 Columns'), description: t('并排的两栏布局', 'Two side-by-side columns'), aliases: 'columns 2col split grid 分栏 两列 两栏' },
        { ...command, columnCount: 3, label: t('三栏布局', '3 Columns'), description: t('并排的三栏布局', 'Three side-by-side columns'), aliases: 'columns 3col split grid 分栏 三列 三栏' },
      );
    } else commands.push(command);
  }
  return term ? commands.filter(item => [item.label, item.aliases, item.badge, item.type].some(value => value?.toLowerCase().includes(term))) : commands;
}

interface SlashMenuProps {
  anchor: RefObject<HTMLDivElement | null>; commands: BlockCommand[]; selected: number; category: SlashCategory;
  onCategory: (category: SlashCategory) => void; onHighlight: (index: number) => void;
  choose: (command: BlockCommand) => void; onDismiss: () => void;
}

export function SlashMenu({ anchor, commands, selected, category, onCategory, onHighlight, choose, onDismiss }: SlashMenuProps) {
  const ref = useRef<HTMLDivElement>(null), rows = useRef<HTMLDivElement>(null);
  const [position, setPosition] = useState<CSSProperties>({ visibility: 'hidden' });
  const dismissed = useRef(onDismiss);
  dismissed.current = onDismiss;
  useLayoutEffect(() => {
    const place = () => {
      if (!anchor.current || !ref.current) return;
      const rect = anchor.current.getBoundingClientRect();
      const width = Math.max(0, Math.min(404, window.innerWidth - 16));
      const menuHeight = 71.5 + Math.min(322, 14 + Math.max(1, commands.length) * 46 - 3);
      const below = window.innerHeight - rect.bottom - 14, above = rect.top - 14;
      const up = below < menuHeight && above > below;
      const height = Math.max(0, Math.min(menuHeight, Math.max(above, below, 128), window.innerHeight - 16));
      const desired = up ? rect.top - 6 - height : rect.bottom + 6;
      const top = Math.max(8, Math.min(desired, window.innerHeight - height - 8));
      const left = Math.max(8, Math.min(rect.left, window.innerWidth - width - 8));
      setPosition({ position: 'fixed', left, top, width, height, visibility: 'visible' });
    };
    const reposition = (event: Event) => {
      if (event.target instanceof Node && ref.current?.contains(event.target)) return;
      place();
    };
    const outside = (event: Event) => {
      if (event.target instanceof Node && !ref.current?.contains(event.target) && !anchor.current?.contains(event.target)) dismissed.current();
    };
    // The + action mounts this portal in the same commit as its parent block.
    const frame = anchor.current ? null : requestAnimationFrame(place);
    if (frame === null) place();
    window.addEventListener('resize', place);
    window.addEventListener('scroll', reposition, true);
    document.addEventListener('pointerdown', outside, true);
    document.addEventListener('focusin', outside, true);
    return () => {
      if (frame !== null) cancelAnimationFrame(frame);
      window.removeEventListener('resize', place);
      window.removeEventListener('scroll', reposition, true);
      document.removeEventListener('pointerdown', outside, true);
      document.removeEventListener('focusin', outside, true);
    };
  }, [anchor, commands.length]);
  useLayoutEffect(() => {
    const container = rows.current;
    if (!container) return;
    const active = container.querySelector<HTMLElement>('[aria-selected="true"]');
    if (selected === 0) container.scrollTop = 0;
    else if (active) {
      const row = active.getBoundingClientRect(), clip = container.getBoundingClientRect();
      if (row.top < clip.top) container.scrollTop -= clip.top - row.top;
      if (row.bottom > clip.bottom) container.scrollTop += row.bottom - clip.bottom;
    }
  }, [selected, category, commands.length, position.height]);
  useEffect(() => {
    const tab = ref.current?.querySelector<HTMLElement>('[role="tab"][aria-selected="true"]');
    tab?.scrollIntoView({ block: 'nearest', inline: 'nearest' });
  }, [category]);
  return createPortal(<div ref={ref} className="ax-workspace ax-floating-menu ax-slash-menu" style={position}
    onPointerDown={event => { if ((event.target as Element).closest('button')) event.preventDefault(); }}>
    <div className="ax-slash-tabs" role="tablist" aria-label={t('块分类', 'Block categories')}>
      {slashCategories.map(id => <button key={id} type="button" tabIndex={-1} role="tab" aria-selected={id === category}
        onClick={() => onCategory(id)}>{categoryLabel(id)}</button>)}
    </div>
    <div ref={rows} className="ax-slash-rows" role="listbox" aria-label={t('插入块', 'Insert Block')}>
      {commands.map((command, index) => <button key={command.type + (command.columnCount ?? '')} type="button" tabIndex={-1}
        role="option" aria-selected={index === selected} className={index === selected ? 'is-selected' : ''}
        onPointerMove={event => { if (event.pointerType === 'mouse' && index !== selected) onHighlight(index); }}
        onClick={() => choose(command)}>
        <i><command.icon size={16} strokeWidth={2.2} /></i>
        <span><strong>{command.label}</strong><small>{command.description}</small></span>
        {command.badge && <kbd>{command.badge}</kbd>}
      </button>)}
      {!commands.length && <p className="ax-muted">{t('没有匹配的块类型', 'No matching block types')}</p>}
    </div>
    <div className="ax-slash-legend">
      <span><kbd>↑↓</kbd>{t('选择', 'Select')}</span><span><kbd>←→</kbd>{t('分类', 'Category')}</span>
      <span><kbd>↵</kbd>{t('插入', 'Insert')}</span><span><kbd>Esc</kbd>{t('关闭', 'Close')}</span>
      <strong>{commands.length}</strong>
    </div>
  </div>, document.body);
}
