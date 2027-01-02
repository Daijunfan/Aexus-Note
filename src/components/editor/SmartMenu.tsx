import { Fragment, useCallback, useEffect, useRef } from "react";
import { Bookmark, BookOpen, ChevronRight, Lightbulb, Network, Paperclip, RefreshCw, AudioLines, Code2, Columns3, FileText, FolderCog, Grid2X2, Hash, Heading1, Heading2, Heading3, Link2, List, ListChecks, ListOrdered, Minus, PenLine, PlusCircle, Quote, Sigma, SquareMinus, Table2, Workflow } from "lucide-react";
import type { LucideIcon } from "lucide-react";
import { FloatingPanel } from "./FloatingPanel";
import { useLanguage } from "../common/useLanguage";
import type { EditorCommandName } from "./types";
import type { SmartTrigger } from "./smartInput";

interface SlashCommand { key: string; label: string; labelEn: string; description: string; descriptionEn: string; command: EditorCommandName; value?: unknown; keywords: string; icon: LucideIcon }
export interface SlashItem extends SlashCommand { categoryId: string; categoryLabel: string; categoryLabelEn: string }

function category<Id extends string>(id: Id, label: string, labelEn: string, commands: SlashCommand[]) {
  const items: SlashItem[] = commands.map(command => ({ ...command, categoryId: id, categoryLabel: label, categoryLabelEn: labelEn }));
  return { id, label, labelEn, items };
}

const slashGroups = [
  category("text", "文本", "Text", [
    { key: "title", label: "大标题", labelEn: "Title", description: "笔记标题", descriptionEn: "Note title", command: "title", keywords: "h1", icon: Heading1 },
    { key: "heading", label: "标题", labelEn: "Heading", description: "章节标题", descriptionEn: "Section heading", command: "heading", keywords: "h2", icon: Heading2 },
    { key: "subheading", label: "副标题", labelEn: "Subheading", description: "小节标题", descriptionEn: "Subsection heading", command: "subheading", keywords: "h3", icon: Heading3 },
    { key: "text", label: "正文", labelEn: "Text", description: "普通段落", descriptionEn: "Body paragraph", command: "body", keywords: "paragraph body", icon: FileText },
    { key: "quote", label: "引用块", labelEn: "Block Quote", description: "带强调竖线的缩进引用", descriptionEn: "Indented accented quote", command: "quote", keywords: "blockquote", icon: Quote },
    { key: "callout", label: "标注块", labelEn: "Callout", description: "选择图标与底色", descriptionEn: "Highlight with an icon and tint", command: "noteBlocks", value: "callout", keywords: "tip info alert", icon: Lightbulb },
    { key: "toggle", label: "折叠列表", labelEn: "Toggle", description: "收起或展开子内容", descriptionEn: "Collapsible blocks", command: "noteBlocks", value: "toggle", keywords: "collapse fold", icon: ChevronRight },
    { key: "divider", label: "分割线", labelEn: "Divider", description: "水平视觉分割线", descriptionEn: "Horizontal rule", command: "divider", keywords: "hr line", icon: SquareMinus },
  ]),
  category("lists", "列表", "Lists", [
    { key: "checklist", label: "待办清单", labelEn: "Checklist / Todo", description: "按分类、优先级与到期日管理任务", descriptionEn: "Group tasks with priority and due dates", command: "checklist", keywords: "todo task check", icon: ListChecks },
    { key: "bullet", label: "项目符号列表", labelEn: "Bulleted List", description: "简洁的无序项目符号列表", descriptionEn: "Simple bullet points", command: "bullet", keywords: "ul list", icon: List },
    { key: "dashed", label: "短划线列表", labelEn: "Dashed List", description: "短划线列表项", descriptionEn: "Dashed list items", command: "dashed", keywords: "dash", icon: Minus },
    { key: "numbered", label: "编号列表", labelEn: "Numbered List", description: "有序编号步骤列表", descriptionEn: "Numbered steps", command: "numbered", keywords: "ol order", icon: ListOrdered },
  ]),
  category("layout", "排版", "Layout", [
    { key: "columns", label: "两栏布局", labelEn: "Two Columns", description: "并排编辑", descriptionEn: "Edit side by side", command: "noteBlocks", value: "columnList", keywords: "2col split", icon: Columns3 },
    { key: "3col", label: "三栏布局", labelEn: "Three Columns", description: "并排编辑", descriptionEn: "Edit side by side", command: "noteBlocks", value: "3col", keywords: "columns", icon: Columns3 },
    { key: "toc", label: "目录", labelEn: "Table of Contents", description: "按标题导航", descriptionEn: "Navigate headings", command: "noteBlocks", value: "tableOfContents", keywords: "outline contents", icon: BookOpen },
    { key: "sync", label: "同步块", labelEn: "Synced Block", description: "共享一份内容", descriptionEn: "Reuse a shared source", command: "noteBlocks", value: "syncedBlock", keywords: "synced mirror", icon: RefreshCw },
  ]),
  category("data", "数据代码", "Data & Code", [
    { key: "database", label: "数据库", labelEn: "Database", description: "嵌入结构化数据库视图块", descriptionEn: "Embed a database", command: "database", keywords: "db", icon: Grid2X2 },
    { key: "board", label: "看板", labelEn: "Kanban Board", description: "嵌入任务看板视图", descriptionEn: "Embed a board view of tasks", command: "database", value: "board", keywords: "kanban", icon: Columns3 },
    { key: "table", label: "表格", labelEn: "Table", description: "结构化可编辑表格", descriptionEn: "Structured editable grid", command: "table", keywords: "grid", icon: Table2 },
    { key: "latex", label: "LaTeX 公式", labelEn: "LaTeX Equation", description: "独立数学公式", descriptionEn: "Display a math formula", command: "latex", keywords: "tex math equation formula", icon: Sigma },
    { key: "code", label: "代码块", labelEn: "Code Block", description: "等宽语法高亮代码块", descriptionEn: "Code with syntax highlighting", command: "noteBlocks", value: "codeBlock", keywords: "snippet", icon: Code2 },
    { key: "mono", label: "等宽段落", labelEn: "Monospaced", description: "等宽文本", descriptionEn: "Monospaced paragraph", command: "monostyled", keywords: "monostyled", icon: Code2 },
  ]),
  category("media", "媒体", "Media", [
    { key: "attachment", label: "附件", labelEn: "Attachment", description: "插入图片或文件", descriptionEn: "Insert an image or file", command: "attachment", keywords: "image file", icon: Paperclip },
    { key: "sketch", label: "手绘涂鸦", labelEn: "Sketch", description: "页内手绘涂鸦画布", descriptionEn: "Inline drawing canvas", command: "sketch", keywords: "draw canvas", icon: PenLine },
    { key: "audio", label: "语音录音", labelEn: "Audio", description: "语音录制与自动转写", descriptionEn: "Voice recording & transcript", command: "audio", keywords: "voice record", icon: AudioLines },
    { key: "bookmark", label: "网页书签", labelEn: "Web Bookmark", description: "添加网址及说明", descriptionEn: "Add a URL and description", command: "bookmark", keywords: "web", icon: Bookmark },
    { key: "url", label: "链接", labelEn: "Link", description: "链接到笔记或网页", descriptionEn: "Link to a note or webpage", command: "link", keywords: "url wiki", icon: Link2 },
  ]),
  category("workspace", "工作区", "Links", [
    { key: "link", label: "可视化链接", labelEn: "Visual Link", description: "预览卡片、图文或文字链接", descriptionEn: "Card, inline or text link", command: "visualLink", value: "all", keywords: "wiki", icon: Link2 },
    { key: "note", label: "笔记链接", labelEn: "Note Link", description: "关联另一篇笔记", descriptionEn: "Reference another note", command: "visualLink", value: "note", keywords: "notes", icon: FileText },
    { key: "page", label: "页面链接", labelEn: "Page Link", description: "选择页面或新建子页面", descriptionEn: "Link or create a subpage", command: "visualLink", value: "page", keywords: "subpage child", icon: FileText },
    { key: "pad", label: "Pad 图解画板", labelEn: "Pad Diagram", description: "插入或关联 Draw.io 图解画板", descriptionEn: "Link or create a Draw.io pad", command: "visualLink", value: "pad", keywords: "drawio canvas whiteboard", icon: Workflow },
    { key: "diagram", label: "Mermaid 代码图表", labelEn: "Mermaid Diagram", description: "粘贴或编写 Mermaid / 用例图代码渲染", descriptionEn: "Paste or write Mermaid / diagram code", command: "visualLink", value: "diagram", keywords: "mermaid flowchart code", icon: Code2 },
    { key: "map", label: "Map 知识图谱", labelEn: "Map Graph", description: "插入或关联 Map 图谱与导图", descriptionEn: "Link or create a map graph", command: "visualLink", value: "map", keywords: "topology graph", icon: Network },
    { key: "xmind", label: "思维导图骨架", labelEn: "Mind Map", description: "关联 XMind 骨架", descriptionEn: "Link an XMind structure", command: "visualLink", value: "mindmap", keywords: "mindmap", icon: Network },
  ]),
];
const slashTabs = [{ id: "all", label: "全部", labelEn: "All" } as const, ...slashGroups];
export const slashCategories = slashTabs.map(tab => tab.id);
export type SlashCategory = typeof slashCategories[number];
export const SLASH_ITEMS: readonly SlashItem[] = slashGroups.flatMap(group => group.items);

export function matchingSlashItems(query: string, category: SlashCategory = "all", language?: "zh" | "en"): readonly SlashItem[] {
  const needle = query.trim().toLowerCase();
  const groups = category === "all" ? slashGroups : slashGroups.filter(group => group.id === category);
  if (!needle) return category === "all" ? SLASH_ITEMS : groups[0].items;
  const items = groups.flatMap(group => group.items);
  const rank = (item: SlashItem): number => {
    const key = item.key.toLowerCase();
    if (key === needle) return 0;
    const labelTerms = language === "zh"
      ? [item.label.toLowerCase()]
      : language === "en"
        ? [item.labelEn.toLowerCase()]
        : [item.label.toLowerCase(), item.labelEn.toLowerCase()];
    const aliases = item.keywords.toLowerCase().split(/\s+/).filter(Boolean);
    if (key.startsWith(needle)) return 1;
    if (labelTerms.some(term => term === needle) || aliases.includes(needle)) return 2;
    if (labelTerms.some(term => term.startsWith(needle)) || aliases.some(term => term.startsWith(needle))) return 3;
    if (key.includes(needle) || labelTerms.some(term => term.includes(needle)) || aliases.some(term => term.includes(needle))) return 4;
    return Infinity;
  };
  return items
    .map((item, index) => ({ item, rank: rank(item), index }))
    .filter(hit => Number.isFinite(hit.rank))
    .sort((a, b) => a.rank - b.rank || a.index - b.index)
    .map(hit => hit.item);
}
export interface SmartMenuItem { id: string; categoryId?: string; categoryLabel?: string; title: string; subtitle?: string; shortcut?: string; badge?: string; icon?: LucideIcon; color?: string; activate: () => void }
interface SmartMenuProps { anchor: DOMRect | null; contextElement: HTMLElement; getCaret: () => DOMRect | null; kind: SmartTrigger["kind"]; slashCategory: SlashCategory; onCategory: (category: SlashCategory) => void; query: string; items: SmartMenuItem[]; selected: number; onSelect: (index: number) => void; onClose: () => void }
export function SmartMenu({ anchor, contextElement, getCaret, kind, slashCategory, onCategory, query, items, selected, onSelect, onClose }: SmartMenuProps) {
  const t = useLanguage();
  const list = useRef<HTMLDivElement>(null);
  const attachList = useCallback((host: HTMLDivElement | null) => {
    list.current = host;
    if (!host) return;
    host.scrollTop = 0;
    if (kind !== "slash") return;
    const updateFade = () => host.toggleAttribute("data-more", host.scrollTop + host.clientHeight < host.scrollHeight - 1);
    const observer = new ResizeObserver(updateFade);
    observer.observe(host);
    updateFade();
    host.addEventListener("scroll", updateFade);
    return () => {
      list.current = null;
      observer.disconnect();
      host.removeEventListener("scroll", updateFade);
    };
  }, [kind, slashCategory, query, items.length]);
  useEffect(() => {
    const frame = requestAnimationFrame(() => {
      const host = list.current;
      const row = host?.querySelector<HTMLElement>("[data-smart-index='" + selected + "']");
      if (!host || !row) return;
      const bounds = host.getBoundingClientRect(), item = row.getBoundingClientRect();
      const previous = row.previousElementSibling;
      const top = previous?.classList.contains("ax-editor-smart-group") ? previous.getBoundingClientRect().top : item.top;
      const adjustment = top < bounds.top ? top - bounds.top : Math.max(0, item.bottom - bounds.bottom);
      if (adjustment) host.scrollBy({ top: adjustment, behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth" });
    });
    return () => cancelAnimationFrame(frame);
  }, [selected, items.length, query, slashCategory, anchor]);
  const title = kind === "note" ? t("链接到笔记", "Link to Note") : kind === "tag" ? t("标签", "Tags") : kind === "category" ? t("任务分类", "Task Category") : t("快捷命令", "Commands");
  const empty = {
    slash: t("没有匹配的命令", "No matching command"),
    category: t("输入分类名称…", "Type a category name…"),
    note: t("输入笔记标题…", "Type a note title…"),
    tag: t("输入标签名称…", "Type a tag name…"),
  }[kind];
  const HeadingIcon = kind === "category" ? FolderCog : kind === "tag" ? Hash : Link2;
  return <FloatingPanel anchor={anchor} contextElement={contextElement} getCaret={getCaret} onClose={onClose} focus={false} label={title}
    role={kind === "slash" ? "dialog" : "listbox"} placementOffset={5} className={kind === "slash" ? "ax-editor-smart-menu is-slash" : "ax-editor-smart-menu"}>
    {kind === "slash" ? (
      <div className="ax-editor-slash-tabs" role="tablist" aria-label={t("命令分类", "Command categories")}>
        {slashTabs.map(tab => (
          <button key={tab.id} type="button" tabIndex={-1} role="tab" aria-selected={slashCategory === tab.id}
            onMouseDown={event => event.preventDefault()} onClick={() => {
              if (list.current) list.current.scrollTop = 0;
              onCategory(tab.id);
            }}>{t(tab.label, tab.labelEn)}</button>
        ))}
      </div>
    ) : (
      <div className="ax-editor-menu-heading"><span><HeadingIcon size={12} />{title}</span><kbd>↵</kbd></div>
    )}
    <div className="ax-editor-smart-rows" data-kind={kind} data-category={kind === "slash" ? slashCategory : undefined} ref={attachList}
      role={kind === "slash" ? "listbox" : undefined} aria-label={kind === "slash" ? title : undefined}>
      {items.length === 0 ? <p className="ax-editor-menu-empty">{empty}</p> : items.map((item, index) => {
        const Icon = item.icon ?? (kind === "note" ? FileText : PlusCircle);
        return <Fragment key={item.id}>
          {!query.trim() && slashCategory === "all" && item.categoryId && items[index - 1]?.categoryId !== item.categoryId &&
            <div role="presentation" className="ax-editor-smart-group">{item.categoryLabel}</div>}
          <button type="button" tabIndex={kind === "slash" ? -1 : undefined} role="option" aria-selected={index === selected}
            data-smart-index={index} className={"ax-editor-smart-row" + (index === selected ? " is-selected" : "")}
            onMouseDown={event => event.preventDefault()} onMouseMove={() => onSelect(index)} onClick={item.activate}>
            {kind === "category" && item.color && <i className="ax-editor-category-dot" style={{ background: item.color }} />}
            {kind !== "tag" && <i className="ax-editor-smart-icon" style={item.color ? { color: item.color } : undefined}><Icon size={14} /></i>}
            <span className="ax-editor-smart-text">
              <strong className="ax-editor-smart-title"><span>{item.title}</span>{item.shortcut && <code>{item.shortcut}</code>}</strong>
              {item.subtitle && <small>{item.subtitle}</small>}
            </span>
            {item.badge && <small>{item.badge}</small>}
          </button>
        </Fragment>;
      })}
    </div>
    {kind === "slash" && <div className="ax-editor-slash-legend">
      <span><kbd>↑↓</kbd>{t("选择", "Select")}</span>
      <span><kbd>←→</kbd>{t("分类", "Category")}</span>
      <span><kbd>↵</kbd>{t("插入", "Insert")}</span>
      <span><kbd>Esc</kbd>{t("关闭", "Close")}</span>
      <strong aria-live="polite">{items.length}</strong>
    </div>}
  </FloatingPanel>;
}
