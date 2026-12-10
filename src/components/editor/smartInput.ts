import type { EditorView } from "@tiptap/pm/view";
import { closeHistory } from "@tiptap/pm/history";
import { number, record, text } from "./model";
import type { JsonRecord, TaskCategoryReference } from "./types";
import { editorLocale, editorText } from "./localization";

function paragraphPrefix(prefix: string): { style: string; isChecked?: boolean; codeLanguage?: string } | null {
  const value = prefix.trim();
  if (value === "#") return { style: "title" };
  if (value === "##") return { style: "heading" };
  if (/^#{3,6}$/.test(value)) return { style: "subheading" };
  if (/^[-*+]$/.test(value)) return { style: "bulletList" };
  if (value === "--") return { style: "dashedList" };
  if (/^(?:- )?\[(?: )?\]$/.test(value)) return { style: "checklist", isChecked: false };
  if (/^(?:- )?\[[xX]\]$/.test(value)) return { style: "checklist", isChecked: true };
  if (value === ">") return { style: "blockQuote" };
  if (/^\d+\.$/.test(value)) return { style: "numberedList" };
  if (value.startsWith("===")) return null;
  return null;
}

function taskToken(before: string): { length: number; patch: JsonRecord } | null {
  const dateMatch = before.match(/(?:^|\s)(@(\d{4})-(\d{2})-(\d{2})(?: (\d{1,2}):(\d{2}))?)$/);
  if (dateMatch) {
    const year = Number(dateMatch[2]), month = Number(dateMatch[3]), day = Number(dateMatch[4]);
    const hour = Number(dateMatch[5] ?? 0), minute = Number(dateMatch[6] ?? 0);
    const date = new Date(year, month - 1, day, hour, minute);
    if (date.getFullYear() === year && date.getMonth() === month - 1 && date.getDate() === day
      && hour >= 0 && hour < 24 && minute >= 0 && minute < 60) {
      return { length: dateMatch[1].length, patch: { dueDate: date.getTime() / 1000, hasTime: dateMatch[5] !== undefined } };
    }
  }
  const match = before.match(/(?:^|\s)(@today|@tomorrow|!1|!low|!2|!med|!medium|!3|!high|!flag)$/i);
  if (!match) return null;
  const token = match[1].toLowerCase();
  if (token.startsWith("@")) {
    const date = new Date();
    date.setHours(0, 0, 0, 0);
    if (token === "@tomorrow") date.setDate(date.getDate() + 1);
    return { length: token.length, patch: { dueDate: date.getTime() / 1000, hasTime: false } };
  }
  if (token === "!flag") return { length: token.length, patch: { isFlagged: true } };
  return { length: token.length, patch: { priority: ["!1", "!low"].includes(token) ? 1 : ["!2", "!med", "!medium"].includes(token) ? 2 : 3 } };
}

/** All offsets are UTF-16, as in both ProseMirror and the reference NSTextView. */
export function handleMarkdownInput(view: EditorView, from: number, to: number, inserted: string): boolean {
  if (view.composing || !view.editable) return false;
  const state = view.state;
  const $from = state.doc.resolve(from), $to = state.doc.resolve(to);
  if ($from.parent.type.name !== "aexusParagraph" || !$from.sameParent($to)) return false;
  const paragraph = $from.parent;
  if (paragraph.attrs.style === "monostyled") return false;
  const before = paragraph.textBetween(0, $from.parentOffset, "", "\uFFFC");
  if (inserted === " " && from === to) {
    const prefix = before.replace(/\uFFFC/g, "");
    const matched = paragraphPrefix(prefix);
    if (matched) {
      const tr = closeHistory(state.tr.delete(from - prefix.length, to));
      tr.setNodeMarkup($from.before(), undefined, { ...paragraph.attrs, ...matched, isCollapsed: false });
      tr.setStoredMarks(null);
      view.dispatch(tr);
      return true;
    }
    if (paragraph.attrs.style === "checklist") {
      const task = taskToken(before);
      if (task) {
        const tr = closeHistory(state.tr.delete(from - task.length, to));
        tr.setNodeMarkup($from.before(), undefined, { ...paragraph.attrs, taskMeta: { ...record(paragraph.attrs.taskMeta), ...task.patch } });
        view.dispatch(tr);
        return true;
      }
    }
  }
  if (!["*", "_", "~", "=", "\u0060", "$", ")"].includes(inserted) || from !== to) return false;
  const candidate = before + inserted;
  const patterns: readonly [RegExp, string][] = [
    [/\*\*([^*\n]+)\*\*$/, "bold"], [/__([^_\n]+)__$/, "bold"],
    [/~~([^~\n]+)~~$/, "strike"], [/==([^=\n]+)==$/, "highlight"],
    [/\u0060([^\u0060\n]+)\u0060$/, "code"], [/(?<!\*)\*([^*\n]+)\*$/, "italic"],
  ];
  for (const [pattern, kind] of patterns) {
    const match = candidate.match(pattern);
    if (!match || match[0].includes("\uFFFC")) continue;
    const start = from - (match[0].length - inserted.length);
    const type = state.schema.marks[kind === "highlight" ? "aexusStyle" : kind];
    if (!type || start < $from.start()) continue;
    const marks = $from.marks().filter(mark => mark.type !== type);
    marks.push(type.create(kind === "highlight" ? { highlight: "orange" } : undefined));
    const tr = closeHistory(state.tr.replaceWith(start, to, state.schema.text(match[1], marks)));
    tr.setStoredMarks($from.marks());
    view.dispatch(tr);
    return true;
  }
  const latex = candidate.match(/(?<![\\$])\$([^$\n]+)\$$/) ?? candidate.match(/\\\(([^()\n]+)\\\)$/);
  if (latex && !latex[0].includes("\uFFFC") && !/^\d+(?:[.,]\d+)?(?:\s|$)/.test(latex[1])) {
    const start = from - (latex[0].length - inserted.length);
    const node = state.schema.nodes.aexusMath;
    if (node && start >= $from.start()) {
      const raw = { id: crypto.randomUUID().toUpperCase(), text: "$" + latex[1] + "$", latexExpression: latex[1] };
      view.dispatch(closeHistory(state.tr.replaceWith(start, to, node.create({ raw, expression: latex[1] }, undefined, $from.marks()))));
      return true;
    }
  }
  return false;
}

export interface SmartTrigger { kind: "note" | "tag" | "slash" | "category"; query: string; from: number; to: number }
export function matchSmartTrigger(view: EditorView): SmartTrigger | null {
  if (view.composing || !view.editable || !view.state.selection.empty) return null;
  const { $from, from } = view.state.selection;
  if ($from.parent.type.name !== "aexusParagraph" || $from.parent.attrs.style === "monostyled") return null;
  // WebKit can place the first caret *after* a hidden empty run. Project that
  // one-slot placeholder as whitespace, preserving all ProseMirror positions.
  // Math and unknown atoms still interrupt a leading slash command.
  const before = $from.parent.textBetween(0, $from.parentOffset, "", leaf =>
    leaf.type.name === "aexusOpaqueInline" && leaf.attrs.empty === true ? " " : "\uFFFC");
  const slash = before.match(/^\s*\/([^\s]*)$/);
  if (slash) return { kind: "slash", query: slash[1], from: from - slash[1].length - 1, to: from };
  const wiki = before.match(/\[\[([^\]\n]*)$/);
  if (wiki) return { kind: "note", query: wiki[1], from: from - wiki[0].length, to: from };
  const link = before.match(/(?:^|\s)(>>[^\n]*)$/);
  if (link) return { kind: "note", query: link[1].slice(2), from: from - link[1].length, to: from };
  const tag = before.match(/(?:^|\s)(#[^#\s]*)$/);
  if (tag && (tag[1].length > 1 || before.length > 1)) return { kind: "tag", query: tag[1].slice(1), from: from - tag[1].length, to: from };
  if ($from.parent.attrs.style === "checklist") {
    const category = before.match(/(?:^|\s)(::[^\s]*)$/);
    if (category) return { kind: "category", query: category[1].slice(2), from: from - category[1].length, to: from };
  }
  return null;
}

export function codeIndent(view: EditorView, backwards: boolean): boolean {
  if (view.composing || !view.editable || view.state.selection.$from.parent.attrs.style !== "monostyled") return false;
  const { $from, from, to, empty } = view.state.selection;
  if (!backwards && empty) { view.dispatch(view.state.tr.insertText("    ", from, to)); return true; }
  const tr = view.state.tr;
  const positions: { pos: number; remove: number }[] = [];
  view.state.doc.forEach((node, pos) => {
    if (node.attrs.style !== "monostyled" || pos >= to || pos + node.nodeSize <= from) return;
    const first = node.textContent;
    positions.push({ pos: pos + 1, remove: first.startsWith("\t") ? 1 : (first.match(/^ {0,4}/)?.[0].length ?? 0) });
  });
  if (!positions.length && empty) {
    const first = $from.parent.textContent;
    positions.push({ pos: $from.start(), remove: first.startsWith("\t") ? 1 : (first.match(/^ {0,4}/)?.[0].length ?? 0) });
  }
  for (const entry of positions.reverse()) {
    if (backwards) { if (entry.remove) tr.delete(entry.pos, entry.pos + entry.remove); }
    else tr.insertText("    ", entry.pos);
  }
  if (tr.docChanged) view.dispatch(tr);
  return true;
}

export function taskDescription(metadata: unknown, categories: readonly TaskCategoryReference[] = []): string {
  const task = record(metadata);
  const priority = number(task.priority);
  const values = [task.isFlagged === true ? editorText("已标记", "Flagged") : "", priority > 0 ? "!".repeat(Math.min(3, priority)) : ""];
  const due = number(task.dueDate, NaN);
  if (Number.isFinite(due)) {
    const date = new Date(due * 1000);
    values.push(task.hasTime === true ? date.toLocaleString(editorLocale(), { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }) : date.toLocaleDateString(editorLocale(), { month: "short", day: "numeric" }));
  }
  const category = text(task.categoryId);
  if (category) values.push(categories.find(value => value.id === category)?.name ?? editorText("分类", "Category"));
  return values.filter(Boolean).join(" · ");
}
