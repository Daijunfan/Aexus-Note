import { Extension, Mark, Node as TiptapNode } from "@tiptap/core";
import type { Editor } from "@tiptap/core";
import type { Node as ProseMirrorNode } from "@tiptap/pm/model";
import { Plugin, PluginKey } from "@tiptap/pm/state";
import type { EditorState } from "@tiptap/pm/state";
import { Decoration, DecorationSet } from "@tiptap/pm/view";
import { ReactNodeViewRenderer } from "@tiptap/react";
import { formatForDisplay } from "../common/formulaDisplay";
import { InlineMathView } from "./MathView";
import { adaptiveTextColor, HIGHLIGHTS, HIGHLIGHT_RGB, inlineLinkHref, isList, makeRun, newId, entityLinkDestination, linkAttributes, number, record, safeColor, text } from "./model";
import { backspaceParagraph, changeIndent, headingFoldLevel, moveParagraphs, setParagraphStyle, splitParagraph } from "./commands";
import { sortChangedChecklists } from "./checklist";
import { editorText } from "./localization";
import { BREAK_HISTORY_META, codeIndent, handleMarkdownInput, stripTransientTypingMarks } from "./smartInput";
import { paragraphWidgets } from "./paragraphWidgets";
import { tagDecorations, wikiLinkDecorations } from "./tagDecorations";
import type { OpenEntity, PadElementActions, PadElementBinding } from "../../types/cross-links";
import type { EditorCommandName, JsonRecord, TaskCategoryReference } from "./types";

const hiddenAttribute = (defaultValue: unknown) => ({ default: defaultValue, renderHTML: () => ({}) });
export const interactionsKey = new PluginKey<{ set: DecorationSet; activeChecklistPos: number }>("aexusInteractions");

function singleSameMarkupIndex(oldDoc: ProseMirrorNode, newDoc: ProseMirrorNode, hintIndex: number): number {
  if (oldDoc.childCount !== newDoc.childCount || hintIndex < 0 || hintIndex >= newDoc.childCount) return -1;
  const oldNode = oldDoc.child(hintIndex), newNode = newDoc.child(hintIndex);
  if (oldNode === newNode || !oldNode.sameMarkup(newNode)) return -1;
  for (let i = 0; i < newDoc.childCount; i += 1) {
    if (i !== hintIndex && oldDoc.child(i) !== newDoc.child(i)) return -1;
  }
  return hintIndex;
}

function paragraphPreservesRunIds(oldNode: ProseMirrorNode, newNode: ProseMirrorNode): boolean {
  const oldIds = new Set<string>();
  let valid = true;
  oldNode.descendants(node => {
    if (!node.isText) return;
    const id = text(record(node.marks.find(mark => mark.type.name === "aexusRun")?.attrs.raw).id);
    if (id) oldIds.add(id);
  });
  const seen = new Set<string>();
  newNode.descendants(node => {
    if (!valid || !node.isText) return false;
    const id = text(record(node.marks.find(mark => mark.type.name === "aexusRun")?.attrs.raw).id);
    if (!id || !oldIds.has(id) || seen.has(id)) { valid = false; return false; }
    seen.add(id);
  });
  return valid;
}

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
      { tag: "div[data-aexus-paragraph]", contentElement: element => element.querySelector<HTMLElement>(".ax-editor-paragraph-content") ?? element, getAttrs: element => ({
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
    return ["div", attrs, 0];
  },
});

export const AexusRun = Mark.create({
  name: "aexusRun", priority: 10, inclusive: true,
  addAttributes() { return { raw: hiddenAttribute(null), subpageKind: hiddenAttribute(null) }; },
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
    } else if (highlight) styles.push("background-color:color-mix(in srgb," + highlight + " var(--editor-custom-highlight-opacity,52%),transparent);padding:0 1.5px");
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
  addAttributes() { return { target: hiddenAttribute(null), subpageKind: hiddenAttribute(null) }; },
  parseHTML() {
    return [{ tag: "a[href]", getAttrs: element => linkAttributes(element) ?? false }];
  },
  renderHTML({ mark }) {
    const href = inlineLinkHref(mark.attrs.target);
    const entity = entityLinkDestination(href);
    const note = entity?.kind === "notes" ? entity : undefined;
    return [href ? "a" : "span", {
      href, "data-aexus-link": "", "data-note-id": note?.id, "data-note-sub-id": note?.subId,
      "data-entity-id": entity?.id, "data-entity-kind": entity?.kind, "data-entity-sub-id": entity?.subId,
      "data-subpage-kind": mark.attrs.subpageKind, class: "ax-editor-note-link ax-xview-inline-link",
      title: href, target: entity || !href ? undefined : "_blank", rel: "noopener noreferrer",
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
  onOpenEntity?: OpenEntity;
  padActions?: () => PadElementActions;
  onOpenWiki?: (title: string) => void;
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
    tr.setNodeMarkup($from.before(), undefined, { ...paragraph.attrs, style: "monostyled", isChecked: false, taskMeta: null, isCollapsed: false, codeLanguage: value.slice(3).trim() || null });
    tr.setMeta(BREAK_HISTORY_META, true);
    editor.view.dispatch(tr);
    return true;
  }
  let command: EditorCommandName | null = null;
  let expression = "";
  if (["---", "***", "___"].includes(value)) command = "divider";
  else if (value === "$$") command = "latex";
  else if ((value.startsWith("$$") && value.endsWith("$$") && value.length > 4)
    || (value.startsWith("\\[") && value.endsWith("\\]") && value.length > 4)) {
    const candidate = value.slice(2, -2).trim();
    if (candidate.length > 0) { command = "latex"; expression = candidate; }
  }
  if (!command) return false;
  editor.view.dispatch(editor.state.tr.delete($from.start(), $from.end()).setMeta(BREAK_HISTORY_META, true));
  options.onBlock(command, expression);
  return true;
}

const imeKeyPending = new WeakSet<Editor>();
const isImeActive = (editor: Editor) => editor.view.composing || imeKeyPending.has(editor);

// ProseMirror reconciles direct DOM mutations on editable paragraphs.
export const arrivalKey = new PluginKey<DecorationSet>("aexusArrival");
const arrivalPulse = new Plugin<DecorationSet>({
  key: arrivalKey,
  state: {
    init: () => DecorationSet.empty,
    apply(tr, previous) {
      const pos = tr.getMeta(arrivalKey);
      if (pos === undefined) return previous.map(tr.mapping, tr.doc);
      const node = pos === null ? null : tr.doc.nodeAt(pos);
      return node ? DecorationSet.create(tr.doc, [
        Decoration.node(pos, pos + node.nodeSize, { "data-link-pulse": "true" }),
      ]) : DecorationSet.empty;
    },
  },
  props: { decorations: state => arrivalKey.getState(state) },
});

export const AexusInteractions = Extension.create<InteractionOptions>({
  name: "aexusInteractions", priority: 1200,
  addOptions() { return {
    categories: () => [], markdown: true, sortChecked: false, onFind: () => {}, onLink: () => {}, onOpenNote: () => {}, onOpenWiki: () => {}, onSelectTag: () => {}, onTask: () => {}, onBlock: () => {},
  }; },
  addKeyboardShortcuts() {
    const enter = () => !isImeActive(this.editor) && (specialEnter(this.editor, this.options) || splitParagraph(this.editor));
    const shiftEnter = () => {
      if (isImeActive(this.editor) || !this.editor.isEditable) return false;
      const { $from } = this.editor.state.selection;
      if ($from.parent.type.name === "aexusParagraph" && $from.parent.attrs.style === "monostyled") {
        return splitParagraph(this.editor);
      }
      return this.editor.commands.setHardBreak();
    };
    return {
      Enter: enter, "Shift-Enter": shiftEnter, "Alt-Enter": shiftEnter, "Mod-Enter": shiftEnter,
      Backspace: () => !isImeActive(this.editor) && backspaceParagraph(this.editor),
      "Meta-Backspace": () => !isImeActive(this.editor) && backspaceParagraph(this.editor, true),
      Tab: () => !isImeActive(this.editor) && (codeIndent(this.editor.view, false) || changeIndent(this.editor, 1, true)),
      "Shift-Tab": () => !isImeActive(this.editor) && (codeIndent(this.editor.view, true) || changeIndent(this.editor, -1, true)),
      "Mod-[": () => !isImeActive(this.editor) && changeIndent(this.editor, -1, true),
      "Mod-]": () => !isImeActive(this.editor) && changeIndent(this.editor, 1, true),
      "Mod-f": () => { if (isImeActive(this.editor)) return false; this.options.onFind(); return true; },
      "Mod-k": () => {
        if (!this.editor.isEditable || isImeActive(this.editor) || this.editor.state.selection.empty) return false;
        this.options.onLink(); return true;
      },
      "Mod-z": () => { if (isImeActive(this.editor)) return false; this.options.onBlock("undo"); return true; },
      "Mod-Shift-z": () => { if (isImeActive(this.editor)) return false; this.options.onBlock("redo"); return true; },
      "Mod-Shift-x": () => { if (isImeActive(this.editor)) return false; return this.editor.commands.toggleStrike(); },
      "Mod-y": () => { if (isImeActive(this.editor)) return false; this.options.onBlock("redo"); return true; },
      "Mod-Shift-t": () => setParagraphStyle(this.editor, "title"),
      "Mod-Shift-h": () => setParagraphStyle(this.editor, "heading"),
      "Mod-Shift-j": () => setParagraphStyle(this.editor, "subheading"),
      "Mod-Shift-b": () => setParagraphStyle(this.editor, "body"),
      "Mod-Shift-m": () => setParagraphStyle(this.editor, "monostyled"),
      "Mod-Shift-l": () => {
        if (!this.editor.isEditable || isImeActive(this.editor)) return false;
        this.options.onBlock("checklist"); return true;
      },
      "Mod-'": () => setParagraphStyle(this.editor, "blockQuote"),
      "Control-Meta-ArrowUp": () => moveParagraphs(this.editor, -1),
      "Control-Meta-ArrowDown": () => moveParagraphs(this.editor, 1),
      "Mod-Alt-ArrowUp": () => moveParagraphs(this.editor, -1),
      "Mod-Alt-ArrowDown": () => moveParagraphs(this.editor, 1),
      Escape: () => {
        if (isImeActive(this.editor)) return false;
        if (!this.editor.state.selection.empty) this.editor.commands.setTextSelection(this.editor.state.selection.from);
        else this.editor.commands.blur();
        return true;
      },
    };
  },
  addProseMirrorPlugins() {
    const options = this.options, editor = this.editor;
    const checklistPosAt = (state: EditorState): number =>
      editor.isEditable && state.selection.empty && state.selection.$from.depth >= 1 && state.selection.$from.parent.attrs.style === "checklist"
        ? state.selection.$from.before(1) : -1;
    const buildDecorations = (state: EditorState, activeChecklistPos: number): DecorationSet => {
      const decorations: Decoration[] = [];
      const rows: { node: ProseMirrorNode; pos: number; style: string; indent: number; hidden: boolean }[] = [];
      let hiddenLevel = 0;
      state.doc.forEach((node, pos) => {
        const style = text(node.attrs.style, "body");
        const indent = Math.max(0, Math.min(6, number(node.attrs.indentLevel)));
        const level = headingFoldLevel(style);
        if (hiddenLevel && level && level <= hiddenLevel) hiddenLevel = 0;
        const hidden = hiddenLevel > 0;
        if (!hidden && level && node.attrs.isCollapsed) hiddenLevel = level;
        rows.push({ node, pos, style, indent, hidden });
      });
      const numberedCounters = new Map<number, number>();
      const visibleRows = rows.filter(row => !row.hidden);
      const visibleIndexByPos = new Map<number, number>();
      visibleRows.forEach((row, idx) => visibleIndexByPos.set(row.pos, idx));
      const categories = options.categories();
      const byParagraph = new Map<string, PadElementBinding[]>();
      for (const binding of options.padActions?.().elementBindings ?? []) {
        if (binding.elementKind !== "text" || !binding.elementExists) continue;
        const group = byParagraph.get(binding.elementId);
        if (group) group.push(binding);
        else byParagraph.set(binding.elementId, [binding]);
      }
      for (const row of rows) {
        const { node, pos, style, indent, hidden } = row;
        if (style !== "numberedList") {
          if (isList(style)) {
            for (const key of numberedCounters.keys()) if (key >= indent) numberedCounters.delete(key);
          } else {
            numberedCounters.clear();
          }
        }
        decorations.push(...paragraphWidgets(node, pos, categories));
        decorations.push(...tagDecorations(node, pos));
        decorations.push(...wikiLinkDecorations(node, pos));
        const attrs: Record<string, string> = {};
        if (hidden) {
          attrs.class = "ax-editor-folded";
          decorations.push(Decoration.node(pos, pos + node.nodeSize, attrs));
          continue;
        }
        for (const binding of byParagraph.get(node.attrs.id) ?? []) {
          decorations.push(Decoration.widget(pos + node.nodeSize - 1, () => {
            const chip = document.createElement("span");
            chip.className = "ax-pad-binding";
            chip.contentEditable = "false";
            const open = document.createElement("button");
            open.type = "button";
            open.className = "ax-xview-chip";
            const label = document.createElement("span");
            label.textContent = open.title = formatForDisplay(binding.subDiagramTitle || binding.cellLabel) || binding.cellId;
            open.append(label);
            open.onclick = () => options.padActions?.().onOpenPadCell?.(binding);
            chip.append(open);
            if (options.padActions?.().onUnbindElement) {
              const remove = document.createElement("button");
              remove.type = "button";
              remove.className = "ax-pad-unbind";
              remove.title = editorText("解除绑定", "Unbind");
              remove.setAttribute("aria-label", remove.title);
              remove.textContent = "×";
              remove.onclick = () => options.padActions?.().onUnbindElement?.(binding);
              chip.append(remove);
            }
            chip.onmousedown = event => event.preventDefault();
            return chip;
          }, { side: 1, marks: [], stopEvent: () => true, ignoreSelection: true }));
        }
        if (pos === activeChecklistPos) attrs["data-active-caret"] = "true";
        if (style === "numberedList") {
          const nextNum = (numberedCounters.get(indent) ?? 0) + 1;
          numberedCounters.set(indent, nextNum);
          for (const key of numberedCounters.keys()) if (key > indent) numberedCounters.delete(key);
          attrs["data-number"] = String(nextNum) + ".";
        }
        const vIdx = visibleIndexByPos.get(pos) ?? -1;
        const prev = vIdx > 0 ? visibleRows[vIdx - 1] : null;
        const next = vIdx >= 0 && vIdx < visibleRows.length - 1 ? visibleRows[vIdx + 1] : null;
        if (style === "monostyled") {
          const samePrev = prev?.style === "monostyled";
          const sameNext = next?.style === "monostyled";
          attrs["data-mono-group"] = samePrev && sameNext ? "mid" : samePrev ? "end" : sameNext ? "start" : "single";
          const lang = text(node.attrs.codeLanguage).trim();
          if (!samePrev && lang) attrs["data-code-lang"] = lang.toUpperCase();
        } else if (style === "blockQuote") {
          const samePrev = prev?.style === "blockQuote" && prev.indent === indent;
          const sameNext = next?.style === "blockQuote" && next.indent === indent;
          attrs["data-quote-group"] = samePrev && sameNext ? "mid" : samePrev ? "end" : sameNext ? "start" : "single";
        }
        if (Object.keys(attrs).length > 0) decorations.push(Decoration.node(pos, pos + node.nodeSize, attrs));
      }
      return DecorationSet.create(state.doc, decorations);
    };
    return [arrivalPulse, new Plugin({
      key: interactionsKey,
      state: {
        init: (_config, state) => {
          const activeChecklistPos = checklistPosAt(state);
          return { set: buildDecorations(state, activeChecklistPos), activeChecklistPos };
        },
        apply: (tr, prev, oldState, newState) => {
          const forced = tr.getMeta("aexus-task-presentation") === true || tr.getMeta(interactionsKey) === true;
          const activeChecklistPos = checklistPosAt(newState);
          if (!tr.docChanged && !forced) {
            if (activeChecklistPos === prev.activeChecklistPos) return prev;
            return { set: buildDecorations(newState, activeChecklistPos), activeChecklistPos };
          }
          if (tr.docChanged && editor.view.composing) {
            return { set: prev.set.map(tr.mapping, newState.doc), activeChecklistPos: prev.activeChecklistPos };
          }
          if (tr.docChanged && !forced && activeChecklistPos === prev.activeChecklistPos && newState.selection.$from.depth >= 1) {
            const idx = singleSameMarkupIndex(oldState.doc, newState.doc, newState.selection.$from.index(0));
            if (idx >= 0) {
              const pPos = newState.selection.$from.before(1);
              const newNode = newState.doc.child(idx);
              const mapped = prev.set.map(tr.mapping, newState.doc);
              const stale = mapped.find(pPos + 1, pPos + newNode.nodeSize - 1, spec => spec?.inlineKind === "tagOrWiki");
              const fresh = [...tagDecorations(newNode, pPos), ...wikiLinkDecorations(newNode, pPos)];
              return { set: mapped.remove(stale).add(newState.doc, fresh), activeChecklistPos };
            }
          }
          return { set: buildDecorations(newState, activeChecklistPos), activeChecklistPos };
        },
      },
      props: {
        handleTextInput: (view, from, to, inserted) => {
          if (options.markdown && handleMarkdownInput(view, from, to, inserted)) return true;
          stripTransientTypingMarks(view);
          return false;
        },
        // ProseMirror's handleClick runs on mouseup. Consume the actual click so the WebView
        // never hands an internal URL off to the system, even in a read-only editor.
        handleDOMEvents: {
          keydown: (view, event) => {
            if (event.isComposing || event.keyCode === 229) imeKeyPending.add(editor);
            else imeKeyPending.delete(editor);
            if (!isImeActive(editor) && options.markdown && view.editable
              && event.key === " " && !event.metaKey && !event.ctrlKey && !event.altKey && view.state.selection.empty) {
              const { from, to } = view.state.selection;
              if (handleMarkdownInput(view, from, to, " ")) {
                event.preventDefault();
                return true;
              }
            }
            return false;
          },
          keyup: () => { imeKeyPending.delete(editor); return false; },
          blur: () => { imeKeyPending.delete(editor); return false; },
          // ProseMirror otherwise turns Mod+mousedown into a paragraph node
          // selection before click, invalidating the link's empty-caret check.
          mousedown: (view, event) => {
            if (event.button !== 0 || !(event.metaKey || event.ctrlKey) || event.shiftKey || event.altKey
              || view.composing || !(event.target instanceof Element)
              || !event.target.closest("[data-aexus-link][data-entity-kind], [data-wiki-title]")) return false;
            event.preventDefault();
            return true;
          },
          click: (view, event) => {
            if (!(event.target instanceof Element)) return false;
            const follow = !view.composing && !event.shiftKey && !event.altKey
              && (event.metaKey || event.ctrlKey || !view.editable || view.state.selection.empty);
            const link = event.target.closest<HTMLElement>("[data-aexus-link][data-entity-kind]");
            if (link?.dataset.entityId && link.dataset.entityKind) {
              event.preventDefault();
              if (follow) {
                const { entityId, entityKind, entitySubId } = link.dataset;
                if (options.onOpenEntity) options.onOpenEntity(entityId, entityKind, entitySubId);
                else if (entityKind === "notes") options.onOpenNote(entityId, entitySubId);
              }
              return true;
            }
            const wiki = event.target.closest<HTMLElement>("[data-wiki-title]");
            if (wiki?.dataset.wikiTitle && follow) {
              event.preventDefault();
              options.onOpenWiki?.(wiki.dataset.wikiTitle);
              return true;
            }
            const external = event.target.closest<HTMLAnchorElement>("a[data-aexus-link][href]");
            if (external?.href && !external.dataset.noteId && !view.composing && !event.shiftKey && !event.altKey && view.state.selection.empty) {
              if (/^(?:https?:|mailto:)/i.test(external.href)) {
                event.preventDefault();
                window.open(external.href, "_blank", "noopener,noreferrer");
                return true;
              }
            }
            return false;
          },
          auxclick: (_view, event) => {
            if (!(event.target instanceof Element) || !event.target.closest("[data-aexus-link][data-entity-kind]")) return false;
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
              else if (action === "flag") {
                const currentMeta = record(node.attrs.taskMeta);
                view.dispatch(view.state.tr.setNodeMarkup(pos, undefined, {
                  ...node.attrs, taskMeta: { ...currentMeta, isFlagged: currentMeta.isFlagged !== true },
                }).setMeta(BREAK_HISTORY_META, true));
              } else {
                const patch: JsonRecord = action === "fold" ? { isCollapsed: !node.attrs.isCollapsed } : {
                  isChecked: !node.attrs.isChecked,
                  taskMeta: { ...record(node.attrs.taskMeta), completedAt: node.attrs.isChecked ? null : Date.now() / 1000 },
                };
                view.dispatch(view.state.tr.setNodeMarkup(pos, undefined, { ...node.attrs, ...patch }).setMeta(BREAK_HISTORY_META, true));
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
        decorations: state => interactionsKey.getState(state)?.set ?? DecorationSet.empty,
      },
      appendTransaction: (transactions, oldState, state) => {
        if (!transactions.some(tr => tr.docChanged) || editor.view.composing) return null;
        if (state.selection.$from.depth >= 1) {
          const idx = singleSameMarkupIndex(oldState.doc, state.doc, state.selection.$from.index(0));
          if (idx >= 0 && paragraphPreservesRunIds(oldState.doc.child(idx), state.doc.child(idx))) {
            return null;
          }
        }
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
              tr.addMark(pos, pos + node.nodeSize, state.schema.marks.aexusRun.create({ ...metadata?.attrs, raw: { ...raw, id: next } }));
              runIds.add(next);
            } else runIds.add(id);
          }
        });
        return tr.docChanged ? tr.setMeta("addToHistory", false) : null;
      },
    })];
  },
});
