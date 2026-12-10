import { useEffect, useRef } from "react";
import { AudioLines, CircleCheck, Code2, Columns3, Command, FileText, FolderCog, Grid2X2, Hash, Heading1, Heading2, Heading3, Link2, List, ListChecks, ListOrdered, Minus, PenLine, PlusCircle, Quote, Sigma, SquareMinus, Table2, Workflow } from "lucide-react";
import type { LucideIcon } from "lucide-react";
import { FloatingPanel } from "./FloatingPanel";
import { useLanguage } from "../common/useLanguage";
import type { EditorCommandName } from "./types";
import type { SmartTrigger } from "./smartInput";

export interface SlashItem { key: string; label: string; labelEn: string; description: string; descriptionEn: string; command: EditorCommandName; value?: unknown; keywords: string; icon: LucideIcon }
export const SLASH_ITEMS: readonly SlashItem[] = [
  { key: "heading", label: "标题", labelEn: "Heading", description: "大号章节标题", descriptionEn: "Large section heading", command: "heading", keywords: "h2", icon: Heading2 },
  { key: "subheading", label: "副标题", labelEn: "Subheading", description: "中号小节标题", descriptionEn: "Medium subsection heading", command: "subheading", keywords: "h3", icon: Heading3 },
  { key: "title", label: "大标题", labelEn: "Title", description: "笔记顶级大标题", descriptionEn: "Top-level note title", command: "title", keywords: "h1", icon: Heading1 },
  { key: "checklist", label: "清单", labelEn: "Checklist", description: "支持分类与截止日期的交互式待办清单", descriptionEn: "Interactive to-do list with categories & due dates", command: "checklist", keywords: "check", icon: ListChecks },
  { key: "todo", label: "待办 / 任务", labelEn: "Todo / Task", description: "页内原生任务，支持分类、截止日期与优先级", descriptionEn: "Native in-page task with category, due date & priority", command: "checklist", keywords: "task", icon: CircleCheck },
  { key: "bullet", label: "项目符号列表", labelEn: "Bulleted List", description: "简洁的无序项目符号列表", descriptionEn: "Simple bullet points", command: "bullet", keywords: "ul list", icon: List },
  { key: "dashed", label: "短划线列表", labelEn: "Dashed List", description: "短划线列表项", descriptionEn: "Dashed list items", command: "dashed", keywords: "dash", icon: Minus },
  { key: "numbered", label: "编号列表", labelEn: "Numbered List", description: "有序编号步骤列表", descriptionEn: "Ordered numbered steps", command: "numbered", keywords: "ol order", icon: ListOrdered },
  { key: "table", label: "表格", labelEn: "Table", description: "结构化可编辑表格", descriptionEn: "Structured editable grid", command: "table", keywords: "grid", icon: Table2 },
  { key: "sketch", label: "手绘涂鸦", labelEn: "Sketch", description: "页内手绘涂鸦画布", descriptionEn: "Inline drawing canvas", command: "sketch", keywords: "draw canvas", icon: PenLine },
  { key: "audio", label: "语音录音", labelEn: "Audio", description: "语音录制与自动转写", descriptionEn: "Voice recording & transcript", command: "audio", keywords: "voice record", icon: AudioLines },
  { key: "code", label: "代码块", labelEn: "Code Block", description: "等宽语法高亮代码块", descriptionEn: "Monostyled syntax-highlighted code", command: "monostyled", keywords: "mono", icon: Code2 },
  { key: "latex", label: "LaTeX 公式", labelEn: "LaTeX Equation", description: "独立展示数学公式块 ($$...$$)", descriptionEn: "Display math formula block ($$...$$)", command: "latex", keywords: "tex math formula", icon: Sigma },
  { key: "pad", label: "节点流图", labelEn: "Node Flow", description: "嵌入实时同步的节点流图块", descriptionEn: "Embed a live synced Node Flow diagram block", command: "drawioDiagram", keywords: "drawio diagram flow flowchart 流程图", icon: Workflow },
  { key: "quote", label: "引用块", labelEn: "Block Quote", description: "带强调竖线的缩进引用", descriptionEn: "Indented accented quote", command: "quote", keywords: "blockquote", icon: Quote },
  { key: "divider", label: "分割线", labelEn: "Divider", description: "水平视觉分割线", descriptionEn: "Horizontal visual separator", command: "divider", keywords: "hr line", icon: SquareMinus },
  { key: "database", label: "数据库", labelEn: "Database", description: "嵌入结构化数据库视图块", descriptionEn: "Embed a structured database block", command: "database", keywords: "db", icon: Grid2X2 },
  { key: "board", label: "看板", labelEn: "Kanban Board", description: "嵌入任务看板视图", descriptionEn: "Embed a board view of tasks", command: "database", value: "board", keywords: "kanban", icon: Columns3 },
  { key: "link", label: "链接", labelEn: "Link", description: "链接到笔记或网页", descriptionEn: "Link to a note or webpage", command: "link", keywords: "url wiki", icon: Link2 },
];
export function matchingSlashItems(query: string): readonly SlashItem[] {
  const needle = query.trim().toLowerCase();
  return needle ? SLASH_ITEMS.filter(item => [item.key, item.label, item.labelEn, item.description, item.descriptionEn, ...item.keywords.split(" ")].some(value => value.toLowerCase().includes(needle))) : SLASH_ITEMS;
}
export interface SmartMenuItem { id: string; title: string; subtitle?: string; shortcut?: string; badge?: string; icon?: LucideIcon; color?: string; activate: () => void }
interface SmartMenuProps { anchor: DOMRect | null; contextElement: HTMLElement; getCaret: () => DOMRect | null; kind: SmartTrigger["kind"]; query: string; items: SmartMenuItem[]; selected: number; onSelect: (index: number) => void; onClose: () => void }
export function SmartMenu({ anchor, contextElement, getCaret, kind, query, items, selected, onSelect, onClose }: SmartMenuProps) {
  const t = useLanguage();
  const list = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (list.current) list.current.scrollTop = 0;
  }, [query]);
  useEffect(() => {
    const frame = requestAnimationFrame(() => {
      const host = list.current;
      const row = host?.querySelector<HTMLElement>("[data-smart-index='" + selected + "']");
      if (!host || !row) return;
      const bounds = host.getBoundingClientRect(), item = row.getBoundingClientRect();
      const adjustment = item.top < bounds.top ? item.top - bounds.top : Math.max(0, item.bottom - bounds.bottom);
      if (adjustment) host.scrollBy({ top: adjustment, behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth" });
    });
    return () => cancelAnimationFrame(frame);
  }, [selected, items.length, anchor]);
  const title = kind === "note" ? t("链接到笔记", "Link to Note") : kind === "tag" ? t("标签", "Tags") : kind === "category" ? t("任务分类", "Task Category") : t("快捷命令", "Commands");
  const empty = {
    slash: t("没有匹配的命令", "No matching command"),
    category: t("输入分类名称…", "Type a category name…"),
    note: t("输入笔记标题…", "Type a note title…"),
    tag: t("输入标签名称…", "Type a tag name…"),
  }[kind];
  const HeadingIcon = { slash: Command, category: FolderCog, note: Link2, tag: Hash }[kind];
  return <FloatingPanel anchor={anchor} contextElement={contextElement} getCaret={getCaret} onClose={onClose} focus={false} label={title}
    placementOffset={5} className="ax-editor-smart-menu">
    <div className="ax-editor-menu-heading"><span><HeadingIcon size={12} />{title}</span><kbd>{kind === "slash" ? "↑↓ · ↵" : "↵"}</kbd></div>
    <div className="ax-editor-smart-rows" data-kind={kind} ref={list}>
      {items.length === 0 ? <p className="ax-editor-menu-empty">{empty}</p> : items.map((item, index) => {
        const Icon = item.icon ?? (kind === "note" ? FileText : PlusCircle);
        return <button type="button" key={item.id} role="option" aria-selected={index === selected}
          data-smart-index={index} className={"ax-editor-smart-row" + (index === selected ? " is-selected" : "")}
          onMouseDown={event => event.preventDefault()} onMouseEnter={() => onSelect(index)} onClick={item.activate}>
          {kind === "category" && item.color && <i className="ax-editor-category-dot" style={{ background: item.color }} />}
          {kind !== "tag" && <i className="ax-editor-smart-icon" style={item.color ? { color: item.color } : undefined}><Icon size={14} /></i>}
          <span className="ax-editor-smart-text">
            <strong className="ax-editor-smart-title"><span>{item.title}</span>{item.shortcut && <code>{item.shortcut}</code>}</strong>
            {item.subtitle && <small>{item.subtitle}</small>}
          </span>
          {item.badge && <small>{item.badge}</small>}
        </button>;
      })}
    </div>
  </FloatingPanel>;
}
