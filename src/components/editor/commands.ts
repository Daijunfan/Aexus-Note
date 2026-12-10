import type { Editor } from "@tiptap/core";
import type { Node as ProseMirrorNode } from "@tiptap/pm/model";
import { TextSelection } from "@tiptap/pm/state";
import { resolveTypography } from "../../styles/theme";
import { headingLevel, isList, makeParagraph, newId, number, record, text } from "./model";
import type { EditorCommandName, JsonRecord } from "./types";

export function selectedParagraphs(editor: Editor): { node: ProseMirrorNode; pos: number }[] {
  const { from, to, empty } = editor.state.selection;
  const result: { node: ProseMirrorNode; pos: number }[] = [];
  editor.state.doc.forEach((node, pos) => {
    if (node.type.name !== "aexusParagraph") return;
    if (empty ? from > pos && from < pos + node.nodeSize : pos < to && pos + node.nodeSize > from) result.push({ node, pos });
  });
  return result;
}

export function updateParagraphs(editor: Editor, update: (attrs: JsonRecord) => JsonRecord, all = false): boolean {
  if (!editor.isEditable || editor.view.composing) return false;
  const tr = editor.state.tr;
  if (all) editor.state.doc.forEach((node, pos) => {
    if (node.type.name === "aexusParagraph") tr.setNodeMarkup(pos, undefined, { ...node.attrs, ...update(node.attrs) });
  });
  else for (const { node, pos } of selectedParagraphs(editor)) tr.setNodeMarkup(pos, undefined, { ...node.attrs, ...update(node.attrs) });
  if (!tr.docChanged) return false;
  editor.view.dispatch(tr.scrollIntoView());
  return true;
}

export function setParagraphStyle(editor: Editor, style: string): boolean {
  return updateParagraphs(editor, attrs => ({
    style, isCollapsed: false,
    isChecked: style === "checklist" ? attrs.isChecked === true : false,
    codeLanguage: style === "monostyled" ? attrs.codeLanguage : null,
  }));
}

export function changeIndent(editor: Editor, delta: number): boolean {
  return updateParagraphs(editor, attrs => ({ indentLevel: Math.min(6, Math.max(0, number(attrs.indentLevel) + delta)) }));
}

export function splitParagraph(editor: Editor): boolean {
  if (!editor.isEditable || editor.view.composing) return false;
  const { $from, empty } = editor.state.selection;
  const current = $from.parent;
  if (current.type.name !== "aexusParagraph") return false;
  const style = text(current.attrs.style, "body");
  if ((isList(style) || style === "blockQuote") && current.textContent.trim() === "" && empty) {
    return number(current.attrs.indentLevel) > 0 ? changeIndent(editor, -1) : setParagraphStyle(editor, "body");
  }
  const tail = current.textBetween($from.parentOffset, current.content.size).trim();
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
    return true;
  }).run();
}

export function backspaceParagraph(editor: Editor): boolean {
  if (!editor.isEditable || editor.view.composing) return false;
  const { $from, empty } = editor.state.selection;
  if (!empty || $from.parentOffset !== 0 || $from.parent.type.name !== "aexusParagraph") return false;
  const attrs = $from.parent.attrs;
  if (number(attrs.indentLevel) > 0) return changeIndent(editor, -1);
  if (isList(attrs.style) || attrs.style === "blockQuote" || attrs.style === "monostyled"
    || (headingLevel(attrs.style) > 0 && ($from.before() === 0 || $from.parent.textContent === ""))) {
    return setParagraphStyle(editor, "body");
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
  const caretOffset = editor.state.selection.from - selected[0].pos;
  const moving = nodes.splice(first, selected.length);
  const destination = first + direction;
  nodes.splice(destination, 0, ...moving);
  const newPos = nodes.slice(0, destination).reduce((sum, node) => sum + node.nodeSize, 0);
  const tr = editor.state.tr.replaceWith(0, editor.state.doc.content.size, nodes);
  tr.setSelection(TextSelection.near(tr.doc.resolve(Math.min(tr.doc.content.size, newPos + caretOffset))));
  editor.view.dispatch(tr.scrollIntoView());
  return true;
}

export function setRunStyle(editor: Editor, patch: JsonRecord): boolean {
  if (!editor.isEditable) return false;
  return editor.chain().focus().setMark("aexusStyle", patch).run();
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
  editor.view.dispatch(tr);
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
      return setParagraphStyle(editor, current.length > 0 && current.every(item => item.node.attrs.style === "checklist") ? "body" : "checklist");
    }
    case "indent": return changeIndent(editor, 1);
    case "outdent": return changeIndent(editor, -1);
    case "moveLineUp": return moveParagraphs(editor, -1);
    case "moveLineDown": return moveParagraphs(editor, 1);
    case "alignLeft": case "alignCenter": case "alignRight":
      return updateParagraphs(editor, () => ({ alignment: command === "alignLeft" ? "leading" : command === "alignCenter" ? "center" : "trailing" }));
    case "highlight": return setRunStyle(editor, { highlight: typeof value === "string" ? value : null, highlightHex: null });
    case "textColor": return setRunStyle(editor, { textColorHex: typeof value === "string" ? value : null });
    case "fontIncrease": case "fontDecrease": case "fontReset":
      return adjustEditorFontSize(editor, command === "fontIncrease" ? 1 : command === "fontDecrease" ? -1 : 0, defaultFontSize);
    case "clearFormatting":
      return editor.chain().focus().unsetMark("bold").unsetMark("italic").unsetMark("underline").unsetMark("strike")
        .unsetMark("code").unsetMark("aexusStyle").unsetMark("aexusLink").run();
    case "checkAll": case "uncheckAll":
      return updateParagraphs(editor, attrs => attrs.style === "checklist" ? {
        isChecked: command === "checkAll",
        taskMeta: { ...record(attrs.taskMeta), completedAt: command === "checkAll" ? Date.now() / 1000 : null },
      } : {}, true);
    case "collapseAll": case "expandAll":
      return updateParagraphs(editor, attrs => headingLevel(attrs.style) ? { isCollapsed: command === "collapseAll" } : {}, true);
    case "deleteChecked": {
      const kept: ProseMirrorNode[] = [];
      editor.state.doc.forEach(node => { if (!(node.attrs.style === "checklist" && node.attrs.isChecked)) kept.push(node); });
      if (!kept.length) {
        const raw = makeParagraph();
        kept.push(editor.schema.nodes.aexusParagraph.create({ raw, id: raw.id }));
      }
      editor.view.dispatch(editor.state.tr.replaceWith(0, editor.state.doc.content.size, kept).scrollIntoView());
      return true;
    }
    default: return false;
  }
}

export function normalizeParagraphId(attrs: JsonRecord): JsonRecord {
  const id = text(attrs.id) || newId();
  return { ...attrs, id };
}
