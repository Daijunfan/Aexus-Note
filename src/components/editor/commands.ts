import type { Editor } from "@tiptap/core";
import type { Node as ProseMirrorNode } from "@tiptap/pm/model";
import { TextSelection } from "@tiptap/pm/state";
import { resolveTypography } from "../../styles/theme";
import { resolveNoteHighlightPatch } from "../common/smartColorPalette";
import { headingLevel, isList, makeParagraph, newId, number, record, text } from "./model";
import { BREAK_HISTORY_META } from "./smartInput";
import type { EditorCommandName, JsonRecord } from "./types";

/** Shared menu-ID -> NoteEditor command mapping used by NoteEditor and shell windows. */
export const NATIVE_EDITOR_MENU_COMMANDS: Readonly<Record<string, EditorCommandName>> = {
  "edit.undo": "undo", "edit.redo": "redo", "edit.find": "find", "format.insertLink": "link", "file.attach": "attachment",
  "format.indent": "indent", "format.outdent": "outdent",
  "format.title": "title", "format.heading": "heading", "format.subheading": "subheading", "format.body": "body",
  "format.monostyled": "monostyled", "format.quote": "quote", "format.bold": "bold", "format.italic": "italic", "format.underline": "underline",
  "format.strikethrough": "strike", "format.inlineCode": "inlineCode", "format.checklist": "checklist", "format.bulletList": "bullet",
  "format.dashedList": "dashed", "format.numberedList": "numbered", "format.table": "table", "format.sketch": "sketch",
  "format.audio": "audio", "format.latex": "latex", "format.divider": "divider", "format.clearFormatting": "clearFormatting",
  "format.increaseFontSize": "fontIncrease", "format.decreaseFontSize": "fontDecrease", "format.resetFontSize": "fontReset",
  "format.checkAll": "checkAll", "format.uncheckAll": "uncheckAll", "format.deleteChecked": "deleteChecked",
  "format.collapseAll": "collapseAll", "format.expandAll": "expandAll", "format.moveLineUp": "moveLineUp", "format.moveLineDown": "moveLineDown",
};

/** Only H2 (`heading`) and H3 (`subheading`) fold in Swift `91b9caf`; H1 (`title`) never folds. */
export function headingFoldLevel(style: unknown): number {
  return style === "heading" ? 2 : style === "subheading" ? 3 : 0;
}

function isAtVisualStart(node: ProseMirrorNode, parentOffset: number): boolean {
  if (parentOffset === 0) return true;
  let offset = 0;
  for (let i = 0; i < node.childCount && offset < parentOffset; i++) {
    const child = node.child(i);
    if (!(child.type.name === "aexusOpaqueInline" && child.attrs.empty === true)) return false;
    offset += child.nodeSize;
  }
  return offset === parentOffset;
}

function isParagraphVisuallyEmpty(node: ProseMirrorNode): boolean {
  return node.textBetween(0, node.content.size, "", leaf =>
    leaf.type.name === "aexusOpaqueInline" && leaf.attrs.empty === true ? "" : "\uFFFC").trim() === "";
}

function isPreviousParagraphFolded(doc: ProseMirrorNode, currentPos: number): boolean {
  let hiddenLevel = 0;
  let prevHidden = false;
  let stopped = false;
  doc.forEach((node, pos) => {
    if (stopped) return;
    if (pos >= currentPos) { stopped = true; return; }
    const level = headingFoldLevel(node.attrs.style);
    if (hiddenLevel && level && level <= hiddenLevel) hiddenLevel = 0;
    prevHidden = hiddenLevel > 0;
    if (!hiddenLevel && level && node.attrs.isCollapsed) hiddenLevel = level;
  });
  return prevHidden;
}

export function selectedParagraphs(editor: Editor): { node: ProseMirrorNode; pos: number }[] {
  const { from, to, empty } = editor.state.selection;
  const result: { node: ProseMirrorNode; pos: number }[] = [];
  editor.state.doc.forEach((node, pos) => {
    if (node.type.name !== "aexusParagraph") return;
    if (empty ? from > pos && from < pos + node.nodeSize : pos < to && pos + node.nodeSize > from) result.push({ node, pos });
  });
  return result;
}

export function updateParagraphs(editor: Editor, update: (attrs: JsonRecord) => JsonRecord, all = false, breakHistory = true): boolean {
  if (!editor.isEditable || editor.view.composing) return false;
  const tr = editor.state.tr;
  if (all) editor.state.doc.forEach((node, pos) => {
    if (node.type.name === "aexusParagraph") tr.setNodeMarkup(pos, undefined, { ...node.attrs, ...update(node.attrs) });
  });
  else for (const { node, pos } of selectedParagraphs(editor)) tr.setNodeMarkup(pos, undefined, { ...node.attrs, ...update(node.attrs) });
  if (!tr.docChanged) return false;
  if (breakHistory) tr.setMeta(BREAK_HISTORY_META, true);
  editor.view.dispatch(tr.scrollIntoView());
  return true;
}

export function setParagraphStyle(editor: Editor, style: string): boolean {
  return updateParagraphs(editor, attrs => ({
    style, isCollapsed: false,
    isChecked: style === "checklist" ? attrs.isChecked === true : false,
    taskMeta: style === "checklist" ? (attrs.taskMeta ?? null) : null,
    codeLanguage: style === "monostyled" ? attrs.codeLanguage : null,
  }));
}

export function changeIndent(editor: Editor, delta: number, consumeAtBound = false): boolean {
  if (!editor.isEditable || editor.view.composing) return false;
  const targets = selectedParagraphs(editor);
  if (!targets.length) return false;
  const changed = updateParagraphs(editor, attrs => ({ indentLevel: Math.min(6, Math.max(0, number(attrs.indentLevel) + delta)) }));
  return changed || consumeAtBound;
}

export function splitParagraph(editor: Editor): boolean {
  if (!editor.isEditable || editor.view.composing) return false;
  const { $from, empty } = editor.state.selection;
  const current = $from.parent;
  if (current.type.name !== "aexusParagraph") return false;
  const style = text(current.attrs.style, "body");
  if ((isList(style) || style === "blockQuote") && isParagraphVisuallyEmpty(current) && empty) {
    return number(current.attrs.indentLevel) > 0 ? changeIndent(editor, -1) : setParagraphStyle(editor, "body");
  }
  const tail = current.textBetween($from.parentOffset, current.content.size, "", leaf =>
    leaf.type.name === "aexusOpaqueInline" && leaf.attrs.empty === true ? "" : "\uFFFC").trim();
  const nextStyle = headingLevel(style) > 0 && tail === "" ? "body" : style;
  const nextTask = style === "checklist" && record(current.attrs.taskMeta).categoryId
    ? { categoryId: record(current.attrs.taskMeta).categoryId, hasTime: false, priority: 0, isFlagged: false } : null;
  return editor.chain().splitBlock().command(({ tr }) => {
    const next = tr.selection.$from;
    if (next.parent.type.name !== "aexusParagraph") return false;
    const raw = makeParagraph(nextStyle);
    tr.setNodeMarkup(next.before(), undefined, {
      ...next.parent.attrs, raw, id: raw.id, style: nextStyle, isChecked: false, isCollapsed: false,
      indentLevel: headingLevel(style) ? 0 : number(current.attrs.indentLevel), taskMeta: nextTask,
      codeLanguage: nextStyle === "monostyled" ? current.attrs.codeLanguage : null,
    });
    tr.setStoredMarks(null);
    tr.setMeta(BREAK_HISTORY_META, true);
    return true;
  }).run();
}

export function backspaceParagraph(editor: Editor, lineDelete = false): boolean {
  if (!editor.isEditable || editor.view.composing) return false;
  const { $from, empty } = editor.state.selection;
  if (!empty || $from.parent.type.name !== "aexusParagraph" || !isAtVisualStart($from.parent, $from.parentOffset)) return false;
  const attrs = $from.parent.attrs;
  if (number(attrs.indentLevel) > 0) return changeIndent(editor, -1);
  if (isList(attrs.style) || attrs.style === "blockQuote" || attrs.style === "monostyled"
    || (!lineDelete && headingLevel(attrs.style) > 0 && ($from.before() === 0 || isParagraphVisuallyEmpty($from.parent)))) {
    return setParagraphStyle(editor, "body");
  }
  if (!lineDelete && isPreviousParagraphFolded(editor.state.doc, $from.before())) return true;
  if (!lineDelete && $from.parentOffset > 0 && $from.before() > 0) {
    const tr = editor.state.tr.delete($from.start(), $from.pos);
    tr.setMeta(BREAK_HISTORY_META, true);
    editor.view.dispatch(tr);
  }
  return false;
}

export function moveParagraphs(editor: Editor, direction: -1 | 1): boolean {
  if (!editor.isEditable || editor.view.composing) return false;
  const selected = selectedParagraphs(editor);
  if (!selected.length) return false;
  const nodes: ProseMirrorNode[] = [];
  const positions: number[] = [];
  editor.state.doc.forEach((node, pos) => { nodes.push(node); positions.push(pos); });
  const first = positions.indexOf(selected[0].pos);
  const last = first + selected.length - 1;
  if ((direction < 0 && first === 0) || (direction > 0 && last === nodes.length - 1)) return false;
  const { anchor, head } = editor.state.selection;
  const moving = nodes.splice(first, selected.length);
  const destination = first + direction;
  nodes.splice(destination, 0, ...moving);
  const newPos = nodes.slice(0, destination).reduce((sum, node) => sum + node.nodeSize, 0);
  const tr = editor.state.tr.replaceWith(0, editor.state.doc.content.size, nodes);
  const offset = newPos - selected[0].pos;
  tr.setSelection(TextSelection.create(tr.doc, anchor + offset, head + offset));
  editor.view.dispatch(tr.setMeta(BREAK_HISTORY_META, true).scrollIntoView());
  return true;
}

export const COLOR_PREVIEW_META = "aexusColorPreview";

export function setRunStyle(
  editor: Editor,
  patch: JsonRecord,
  shouldFocus = true,
  preview = false,
  range?: { from: number; to: number },
): boolean {
  if (!editor.isEditable) return false;
  const chain = editor.chain();
  if (range) {
    const max = editor.state.doc.content.size;
    const from = Math.min(range.from, max);
    const to = Math.min(range.to, max);
    chain.command(({ tr }) => {
      tr.setSelection(TextSelection.between(tr.doc.resolve(from), tr.doc.resolve(to)));
      return true;
    });
  }
  if (preview) chain.command(({ tr }) => { tr.setMeta(COLOR_PREVIEW_META, true); return true; });
  return (shouldFocus ? chain.focus() : chain).setMark("aexusStyle", patch).run();
}

export function insertInlineLink(editor: Editor, target: JsonRecord, label: string, range?: { from: number; to: number }): boolean {
  if (editor.isDestroyed || !editor.isEditable || editor.view.composing || !label) return false;
  const { from, to } = range ?? editor.state.selection;
  const chain = editor.chain().focus();
  if (from !== to && editor.state.doc.textBetween(from, to, " ") === label) {
    return chain.setTextSelection({ from, to }).setMark("aexusLink", { target }).run();
  }
  // Preserve run metadata when renaming an existing link. Swift separates a fresh link from future typing.
  const prior = from === to ? [] : editor.state.doc.resolve(from).nodeAfter?.marks ?? [];
  const marks = prior.filter(mark => mark.type.name !== "aexusLink").map(mark => ({ type: mark.type.name, attrs: mark.attrs }));
  marks.push({ type: "aexusLink", attrs: { target } });
  const content = [{ type: "text", text: label, marks }];
  if (from === to) content.push({ type: "text", text: " ", marks: [] });
  return chain.insertContentAt({ from, to }, content).unsetMark("aexusLink").run();
}

export function adjustEditorFontSize(editor: Editor, step: -1 | 0 | 1, defaultFontSize?: number): boolean {
  if (editor.isDestroyed || !editor.isEditable || editor.view.composing) return false;
  const metrics = resolveTypography({ defaultFontSize });
  const nextDelta = (style: unknown, previous: number) => {
    const base = style === "title" ? metrics.title : style === "heading" ? metrics.heading
      : style === "subheading" ? metrics.subheading : style === "monostyled" ? metrics.mono : metrics.body;
    if (step === 0) return 0;
    const clamped = Math.min(96 - base, Math.max(8 - base, previous + step * 2));
    return Math.sign(clamped) * Math.round(Math.abs(clamped) * 2) / 2;
  };
  const { selection, doc, schema, tr } = editor.state;
  const { from, to, $from } = selection;
  const type = schema.marks.aexusStyle;
  if (selection.empty) {
    const size = number(editor.getAttributes(type).fontSizeDelta);
    const delta = nextDelta($from.parent.attrs.style, size);
    return delta !== size && setRunStyle(editor, { fontSizeDelta: delta });
  }
  doc.nodesBetween(from, to, (node, pos, parent) => {
    if (!node.isText || !parent) return;
    const current = type.isInSet(node.marks);
    const size = number(current?.attrs.fontSizeDelta);
    const delta = nextDelta(parent.attrs.style, size);
    if (delta === size) return;
    const start = Math.max(from, pos), end = Math.min(to, pos + node.nodeSize);
    tr.addMark(start, end, type.create({ ...current?.attrs, fontSizeDelta: delta }));
  });
  if (!tr.docChanged) return false;
  editor.view.dispatch(tr.setMeta(BREAK_HISTORY_META, true));
  return true;
}

export function runEditorCommand(editor: Editor, command: EditorCommandName, value?: unknown, defaultFontSize?: number): boolean {
  if (editor.isDestroyed) return false;
  if (command === "focus") { editor.commands.focus(); return true; }
  if (!editor.isEditable || editor.view.composing) return false;
  const styleMap: Partial<Record<EditorCommandName, string>> = {
    title: "title", heading: "heading", subheading: "subheading", body: "body", monostyled: "monostyled",
    quote: "blockQuote", bullet: "bulletList", dashed: "dashedList", numbered: "numberedList",
  };
  if (styleMap[command]) { editor.commands.focus(); return setParagraphStyle(editor, styleMap[command]); }
  switch (command) {
    case "bold": return editor.chain().focus().toggleBold().run();
    case "italic": return editor.chain().focus().toggleItalic().run();
    case "underline": return editor.chain().focus().toggleUnderline().run();
    case "strike": case "strikethrough": return editor.chain().focus().toggleStrike().run();
    case "inlineCode": return editor.chain().focus().toggleCode().run();
    case "undo": return editor.chain().focus().undo().run();
    case "redo": return editor.chain().focus().redo().run();
    case "checklist": {
      const current = selectedParagraphs(editor);
      if (current.length > 0 && current.every(item => item.node.attrs.style === "checklist")) {
        const nextChecked = current.some(item => item.node.attrs.isChecked !== true);
        return updateParagraphs(editor, attrs => ({
          isChecked: nextChecked,
          taskMeta: { ...record(attrs.taskMeta), completedAt: nextChecked ? Date.now() / 1000 : null },
        }));
      }
      return setParagraphStyle(editor, "checklist");
    }
    case "indent": return changeIndent(editor, 1);
    case "outdent": return changeIndent(editor, -1);
    case "moveLineUp": return moveParagraphs(editor, -1);
    case "moveLineDown": return moveParagraphs(editor, 1);
    case "alignLeft": case "alignCenter": case "alignRight":
      return updateParagraphs(editor, () => ({ alignment: command === "alignLeft" ? "leading" : command === "alignCenter" ? "center" : "trailing" }));
    case "highlight": return setRunStyle(editor, resolveNoteHighlightPatch(typeof value === "string" ? value : null));
    case "textColor": return setRunStyle(editor, { textColorHex: typeof value === "string" ? value : null });
    case "textColorPreview": return setRunStyle(editor, { textColorHex: typeof value === "string" ? value : null }, false, true);
    case "fontIncrease": case "fontDecrease": case "fontReset":
      return adjustEditorFontSize(editor, command === "fontIncrease" ? 1 : command === "fontDecrease" ? -1 : 0, defaultFontSize);
    case "clearFormatting": {
      const { empty } = editor.state.selection;
      const schema = editor.state.schema;
      const clearMarkTypes = ["bold", "italic", "underline", "strike", "code", "aexusStyle"]
        .map(name => schema.marks[name]).filter(Boolean);
      const tr = editor.state.tr;
      if (empty) {
        for (const { node, pos } of selectedParagraphs(editor)) {
          tr.setNodeMarkup(pos, undefined, { ...node.attrs, style: "body", indentLevel: 0, isChecked: false, isCollapsed: false, taskMeta: null, codeLanguage: null });
          for (const markType of clearMarkTypes) tr.removeMark(pos + 1, pos + node.nodeSize - 1, markType);
        }
        tr.setStoredMarks(null);
      } else {
        const { from, to } = editor.state.selection;
        for (const markType of clearMarkTypes) tr.removeMark(from, to, markType);
      }
      if (!tr.docChanged) return editor.chain().focus().unsetMark("bold").unsetMark("italic").unsetMark("underline").unsetMark("strike").unsetMark("code").unsetMark("aexusStyle").run();
      tr.setMeta(BREAK_HISTORY_META, true);
      editor.view.dispatch(tr.scrollIntoView());
      editor.commands.focus();
      return true;
    }
    case "checkAll": case "uncheckAll": {
      const entries: { node: ProseMirrorNode; pos: number }[] = [];
      editor.state.doc.forEach((node, pos) => { entries.push({ node, pos }); });
      const activePos = selectedParagraphs(editor)[0]?.pos ?? -1;
      const activeIdx = entries.findIndex(entry => entry.pos === activePos);
      let start = 0, end = entries.length - 1;
      if (activeIdx >= 0 && entries[activeIdx].node.attrs.style === "checklist") {
        start = activeIdx; end = activeIdx;
        while (start > 0 && entries[start - 1].node.attrs.style === "checklist") start--;
        while (end < entries.length - 1 && entries[end + 1].node.attrs.style === "checklist") end++;
      } else if (value === "activeGroupOnly") {
        return false;
      }
      const tr = editor.state.tr;
      const checked = command === "checkAll";
      for (let i = start; i <= end; i++) {
        const { node, pos } = entries[i];
        if (node.attrs.style === "checklist") {
          tr.setNodeMarkup(pos, undefined, {
            ...node.attrs, isChecked: checked,
            taskMeta: { ...record(node.attrs.taskMeta), completedAt: checked ? Date.now() / 1000 : null },
          });
        }
      }
      if (!tr.docChanged) return false;
      editor.view.dispatch(tr.setMeta(BREAK_HISTORY_META, true).scrollIntoView());
      return true;
    }
    case "collapseAll": case "expandAll":
      return updateParagraphs(editor, attrs => headingFoldLevel(attrs.style) ? { isCollapsed: command === "collapseAll" } : {}, true);
    case "deleteChecked": {
      const entries: { node: ProseMirrorNode; pos: number }[] = [];
      editor.state.doc.forEach((node, pos) => { entries.push({ node, pos }); });
      const activePos = selectedParagraphs(editor)[0]?.pos ?? -1;
      const activeIdx = entries.findIndex(entry => entry.pos === activePos);
      let start = 0, end = entries.length - 1;
      if (activeIdx >= 0 && entries[activeIdx].node.attrs.style === "checklist") {
        start = activeIdx; end = activeIdx;
        while (start > 0 && entries[start - 1].node.attrs.style === "checklist") start--;
        while (end < entries.length - 1 && entries[end + 1].node.attrs.style === "checklist") end++;
      } else if (value === "activeGroupOnly") {
        return false;
      }
      let removed = false;
      const kept: ProseMirrorNode[] = [];
      entries.forEach(({ node }, idx) => {
        if (idx >= start && idx <= end && node.attrs.style === "checklist" && node.attrs.isChecked) { removed = true; return; }
        kept.push(node);
      });
      if (!removed) return false;
      if (!kept.length) {
        const raw = makeParagraph();
        kept.push(editor.schema.nodes.aexusParagraph.create({ raw, id: raw.id }));
      }
      editor.view.dispatch(editor.state.tr.replaceWith(0, editor.state.doc.content.size, kept).setMeta(BREAK_HISTORY_META, true).scrollIntoView());
      return true;
    }
    default: return false;
  }
}

export function normalizeParagraphId(attrs: JsonRecord): JsonRecord {
  const id = text(attrs.id) || newId();
  return { ...attrs, id };
}
