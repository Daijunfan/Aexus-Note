import { useEffect, useRef, useState } from "react";
import { getMarkRange } from "@tiptap/core";
import type { Editor } from "@tiptap/core";
import { withWorkspaceWriteBarrier } from "../../store";
import { shortcutLabel } from "../../api";
import { canonicalEditorTextColor } from "../../styles/theme";
import { AlignCenter, AlignLeft, AlignRight, Check, CodeXml, Eraser, Flag, IndentDecrease, IndentIncrease, Link2, List, ListChecks, ListOrdered, Minus, Palette, Quote, Search, X } from "lucide-react";
import { InlineCalendar, TimePickerButton } from "../common/CustomDateTimePicker";
import { formatForDisplay } from "../common/formulaDisplay";
import { recordColorUsage } from "../common/smartColorPalette";
import { UniversalColorPicker } from "../common/UniversalColorPicker";
import { FloatingPanel } from "./FloatingPanel";
import { insertInlineLink } from "./commands";
import { HIGHLIGHTS, localDateValue, noteDestination, number, record, safeColor, safeURL, text, TEXT_COLORS } from "./model";
import { useLanguage } from "../common/useLanguage";
import { CATEGORY_COLORS, CATEGORY_ICON_OPTIONS } from "./taskCategories";
import type { TaskTarget } from "./extensions";
import type { EditorCommandName, FormatAnchor, JsonRecord, NoteEditorProps, NoteReference, TaskCategoryReference } from "./types";

export function FormatPanel({ editor, anchor, trigger, onClose, onCommand, onHistoryBoundary }: {
  editor: Editor; anchor: DOMRect; trigger?: FormatAnchor; onClose: () => void; onCommand: (name: EditorCommandName, value?: unknown) => void; onHistoryBoundary?: () => void;
}) {
  const t = useLanguage();
  const [, refresh] = useState(0);
  const [pickerAnchor, setPickerAnchor] = useState<{ x: number; y: number } | null>(null);
  const customColorBtnRef = useRef<HTMLButtonElement>(null);
  const highlightNames: Record<string, string> = { purple: t("紫色", "Purple"), pink: t("粉色", "Pink"), orange: t("橙色", "Orange"), mint: t("薄荷绿", "Mint"), blue: t("蓝色", "Blue") };
  useEffect(() => { const listener = () => refresh(value => value + 1); editor.on("transaction", listener); return () => { editor.off("transaction", listener); }; }, [editor]);
  useEffect(() => {
    trigger?.onOpenChange(true);
    return () => trigger?.onOpenChange(false);
  }, [trigger]);
  const paragraph = editor.getAttributes("aexusParagraph");
  const marks = editor.getAttributes("aexusStyle");
  const color = canonicalEditorTextColor(marks.textColorHex);
  const formats: [EditorCommandName, string][] = [
    ["title", t("大标题", "Title")], ["heading", t("标题", "Heading")], ["subheading", t("副标题", "Subheading")],
    ["body", t("正文", "Body")], ["monostyled", t("等宽", "Mono")],
  ];
  const inline = [
    ["bold", "B", t("粗体", "Bold"), shortcutLabel("B")], ["italic", "I", t("斜体", "Italic"), shortcutLabel("I")],
    ["underline", "U", t("下划线", "Underline"), shortcutLabel("U")], ["strike", "S", t("删除线", "Strikethrough"), shortcutLabel("X", { shift: true })],
  ] as const;
  const alignment = [
    ["alignLeft", AlignLeft, t("左对齐", "Align Left"), "leading"], ["alignCenter", AlignCenter, t("居中对齐", "Align Center"), "center"],
    ["alignRight", AlignRight, t("右对齐", "Align Right"), "trailing"],
  ] as const;
  const lists = [
    ["checklist", ListChecks, t("清单", "Checklist"), "checklist", shortcutLabel("L", { shift: true })],
    ["bullet", List, t("项目符号列表", "Bulleted List"), "bulletList", ""],
    ["dashed", Minus, t("短划线列表", "Dashed List"), "dashedList", ""],
    ["numbered", ListOrdered, t("编号列表", "Numbered List"), "numberedList", ""],
    ["quote", Quote, t("引用块", "Block Quote"), "blockQuote", shortcutLabel("'")],
  ] as const;
  return <FloatingPanel anchor={anchor} anchorElement={trigger?.element} label={t("文本格式", "Text Format")}
    onClose={onClose} focus={false} role="dialog" placement="bottom" placementOffset={8} className="ax-editor-format-panel">
    <div className="ax-editor-format-body" onMouseDown={event => {
      if (event.target instanceof Element && event.target.closest("button")) event.preventDefault();
    }}>
      <div className="ax-editor-format-styles">{formats.map(([command, label]) => <button
        type="button" key={command} data-style={command} aria-pressed={paragraph.style === command} onClick={() => onCommand(command)}>{label}</button>)}</div>
      <div className="ax-editor-format-divider" />
      <div className="ax-editor-format-icons">
        {inline.map(([command, letter, label, shortcut]) => <button type="button" key={command} data-format={command}
          title={shortcut ? label + " (" + shortcut + ")" : label} aria-label={label} aria-pressed={editor.isActive(command)}
          onClick={() => onCommand(command)}>{letter}</button>)}
        <button type="button" title={t("行内代码", "Inline Code") + " (" + shortcutLabel("E") + ")"} aria-label={t("行内代码", "Inline Code")} aria-pressed={editor.isActive("code")}
          onClick={() => onCommand("inlineCode")}><CodeXml size={13} /></button>
        <div className="ax-editor-format-align">{alignment.map(([command, Icon, label, value]) => <button type="button" key={command}
          title={label} aria-label={label} aria-pressed={paragraph.alignment === value} onClick={() => onCommand(command)}><Icon size={13} /></button>)}</div>
      </div>
      <div className="ax-editor-format-icons">
        {lists.map(([command, Icon, label, style, shortcut]) => <button type="button" key={command} title={shortcut ? label + " (" + shortcut + ")" : label}
          aria-label={label} aria-pressed={paragraph.style === style}
          onClick={() => { if (command !== "checklist" || paragraph.style !== style) onCommand(command); }}><Icon size={14} /></button>)}
        <div className="ax-editor-format-indent">
          <button type="button" title={t("减少缩进", "Decrease Indent")} aria-label={t("减少缩进", "Decrease Indent")}
            onClick={() => onCommand("outdent")}><IndentDecrease size={14} /></button>
          <button type="button" title={t("增加缩进", "Increase Indent")} aria-label={t("增加缩进", "Increase Indent")}
            onClick={() => onCommand("indent")}><IndentIncrease size={14} /></button>
        </div>
      </div>
      <div className="ax-editor-format-divider" />
      <div className="ax-editor-format-colors">
        <div className="ax-editor-format-heading">
          <span>{t("文字颜色", "Text Color")}</span>
          <button type="button" disabled={!color} title={t("恢复默认文字颜色", "Reset to Default Text Color")}
            onClick={() => onCommand("textColor", null)}>{t("重置", "Reset")}</button>
          <button ref={customColorBtnRef} type="button" className="ax-editor-custom-color" title={t("自定义文字颜色…", "Custom Text Color…")}
            aria-label={t("自定义文字颜色", "Custom Text Color")}
            onClick={event => {
              const rect = event.currentTarget.getBoundingClientRect();
              setPickerAnchor(open => open ? null : { x: rect.left - 190, y: rect.bottom + 8 });
            }}>
            <Palette size={13} />
          </button>
          {pickerAnchor && <UniversalColorPicker
            anchor={pickerAnchor}
            triggerRef={customColorBtnRef}
            initialHex={color ?? "#4B5563"}
            kind="textColor"
            title={t("自定义文字颜色", "Custom Text Color")}
            onChange={hex => onCommand("textColorPreview", hex)}
            onCommit={hex => { recordColorUsage("textColor", hex); onCommand("textColor", hex); }}
            onReset={() => onCommand("textColor", null)}
            onClose={() => { setPickerAnchor(null); onHistoryBoundary?.(); }}
          />}
        </div>
        <div className="ax-editor-format-swatches">
          <button type="button" className="ax-editor-default-color" title={t("默认（重置）", "Default (Reset)")} aria-label={t("默认（重置）", "Default (Reset)")}
            aria-pressed={!color} onClick={() => onCommand("textColor", null)}>A</button>
          {TEXT_COLORS.map(([name, label, value, , english]) => <button type="button" key={name} title={t(label, english)} aria-label={t(label, english)}
            style={{ background: "var(--ax-editor-color-" + name + "," + value + ")" }} aria-pressed={color === value}
            onClick={() => { if (color !== value) recordColorUsage("textColor", value, english); onCommand("textColor", color === value ? null : value); }} />)}
        </div>
      </div>
      <div className="ax-editor-format-divider" />
      <div className="ax-editor-format-highlight">
        <span>{t("高亮", "Highlight")}</span>
        <div className="ax-editor-format-swatches">{Object.entries(HIGHLIGHTS).map(([name, value]) => <button type="button" key={name}
          title={highlightNames[name]} aria-label={highlightNames[name]} style={{ background: value }} aria-pressed={marks.highlight === name}
          onClick={() => onCommand("highlight", marks.highlight === name ? null : name)} />)}</div>
        <button className="ax-editor-format-eraser" type="button" title={t("清除格式", "Clear Formatting")} aria-label={t("清除格式", "Clear Formatting")}
          onClick={() => onCommand("clearFormatting")}><Eraser size={13} /></button>
      </div>
    </div>
  </FloatingPanel>;
}

export function LinkPanel({ editor, anchor, notes, noteId, onClose, onCreateNote, onError }: {
  editor: Editor; anchor: DOMRect; notes: readonly NoteReference[]; noteId: string; onClose: () => void;
  onCreateNote?: (title: string) => string | null | Promise<string | null>; onError: (message: string) => void;
}) {
  const t = useLanguage();
  const [origin] = useState(() => {
    const { doc, selection } = editor.state;
    const active = editor.isActive("aexusLink");
    const range = active && selection.empty ? getMarkRange(selection.$from, editor.schema.marks.aexusLink) : undefined;
    const { from, to } = range || selection;
    const link: JsonRecord = active ? record(editor.getAttributes("aexusLink").target) : {};
    return { doc, from, to, active, link, label: doc.textBetween(from, to, " ") };
  });
  const originalNote = record(origin.link.note);
  const [tab, setTab] = useState<"note" | "url">(origin.link.url ? "url" : "note");
  const [query, setQuery] = useState(text(record(origin.link.url)._0) || formatForDisplay(text(originalNote.title)));
  const [label, setLabel] = useState(origin.label);
  const [busy, setBusy] = useState(false), [error, setError] = useState("");
  const alive = useRef(true);
  useEffect(() => { alive.current = true; return () => { alive.current = false; }; }, []);
  const needle = query.trim().toLowerCase();
  const matching = notes.filter(note => note.id !== noteId && (!needle
    || note.title.toLowerCase().includes(needle)
    || formatForDisplay(note.title).toLowerCase().includes(needle)
    || note.folderName?.toLowerCase().includes(needle)
    || (note.folderName ? formatForDisplay(note.folderName).toLowerCase().includes(needle) : false))).sort((a, b) => Number(b.id === originalNote.noteId) - Number(a.id === originalNote.noteId)).slice(0, 12);
  const pastedNote = noteDestination(query);
  const url = safeURL(query) ?? (/^[^\s/:]+\.[^\s:]+$/.test(query.trim()) ? safeURL("https://" + query.trim()) : undefined);
  const ready = () => {
    if (editor.isDestroyed || !editor.isEditable) return false;
    if (origin.doc.eq(editor.state.doc)) return true;
    setError(t("笔记已更新，请重新选择链接。", "This note changed. Select the link again."));
    return false;
  };
  const apply = (target: JsonRecord, title: string) => {
    if (!ready()) return;
    const key = target.note ? "note" : "url";
    const preserved = origin.link[key] ? { ...origin.link, [key]: { ...record(origin.link[key]), ...record(target[key]) } } : target;
    const defaultLabel = target.note ? formatForDisplay(title) : title;
    if (insertInlineLink(editor, preserved, label || defaultLabel || t("无标题笔记", "Untitled Note"), origin)) onClose();
  };
  const applyURL = () => {
    if (url) apply({ url: { _0: url } }, url);
    else setError(t("请输入有效的链接。", "Enter a valid link."));
  };
  const create = async () => {
    if (!onCreateNote || !query.trim() || !ready() || busy) return;
    setBusy(true); setError("");
    const before = editor.state.doc;
    try { await withWorkspaceWriteBarrier(async () => { const title = query.trim(), id = await onCreateNote(title); if (id && alive.current && !editor.isDestroyed) {
      if (editor.state.doc.eq(before)) apply({ note: { noteId: id, title } }, title);
      else setError(t("笔记已创建，请重新选择插入链接的位置。", "Note created. Choose where to insert its link."));
    } }); }
    catch (failure) { const message = failure instanceof Error ? failure.message : String(failure); setError(message); onError(message); }
    finally { setBusy(false); }
  };
  const heading = origin.active ? t("编辑链接", "Edit Link") : t("添加链接", "Add Link");
  return <FloatingPanel anchor={anchor} label={heading} onClose={onClose} className="ax-editor-link-panel">
    <div className="ax-editor-panel-title"><strong>{heading}</strong><button type="button" aria-label={t("关闭", "Close")} onClick={onClose}><X size={14} /></button></div>
    <div className="ax-editor-panel-tabs"><button type="button" aria-pressed={tab === "note"} onClick={() => { setTab("note"); setQuery(""); }}>{t("笔记", "Note")}</button>
      <button type="button" aria-pressed={tab === "url"} onClick={() => { setTab("url"); setQuery(""); }}>{t("网页", "Web Link")}</button></div>
    <label>{t("显示文字", "Display Text")}<input value={label} onChange={event => setLabel(event.target.value)} /></label>
    <label>{tab === "note" ? t("搜索笔记", "Search Notes") : t("网址", "URL")}<div className="ax-editor-search-field"><Search size={14} /><input autoFocus value={query} spellCheck={false} placeholder={tab === "note" ? t("输入笔记名称…", "Note name…") : "https://"}
      onChange={event => { setQuery(event.target.value); setError(""); }} onKeyDown={event => {
        if (event.key !== "Enter" || event.nativeEvent.isComposing || event.nativeEvent.keyCode === 229) return;
        event.preventDefault();
        if (tab === "url" || pastedNote) applyURL();
        else if (matching[0]) apply({ note: { noteId: matching[0].id, title: matching[0].title } }, matching[0].title);
      }} /></div></label>
    {tab === "note" && !pastedNote ? <div className="ax-editor-link-results">{matching.map(note => <button type="button" key={note.id} onClick={() => apply({ note: { noteId: note.id, title: note.title } }, note.title)}><Link2 size={13} /><span>{formatForDisplay(note.title) || t("无标题笔记", "Untitled Note")}</span></button>)}
      {onCreateNote && query.trim() && !matching.some(note => note.title.toLowerCase() === query.trim().toLowerCase() || formatForDisplay(note.title).toLowerCase() === query.trim().toLowerCase()) && <button type="button" disabled={busy} onClick={() => void create()}>{t("新建笔记：", "Create Note: ")}{query.trim()}</button>}
      {!matching.length && !onCreateNote && <span className="ax-editor-muted">{t("没有匹配的笔记", "No matching notes")}</span>}</div>
      : <button type="button" className="ax-editor-apply-button" disabled={!url || busy} onClick={applyURL}><Check size={14} />{origin.active ? t("更新链接", "Update Link") : t("插入链接", "Insert Link")}</button>}
    {origin.active && <button type="button" className="ax-editor-panel-text-button" onClick={() => {
      if (!ready()) return;
      editor.chain().focus().setTextSelection({ from: origin.from, to: origin.to }).unsetMark("aexusLink").run(); onClose();
    }}>{t("移除链接", "Remove Link")}</button>}
    {error && <p className="ax-editor-inline-error" role="alert">{error}</p>}
  </FloatingPanel>;
}

export function TaskPanel({ target, categories, onClose, onCreateCategory }: { target: TaskTarget; categories: readonly TaskCategoryReference[]; onClose: () => void; onCreateCategory?: NoteEditorProps["onCreateTaskCategory"] }) {
  const t = useLanguage();
  const read = (): JsonRecord => {
    let result: JsonRecord = {};
    if (!target.editor.isDestroyed) target.editor.state.doc.forEach(node => { if (node.attrs.id === target.paragraphId) result = record(node.attrs.taskMeta); });
    return result;
  };
  const [metadata, setMetadata] = useState(read);
  const [creating, setCreating] = useState(false), [categoryName, setCategoryName] = useState(""), [categoryColor, setCategoryColor] = useState("#007AFF");
  const [categoryIcon, setCategoryIcon] = useState("folder.badge.gearshape");
  const [categoryBusy, setCategoryBusy] = useState(false), [categoryError, setCategoryError] = useState("");
  const [createdCategories, setCreatedCategories] = useState<TaskCategoryReference[]>([]);
  const availableCategories = [...categories, ...createdCategories.filter(created => !categories.some(category => category.id === created.id))];
  const change = (patch: JsonRecord) => {
    if (target.editor.isDestroyed || !target.editor.isEditable || target.editor.view.composing) return;
    const tr = target.editor.state.tr;
    target.editor.state.doc.forEach((node, pos) => {
      if (node.attrs.id !== target.paragraphId) return;
      const next = { ...record(node.attrs.taskMeta), ...patch }; setMetadata(next);
      tr.setNodeMarkup(pos, undefined, { ...node.attrs, taskMeta: next });
    });
    if (tr.docChanged) target.editor.view.dispatch(tr);
  };
  const createCategory = async () => {
    const create = onCreateCategory;
    if (!create || !categoryName.trim() || categoryBusy) return;
    setCategoryBusy(true); setCategoryError("");
    try {
      await withWorkspaceWriteBarrier(async () => {
        const created = await create(categoryName.trim(), categoryIcon, categoryColor);
        if (!created) throw new Error(t("分类未能创建。", "The category could not be created."));
        if (target.editor.isDestroyed) return;
        setCreatedCategories(current => [...current, created]); change({ categoryId: created.id }); setCategoryName(""); setCreating(false);
      });
    } catch (failure) { setCategoryError(failure instanceof Error ? failure.message : String(failure)); }
    finally { setCategoryBusy(false); }
  };
  const date = localDateValue(metadata.dueDate);
  const quickDate = (days: number) => {
    const next = new Date(); next.setDate(next.getDate() + days); next.setHours(0, 0, 0, 0);
    if (metadata.hasTime && typeof metadata.dueDate === "number") { const previous = new Date(metadata.dueDate * 1000); next.setHours(previous.getHours(), previous.getMinutes()); }
    change({ dueDate: next.getTime() / 1000 });
  };
  return <FloatingPanel anchor={target.anchor} onClose={onClose} label={t("任务详情", "Task Details")} className="ax-editor-task-panel">
    <div className="ax-editor-panel-title"><strong>{t("任务详情", "Task Details")}</strong><button type="button" onClick={() => change({ categoryId: null, dueDate: null, hasTime: false, priority: 0, isFlagged: false })}>{t("重置", "Reset")}</button><button type="button" onClick={onClose} aria-label={t("关闭", "Close")}><X size={14} /></button></div>
    <div className="ax-editor-panel-divider" /><div className="ax-editor-menu-heading">{t("分类", "Category")}{onCreateCategory && <button type="button" onClick={() => setCreating(value => !value)}>{creating ? t("取消", "Cancel") : t("新建", "New")}</button>}</div>
    <div className="ax-editor-task-pills ax-editor-category-pills"><button type="button" aria-pressed={!metadata.categoryId} onClick={() => change({ categoryId: null })}>{t("无", "None")}</button>
      {availableCategories.map(category => <button type="button" key={category.id} aria-pressed={metadata.categoryId === category.id} onClick={() => change({ categoryId: category.id })}><i style={{ background: safeColor(category.colorHex) ?? "var(--ax-accent)" }} />{category.name}</button>)}</div>
    {creating && onCreateCategory && <div className="ax-editor-category-create"><div><input value={categoryName} placeholder={t("分类名称…", "Category name…")} aria-label={t("分类名称", "Category Name")} onChange={event => setCategoryName(event.target.value)}
      onKeyDown={event => { if (event.key === "Enter" && !event.nativeEvent.isComposing && event.nativeEvent.keyCode !== 229) { event.preventDefault(); void createCategory(); } }} /><button type="button" disabled={!categoryName.trim() || categoryBusy} onClick={() => void createCategory()}>{t("添加", "Add")}</button></div>
      <div className="ax-editor-swatches">{CATEGORY_COLORS.map(color => <button key={color} type="button" aria-label={color} aria-pressed={categoryColor === color} style={{ background: color }} onClick={() => setCategoryColor(color)} />)}</div>
      <div className="ax-editor-category-icons" role="group" aria-label={t("分类图标", "Category Icon")}>{CATEGORY_ICON_OPTIONS.map(({ value, chinese, english, Icon }) =>
        <button key={value} type="button" title={t(chinese, english)} aria-label={t(chinese, english)} aria-pressed={categoryIcon === value} onClick={() => setCategoryIcon(value)}><Icon size={12} /></button>)}</div></div>}
    {categoryError && <p className="ax-editor-inline-error" role="alert">{categoryError}</p>}
    <div className="ax-editor-panel-divider" /><div className="ax-editor-menu-heading">{t("截止日期", "Due Date")}</div>
    <div className="ax-editor-task-pills">{([[0, t("今天", "Today")], [1, t("明天", "Tomorrow")], [7, t("下周", "Next Week")]] as const).map(([days, label]) => <button type="button" key={days} onClick={() => quickDate(days)}>{label}</button>)}
      {date && <button type="button" aria-label={t("清除日期", "Clear Date")} onClick={() => change({ dueDate: null, hasTime: false })}><X size={12} /></button>}</div>
    <InlineCalendar value={date} onChange={nextYmd => {
      if (!nextYmd) { change({ dueDate: null, hasTime: false }); return; }
      const [year, month, day] = nextYmd.split("-").map(Number), next = new Date(year, month - 1, day);
      if (metadata.hasTime && typeof metadata.dueDate === "number") { const previous = new Date(metadata.dueDate * 1000); next.setHours(previous.getHours(), previous.getMinutes()); }
      if (Number.isFinite(next.getTime())) change({ dueDate: next.getTime() / 1000 });
    }} />
    {date && <label className="ax-editor-task-time"><input type="checkbox" checked={metadata.hasTime === true} onChange={event => {
      const next = new Date(number(metadata.dueDate) * 1000);
      if (event.target.checked && !next.getHours() && !next.getMinutes()) next.setHours(9);
      change({ hasTime: event.target.checked, dueDate: next.getTime() / 1000 });
    }} />{t("包含时间", "Include Time")}{metadata.hasTime === true && <TimePickerButton ariaLabel={t("截止时间", "Due Time")}
      value={new Date(number(metadata.dueDate) * 1000).toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit" })}
      onChange={nextHm => {
        const [hour, minute] = nextHm.split(":").map(Number); if (!Number.isFinite(hour) || !Number.isFinite(minute)) return;
        const next = new Date(number(metadata.dueDate) * 1000); next.setHours(hour, minute, 0, 0); change({ dueDate: next.getTime() / 1000, hasTime: true });
      }} />}</label>}
    <div className="ax-editor-panel-divider" /><div className="ax-editor-menu-heading">{t("优先级", "Priority")}</div>
    <div className="ax-editor-task-pills ax-editor-task-priority">{[t("无", "None"), t("! 低", "! Low"), t("!! 中", "!! Med"), t("!!! 高", "!!! High")].map((label, priority) => <button type="button" key={priority} aria-pressed={number(metadata.priority) === priority} onClick={() => change({ priority })}>{label}</button>)}</div>
    <label className="ax-editor-task-time"><Flag size={13} />{t("旗标", "Flagged")}<input type="checkbox" checked={metadata.isFlagged === true} onChange={event => change({ isFlagged: event.target.checked })} /></label>
  </FloatingPanel>;
}

