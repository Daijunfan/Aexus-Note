import { Extension, Mark, Node as TiptapNode } from "@tiptap/core";
import type { Editor } from "@tiptap/core";
import { Plugin } from "@tiptap/pm/state";
import { Decoration, DecorationSet } from "@tiptap/pm/view";
import { ReactNodeViewRenderer } from "@tiptap/react";
import { InlineMathView } from "./MathView";
import { adaptiveTextColor, headingLevel, HIGHLIGHTS, HIGHLIGHT_RGB, inlineLinkHref, makeRun, newId, noteDestination, number, record, safeColor, safeURL, text } from "./model";
import { backspaceParagraph, changeIndent, moveParagraphs, setParagraphStyle, splitParagraph } from "./commands";
import { sortChangedChecklists } from "./checklist";
import { editorText } from "./localization";
import { codeIndent, handleMarkdownInput } from "./smartInput";
import { paragraphWidgets } from "./paragraphWidgets";
import { tagDecorations } from "./tagDecorations";
import type { EditorCommandName, JsonRecord, TaskCategoryReference } from "./types";

const hiddenAttribute = (defaultValue: unknown) => ({ default: defaultValue, renderHTML: () => ({}) });

export const AexusParagraph = TiptapNode.create({
  name: "aexusParagraph", group: "block", content: "inline*", defining: true,
  addAttributes() {
    return {
      raw: hiddenAttribute(null), id: hiddenAttribute(null), style: hiddenAttribute("body"),
      indentLevel: hiddenAttribute(0), alignment: hiddenAttribute("leading"), isChecked: hiddenAttribute(false),
      isCollapsed: hiddenAttribute(false), codeLanguage: hiddenAttribute(null), taskMeta: hiddenAttribute(null),
    };
  },
  parseHTML() {
    return [
      { tag: "div[data-aexus-paragraph]", contentElement: ".ax-editor-paragraph-content", getAttrs: element => ({
        style: element.getAttribute("data-style") || "body", id: element.getAttribute("data-paragraph-id"),
      }) },
      { tag: "h1", getAttrs: () => ({ style: "title" }) },
      { tag: "h2", getAttrs: () => ({ style: "heading" }) },
      { tag: "h3, h4, h5, h6", getAttrs: () => ({ style: "subheading" }) },
      { tag: "pre", getAttrs: () => ({ style: "monostyled" }) },
      { tag: "blockquote", getAttrs: () => ({ style: "blockQuote" }) },
      { tag: "li", getAttrs: () => ({ style: "bulletList" }) },
      { tag: "p" },
    ];
  },
  renderHTML({ node }) {
    const style = text(node.attrs.style, "body");
    const indent = Math.max(0, Math.min(6, number(node.attrs.indentLevel)));
    const attrs: Record<string, string | number> = {
      class: "ax-editor-paragraph" + (node.attrs.isChecked ? " is-checked" : ""),
      "data-aexus-paragraph": "", "data-paragraph-id": text(node.attrs.id),
      "data-style": style, "data-indent": indent,
      style: "--ax-indent:" + indent + ";text-align:" + (node.attrs.alignment === "center" ? "center" : node.attrs.alignment === "trailing" ? "right" : "start"),
    };
    return ["div", attrs, ["span", { class: "ax-editor-paragraph-content" }, 0]];
  },
});

export const AexusRun = Mark.create({
  name: "aexusRun", priority: 10, inclusive: true,
  addAttributes() { return { raw: hiddenAttribute(null) }; },
  parseHTML() { return []; },
  renderHTML() { return ["span", { "data-aexus-run": "" }, 0]; },
});

export const AexusStyle = Mark.create({
  name: "aexusStyle", inclusive: true,
  addAttributes() {
    return {
      textColorHex: hiddenAttribute(null), highlight: hiddenAttribute(null), highlightHex: hiddenAttribute(null),
      fontSizeDelta: hiddenAttribute(0), tagName: hiddenAttribute(null), mathResult: hiddenAttribute(null),
    };
  },
  parseHTML() { return []; },
  renderHTML({ mark }) {
    const styles: string[] = [];
    const color = adaptiveTextColor(mark.attrs.textColorHex);
    if (color) styles.push("color:" + color);
    const highlightName = text(mark.attrs.highlight);
    const highlight = HIGHLIGHTS[highlightName] ?? safeColor(mark.attrs.highlightHex);
    const components = HIGHLIGHT_RGB[highlightName];
    if (components) {
      const rgb = components.map(channel => channel * 100 + "%").join(" ");
      const light = components.map(channel => channel * .78 * 100 + "%").join(" ");
      const dark = components.map(channel => Math.min(1, channel * .65 + .35) * 100 + "%").join(" ");
      styles.push("--ax-highlight-light:rgb(" + light + ");--ax-highlight-dark:rgb(" + dark + ")");
      styles.push("background-color:rgb(" + rgb + " / var(--editor-highlight-opacity,.22))");
      if (!color) styles.push("color:var(--ax-highlight-ink)");
    } else if (highlight) styles.push("background-color:color-mix(in srgb," + highlight + " 22%,transparent)");
    if (highlight) styles.push("border-radius:3px");
    const delta = number(mark.attrs.fontSizeDelta);
    if (delta) styles.push("font-size:max(8px,calc(1em + " + delta + "px * var(--ax-editor-zoom,1)))");
    if (text(mark.attrs.tagName)) styles.push("color:var(--editor-accent,var(--ax-accent,#E5A900))");
    return ["span", {
      class: "ax-editor-run-style", style: styles.join(";"),
      "data-tag": text(mark.attrs.tagName) || undefined, "data-math-result": text(mark.attrs.mathResult),
    }, 0];
  },
});

export const AexusLink = Mark.create({
  name: "aexusLink", inclusive: false,
  addAttributes() { return { target: hiddenAttribute(null) }; },
  parseHTML() {
    return [{ tag: "a[href]", getAttrs: element => {
      const href = safeURL(element.getAttribute("href"));
      return href ? { target: { url: { _0: href } } } : false;
    } }];
  },
  renderHTML({ mark }) {
    const href = inlineLinkHref(mark.attrs.target);
    const note = noteDestination(href);
    return [href ? "a" : "span", {
      href, "data-aexus-link": "", "data-note-id": note?.id, "data-note-sub-id": note?.subId,
      class: "ax-editor-note-link", title: href, target: note || !href ? undefined : "_blank", rel: "noopener noreferrer",
    }, 0];
  },
});

export const AexusMath = TiptapNode.create({
  name: "aexusMath", group: "inline", inline: true, atom: true,
  addAttributes() { return { raw: hiddenAttribute(null), expression: hiddenAttribute("") }; },
  parseHTML() { return [{ tag: "span[data-aexus-math]", getAttrs: element => ({ expression: element.getAttribute("data-aexus-math") || "" }) }]; },
  renderHTML({ node }) { return ["span", { "data-aexus-math": text(node.attrs.expression), class: "ax-editor-inline-math" }, text(node.attrs.expression)]; },
  addNodeView() { return ReactNodeViewRenderer(InlineMathView); },
});

export const AexusOpaqueInline = TiptapNode.create({
  name: "aexusOpaqueInline", group: "inline", inline: true, atom: true, selectable: false,
  addAttributes() { return { raw: hiddenAttribute(null), empty: hiddenAttribute(false) }; },
  parseHTML() { return []; },
  renderHTML({ node }) {
    return ["span", { contenteditable: "false", class: node.attrs.empty ? "ax-editor-empty-run" : "ax-editor-unknown-run",
      title: node.attrs.empty ? undefined : editorText("此内容已保留", "This content is preserved"), "aria-hidden": node.attrs.empty ? "true" : undefined }, node.attrs.empty ? "" : "\uFFFC"];
  },
});

export interface TaskTarget { editor: Editor; paragraphId: string; position: number; anchor: DOMRect }
export interface InteractionOptions {
  categories: () => readonly TaskCategoryReference[];
  markdown: boolean;
  sortChecked: boolean;
  onFind: () => void;
  onLink: () => void;
  onOpenNote: (id: string, subId?: string) => void;
  onSelectTag: (tag: string) => void;
  onTask: (target: TaskTarget) => void;
  onBlock: (command: EditorCommandName, value?: unknown) => void;
}

function specialEnter(editor: Editor, options: InteractionOptions): boolean {
  if (!options.markdown || editor.view.composing || !editor.isEditable || !editor.state.selection.empty) return false;
  const { $from } = editor.state.selection;
  const paragraph = $from.parent;
  if (paragraph.type.name !== "aexusParagraph" || paragraph.attrs.style === "monostyled") return false;
  const value = paragraph.textContent.trim();
  const fence = "\u0060\u0060\u0060";
  if (value.startsWith(fence)) {
    const tr = editor.state.tr.delete($from.start(), $from.end());
    tr.setNodeMarkup($from.before(), undefined, { ...paragraph.attrs, style: "monostyled", codeLanguage: value.slice(3).trim() || null });
    editor.view.dispatch(tr);
    return true;
  }
  let command: EditorCommandName | null = null;
  let expression = "";
  if (["---", "***", "___"].includes(value)) command = "divider";
  else if (value === "$$") command = "latex";
  else if ((value.startsWith("$$") && value.endsWith("$$") && value.length > 4)
    || (value.startsWith("\\[") && value.endsWith("\\]") && value.length > 4)) {
    command = "latex"; expression = value.slice(2, -2).trim();
  }
  if (!command) return false;
  editor.view.dispatch(editor.state.tr.delete($from.start(), $from.end()));
  options.onBlock(command, expression);
  return true;
}

export const AexusInteractions = Extension.create<InteractionOptions>({
  name: "aexusInteractions", priority: 1200,
  addOptions() { return {
    categories: () => [], markdown: true, sortChecked: false, onFind: () => {}, onLink: () => {}, onOpenNote: () => {}, onSelectTag: () => {}, onTask: () => {}, onBlock: () => {},
  }; },
  addKeyboardShortcuts() {
    const enter = () => specialEnter(this.editor, this.options) || splitParagraph(this.editor);
    return {
      Enter: enter, "Shift-Enter": enter,
      Backspace: () => backspaceParagraph(this.editor),
      Tab: () => codeIndent(this.editor.view, false) || changeIndent(this.editor, 1),
      "Shift-Tab": () => codeIndent(this.editor.view, true) || changeIndent(this.editor, -1),
      "Mod-[": () => changeIndent(this.editor, -1), "Mod-]": () => changeIndent(this.editor, 1),
      "Mod-f": () => { if (this.editor.view.composing) return false; this.options.onFind(); return true; },
      "Mod-k": () => {
        if (!this.editor.isEditable || this.editor.view.composing || this.editor.state.selection.empty) return false;
        this.options.onLink(); return true;
      },
      "Mod-z": () => { if (this.editor.view.composing) return false; this.options.onBlock("undo"); return true; },
      "Mod-Shift-z": () => { if (this.editor.view.composing) return false; this.options.onBlock("redo"); return true; },
      "Mod-y": () => { if (this.editor.view.composing) return false; this.options.onBlock("redo"); return true; },
      "Mod-Shift-t": () => setParagraphStyle(this.editor, "title"),
      "Mod-Shift-h": () => setParagraphStyle(this.editor, "heading"),
      "Mod-Shift-j": () => setParagraphStyle(this.editor, "subheading"),
      "Mod-Shift-b": () => setParagraphStyle(this.editor, "body"),
      "Mod-Shift-m": () => setParagraphStyle(this.editor, "monostyled"),
      "Mod-Shift-l": () => setParagraphStyle(this.editor, "checklist"),
      "Mod-'": () => setParagraphStyle(this.editor, "blockQuote"),
      "Control-Meta-ArrowUp": () => moveParagraphs(this.editor, -1),
      "Control-Meta-ArrowDown": () => moveParagraphs(this.editor, 1),
      "Mod-Alt-ArrowUp": () => moveParagraphs(this.editor, -1),
      "Mod-Alt-ArrowDown": () => moveParagraphs(this.editor, 1),
      Escape: () => {
        if (this.editor.view.composing) return false;
        if (!this.editor.state.selection.empty) this.editor.commands.setTextSelection(this.editor.state.selection.from);
        else this.editor.commands.blur();
        return true;
      },
    };
  },
  addProseMirrorPlugins() {
    const options = this.options, editor = this.editor;
    return [new Plugin({
      props: {
        handleTextInput: (view, from, to, inserted) => options.markdown && handleMarkdownInput(view, from, to, inserted),
        // ProseMirror's handleClick runs on mouseup. Consume the actual click so the WebView
        // never hands an internal URL off to the system, even in a read-only editor.
        handleDOMEvents: {
          click: (view, event) => {
            if (!(event.target instanceof Element)) return false;
            const link = event.target.closest<HTMLElement>("[data-aexus-link][data-note-id]");
            if (!link?.dataset.noteId) return false;
            event.preventDefault();
            if (!view.composing && (!view.editable || event.metaKey || event.ctrlKey || event.detail === 0)) {
              options.onOpenNote(link.dataset.noteId, link.dataset.noteSubId);
            }
            return true;
          },
          auxclick: (_view, event) => {
            if (!(event.target instanceof Element) || !event.target.closest("[data-aexus-link][data-note-id]")) return false;
            event.preventDefault();
            return true;
          },
        },
        handleClick: (view, _pos, event) => {
          if (!(event.target instanceof Element)) return false;
          const toggle = event.target.closest<HTMLElement>("[data-aexus-toggle]");
          if (toggle) {
            if (!editor.isEditable && toggle.dataset.aexusToggle !== "fold") return true;
            const id = toggle.closest("[data-paragraph-id]")?.getAttribute("data-paragraph-id");
            let handled = false;
            view.state.doc.forEach((node, pos) => {
              if (node.attrs.id !== id) return;
              const action = toggle.dataset.aexusToggle;
              if (action === "task") options.onTask({ editor, paragraphId: text(id), position: pos, anchor: toggle.getBoundingClientRect() });
              else {
                const patch: JsonRecord = action === "fold" ? { isCollapsed: !node.attrs.isCollapsed } : {
                  isChecked: !node.attrs.isChecked,
                  taskMeta: { ...record(node.attrs.taskMeta), completedAt: node.attrs.isChecked ? null : Date.now() / 1000 },
                };
                view.dispatch(view.state.tr.setNodeMarkup(pos, undefined, { ...node.attrs, ...patch }));
              }
              handled = true;
            });
            event.preventDefault();
            return handled;
          }
          if (event.target.closest("[data-aexus-link]")) return false;
          const tag = event.target.closest<HTMLElement>("[data-tag]")?.dataset.tag;
          if (tag && (event.metaKey || event.ctrlKey || !editor.isEditable)) { event.preventDefault(); options.onSelectTag(tag); return true; }
          return false;
        },
        decorations: state => {
          const decorations: Decoration[] = [];
          let hiddenLevel = 0, listCounter = 0, previousIndent = -1;
          state.doc.forEach((node, pos) => {
            decorations.push(...paragraphWidgets(node, pos, options.categories()));
            decorations.push(...tagDecorations(node, pos));
            const level = headingLevel(node.attrs.style);
            if (hiddenLevel && level && level <= hiddenLevel) hiddenLevel = 0;
            if (hiddenLevel) decorations.push(Decoration.node(pos, pos + node.nodeSize, { class: "ax-editor-folded" }));
            else if (level && node.attrs.isCollapsed) hiddenLevel = level;
            if (node.attrs.style === "numberedList") {
              listCounter = number(node.attrs.indentLevel) === previousIndent ? listCounter + 1 : 1;
              decorations.push(Decoration.node(pos, pos + node.nodeSize, { "data-number": String(listCounter) + "." }));
              previousIndent = number(node.attrs.indentLevel);
            } else { listCounter = 0; previousIndent = -1; }
          });
          return DecorationSet.create(state.doc, decorations);
        },
      },
      appendTransaction: (transactions, oldState, state) => {
        if (!transactions.some(tr => tr.docChanged) || editor.view.composing) return null;
        if (options.sortChecked) {
          const sorted = sortChangedChecklists(oldState, state);
          if (sorted) return sorted;
        }
        const paragraphIds = new Set<string>(), runIds = new Set<string>();
        const tr = state.tr;
        state.doc.descendants((node, pos) => {
          if (node.type.name === "aexusParagraph") {
            const id = text(node.attrs.id);
            if (!id || paragraphIds.has(id)) {
              const next = newId();
              tr.setNodeMarkup(pos, undefined, { ...node.attrs, id: next, raw: { ...record(node.attrs.raw), id: next } });
              paragraphIds.add(next);
            } else paragraphIds.add(id);
          }
          if (node.isText) {
            const metadata = node.marks.find(mark => mark.type.name === "aexusRun");
            const raw = metadata ? record(metadata.attrs.raw) : makeRun(node.text ?? "");
            const id = text(raw.id);
            if (!metadata || !id || runIds.has(id)) {
              const next = id && !runIds.has(id) ? id : newId();
              tr.addMark(pos, pos + node.nodeSize, state.schema.marks.aexusRun.create({ raw: { ...raw, id: next } }));
              runIds.add(next);
            } else runIds.add(id);
          }
        });
        return tr.docChanged ? tr.setMeta("addToHistory", false) : null;
      },
    })];
  },
});
