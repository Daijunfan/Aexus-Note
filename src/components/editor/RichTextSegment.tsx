import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import type { MouseEvent as ReactMouseEvent } from "react";
import type { OpenEntity, PadElementActions } from "../../types/cross-links";
import { AexusVisualLink, parseVisualLink } from "./VisualLinks";
import { EditorContent, useEditor } from "@tiptap/react";
import { Extension } from "@tiptap/core";
import type { Editor, JSONContent } from "@tiptap/core";
import { Fragment, Slice, type Node as ProseMirrorNode } from "@tiptap/pm/model";
import { NodeSelection, Plugin, TextSelection, type Transaction } from "@tiptap/pm/state";
import { AddMarkStep, RemoveMarkStep } from "@tiptap/pm/transform";
import { CalendarClock, CheckCheck, Clipboard, Columns3, Copy, Link2, ListChecks, Mic, Minus, Paperclip, PenTool, Plus, Scissors, Sigma, Square, Table2, Trash2, Workflow } from "lucide-react";
import { useWorkspaceStore, withWorkspaceWriteBarrier } from "../../store";
import { canonicalEditorTextColor } from "../../styles/theme";
import { InlineFormatColorMenu, SelectionFormatBar } from "../common/InlineFormatColorMenu";
import type { ContextMenuEntry, InlineFormatAction } from "../common/InlineFormatColorMenu";
import { clearInMemoryBundles, extractCopiedBundle, paragraphToHtml } from "./noteClipboard";
import type { CopiedNoteBundle } from "./noteClipboard";
import { formatForDisplay } from "../common/formulaDisplay";
import { isMac, modifierLabel } from "../common/models";
import { activeNoteHighlightHex, recordColorUsage, resolveNoteHighlightPatch } from "../common/smartColorPalette";
import type { SmartColorPaletteKind } from "../common/smartColorPalette";
import { UniversalColorPicker } from "../common/UniversalColorPicker";
import StarterKit from "@tiptap/starter-kit";
import Code from "@tiptap/extension-code";
import { paragraphsToTipTap, tipTapToParagraphs } from "./codec";
import { AexusInteractions, AexusLink, AexusMath, AexusOpaqueInline, AexusParagraph, AexusRun, AexusStyle, interactionsKey } from "./extensions";
import type { TaskTarget } from "./extensions";
import { FindHighlights } from "./find";
import { SyntaxHighlighting, syntaxKey } from "./syntax";
import { MathNotes, mathNotesKey } from "./mathNotes";
import { headingLevel, isList, array, isRecord, jsonKey, makeParagraph, makeRun, newId, entityLinkDestination, linkAttributes, number, paragraphText, readSegment, record, safeColor, text } from "./model";
import { COLOR_PREVIEW_META, insertInlineLink, setRunStyle, updateParagraphs } from "./commands";
import { readClipboardText, writeClipboardText } from "../common/clipboard";
import { looksLikeMarkdownOrLaTeX, parseMarkdownDocument } from "./markdown";
import { BREAK_HISTORY_META, matchSmartTrigger } from "./smartInput";
import type { SmartTrigger } from "./smartInput";
import { matchingSlashItems, slashCategories, SmartMenu } from "./SmartMenu";
import { useLanguage } from "../common/useLanguage";
import { editorText } from "./localization";
import { categoryIcon } from "./taskCategories";
import type { SlashCategory, SmartMenuItem } from "./SmartMenu";
import type { EditorCommandName, JsonRecord, NoteEditorProps } from "./types";

const CLIPBOARD_TYPE = "com.aexus.notes.paragraphs";
function breaksHistory(tr: Transaction) {
  if (tr.getMeta(COLOR_PREVIEW_META) === true) return false;
  return tr.getMeta(BREAK_HISTORY_META) === true ||
    (tr.steps.length > 0 && tr.steps.every(step => step instanceof AddMarkStep || step instanceof RemoveMarkStep));
}

export interface SegmentFlushHandle {
  flush: () => boolean;
  discard: () => void;
  isComposing: () => boolean;
}
export interface RichTextSegmentProps extends PadElementActions {
  onOpenEntity?: OpenEntity;
  firstSegment?: boolean;
  noteId: string;
  segmentId: string;
  paragraphs: unknown;
  syncVersion?: number;
  isCurrentParagraphs: (id: string, paragraphs: unknown) => boolean;
  readOnly: boolean;
  markdown: boolean;
  mathNotes: boolean;
  sortChecked: boolean;
  linesBefore: readonly string[];
  notes: NonNullable<NoteEditorProps["availableNotes"]>;
  tags: readonly string[];
  categories: NonNullable<NoteEditorProps["taskCategories"]>;
  onChange: (paragraphs: unknown[], options?: { breakHistory?: boolean; beforeSelection?: { from: number; to: number }; historyGroup?: string }) => void;
  onReady: (id: string, editor: Editor) => () => void;
  onFlushRegister?: (id: string, handle: SegmentFlushHandle) => () => void;
  onCompositionSettled?: (committed: boolean) => void;
  onFocus: (id: string) => void;
  onHistoryBoundary: () => void;
  onCommand: (command: EditorCommandName, value?: unknown, editor?: Editor) => void;
  onTask: (target: TaskTarget) => void;
  onOpenNote: NonNullable<NoteEditorProps["onOpenNote"]>;
  onSelectTag: (tag: string) => void;
  onFiles: (files: File[]) => void;
  onPasteSegments: (segments: unknown[], editor: Editor) => void;
  onPasteBundle?: (bundle: CopiedNoteBundle, editor: Editor) => void;
  onNavigateEdge?: (direction: "up" | "down") => boolean;
  onExtendSelectEdge?: (direction: "up" | "down") => boolean;
  onDeleteAtEdge?: (edge: "backspace-empty" | "backspace-start" | "delete-empty") => boolean;
  onSelectAllNote?: () => boolean;
  suppressSelectionBar?: boolean;
  onCreateNote?: NoteEditorProps["onCreateNote"];
  onCreateTaskCategory?: NoteEditorProps["onCreateTaskCategory"];
  onError: (message: string) => void;
}

function freshParagraphIds(paragraphs: unknown[]): unknown[] {
  return paragraphs.map(value => {
    if (!isRecord(value)) return value;
    return {
      ...value,
      id: newId(),
      runs: array(value.runs).map(run => {
        if (!isRecord(run)) return run;
        const copy: Record<string, unknown> = { ...run, id: newId() };
        delete copy.mathResult;
        return copy;
      }),
    };
  });
}

// Parse into an inert template. Only text and the supported inline flags enter
// the note. Never mount clipboard DOM or copy CSS, event handlers or resources.
function clipboardHtml(html: string) {
  if (!html || html.length > 2_000_000) return null;
  const template = document.createElement("template");
  try { template.innerHTML = html; } catch { return null; }
  const blocks = new Set(["P", "DIV", "LI", "UL", "OL", "BLOCKQUOTE", "PRE", "H1", "H2", "H3", "H4", "H5", "H6", "SECTION", "ARTICLE", "TR"]);
  const skip = new Set(["SCRIPT", "STYLE", "NOSCRIPT", "TEMPLATE", "META", "LINK", "HEAD", "TITLE", "IFRAME", "OBJECT", "EMBED", "SVG", "MATH", "AUDIO", "VIDEO"]);
  const traits: Record<string, string> = {
    STRONG: "isBold", B: "isBold", EM: "isItalic", I: "isItalic", U: "isUnderline",
    S: "isStrikethrough", STRIKE: "isStrikethrough", DEL: "isStrikethrough", CODE: "isInlineCode",
  };
  const paragraphs: JsonRecord[] = [];
  let runs: JsonRecord[] = [];
  let currentStyle = "body";
  let formatted = false, invalid = false, count = 0;
  const endLine = (force = false, styleOverride?: string) => {
    if (!force && !runs.length) return;
    const style = styleOverride ?? currentStyle;
    if (style !== "body") formatted = true;
    paragraphs.push(makeParagraph(style, "", { runs: runs.length ? runs : [makeRun()] }));
    runs = [];
  };
  const walk = (node: Node, marks: JsonRecord, depth: number, pre: boolean, listKind: "bulletList" | "numberedList" | null): void => {
    if (++count > 50_000 || depth > 80) { invalid = true; return; }
    if (node.nodeType === Node.TEXT_NODE) {
      const raw = (node.nodeValue ?? "").replace(/\r\n?/g, "\n").replace(/\uFFFC/g, "");
      const lines = pre ? raw.split("\n") : [raw.replace(/[ \t\n\f]+/g, " ")];
      if (lines.length > 50_000 - count) { invalid = true; return; }
      count += lines.length - 1;
      for (let i = 0; i < lines.length; ++i) {
        if (i) endLine(true);
        const value = !pre && !runs.length ? lines[i].replace(/^ +/, "") : lines[i];
        if (!value) continue;
        if (Object.keys(marks).length) formatted = true;
        runs.push(makeRun(value, marks));
      }
      return;
    }
    if (node.nodeType !== Node.ELEMENT_NODE) return;
    const el = node as Element;
    const tag = el.localName.toUpperCase();
    if (skip.has(tag) || el.hasAttribute("hidden") || el.namespaceURI !== "http://www.w3.org/1999/xhtml") return;
    if (tag === "IMG") {
      const alt = el.getAttribute("alt")?.trim();
      if (alt) { runs.push(makeRun(`[${alt}]`, marks)); formatted = true; }
      return;
    }
    if (tag === "BR") { endLine(true); return; }
    if (el.hasAttribute("data-aexus-visual-link")) {
      const run = parseVisualLink(el);
      if (run) { runs.push(run); formatted = true; return; }
    }
    const block = blocks.has(tag);
    if (block) endLine();
    const prevStyle = currentStyle;
    const nextListKind = tag === "OL" ? "numberedList" : tag === "UL" ? "bulletList" : listKind;
    if (tag === "H1") currentStyle = "title";
    else if (tag === "H2") currentStyle = "heading";
    else if (tag === "H3" || tag === "H4" || tag === "H5" || tag === "H6") currentStyle = "subheading";
    else if (tag === "BLOCKQUOTE") currentStyle = "blockQuote";
    else if (tag === "PRE") currentStyle = "monostyled";
    else if (tag === "LI") currentStyle = nextListKind ?? "bulletList";
    const trait = traits[tag];
    const link = tag === "A" && linkAttributes(el);
    const next = link ? { ...marks, link: link.target, ...(link.subpageKind && { subpageKind: link.subpageKind }) }
      : trait ? { ...marks, [trait]: true } : marks;
    for (const child of el.childNodes) {
      walk(child, next, depth + 1, pre || tag === "PRE", nextListKind);
      if (invalid) return;
    }
    if (block) endLine();
    currentStyle = prevStyle;
  };
  for (const child of template.content.childNodes) {
    walk(child, {}, 0, false, null);
    if (invalid) return null;
  }
  endLine();
  if (!paragraphs.length) return null;
  return { paragraphs, formatted, plain: paragraphs.map(paragraphText).join("\n"), root: template.content };
}

function insertRichParagraphs(editor: Editor, content: JSONContent[], inline: boolean) {
  const { schema, selection: { $from, $to }, tr } = editor.state;
  if (content.length < 2 || !$from.depth || !$to.depth) {
    editor.chain().insertContent(inline ? content[0]?.content ?? [] : content).setMeta(BREAK_HISTORY_META, true).run();
    return;
  }
  // Join the clipboard edges to the existing prefix and suffix. Closed blocks
  // would split both off into unwanted paragraphs and put the caret after them.
  const keepStart = $from.parentOffset > 0 || (isList($from.parent.attrs.style) && content[0].attrs?.style === "body");
  const start = keepStart ? $from.pos : $from.before();
  const slice = new Slice(Fragment.fromJSON(schema, content), keepStart ? 1 : 0, 1);
  tr.replace(start, $to.pos, slice);
  tr.setSelection(TextSelection.create(tr.doc, start + slice.size));
  editor.view.dispatch(tr.setMeta(BREAK_HISTORY_META, true).scrollIntoView());
}

function insertPlainMultiline(editor: Editor, plain: string) {
  if (!plain || editor.isDestroyed || !editor.isEditable || editor.view.composing) return;
  const { $from } = editor.state.selection;
  const lines = plain.split("\n");
  if (lines.length <= 1) {
    editor.view.dispatch(editor.state.tr.insertText(plain).setMeta(BREAK_HISTORY_META, true).scrollIntoView());
    return;
  }
  const style = text($from.parent.attrs.style, "body");
  const indentLevel = Math.max(0, Math.min(6, number($from.parent.attrs.indentLevel)));
  const alignment = text($from.parent.attrs.alignment, "leading");
  const codeLanguage = style === "monostyled" ? ($from.parent.attrs.codeLanguage ?? null) : null;
  const continuationStyle = (isList(style) || style === "monostyled" || style === "blockQuote") ? style : headingLevel(style) > 0 ? "body" : style;
  const continuationIndent = headingLevel(style) > 0 ? 0 : indentLevel;
  let chain = editor.chain().focus().deleteSelection();
  if (lines[0]) chain = chain.insertContent({ type: "text", text: lines[0] });
  for (let i = 1; i < lines.length; i++) {
    const lineText = lines[i];
    chain = chain.splitBlock().command(({ tr }) => {
      const next = tr.selection.$from;
      if (next.parent.type.name === "aexusParagraph") {
        tr.setNodeMarkup(next.before(), undefined, {
          ...next.parent.attrs,
          id: newId(),
          style: continuationStyle,
          indentLevel: continuationIndent,
          alignment,
          isChecked: false,
          isCollapsed: false,
          codeLanguage: continuationStyle === "monostyled" ? codeLanguage : null,
          taskMeta: null,
        });
      }
      if (lineText) tr.insertText(lineText);
      tr.setMeta(BREAK_HISTORY_META, true);
      return true;
    });
  }
  chain.run();
}

function caretBounds(editor: Editor, position: number): DOMRect | null {
  if (editor.isDestroyed) return null;
  try {
    const caret = editor.view.coordsAtPos(position);
    return new DOMRect(caret.left, caret.bottom, 1, 1);
  } catch {
    return null;
  }
}

function currentTrigger(editor: Editor, expected: SmartTrigger): SmartTrigger | null {
  if (editor.isDestroyed) return null;
  const live = matchSmartTrigger(editor.view);
  return live?.kind === expected.kind && live.query === expected.query ? live : null;
}

type MenuTrigger = SmartTrigger & { slashCategory: SlashCategory };

export function RichTextSegment(props: RichTextSegmentProps) {
  const t = useLanguage();
  const latest = useRef(props); latest.current = props;
  const editorRef = useRef<Editor | null>(null);
  const lastEmitted = useRef("");
  const lastEmittedParagraphs = useRef<unknown>(props.paragraphs);
  const lastEmittedPmDoc = useRef<ProseMirrorNode | null>(null);
  const lastPropRef = useRef<unknown>(props.paragraphs);
  const lastProp = useRef("");
  const pendingEmitTimer = useRef<number | null>(null);
  const compositionTimer = useRef<number | null>(null);
  const pendingBeforeSel = useRef<{ from: number; to: number } | null>(null);
  const typing = useRef<"insert" | "backspace" | "delete" | "color-preview" | null>(null);
  const [trigger, setTrigger] = useState<MenuTrigger | null>(null);
  const [anchor, setAnchor] = useState<DOMRect | null>(null);
  const [selected, setSelected] = useState(0);
  const [ctxMenu, setCtxMenu] = useState<{
    x: number;
    y: number;
    from: number;
    to: number;
    paragraphPos: number;
    checklistTarget: TaskTarget | null;
    formats: Set<InlineFormatAction>;
    textColor: string | null;
    highlightColor: string | null;
    hasSelection: boolean;
  } | null>(null);
  const [colorPicker, setColorPicker] = useState<{
    kind: SmartColorPaletteKind;
    origin: { x: number; y: number };
    initialHex: string | null;
    from: number;
    to: number;
  } | null>(null);
  const [selBar, setSelBar] = useState<{
    rect: { left: number; right: number; top: number; bottom: number };
    from: number;
    to: number;
    formats: Set<InlineFormatAction>;
    textColor: string | null;
    highlightColor: string | null;
  } | null>(null);
  const pointerDownRef = useRef(false);
  const selBarRafRef = useRef<number | null>(null);
  const ctxMenuOpenRef = useRef(false);
  ctxMenuOpenRef.current = Boolean(ctxMenu);
  const colorPickerOpenRef = useRef(false);
  colorPickerOpenRef.current = Boolean(colorPicker);

  const isInlineMathSelection = (instance: Editor) => {
    const sel = instance.state.selection;
    if (sel instanceof NodeSelection && sel.node.type.name === "aexusMath") return true;
    return !!document.querySelector(".ax-editor-inline-math-input");
  };

  const readSelectionSnapshot = (instance: Editor) => {
    const { from, to, empty } = instance.state.selection;
    if (empty || instance.isDestroyed || !instance.isEditable || instance.view.composing || isInlineMathSelection(instance)) return null;
    let rect: { left: number; right: number; top: number; bottom: number } | null = null;
    const domSel = window.getSelection();
    if (domSel && domSel.rangeCount > 0 && !domSel.isCollapsed) {
      const range = domSel.getRangeAt(0);
      if (instance.view.dom.contains(range.commonAncestorContainer)) {
        const box = range.getBoundingClientRect();
        if (box.width > 0 || box.height > 0) {
          rect = { left: box.left, right: box.right, top: box.top, bottom: box.bottom };
        }
      }
    }
    if (!rect) {
      try {
        const start = instance.view.coordsAtPos(from);
        const end = instance.view.coordsAtPos(to);
        rect = {
          left: Math.min(start.left, end.left),
          right: Math.max(start.right, end.right),
          top: Math.min(start.top, end.top),
          bottom: Math.max(start.bottom, end.bottom),
        };
      } catch {
        return null;
      }
    }
    const scrollContainer = instance.view.dom.closest<HTMLElement>(".ax-note-editor-scroll");
    if (scrollContainer) {
      const bounds = scrollContainer.getBoundingClientRect();
      if (rect.bottom <= bounds.top + 4 || rect.top >= bounds.bottom - 4 || rect.right <= bounds.left || rect.left >= bounds.right) {
        return null;
      }
      const clampedLeft = Math.max(bounds.left, rect.left);
      const clampedRight = Math.min(bounds.right, rect.right);
      let clampedTop = Math.max(bounds.top, rect.top);
      const clampedBottom = Math.min(bounds.bottom, rect.bottom);
      // Prevent SelectionFormatBar (height ~42px + 10px gap) from overflowing above scroll container top & covering FindBar/toolbar.
      const barClearance = 54;
      if (clampedTop - bounds.top < barClearance) {
        clampedTop = clampedBottom + barClearance <= bounds.bottom ? 0 : bounds.top + barClearance;
      }
      rect = {
        left: clampedLeft,
        right: clampedRight,
        top: clampedTop,
        bottom: clampedBottom,
      };
    }
    const formats = new Set<InlineFormatAction>();
    if (instance.isActive("bold")) formats.add("bold");
    if (instance.isActive("italic")) formats.add("italic");
    if (instance.isActive("underline")) formats.add("underline");
    if (instance.isActive("strike")) formats.add("strike");
    if (instance.isActive("code")) formats.add("inlineCode");
    const styleAttrs = instance.getAttributes("aexusStyle");
    return {
      rect,
      from,
      to,
      formats,
      textColor: canonicalEditorTextColor(styleAttrs.textColorHex) ?? (typeof styleAttrs.textColorHex === "string" ? styleAttrs.textColorHex : null),
      highlightColor: activeNoteHighlightHex(styleAttrs.highlight, styleAttrs.highlightHex),
    };
  };

  const syncSelBar = (instance: Editor | null) => {
    if (selBarRafRef.current !== null) {
      cancelAnimationFrame(selBarRafRef.current);
      selBarRafRef.current = null;
    }
    if (!instance || instance.isDestroyed || latest.current.readOnly || latest.current.suppressSelectionBar
      || ctxMenuOpenRef.current || colorPickerOpenRef.current || triggerRef.current) {
      setSelBar(null);
      return;
    }
    if (instance.state.selection.empty || instance.view.composing || isInlineMathSelection(instance)) {
      setSelBar(null);
      return;
    }
    if (pointerDownRef.current) return;
    selBarRafRef.current = requestAnimationFrame(() => {
      selBarRafRef.current = null;
      if (pointerDownRef.current || ctxMenuOpenRef.current || colorPickerOpenRef.current || latest.current.suppressSelectionBar) return;
      const snap = readSelectionSnapshot(instance);
      setSelBar(snap);
    });
  };
  const triggerRef = useRef<MenuTrigger | null>(null);
  const applyingExternalRef = useRef(false);
  const preDocSelection = useRef<{ from: number; to: number }>({ from: 1, to: 1 });
  const lastLiveDocRef = useRef<ProseMirrorNode | null>(null);
  const lastLiveEditableRef = useRef(false);
  const selectedRef = useRef(0);
  const itemsRef = useRef<SmartMenuItem[]>([]);
  // Direction changes also flush transaction.before, so track each transient snapshot.
  const titleCommands = useRef(new WeakSet<ProseMirrorNode>());
  const closeTrigger = () => { triggerRef.current = null; setTrigger(null); setAnchor(null); };
  const selectItem = (index: number) => { selectedRef.current = index; setSelected(index); };
  const showTrigger = (next: SmartTrigger, slashCategory: SlashCategory) => {
    const lang = t("zh", "en") as "zh" | "en";
    if (slashCategory !== "all" && next.query.trim() && !matchingSlashItems(next.query, slashCategory, lang).length
        && matchingSlashItems(next.query, "all", lang).length) slashCategory = "all";
    const menu = { ...next, slashCategory };
    triggerRef.current = menu;
    setTrigger(menu);
  };
  const switchCategory = (category: SlashCategory) => {
    if (triggerRef.current?.kind !== "slash") return;
    selectItem(0);
    showTrigger(triggerRef.current, category);
  };
  const updateTrigger = (editor: Editor, allowOpening: boolean) => {
    if (!allowOpening && !triggerRef.current) return;
    const next = matchSmartTrigger(editor.view);
    if (!next) { if (triggerRef.current) dismissTrigger(); return; }
    const previous = triggerRef.current;
    const sameMenu = next.kind === previous?.kind && next.from === previous.from;
    if (!sameMenu || next.query !== previous.query) selectItem(0);
    // The store derives the title from the first non-empty line. Keep a
    // command-only title local until it becomes text or a block is inserted.
    if (next.kind === "slash" && latest.current.firstSegment) {
      const { doc, selection } = editor.state;
      const first = doc.firstChild;
      if (selection.$from.parent === first && first.textContent.trim() === "/" + next.query) {
        titleCommands.current.add(doc);
      }
    }
    showTrigger(next, sameMenu ? previous.slashCategory : "all");
    setAnchor(caretBounds(editor, next.to));
  };
  const clearPendingEmit = () => {
    if (pendingEmitTimer.current !== null) { window.clearTimeout(pendingEmitTimer.current); pendingEmitTimer.current = null; }
    if (compositionTimer.current !== null) { window.clearTimeout(compositionTimer.current); compositionTimer.current = null; }
    pendingBeforeSel.current = null;
    typing.current = null;
    lastLiveDocRef.current = null;
  };
  const syncLiveTitle = (instance: Editor) => {
    if (!latest.current.firstSegment || latest.current.readOnly || applyingExternalRef.current || !latest.current.noteId) return;
    const pmDoc = instance.state.doc;
    let derived = "";
    for (let i = 0; i < pmDoc.childCount; i += 1) {
      const child = pmDoc.child(i);
      if (i === 0 && child.attrs.style !== "monostyled" && (titleCommands.current.has(pmDoc) || child.textContent.trim() === "/")) {
        continue;
      }
      const line = child.textContent.replace(/\u200B/g, "").trim();
      if (line) {
        derived = line;
        break;
      }
    }
    useWorkspaceStore.getState().setLiveNoteTitle(latest.current.noteId, derived);
  };
  const emitDoc = (pmDoc: ProseMirrorNode, breakHistory: boolean, beforeSelection: { from: number; to: number }, historyGroup?: string): boolean => {
    if (lastEmittedPmDoc.current === pmDoc || lastEmittedPmDoc.current?.eq(pmDoc)) {
      lastLiveDocRef.current = null;
      return false;
    }
    if (pendingEmitTimer.current !== null) { window.clearTimeout(pendingEmitTimer.current); pendingEmitTimer.current = null; }
    pendingBeforeSel.current = null;
    lastLiveDocRef.current = null;
    const first = pmDoc.firstChild;
    let draft = pmDoc;
    if (latest.current.firstSegment && first && first.attrs.style !== "monostyled"
        && (titleCommands.current.has(pmDoc) || first.textContent.trim() === "/")) {
      // Keep inline atoms and subsequent paragraphs, without saving each query keystroke.
      const title = first.copy(Fragment.fromArray(first.children.filter(node => !node.isText)));
      draft = pmDoc.copy(pmDoc.content.replaceChild(0, title));
      if (lastEmittedPmDoc.current?.eq(draft)) return false;
    }
    const paragraphs = tipTapToParagraphs(draft.toJSON());
    lastEmittedPmDoc.current = draft;
    lastEmittedParagraphs.current = paragraphs;
    lastEmitted.current = "";
    latest.current.onChange(paragraphs, { breakHistory, beforeSelection: { ...beforeSelection }, historyGroup });
    return true;
  };
  const flushPendingEmit = (target?: Editor | null): boolean => {
    const instance = target ?? editorRef.current;
    if (instance && !instance.isDestroyed) {
      if (instance.view.composing || !instance.isEditable) return false;
      if (lastEmittedPmDoc.current === null && lastLiveDocRef.current === null && pendingEmitTimer.current === null) {
        lastEmittedPmDoc.current = instance.state.doc;
        return false;
      }
      return emitDoc(instance.state.doc, false, pendingBeforeSel.current ?? preDocSelection.current);
    }
    if (lastLiveDocRef.current && lastLiveEditableRef.current) {
      const emitted = emitDoc(lastLiveDocRef.current, false, pendingBeforeSel.current ?? preDocSelection.current);
      // Clear lastEmittedPmDoc so a newly recreated editor instance does not treat the flushed prop update as its own echo.
      lastEmittedPmDoc.current = null;
      return emitted;
    }
    return false;
  };
  const dismissTrigger = () => {
    const trigger = triggerRef.current, editor = editorRef.current;
    closeTrigger();
    if (trigger?.kind === "slash" && trigger.query && editor && !editor.isDestroyed
        && titleCommands.current.delete(editor.state.doc)) flushPendingEmit(editor);
  };
  const endTyping = (instance: Editor) => {
    flushPendingEmit(instance);
    typing.current = null;
    latest.current.onHistoryBoundary();
  };
  const discardPendingEmit = (target?: Editor | null) => {
    clearPendingEmit();
    const instance = target ?? editorRef.current;
    if (instance && !instance.isDestroyed) {
      lastEmittedPmDoc.current = null;
      lastEmitted.current = "";
      lastPropRef.current = null;
      lastProp.current = "";
    }
  };
  const scheduleEmit = (editor: Editor, transaction: Transaction) => {
    if (editor.isDestroyed || !editor.isEditable) return;
    const before = preDocSelection.current;
    if (editor.view.composing) {
      pendingBeforeSel.current ??= before;
      return;
    }
    if (transaction.getMeta(COLOR_PREVIEW_META) === true) {
      if (typing.current && typing.current !== "color-preview") {
        emitDoc(transaction.before, false, pendingBeforeSel.current ?? before);
        latest.current.onHistoryBoundary();
      }
      typing.current = "color-preview";
      emitDoc(editor.state.doc, false, before, "color-preview");
      return;
    }
    const after = editor.state.selection.from;
    const kind = breaksHistory(transaction) ? null : after > before.from ? "insert" : after < before.from ? "backspace" : "delete";
    // A change of edit direction can occur before the 140 ms draft flush.
    // Publish the previous document first, keeping repeated deletions together.
    if (!kind || (typing.current && typing.current !== kind)) {
      emitDoc(transaction.before, false, pendingBeforeSel.current ?? before);
      latest.current.onHistoryBoundary();
    }
    typing.current = kind;
    if (!kind) {
      emitDoc(editor.state.doc, true, before);
      return;
    }
    pendingBeforeSel.current ??= before;
    lastLiveDocRef.current = editor.state.doc;
    lastLiveEditableRef.current = editor.isEditable;
    if (pendingEmitTimer.current !== null) window.clearTimeout(pendingEmitTimer.current);
    pendingEmitTimer.current = window.setTimeout(() => {
      pendingEmitTimer.current = null;
      flushPendingEmit();
    }, 140);
  };
  const openWikiTitle = (rawTitle: string) => {
    const clean = rawTitle.trim();
    if (!clean) return;
    const lower = clean.toLowerCase();
    const match = latest.current.notes.find(note =>
      note.title.trim().toLowerCase() === lower || formatForDisplay(note.title).trim().toLowerCase() === lower);
    if (match) { latest.current.onOpenNote(match.id); return; }
    if (!latest.current.readOnly && latest.current.onCreateNote) {
      const captured = latest.current;
      void withWorkspaceWriteBarrier(async () => {
        const id = await captured.onCreateNote?.(clean);
        if (id) captured.onOpenNote(id);
      }).catch(error => captured.onError(error instanceof Error ? error.message : editorText("无法创建链接笔记", "Unable to create the linked note")));
    }
  };
  const applyNote = (noteId: string, title: string, target: SmartTrigger) => {
    const active = editorRef.current;
    if (!active || active.isDestroyed || !active.isEditable) return;
    const range = currentTrigger(active, target);
    if (!range) { closeTrigger(); return; }
    active.chain().focus().deleteRange(range).run();
    const displayTitle = formatForDisplay(title);
    insertInlineLink(active, { note: { noteId, title } }, displayTitle || editorText("无标题笔记", "Untitled Note"));
    closeTrigger();
  };
  const extensions = useMemo(() => [
    StarterKit.configure({
      paragraph: false, heading: false, bulletList: false, orderedList: false, listItem: false, listKeymap: false,
      blockquote: false, codeBlock: false, horizontalRule: false, hardBreak: {}, trailingNode: false, link: false, code: false,
      undoRedo: false,
    }),
    Code.extend({ excludes: "" }), AexusParagraph, AexusRun, AexusStyle, AexusLink, AexusMath, AexusOpaqueInline, AexusVisualLink, FindHighlights, SyntaxHighlighting,
    AexusInteractions.configure({
      categories: () => latest.current.categories, markdown: props.markdown, sortChecked: props.sortChecked,
      onFind: () => latest.current.onCommand("find", undefined, editorRef.current ?? undefined),
      onLink: () => latest.current.onCommand("link", undefined, editorRef.current ?? undefined),
      onOpenNote: (id, subId) => latest.current.onOpenNote(id, subId),
      onOpenEntity: (id, kind, subId) => {
        if (latest.current.onOpenEntity) latest.current.onOpenEntity(id, kind, subId);
        else if (kind === "notes") latest.current.onOpenNote(id, subId);
      },
      padActions: () => latest.current,
      onOpenWiki: title => openWikiTitle(title),
      onSelectTag: tag => latest.current.onSelectTag(tag),
      onTask: target => latest.current.onTask(target),
      onBlock: (command, value) => latest.current.onCommand(command, value, editorRef.current ?? undefined),
    }),
    MathNotes.configure({ enabled: props.mathNotes, linesBefore: () => latest.current.linesBefore }),
    Extension.create({
      name: "aexusPreSelection",
      addProseMirrorPlugins() {
        return [new Plugin({
          state: {
            init: (_, state) => {
              preDocSelection.current = { from: state.selection.from, to: state.selection.to };
              return null;
            },
            apply: (tr, _prev, oldState) => {
              if (applyingExternalRef.current) {
                preDocSelection.current = { from: tr.selection.from, to: tr.selection.to };
                return null;
              }
              // Run-ID repair and math marks are appended to the original edit.
              // They see the post-edit selection and must not overwrite its undo anchor.
              if (tr.docChanged && !tr.getMeta("appendedTransaction")?.docChanged) {
                preDocSelection.current = { from: oldState.selection.from, to: oldState.selection.to };
              }
              return null;
            },
          },
        })];
      },
    }),
  ], [props.noteId, props.segmentId, props.markdown, props.mathNotes, props.sortChecked]);

  const editor = useEditor({
    extensions, editable: !props.readOnly,
    // useEditor reads these options when creating an instance. Subsequent
    // content changes are reconciled below, after checking the live draft.
    get content() { return paragraphsToTipTap(props.paragraphs); },
    immediatelyRender: false, shouldRerenderOnTransaction: false, enableInputRules: false, enablePasteRules: false,
    // Tiptap defers onCreate. A quick switch can flush before that timer fires.
    onMount: ({ editor: instance }) => {
      editorRef.current = instance;
      lastEmittedPmDoc.current = instance.state.doc;
      preDocSelection.current = { from: instance.state.selection.from, to: instance.state.selection.to };
    },
    onFocus: () => latest.current.onFocus(latest.current.segmentId),
    onBlur: () => { flushPendingEmit(); setSelBar(null); },
    onTransaction: ({ editor: instance, transaction }) => {
      // A format shortcut at a caret changes stored marks without moving it.
      if (!transaction.docChanged && transaction.storedMarksSet && !applyingExternalRef.current && !instance.view.composing) {
        endTyping(instance);
      }
    },
    onUpdate: ({ editor: instance, transaction }) => {
      updateTrigger(instance, true);
      syncLiveTitle(instance);
      scheduleEmit(instance, transaction);
      if (instance.state.selection.empty) setSelBar(null);
      else syncSelBar(instance);
    },
    onSelectionUpdate: ({ editor: instance, transaction }) => {
      // Moving the caret or selecting text starts a new typing group. Otherwise
      // Undo can erase both the prior typing and its replacement.
      if (transaction.selectionSet && !transaction.docChanged && !transaction.getMeta(COLOR_PREVIEW_META) && !applyingExternalRef.current && !instance.view.composing) {
        endTyping(instance);
      }
      updateTrigger(instance, false);
      syncSelBar(instance);
    },
    editorProps: {
      attributes: { class: "ax-editor-prosemirror", role: "textbox", "aria-label": editorText("笔记正文", "Note Body"), "aria-multiline": "true", spellcheck: "false" },
      handleKeyDown: (view, event) => {
        if (view.composing || event.isComposing || event.keyCode === 229) return false;
        if (!triggerRef.current) {
          const { $from, empty } = view.state.selection;
          if (!event.altKey && !event.metaKey && !event.ctrlKey) {
            if (event.key === "ArrowUp" && !event.shiftKey && empty) {
              if ($from.depth >= 1 && $from.index(0) === 0 && $from.parentOffset === 0) {
                if (latest.current.onNavigateEdge?.("up")) {
                  event.preventDefault();
                  return true;
                }
              }
            } else if (event.key === "ArrowDown" && !event.shiftKey && empty) {
              if ($from.pos === view.state.doc.content.size - 1) {
                if (latest.current.onNavigateEdge?.("down")) {
                  event.preventDefault();
                  return true;
                }
              }
            } else if (event.key === "ArrowUp" && event.shiftKey) {
              if ($from.depth >= 1 && $from.index(0) === 0 && $from.parentOffset === 0) {
                if (latest.current.onExtendSelectEdge?.("up")) {
                  event.preventDefault();
                  return true;
                }
              }
            } else if (event.key === "ArrowDown" && event.shiftKey) {
              const { $to } = view.state.selection;
              if ($to.pos === view.state.doc.content.size - 1) {
                if (latest.current.onExtendSelectEdge?.("down")) {
                  event.preventDefault();
                  return true;
                }
              }
            } else if (event.key === "Backspace" && !event.shiftKey && empty && view.editable) {
              if ($from.depth >= 1 && $from.index(0) === 0 && $from.parentOffset === 0) {
                const isOnlyEmpty = view.state.doc.childCount === 1 && (view.state.doc.firstChild?.content.size ?? 0) === 0;
                if (isOnlyEmpty) {
                  if (latest.current.onDeleteAtEdge?.("backspace-empty")) {
                    event.preventDefault();
                    return true;
                  }
                } else if ($from.parent.content.size === 0 && view.state.doc.childCount > 1 && view.state.doc.firstChild) {
                  view.dispatch(view.state.tr.delete(0, view.state.doc.firstChild.nodeSize).setMeta(BREAK_HISTORY_META, true).scrollIntoView());
                  event.preventDefault();
                  return true;
                } else if (latest.current.onDeleteAtEdge?.("backspace-start")) {
                  event.preventDefault();
                  return true;
                }
              }
            } else if (event.key === "Delete" && !event.shiftKey && empty && view.editable) {
              const isOnlyEmpty = view.state.doc.childCount === 1 && (view.state.doc.firstChild?.content.size ?? 0) === 0;
              if (isOnlyEmpty && latest.current.onDeleteAtEdge?.("delete-empty")) {
                event.preventDefault();
                return true;
              }
            }
          }
          return false;
        }
        const items = itemsRef.current;
        if (event.key === "Escape") { event.preventDefault(); dismissTrigger(); return true; }
        if (triggerRef.current.kind === "slash" && !triggerRef.current.query.trim()
            && (event.key === "ArrowLeft" || event.key === "ArrowRight")) {
          const index = slashCategories.indexOf(triggerRef.current.slashCategory);
          const step = event.key === "ArrowRight" ? 1 : -1;
          switchCategory(slashCategories[(index + step + slashCategories.length) % slashCategories.length]);
          event.preventDefault();
          return true;
        }
        if ((event.key === "ArrowDown" || event.key === "ArrowUp") && items.length) {
          const index = (selectedRef.current + (event.key === "ArrowDown" ? 1 : -1) + items.length) % items.length;
          selectItem(index); event.preventDefault(); return true;
        }
        if (event.key === "Enter" || event.key === "Tab") {
          const onlyNewTagFallback = event.key === "Enter" && triggerRef.current.kind === "tag"
            && items.length === 1 && Boolean(items[0].badge);
          if (items.length && !onlyNewTagFallback) {
            event.preventDefault();
            items[Math.min(selectedRef.current, items.length - 1)].activate();
            return true;
          }
          closeTrigger();
        }
        return false;
      },
      handleDOMEvents: {
        compositionend: () => {
          if (compositionTimer.current !== null) { window.clearTimeout(compositionTimer.current); compositionTimer.current = null; }
          let retries = 0;
          const finish = () => {
            compositionTimer.current = null;
            const instance = editorRef.current;
            if (!instance || instance.isDestroyed) return;
            // ProseMirror keeps view.composing true briefly across its Safari/WKWebView grace period; cap retries so a stuck state never leaks a timer.
            if (instance.view.composing && retries < 20) {
              retries += 1;
              compositionTimer.current = window.setTimeout(finish, 25);
              return;
            }
            instance.view.dispatch(instance.state.tr.setMeta(interactionsKey, true).setMeta(syntaxKey, true).setMeta(mathNotesKey, true).setMeta("addToHistory", false));
            updateTrigger(instance, true);
            const committed = flushPendingEmit(instance);
            latest.current.onCompositionSettled?.(committed);
          };
          compositionTimer.current = window.setTimeout(finish, 25);
          return false;
        },
        copy: (view, event) => {
          if (view.state.selection.empty || !event.clipboardData) return false;
          clearInMemoryBundles();
          const content = view.state.selection.content().content.toJSON() as JSONContent[] | null;
          const paragraphs = tipTapToParagraphs({ type: "doc", content: content ?? [] });
          const plain = view.state.doc.textBetween(view.state.selection.from, view.state.selection.to, "\n", node => text(record(node.attrs.raw).text));
          event.clipboardData.setData("text/plain", plain);
          event.clipboardData.setData("text/html", paragraphs.map(paragraphToHtml).join(""));
          event.clipboardData.setData(CLIPBOARD_TYPE, JSON.stringify({ paragraphs, isInlineFragment: paragraphs.length === 1, endsWithNewline: plain.endsWith("\n") }));
          event.preventDefault();
          return true;
        },
        cut: (view, event) => {
          if (!view.editable || view.composing || view.state.selection.empty || !event.clipboardData) return false;
          clearInMemoryBundles();
          const content = view.state.selection.content().content.toJSON() as JSONContent[] | null;
          const paragraphs = tipTapToParagraphs({ type: "doc", content: content ?? [] });
          const plain = view.state.doc.textBetween(view.state.selection.from, view.state.selection.to, "\n", node => text(record(node.attrs.raw).text));
          event.clipboardData.setData("text/plain", plain);
          event.clipboardData.setData("text/html", paragraphs.map(paragraphToHtml).join(""));
          event.clipboardData.setData(CLIPBOARD_TYPE, JSON.stringify({ paragraphs, isInlineFragment: paragraphs.length === 1, endsWithNewline: plain.endsWith("\n") }));
          event.preventDefault(); view.dispatch(view.state.tr.deleteSelection().setMeta(BREAK_HISTORY_META, true).scrollIntoView()); return true;
        },
      },
      handlePaste: (view, event) => {
        if (!view.editable || view.composing) return false;
        const instance = editorRef.current, clipboard = event.clipboardData;
        if (!instance || !clipboard) return false;
        const explicitBundle = extractCopiedBundle(clipboard, { allowPlainFallback: false });
        if (explicitBundle && latest.current.onPasteBundle) {
          latest.current.onPasteBundle(explicitBundle, instance);
          event.preventDefault();
          return true;
        }
        const internal = clipboard.getData(CLIPBOARD_TYPE);
        if (internal) {
          try {
            const raw: unknown = JSON.parse(internal);
            const payload = record(raw);
            const paragraphs = freshParagraphIds(Array.isArray(raw) ? raw : array(payload.paragraphs));
            if (paragraphs.length) {
              if (view.state.selection.$from.parent.attrs.style === "monostyled") {
                const code = paragraphs.map(paragraph => array(record(paragraph).runs).map(run => text(record(run).text)).join("")).join("\n");
                insertPlainMultiline(instance, payload.endsWithNewline === true && !code.endsWith("\n") ? code + "\n" : code);
              } else {
                const content = paragraphsToTipTap(paragraphs).content ?? [];
                const inline = (Array.isArray(raw) || payload.isInlineFragment === true) && content.length === 1;
                insertRichParagraphs(instance, content, inline);
              }
              event.preventDefault(); return true;
            }
          } catch { /* A foreign or old clipboard payload falls through to clean text. */ }
        }
        if (clipboard.files.length) { latest.current.onFiles(Array.from(clipboard.files)); event.preventDefault(); return true; }
        const html = clipboard.getData("text/html");
        if (!html && latest.current.onPasteBundle) {
          const { $from, $to } = view.state.selection;
          const replacingEntireLine = $from.sameParent($to) && $from.parentOffset === 0 && $to.parentOffset === $to.parent.content.size;
          const midSentence = !replacingEntireLine && !!$from.parent.textContent.trim();
          const fallbackBundle = !midSentence ? extractCopiedBundle(clipboard, { allowPlainFallback: true }) : null;
          if (fallbackBundle) {
            latest.current.onPasteBundle(fallbackBundle, instance);
            event.preventDefault();
            return true;
          }
        }
        let plain = clipboard.getData("text/plain");
        const codeBlock = view.state.selection.$from.parent.attrs.style === "monostyled";
        const parsed = !plain || (!codeBlock && /data-aexus-visual-link|<(?:a|strong|b|em|i|u|s|strike|del|code|h[1-6]|li|blockquote|pre|img)\b/i.test(html)) ? clipboardHtml(html) : null;
        if (!plain) plain = parsed?.plain ?? "";
        if (!plain) {
          if (!html) return false;
          event.preventDefault(); return true;
        }
        plain = plain.replace(/\r\n?/g, "\n").replace(/\uFFFC/g, "");
        if (!plain || codeBlock) {
          insertPlainMultiline(instance, plain); event.preventDefault(); return true;
        }
        if (plain.endsWith("\n") && plain !== "\n" && !plain.slice(0, -1).includes("\n")) plain = plain.slice(0, -1);
        // Preserve links before Markdown detection, without importing unrelated clipboard markup.
        const sameText = parsed?.plain.replace(/\u00a0/g, " ").trim() === plain.replace(/\u00a0/g, " ").trim();
        if (parsed?.formatted && sameText && parsed.root.querySelector("a[href], [data-aexus-visual-link]")) {
          const content = paragraphsToTipTap(parsed.paragraphs).content ?? [];
          insertRichParagraphs(instance, content, content.length === 1);
          event.preventDefault(); return true;
        }
        if (entityLinkDestination(plain)) {
          instance.chain().insertContent({ type: "text", text: plain, marks: [{ type: "aexusLink", attrs: { target: { url: { _0: plain.trim() } } } }] })
            .setMeta(BREAK_HISTORY_META, true).run();
          event.preventDefault(); return true;
        }
        const { $from, $to } = view.state.selection;
        const replacingEntireLine = $from.sameParent($to) && $from.parentOffset === 0 && $to.parentOffset === $to.parent.content.size;
        if (!latest.current.markdown || !looksLikeMarkdownOrLaTeX(plain, replacingEntireLine)) {
          // Prefer the system text if layout, hidden nodes or unsupported markup would change it.
          const normText = (value: string) => value.replace(/\u00a0/g, " ").replace(/\n{2,}/g, "\n").trim();
          if (parsed?.formatted && normText(parsed.plain) === normText(plain)) {
            const content = paragraphsToTipTap(parsed.paragraphs).content ?? [];
            if (content.length) insertRichParagraphs(instance, content, content.length === 1);
            else insertPlainMultiline(instance, plain);
          } else insertPlainMultiline(instance, plain);
          event.preventDefault(); return true;
        }
        const segments = parseMarkdownDocument(plain, latest.current.notes);
        const nonRich = segments.some(segment => readSegment(segment).kind !== "richText");
        const midSentence = !plain.includes("\n") && !replacingEntireLine && !!$from.parent.textContent.trim();
        if (nonRich) {
          if (midSentence) insertPlainMultiline(instance, plain);
          else latest.current.onPasteSegments(segments, instance);
        } else {
          const paragraphs = segments.flatMap(segment => array(readSegment(segment).data.paragraphs));
          const content = paragraphsToTipTap(paragraphs).content ?? [];
          const single = !plain.includes("\n") && content.length === 1;
          const inline = single && text(record(paragraphs[0]).style) === "body";
          if (midSentence && !inline) insertPlainMultiline(instance, plain);
          else insertRichParagraphs(instance, content, inline);
        }
        event.preventDefault(); return true;
      },
      handleDrop: (_view, event) => {
        if (latest.current.readOnly || !event.dataTransfer?.files.length) return false;
        latest.current.onFiles(Array.from(event.dataTransfer.files)); event.preventDefault(); return true;
      },
    },
  }, [props.noteId, props.segmentId, props.markdown, props.mathNotes, props.sortChecked]);

  useEffect(() => {
    if (!editor || editor.isDestroyed) return;
    editorRef.current = editor;
    lastEmittedPmDoc.current ??= editor.state.doc;
    const unregister = props.onReady(props.segmentId, editor);
    return () => {
      unregister();
      if (editorRef.current === editor) editorRef.current = null;
    };
  }, [editor, props.segmentId, props.onReady]);
  useEffect(() => {
    if (props.suppressSelectionBar || props.readOnly) setSelBar(null);
  }, [props.suppressSelectionBar, props.readOnly]);
  useEffect(() => {
    if (!editor || editor.isDestroyed) return;
    const scrollContainer = editor.view.dom.closest<HTMLElement>(".ax-note-editor-scroll");
    if (!scrollContainer) return;
    const onScroll = () => syncSelBar(editor);
    scrollContainer.addEventListener("scroll", onScroll, { passive: true });
    return () => scrollContainer.removeEventListener("scroll", onScroll);
  }, [editor]);
  useEffect(() => {
    const onPointerDown = (event: PointerEvent) => {
      if (event.button !== 0) return;
      if (event.target instanceof Node && (event.target as Element).closest?.(".ax-selection-bar-shell")) return;
      pointerDownRef.current = true;
    };
    const onPointerUp = () => {
      if (!pointerDownRef.current) return;
      pointerDownRef.current = false;
      const instance = editorRef.current;
      if (instance && !instance.isDestroyed && instance.isFocused && !instance.state.selection.empty) {
        syncSelBar(instance);
      }
    };
    const onPointerCancel = () => {
      pointerDownRef.current = false;
    };
    window.addEventListener("pointerdown", onPointerDown, true);
    window.addEventListener("pointerup", onPointerUp, true);
    window.addEventListener("pointercancel", onPointerCancel, true);
    window.addEventListener("blur", onPointerCancel);
    return () => {
      if (selBarRafRef.current !== null) cancelAnimationFrame(selBarRafRef.current);
      window.removeEventListener("pointerdown", onPointerDown, true);
      window.removeEventListener("pointerup", onPointerUp, true);
      window.removeEventListener("pointercancel", onPointerCancel, true);
      window.removeEventListener("blur", onPointerCancel);
    };
  }, []);
  useEffect(() => {
    if (editor && !editor.isDestroyed && editor.isEditable !== !props.readOnly) editor.setEditable(!props.readOnly, false);
  }, [editor, props.readOnly]);
  const presentation = jsonKey([props.categories, props.elementBindings, props.readOnly, t("中文", "English")]);
  useEffect(() => {
    if (!editor || editor.isDestroyed || editor.view.composing) return;
    editor.setOptions({ editorProps: { ...editor.options.editorProps, attributes: { class: "ax-editor-prosemirror", role: "textbox", "aria-label": editorText("笔记正文", "Note Body"), "aria-multiline": "true", spellcheck: "false" } } });
    editor.view.dispatch(editor.state.tr.setMeta("aexus-task-presentation", true).setMeta("addToHistory", false));
  }, [editor, presentation]);
  const mathContext = jsonKey(props.linesBefore);
  useEffect(() => {
    if (editor && !editor.isDestroyed && props.mathNotes && !props.readOnly) {
      editor.view.dispatch(editor.state.tr.setMeta(mathNotesKey, true));
    }
  }, [editor, mathContext, props.mathNotes, props.readOnly]);
  useLayoutEffect(() => {
    const captured = editor;
    return () => {
      flushPendingEmit(captured);
      clearPendingEmit();
      lastEmittedPmDoc.current = null;
    };
  }, [editor]);
  useEffect(() => {
    const captured = editor;
    const handle: SegmentFlushHandle = {
      flush: () => flushPendingEmit(captured),
      discard: () => discardPendingEmit(captured),
      isComposing: () => !!captured && !captured.isDestroyed && (captured.view.composing || compositionTimer.current !== null),
    };
    const unregister = props.onFlushRegister?.(props.segmentId, handle);
    return () => {
      flushPendingEmit(captured);
      clearPendingEmit();
      unregister?.();
    };
  }, [editor, props.segmentId, props.onFlushRegister]);
  useEffect(() => {
    if (!editor || editor.isDestroyed || editor.view.composing
        || !props.isCurrentParagraphs(props.segmentId, props.paragraphs)) return;
    // The parent can commit our previous flush after another local transaction
    // (e.g. bold followed immediately by zoom, or a fresh IME commit). Never
    // replace the newer live document with that echo. Discard clears the ref.
    if (props.paragraphs === lastEmittedParagraphs.current && lastEmittedPmDoc.current !== null) {
      lastPropRef.current = props.paragraphs;
      lastProp.current = "";
      return;
    }
    const key = jsonKey(props.paragraphs);
    if (props.paragraphs === lastPropRef.current && key === (lastEmitted.current || (lastEmitted.current = jsonKey(lastEmittedParagraphs.current)))) return;
    lastPropRef.current = props.paragraphs;
    lastProp.current = key;
    const emittedKey = lastEmitted.current || (lastEmitted.current = jsonKey(lastEmittedParagraphs.current));
    if (key === emittedKey && lastEmittedPmDoc.current !== null) return;
    const wasFocused = editor.isFocused;
    const prevFrom = editor.state.selection.from;
    const prevTo = editor.state.selection.to;
    clearPendingEmit();
    applyingExternalRef.current = true;
    try {
      editor.commands.setContent(paragraphsToTipTap(props.paragraphs), { emitUpdate: false });
      if (wasFocused) {
        const max = Math.max(0, editor.state.doc.content.size);
        const from = Math.max(0, Math.min(max, prevFrom));
        const to = Math.max(0, Math.min(max, prevTo));
        editor.view.dispatch(editor.state.tr.setSelection(TextSelection.between(editor.state.doc.resolve(from), editor.state.doc.resolve(to))).setMeta("addToHistory", false));
      }
    } finally {
      applyingExternalRef.current = false;
    }
    preDocSelection.current = { from: editor.state.selection.from, to: editor.state.selection.to };
    lastEmittedPmDoc.current = editor.state.doc;
    lastEmittedParagraphs.current = props.paragraphs;
    lastEmitted.current = key;
  }, [editor, props.isCurrentParagraphs, props.paragraphs, props.segmentId, props.syncVersion]);

  const items: SmartMenuItem[] = [];
  if (trigger && editor) {
    const target = trigger, query = target.query.trim().toLowerCase();
    if (target.kind === "slash") {
      const lang = t("zh", "en") as "zh" | "en";
      for (const item of matchingSlashItems(query, target.slashCategory, lang)) {
        items.push({ id: item.key, categoryId: item.categoryId, categoryLabel: t(item.categoryLabel, item.categoryLabelEn),
          title: t(item.label, item.labelEn), shortcut: "/" + item.key, subtitle: t(item.description, item.descriptionEn), icon: item.icon, activate: () => {
          const range = currentTrigger(editor, target);
          closeTrigger();
          if (!range) return;
          // Delete slash text without recording a separate undo step so deleting "/cmd" + inserting block is atomic.
          const tr = editor.state.tr.delete(range.from, range.to).setMeta("addToHistory", false);
          editor.view.dispatch(tr);
          editor.commands.focus();
          latest.current.onCommand(item.command, item.value, editor);
        } });
      }
    } else if (target.kind === "note") {
      const matches = props.notes.filter(note => note.id !== props.noteId && (!query
        || note.title.toLowerCase().includes(query)
        || formatForDisplay(note.title).toLowerCase().includes(query)
        || note.folderName?.toLowerCase().includes(query)
        || (note.folderName ? formatForDisplay(note.folderName).toLowerCase().includes(query) : false))).slice(0, 8);
      for (const note of matches) items.push({ id: note.id, title: formatForDisplay(note.title) || t("无标题笔记", "Untitled Note"), subtitle: note.folderName ? formatForDisplay(note.folderName) : undefined, activate: () => applyNote(note.id, note.title, target) });
      if (query && props.onCreateNote && !matches.some(note => note.title.toLowerCase() === query || formatForDisplay(note.title).toLowerCase() === query)) {
        items.push({ id: "create-note", title: t("新建笔记“" + target.query.trim() + "”", "Create new note \"" + target.query.trim() + "\""), activate: () => {
          if (!currentTrigger(editor, target)) { closeTrigger(); return; }
          const captured = latest.current, before = editor.state.doc;
          void withWorkspaceWriteBarrier(async () => {
            const id = await captured.onCreateNote?.(target.query.trim());
            if (id && latest.current.noteId === captured.noteId && !editor.isDestroyed) {
              if (editor.state.doc.eq(before)) applyNote(id, target.query.trim(), target);
              else captured.onError(editorText("笔记已创建，请重新选择插入链接的位置。", "Note created. Choose where to insert its link."));
            }
          }).catch(error => captured.onError(error instanceof Error ? error.message : editorText("无法创建链接笔记", "Unable to create the linked note")));
        } });
      }
    } else if (target.kind === "tag") {
      const matches = props.tags.filter(tag => !query || tag.toLowerCase().includes(query)).slice(0, 8);
      if (query && !matches.some(tag => tag.toLowerCase() === query)) matches.push(target.query.trim());
      for (const tag of matches) items.push({ id: tag, title: "#" + tag,
        badge: props.tags.some(value => value.toLowerCase() === tag.toLowerCase()) ? undefined : t("新标签", "New tag"), activate: () => {
        const range = currentTrigger(editor, target);
        closeTrigger();
        if (!range) return;
        editor.chain().focus().deleteRange(range).insertContent([
          { type: "text", text: "#" + tag, marks: [{ type: "aexusStyle", attrs: { tagName: tag } }] },
          { type: "text", text: " ", marks: [] },
        ]).unsetMark("aexusStyle").run();
      } });
    } else {
      const matches = props.categories.filter(item => !query || item.name.toLowerCase().includes(query)).slice(0, 10);
      for (const category of matches) {
        items.push({ id: category.id, title: category.name, icon: categoryIcon(category.icon), color: safeColor(category.colorHex), activate: () => {
          const range = currentTrigger(editor, target);
          closeTrigger();
          if (!range) return;
          editor.chain().focus().deleteRange(range).run();
          updateParagraphs(editor, attrs => ({ taskMeta: { ...record(attrs.taskMeta), categoryId: category.id } }));
        } });
      }
      if (query && props.onCreateTaskCategory && !matches.some(category => category.name.toLowerCase() === query)) {
        items.push({ id: "create-category", title: t("创建“" + target.query.trim() + "”", "Create \"" + target.query.trim() + "\""), activate: () => {
          if (!currentTrigger(editor, target)) { closeTrigger(); return; }
          const captured = latest.current, before = editor.state.doc;
          void withWorkspaceWriteBarrier(async () => {
            const category = await captured.onCreateTaskCategory?.(target.query.trim(), "folder.badge.gearshape", "#007AFF");
            if (!category || editor.isDestroyed || latest.current.noteId !== captured.noteId) return;
            const range = editor.state.doc.eq(before) ? currentTrigger(editor, target) : null;
            if (!range) { captured.onError(editorText("分类已创建，请重新选择要分类的任务。", "Category created. Select the task to categorize again.")); return; }
            closeTrigger();
            editor.chain().focus().deleteRange(range).run();
            updateParagraphs(editor, attrs => ({ taskMeta: { ...record(attrs.taskMeta), categoryId: category.id } }));
          }).catch(error => captured.onError(error instanceof Error ? error.message : editorText("分类未能创建。", "The category could not be created.")));
        } });
      }
    }
  }
  const handleContextMenu = (event: ReactMouseEvent<HTMLDivElement>) => {
    if (props.readOnly || !editor || editor.isDestroyed || !editor.isEditable) return;
    event.preventDefault();
    event.stopPropagation();
    const coords = editor.view.posAtCoords({ left: event.clientX, top: event.clientY });
    let checklistTarget: TaskTarget | null = null;
    const paragraphs: { id: string; pos: number; size: number; isChecklist: boolean }[] = [];
    editor.state.doc.forEach((node, pos) => {
      if (node.type.name === "aexusParagraph") {
        paragraphs.push({ id: String(node.attrs.id ?? ""), pos, size: node.nodeSize, isChecklist: node.attrs.style === "checklist" });
      }
    });
    const probePos = coords?.pos ?? editor.state.selection.from;
    const hitIdx = paragraphs.findIndex(item => probePos >= item.pos && probePos <= item.pos + item.size);
    const chosenIdx = hitIdx >= 0
      ? (paragraphs[hitIdx].isChecklist ? hitIdx : undefined)
      : paragraphs.findIndex(item => item.isChecklist && (Math.abs(probePos - item.pos) <= 2 || Math.abs(probePos - (item.pos + item.size)) <= 2));
    if (chosenIdx !== undefined && chosenIdx >= 0) {
      const target = paragraphs[chosenIdx];
      checklistTarget = { editor, paragraphId: target.id, position: target.pos, anchor: new DOMRect(event.clientX, event.clientY, 1, 1) };
    }
    const formats = new Set<InlineFormatAction>();
    if (editor.isActive("bold")) formats.add("bold");
    if (editor.isActive("italic")) formats.add("italic");
    if (editor.isActive("underline")) formats.add("underline");
    if (editor.isActive("strike")) formats.add("strike");
    if (editor.isActive("code")) formats.add("inlineCode");
    const styleAttrs = editor.getAttributes("aexusStyle");
    const { from, to } = editor.state.selection;
    setColorPicker(null);
    setSelBar(null);
    setCtxMenu({
      x: event.clientX,
      y: event.clientY,
      from,
      to,
      paragraphPos: from <= probePos && probePos <= to ? from : probePos,
      checklistTarget,
      formats,
      textColor: canonicalEditorTextColor(styleAttrs.textColorHex) ?? (typeof styleAttrs.textColorHex === "string" ? styleAttrs.textColorHex : null),
      highlightColor: activeNoteHighlightHex(styleAttrs.highlight, styleAttrs.highlightHex),
      hasSelection: !editor.state.selection.empty,
    });
  };
  const copySelection = (cut: boolean) => {
    if (!editor || editor.isDestroyed || editor.state.selection.empty) return;
    const { from, to } = editor.state.selection;
    const plain = editor.state.doc.textBetween(from, to, "\n", node => text(record(node.attrs.raw).text));
    const ran = typeof document.execCommand === "function" && document.execCommand(cut ? "cut" : "copy");
    if (!ran) {
      const docAtCopy = editor.state.doc;
      void writeClipboardText(plain).then(() => {
        if (!cut || editor.isDestroyed || !editor.isEditable || editor.view.composing || editor.state.doc !== docAtCopy) return;
        editor.view.dispatch(editor.state.tr.delete(from, to).setMeta(BREAK_HISTORY_META, true).scrollIntoView());
      }).catch(() => {
        if (cut) latest.current.onError(editorText("无法写入剪贴板，已保留选中文本。", "Could not access the clipboard. Your selection was kept."));
      });
    }
  };
  const pastePlain = () => {
    if (!editor || editor.isDestroyed || !editor.isEditable) return;
    const { doc, selection } = editor.state;
    void readClipboardText().then(raw => {
      if (!raw || editor.isDestroyed || !editor.isEditable || editor.view.composing
        || editor.state.doc !== doc || !editor.state.selection.eq(selection)) return;
      const normalized = raw.replace(/\r\n?/g, "\n").replace(/\uFFFC/g, "");
      insertPlainMultiline(editor, normalized);
    }).catch(() => undefined);
  };
  const pasteClipboard = () => {
    if (!editor || editor.isDestroyed || !editor.isEditable) return;
    const ran = typeof document.execCommand === "function" && document.execCommand("paste");
    if (!ran) pastePlain();
  };
  const mod = modifierLabel();
  const shiftOpt = isMac() ? "⇧⌥" : "Ctrl+Shift+";
  const bindLabel = t("绑定画板节点", "Bind to Pad Node");
  const bindParagraph = (pos: number, anchor: DOMRect) => {
    if (!editor || editor.isDestroyed || props.readOnly) return;
    const { doc, selection } = editor.state;
    const paragraph = doc.resolve(pos).parent;
    if (!paragraph.attrs.id) return;
    const selectedText = pos === selection.from ? doc.textBetween(selection.from, selection.to, " ") : "";
    setSelBar(null);
    props.onBindElement?.({ elementKind: "text", elementId: paragraph.attrs.id,
      elementLabel: (selectedText.trim() || paragraph.textContent.trim()).slice(0, 100) }, anchor);
  };
  const ctxItems: ContextMenuEntry[] = ctxMenu && editor ? [
    ...(props.onBindElement ? [{ id: "bind-pad", label: bindLabel, icon: <Workflow size={14} />,
      onSelect: () => bindParagraph(ctxMenu.paragraphPos, new DOMRect(ctxMenu.x, ctxMenu.y, 1, 1)) }] : []),
    ...(ctxMenu.checklistTarget ? [{
      id: "task-meta-top",
      label: t("设置分类与截止日期…", "Set Category & Due Date…"),
      icon: <CalendarClock size={13.5} />,
      onSelect: () => latest.current.onTask(ctxMenu.checklistTarget!),
    } satisfies ContextMenuEntry] : []),
    {
      type: "submenu",
      id: "checklist-sub",
      label: t("清单", "Checklist"),
      icon: <ListChecks size={13.5} />,
      items: [
        { id: "toggle-checklist", label: t("切换清单", "Toggle Checklist"), icon: <ListChecks size={13} />, onSelect: () => latest.current.onCommand("checklist", undefined, editor) },
        { id: "check-all", label: t("全部勾选", "Check All"), icon: <CheckCheck size={13} />, onSelect: () => latest.current.onCommand("checkAll", undefined, editor) },
        { id: "uncheck-all", label: t("全部取消勾选", "Uncheck All"), icon: <Square size={13} />, onSelect: () => latest.current.onCommand("uncheckAll", undefined, editor) },
        { id: "delete-checked", label: t("删除已勾选项", "Delete Checked Items"), icon: <Trash2 size={13} />, onSelect: () => latest.current.onCommand("deleteChecked", undefined, editor) },
        { type: "separator" },
        {
          id: "task-meta-sub",
          label: t("设置分类与截止日期…", "Set Category & Due Date…"),
          icon: <CalendarClock size={13} />,
          disabled: !ctxMenu.checklistTarget,
          onSelect: () => { if (ctxMenu.checklistTarget) latest.current.onTask(ctxMenu.checklistTarget); },
        },
      ],
    },
    {
      type: "submenu",
      id: "insert-sub",
      label: t("插入", "Insert"),
      icon: <Plus size={13.5} />,
      items: [
        { id: "ins-table", label: t("表格", "Table"), icon: <Table2 size={13} />, onSelect: () => latest.current.onCommand("table", undefined, editor) },
        { id: "ins-sketch", label: t("手绘涂鸦", "Sketch"), icon: <PenTool size={13} />, onSelect: () => latest.current.onCommand("sketch", undefined, editor) },
        { id: "ins-audio", label: t("语音录音", "Audio Recording"), icon: <Mic size={13} />, onSelect: () => latest.current.onCommand("audio", undefined, editor) },
        { id: "ins-latex", label: t("LaTeX 公式", "LaTeX Equation"), icon: <Sigma size={13} />, onSelect: () => latest.current.onCommand("latex", undefined, editor) },
        { id: "ins-attach", label: t("附件…", "Attachment…"), icon: <Paperclip size={13} />, onSelect: () => latest.current.onCommand("attachment", undefined, editor) },
        { id: "ins-divider", label: t("分割线", "Divider"), icon: <Minus size={13} />, onSelect: () => latest.current.onCommand("divider", undefined, editor) },
        { id: "ins-visual", label: t("插入可视化链接…", "Insert Visual Link…"), icon: <Link2 size={13} />, shortcut: `${mod}⇧K`, onSelect: () => latest.current.onCommand("visualLink", "all", editor) },
        { id: "ins-link", label: t("添加链接…", "Add Link…"), icon: <Link2 size={13} />, onSelect: () => latest.current.onCommand("link", undefined, editor) },
        { type: "separator" },
        { id: "ins-db", label: t("数据库", "Database"), icon: <Table2 size={13} />, onSelect: () => latest.current.onCommand("database", "table", editor) },
        { id: "ins-board", label: t("看板", "Kanban Board"), icon: <Columns3 size={13} />, onSelect: () => latest.current.onCommand("database", "board", editor) },
      ],
    },
    { type: "separator" },
    { id: "cut", label: t("剪切", "Cut"), icon: <Scissors size={13} />, shortcut: `${mod}X`, disabled: !ctxMenu.hasSelection, onSelect: () => copySelection(true) },
    { id: "copy", label: t("拷贝", "Copy"), icon: <Copy size={13} />, shortcut: `${mod}C`, disabled: !ctxMenu.hasSelection, onSelect: () => copySelection(false) },
    { id: "paste", label: t("粘贴", "Paste"), icon: <Clipboard size={13} />, shortcut: `${mod}V`, onSelect: pasteClipboard },
    { id: "paste-plain", label: t("粘贴并匹配样式", "Paste and Match Style"), shortcut: isMac() ? `${shiftOpt}${mod}V` : `${shiftOpt}V`, onSelect: pastePlain },
    { type: "separator" },
    { id: "select-all", label: t("全选", "Select All"), shortcut: `${mod}A`, onSelect: () => { if (!latest.current.onSelectAllNote?.()) editor.chain().focus().selectAll().run(); } },
  ] : [];
  itemsRef.current = items;
  return <div className="ax-editor-rich-segment" data-segment-id={props.segmentId}
    onMouseDown={event => {
      if (event.button === 2 && editor && !editor.isDestroyed && !editor.state.selection.empty) {
        const hit = editor.view.posAtCoords({ left: event.clientX, top: event.clientY });
        const { from, to } = editor.state.selection;
        if (hit && hit.pos >= from && hit.pos <= to) event.preventDefault();
      }
    }}
    onContextMenu={handleContextMenu}>
    <EditorContent editor={editor} />
    {trigger && editor && !editor.isDestroyed && !props.readOnly && <SmartMenu anchor={anchor}
      contextElement={editor.view.dom} getCaret={() => caretBounds(editor, trigger.to)} kind={trigger.kind} query={trigger.query} items={items} selected={selected}
      slashCategory={trigger.slashCategory} onCategory={switchCategory} onSelect={selectItem} onClose={dismissTrigger} />}
    {selBar && !ctxMenu && !colorPicker && !trigger && editor && !editor.isDestroyed && !props.readOnly && !props.suppressSelectionBar && <SelectionFormatBar
      rect={selBar.rect}
      extraActions={props.onBindElement && <button type="button" className="ax-selection-bar-btn" title={bindLabel} aria-label={bindLabel}
        onClick={event => bindParagraph(selBar.from, event.currentTarget.getBoundingClientRect())}><Workflow size={14} /></button>}
      boundsElement={editor.view.dom.closest<HTMLElement>(".ax-note-editor-scroll") ?? editor.view.dom.closest<HTMLElement>(".ax-note-editor") ?? editor.view.dom}
      activeFormats={selBar.formats}
      activeTextColor={selBar.textColor}
      activeHighlightColor={selBar.highlightColor}
      onFormat={action => {
        latest.current.onCommand(action, undefined, editor);
        requestAnimationFrame(() => syncSelBar(editor));
      }}
      onTextColor={hex => {
        latest.current.onCommand("textColor", hex, editor);
        requestAnimationFrame(() => syncSelBar(editor));
      }}
      onHighlightColor={hex => {
        latest.current.onCommand("highlight", hex, editor);
        requestAnimationFrame(() => syncSelBar(editor));
      }}
      onOpenCustomColor={(kind, origin) => {
        setSelBar(null);
        setColorPicker({ kind, origin, initialHex: kind === "textColor" ? selBar.textColor : selBar.highlightColor, from: selBar.from, to: selBar.to });
      }}
      onToggleChecklist={() => {
        latest.current.onCommand("checklist", undefined, editor);
        requestAnimationFrame(() => syncSelBar(editor));
      }}
      onLink={() => {
        setSelBar(null);
        latest.current.onCommand("link", undefined, editor);
      }}
      onCopy={() => {
        copySelection(false);
        setSelBar(null);
      }}
      onCut={() => {
        copySelection(true);
        setSelBar(null);
      }}
      onOpenMore={point => {
        setSelBar(null);
        const formats = new Set<InlineFormatAction>();
        if (editor.isActive("bold")) formats.add("bold");
        if (editor.isActive("italic")) formats.add("italic");
        if (editor.isActive("underline")) formats.add("underline");
        if (editor.isActive("strike")) formats.add("strike");
        if (editor.isActive("code")) formats.add("inlineCode");
        const styleAttrs = editor.getAttributes("aexusStyle");
        const { from, to } = editor.state.selection;
        setCtxMenu({
          x: point.x,
          y: point.y,
          from,
          to,
          paragraphPos: from,
          checklistTarget: null,
          formats,
          textColor: canonicalEditorTextColor(styleAttrs.textColorHex) ?? (typeof styleAttrs.textColorHex === "string" ? styleAttrs.textColorHex : null),
          highlightColor: activeNoteHighlightHex(styleAttrs.highlight, styleAttrs.highlightHex),
          hasSelection: !editor.state.selection.empty,
        });
      }}
      onClose={() => setSelBar(null)}
    />}
    {ctxMenu && editor && !editor.isDestroyed && !props.readOnly && <InlineFormatColorMenu
      point={{ x: ctxMenu.x, y: ctxMenu.y }}
      activeFormats={ctxMenu.formats}
      activeTextColor={ctxMenu.textColor}
      activeHighlightColor={ctxMenu.highlightColor}
      onFormat={action => {
        const max = editor.state.doc.content.size;
        editor.chain().focus().setTextSelection({ from: Math.min(ctxMenu.from, max), to: Math.min(ctxMenu.to, max) }).run();
        latest.current.onCommand(action, undefined, editor);
      }}
      onTextColor={hex => {
        const max = editor.state.doc.content.size;
        editor.chain().focus().setTextSelection({ from: Math.min(ctxMenu.from, max), to: Math.min(ctxMenu.to, max) }).run();
        latest.current.onCommand("textColor", hex, editor);
      }}
      onHighlightColor={hex => {
        const max = editor.state.doc.content.size;
        editor.chain().focus().setTextSelection({ from: Math.min(ctxMenu.from, max), to: Math.min(ctxMenu.to, max) }).run();
        latest.current.onCommand("highlight", hex, editor);
      }}
      onOpenCustomColor={(kind, origin) => {
        setColorPicker({ kind, origin, initialHex: kind === "textColor" ? ctxMenu.textColor : ctxMenu.highlightColor, from: ctxMenu.from, to: ctxMenu.to });
      }}
      items={ctxItems}
      onClose={() => setCtxMenu(null)}
    />}
    {colorPicker && editor && !editor.isDestroyed && !props.readOnly && <UniversalColorPicker
      anchor={colorPicker.origin}
      initialHex={colorPicker.initialHex}
      kind={colorPicker.kind}
      title={colorPicker.kind === "textColor" ? t("自定义文字颜色", "Custom Text Color") : t("自定义高亮颜色", "Custom Highlight Color")}
      onChange={hex => {
        const patch = colorPicker.kind === "textColor" ? { textColorHex: hex } : resolveNoteHighlightPatch(hex);
        setRunStyle(editor, patch, false, true, { from: colorPicker.from, to: colorPicker.to });
      }}
      onCommit={hex => {
        recordColorUsage(colorPicker.kind, hex);
        const patch = colorPicker.kind === "textColor" ? { textColorHex: hex } : resolveNoteHighlightPatch(hex);
        setRunStyle(editor, patch, true, true, { from: colorPicker.from, to: colorPicker.to });
        latest.current.onHistoryBoundary();
      }}
      onReset={() => {
        const max = editor.state.doc.content.size;
        editor.chain().focus().setTextSelection({ from: Math.min(colorPicker.from, max), to: Math.min(colorPicker.to, max) }).run();
        latest.current.onCommand(colorPicker.kind === "textColor" ? "textColor" : "highlight", null, editor);
      }}
      onClose={() => { setColorPicker(null); latest.current.onHistoryBoundary(); }}
    />}
  </div>;
}
