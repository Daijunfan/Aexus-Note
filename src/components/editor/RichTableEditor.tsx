import { Fragment, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import type { CSSProperties, MouseEvent as ReactMouseEvent, PointerEvent as ReactPointerEvent, ReactNode } from "react";
import { createPortal } from "react-dom";
import type { Editor } from "@tiptap/core";
import Code from "@tiptap/extension-code";
import type { Node as ProseMirrorNode } from "@tiptap/pm/model";
import { NodeSelection, TextSelection } from "@tiptap/pm/state";
import { EditorContent, useEditor } from "@tiptap/react";
import StarterKit from "@tiptap/starter-kit";
import { ArrowDown, ArrowLeft, ArrowRight, ArrowUp, Columns3, Minus, Plus, RotateCcw, Rows3, Table2, Trash2 } from "lucide-react";
import { SidebarMenu } from "../sidebar/ui";
import type { SidebarMenuItem } from "../sidebar/ui";
import { registerWorkspaceFlush } from "../../store";
import { canonicalEditorTextColor } from "../../styles/colors";
import type { OpenEntity } from "../../types/cross-links";
import { writeClipboardText } from "../common/clipboard";
import { SelectionFormatBar } from "../common/InlineFormatColorMenu";
import type { InlineFormatAction } from "../common/InlineFormatColorMenu";
import { isImeEvent, isModKey, isNewlineShortcut, isPlainEnter } from "../common/keyboard";
import { recordColorUsage, resolveNoteHighlightPatch } from "../common/smartColorPalette";
import type { SmartColorPaletteKind } from "../common/smartColorPalette";
import { UniversalColorPicker } from "../common/UniversalColorPicker";
import { useLanguage } from "../common/useLanguage";
import { displayRunText, runsToTipTapDoc, tipTapDocToRuns } from "./codec";
import { AexusLink, AexusMath, AexusOpaqueInline, AexusRun, AexusStyle } from "./extensions";
import { looksLikeMarkdownOrLaTeX, parseCellMarkdown } from "./markdown";
import { MathPreview } from "./MathView";
import {
  adaptiveTextColor,
  entityLinkDestination,
  HIGHLIGHT_RGB,
  HIGHLIGHTS,
  inlineLinkHref,
  jsonKey,
  makeRun,
  number,
  record,
  safeColor,
  safeURL,
  text,
} from "./model";
import {
  insertTableColumnAt,
  insertTableRowAt,
  normalizeTableData,
  removeTableColumn,
  removeTableRow,
  richRunsToHtml,
  runsToPlainText,
  setTableCell,
} from "./tableModel";
import type { TableCellRuns } from "./tableModel";
import type { JsonRecord, NoteReference } from "./types";

type CellActivation =
  | { row: number; col: number; kind: "click"; x: number; y: number }
  | { row: number; col: number; kind: "edge"; edge: "start" | "end" };

interface RichRunsViewProps {
  runs: TableCellRuns;
  onOpenNote?: (id: string, subId?: string) => void;
  onOpenEntity?: OpenEntity;
}

function buildRunStyle(run: JsonRecord): CSSProperties | undefined {
  const style: Record<string, string | number> = {};
  const color = adaptiveTextColor(run.textColorHex);
  if (color) style.color = color;
  const highlightName = text(run.highlight);
  const highlight = HIGHLIGHTS[highlightName] ?? safeColor(run.highlightHex);
  const components = HIGHLIGHT_RGB[highlightName];
  if (components) {
    const rgb = components.map(channel => channel * 100 + "%").join(" ");
    const light = components.map(channel => channel * 0.78 * 100 + "%").join(" ");
    const dark = components.map(channel => Math.min(1, channel * 0.65 + 0.35) * 100 + "%").join(" ");
    style["--ax-highlight-light"] = `rgb(${light})`;
    style["--ax-highlight-dark"] = `rgb(${dark})`;
    style.backgroundColor = `rgb(${rgb} / var(--editor-highlight-opacity, .22))`;
    if (!color) style.color = "var(--ax-highlight-ink)";
  } else if (highlight) {
    style.backgroundColor = `color-mix(in srgb, ${highlight} var(--editor-custom-highlight-opacity, 52%), transparent)`;
    style.padding = "0 1.5px";
  }
  if (highlight) style.borderRadius = "3px";
  const delta = number(run.fontSizeDelta);
  if (delta) style.fontSize = `max(8px, calc(1em + ${delta}px * var(--ax-editor-zoom, 1)))`;
  return Object.keys(style).length ? (style as CSSProperties) : undefined;
}

/** Fast pure-DOM renderer for inactive table cells. Zero ProseMirror overhead on 200+ cells. */
export function RichRunsView({ runs, onOpenNote, onOpenEntity }: RichRunsViewProps) {
  const plain = runsToPlainText(runs);
  if (!plain && !runs.some(r => text(r.latexExpression))) {
    return <span className="ax-rich-cell-empty" aria-hidden="true">{"\u200B"}</span>;
  }

  const handleLinkClick = (event: ReactMouseEvent<HTMLAnchorElement>, href: string) => {
    event.preventDefault();
    event.stopPropagation();
    const entity = entityLinkDestination(href);
    if (entity) {
      if (onOpenEntity) onOpenEntity(entity.id, entity.kind, entity.subId);
      else if (entity.kind === "notes") onOpenNote?.(entity.id, entity.subId);
      return;
    }
    if (/^(?:https?:\/\/|mailto:|tel:)/i.test(href)) {
      window.open(href, "_blank", "noopener,noreferrer");
    }
  };

  return (
    <span className="ax-rich-cell-runs">
      {runs.map((run, idx) => {
        const key = text(run.id) || String(idx);
        const expr = text(run.latexExpression);
        if (expr) {
          return (
            <span key={key} className="ax-editor-inline-math">
              <MathPreview expression={expr} />
            </span>
          );
        }
        const raw = displayRunText(run);
        if (!raw) return null;
        const parts = raw.split("\n");
        let node: ReactNode = parts.length === 1
          ? raw
          : parts.map((part, partIdx) => (
              <Fragment key={partIdx}>
                {partIdx > 0 && <br />}
                {part}
              </Fragment>
            ));
        if (run.isInlineCode) node = <code>{node}</code>;
        if (run.isBold) node = <strong>{node}</strong>;
        if (run.isItalic) node = <em>{node}</em>;
        if (run.isUnderline) node = <u>{node}</u>;
        if (run.isStrikethrough) node = <s>{node}</s>;
        const runStyle = buildRunStyle(run);
        if (runStyle) node = <span className="ax-editor-run-style" style={runStyle}>{node}</span>;
        const href = inlineLinkHref(run.link);
        if (href) {
          const entity = entityLinkDestination(href);
          node = (
            <a
              href={href}
              className="ax-editor-note-link ax-xview-inline-link"
              title={href}
              target={entity ? undefined : "_blank"}
              rel="noopener noreferrer"
              onMouseDown={e => e.stopPropagation()}
              onClick={e => handleLinkClick(e, href)}
            >
              {node}
            </a>
          );
        }
        return <Fragment key={key}>{node}</Fragment>;
      })}
      {plain.endsWith("\n") && <br className="ax-rich-cell-trailing-br" />}
    </span>
  );
}

interface RichCellEditorProps {
  runs: TableCellRuns;
  ariaLabel: string;
  activation: CellActivation;
  readOnly: boolean;
  notes?: readonly NoteReference[];
  beforeFlush?: Set<() => void>;
  flushHandleRef: { current: (() => void) | null };
  discardOnUnmountRef: { current: boolean };
  boundsElement?: HTMLElement | null;
  onCommit: (runs: TableCellRuns, streaming: boolean) => void;
  onNavigate: (direction: "next" | "prev") => void;
  onExit: () => void;
  onOpenNote?: (id: string, subId?: string) => void;
  onOpenEntity?: OpenEntity;
}

function parseSanitizedCellHtml(html: string): TableCellRuns | null {
  try {
    const parser = new DOMParser();
    const doc = parser.parseFromString(html, "text/html");
    const runs: TableCellRuns = [];
    const blockTags = new Set(["P", "DIV", "LI", "TR", "H1", "H2", "H3", "H4", "H5", "H6"]);
    const walk = (node: Node, attrs: JsonRecord) => {
      if (node.nodeType === Node.TEXT_NODE) {
        const value = (node.textContent ?? "").replace(/\r\n?/g, "\n").replace(/\uFFFC/g, "");
        if (value) runs.push(makeRun(value, attrs));
        return;
      }
      if (node.nodeType !== Node.ELEMENT_NODE) return;
      const el = node as HTMLElement;
      const tag = el.tagName.toUpperCase();
      if (tag === "SCRIPT" || tag === "STYLE" || tag === "NOSCRIPT" || tag === "IFRAME" || tag === "META" || tag === "LINK") return;
      if (tag === "BR") {
        runs.push(makeRun("\n"));
        return;
      }
      const nextAttrs: JsonRecord = { ...attrs };
      if (tag === "STRONG" || tag === "B") nextAttrs.isBold = true;
      else if (tag === "EM" || tag === "I") nextAttrs.isItalic = true;
      else if (tag === "U") nextAttrs.isUnderline = true;
      else if (tag === "S" || tag === "STRIKE" || tag === "DEL") nextAttrs.isStrikethrough = true;
      else if (tag === "CODE") nextAttrs.isInlineCode = true;
      else if (tag === "MARK") nextAttrs.highlight = "orange";
      else if (tag === "A") {
        const href = safeURL(el.getAttribute("href"));
        if (href) nextAttrs.link = { url: { _0: href } };
      }
      const isBlock = blockTags.has(tag);
      if (isBlock && runs.length > 0 && runs[runs.length - 1]?.text !== "\n") {
        runs.push(makeRun("\n"));
      }
      for (const child of Array.from(el.childNodes)) walk(child, nextAttrs);
    };
    walk(doc.body, {});
    return runs.length ? runs : null;
  } catch {
    return null;
  }
}

async function writeRichCellClipboard(plain: string, html: string): Promise<void> {
  if (typeof navigator !== "undefined" && navigator.clipboard && typeof navigator.clipboard.write === "function" && typeof ClipboardItem !== "undefined") {
    try {
      await navigator.clipboard.write([
        new ClipboardItem({
          "text/plain": new Blob([plain], { type: "text/plain" }),
          "text/html": new Blob([html], { type: "text/html" }),
        }),
      ]);
      return;
    } catch { /* fall back to plain clipboard */ }
  }
  await writeClipboardText(plain);
}

function activeCellHighlightHex(highlight: unknown, highlightHex: unknown): string | null {
  const name = text(highlight);
  if (name && HIGHLIGHTS[name]) return HIGHLIGHTS[name];
  return safeColor(highlightHex) ?? null;
}

/** Single live TipTap editor mounted ONLY for the focused table cell. */
function RichCellEditor({
  runs,
  ariaLabel,
  activation,
  readOnly,
  notes,
  beforeFlush,
  flushHandleRef,
  discardOnUnmountRef,
  boundsElement,
  onCommit,
  onNavigate,
  onExit,
  onOpenNote,
  onOpenEntity,
}: RichCellEditorProps) {
  const t = useLanguage();
  const latest = useRef({ runs, readOnly, notes, onCommit, onNavigate, onExit, onOpenNote, onOpenEntity });
  latest.current = { runs, readOnly, notes, onCommit, onNavigate, onExit, onOpenNote, onOpenEntity };

  const editorRef = useRef<Editor | null>(null);
  const lastEmittedKeyRef = useRef(jsonKey(runs));
  const lastEmittedPmDocRef = useRef<ProseMirrorNode | null>(null);
  const applyingExternalRef = useRef(false);
  const composingRef = useRef(false);
  const compositionTimer = useRef<number | null>(null);
  const nextUpdateDiscreteRef = useRef(false);
  const [selBar, setSelBar] = useState<{
    rect: { left: number; right: number; top: number; bottom: number };
    from: number;
    to: number;
    formats: Set<InlineFormatAction>;
    textColor: string | null;
    highlightColor: string | null;
  } | null>(null);
  const [colorPicker, setColorPicker] = useState<{
    kind: SmartColorPaletteKind;
    origin: { x: number; y: number };
    initialHex: string | null;
    from: number;
    to: number;
  } | null>(null);
  const [linkPopover, setLinkPopover] = useState<{
    left: number;
    top: number;
    from: number;
    to: number;
    draft: string;
    error: string;
  } | null>(null);
  const linkInputRef = useRef<HTMLInputElement>(null);
  const pointerDownRef = useRef(false);

  const emitNow = useCallback((instance: Editor | null, streaming: boolean) => {
    if (!instance || instance.isDestroyed || latest.current.readOnly) return;
    // Skip when the ProseMirror document has not structurally changed (prevents fresh hardBreak UUIDs from pushing phantom undo entries on flush).
    if (lastEmittedPmDocRef.current?.eq(instance.state.doc)) return;
    const nextRuns = tipTapDocToRuns(instance.getJSON());
    const nextKey = jsonKey(nextRuns);
    lastEmittedPmDocRef.current = instance.state.doc;
    if (nextKey === lastEmittedKeyRef.current) return;
    lastEmittedKeyRef.current = nextKey;
    latest.current.onCommit(nextRuns, streaming);
  }, []);

  const flushCell = useCallback(() => {
    if (compositionTimer.current !== null) {
      window.clearTimeout(compositionTimer.current);
      compositionTimer.current = null;
    }
    composingRef.current = false;
    emitNow(editorRef.current, false);
  }, [emitNow]);

  useEffect(() => {
    discardOnUnmountRef.current = false;
    flushHandleRef.current = flushCell;
    const unregister = registerWorkspaceFlush(flushCell, { priority: -6 });
    beforeFlush?.add(flushCell);
    return () => {
      if (flushHandleRef.current === flushCell) flushHandleRef.current = null;
      unregister();
      beforeFlush?.delete(flushCell);
      if (!discardOnUnmountRef.current) flushCell();
    };
  }, [beforeFlush, discardOnUnmountRef, flushCell, flushHandleRef]);

  const syncSelBar = useCallback((instance: Editor) => {
    if (
      latest.current.readOnly
      || instance.isDestroyed
      || !instance.isEditable
      || instance.view.composing
      || pointerDownRef.current
    ) {
      setSelBar(null);
      return;
    }
    const sel = instance.state.selection;
    if (sel.empty || (sel instanceof NodeSelection && sel.node.type.name === "aexusMath") || document.querySelector(".ax-editor-inline-math-input")) {
      setSelBar(null);
      return;
    }
    try {
      const start = instance.view.coordsAtPos(sel.from);
      const end = instance.view.coordsAtPos(sel.to);
      const rect = {
        left: Math.min(start.left, end.left),
        right: Math.max(start.right, end.right),
        top: Math.min(start.top, end.top),
        bottom: Math.max(start.bottom, end.bottom),
      };
      const formats = new Set<InlineFormatAction>();
      if (instance.isActive("bold")) formats.add("bold");
      if (instance.isActive("italic")) formats.add("italic");
      if (instance.isActive("underline")) formats.add("underline");
      if (instance.isActive("strike")) formats.add("strike");
      if (instance.isActive("code")) formats.add("inlineCode");
      const styleAttrs = instance.getAttributes("aexusStyle");
      const textColor = canonicalEditorTextColor(styleAttrs.textColorHex)
        ?? (typeof styleAttrs.textColorHex === "string" ? styleAttrs.textColorHex : null);
      const highlightColor = activeCellHighlightHex(styleAttrs.highlight, styleAttrs.highlightHex);
      setSelBar({ rect, from: sel.from, to: sel.to, formats, textColor, highlightColor });
    } catch {
      setSelBar(null);
    }
  }, []);

  const extensions = useMemo(() => [
    StarterKit.configure({
      heading: false,
      bulletList: false,
      orderedList: false,
      listItem: false,
      listKeymap: false,
      blockquote: false,
      codeBlock: false,
      horizontalRule: false,
      trailingNode: false,
      undoRedo: false,
      link: false,
      code: false,
      hardBreak: {},
    }),
    Code.extend({ excludes: "" }),
    AexusRun,
    AexusStyle,
    AexusLink,
    AexusMath,
    AexusOpaqueInline,
  ], []);

  const editor = useEditor({
    extensions,
    editable: !readOnly,
    get content() { return runsToTipTapDoc(latest.current.runs); },
    immediatelyRender: true,
    shouldRerenderOnTransaction: false,
    enableInputRules: false,
    enablePasteRules: false,
    editorProps: {
      attributes: {
        class: "ax-rich-table-cell-editor",
        role: "textbox",
        "aria-label": ariaLabel,
        "aria-multiline": "true",
        spellcheck: "false",
      },
      handleKeyDown: (view, event) => {
        if (latest.current.readOnly || view.composing || isImeEvent(event)) return false;

        // Enter / Shift+Enter / Cmd+Enter / Ctrl+Enter / Option+Enter -> always insert a line break inside the same cell
        if (isNewlineShortcut(event) || isPlainEnter(event)) {
          event.preventDefault();
          event.stopPropagation();
          editorRef.current?.commands.setHardBreak();
          return true;
        }

        // Tab / Shift+Tab -> move next / previous cell
        if (event.key === "Tab" && !event.metaKey && !event.ctrlKey && !event.altKey) {
          event.preventDefault();
          event.stopPropagation();
          flushCell();
          latest.current.onNavigate(event.shiftKey ? "prev" : "next");
          return true;
        }

        // Escape -> commit & exit cell edit mode
        if (event.key === "Escape") {
          event.preventDefault();
          event.stopPropagation();
          flushCell();
          latest.current.onExit();
          return true;
        }

        // Cmd+A -> select all inside this cell only (never hijack into full-note selectAll)
        if (isModKey(event) && !event.altKey && !event.shiftKey && event.key.toLowerCase() === "a") {
          event.preventDefault();
          event.stopPropagation();
          editorRef.current?.commands.selectAll();
          return true;
        }

        // Cmd+Shift+X -> strikethrough (matches RichTextSegment)
        if (isModKey(event) && event.shiftKey && !event.altKey && event.key.toLowerCase() === "x") {
          event.preventDefault();
          event.stopPropagation();
          nextUpdateDiscreteRef.current = true;
          editorRef.current?.chain().focus().toggleStrike().run();
          return true;
        }

        // Cmd+E -> inline code
        if (isModKey(event) && !event.shiftKey && !event.altKey && event.key.toLowerCase() === "e") {
          event.preventDefault();
          event.stopPropagation();
          nextUpdateDiscreteRef.current = true;
          editorRef.current?.chain().focus().toggleCode().run();
          return true;
        }

        return false;
      },
      handlePaste: (view, event) => {
        if (!view.editable || view.composing || !event.clipboardData) return false;
        const raw = event.clipboardData.getData("text/plain");
        const html = event.clipboardData.getData("text/html");
        const normalized = raw ? raw.replace(/\r\n?/g, "\n").replace(/\uFFFC/g, "") : "";
        if (!normalized && !html) return false;

        event.preventDefault();
        event.stopPropagation();
        const instance = editorRef.current;
        if (!instance || instance.isDestroyed) return true;

        const hasInlineMarkup = Boolean(normalized) && (
          looksLikeMarkdownOrLaTeX(normalized, true)
          || /<br\s*\/?>/i.test(normalized)
          || /(?<![A-Za-z0-9])_[^_\s](?:[^_\n]*[^_\s])?_(?![A-Za-z0-9])|\*[^*\s](?:[^*\n]*[^*\s])?\*/.test(normalized)
        );

        nextUpdateDiscreteRef.current = true;
        if (hasInlineMarkup) {
          const parsedRuns = parseCellMarkdown(normalized, latest.current.notes);
          const content = runsToTipTapDoc(parsedRuns).content?.[0]?.content ?? [];
          if (content.length) {
            instance.chain().focus().insertContent(content).run();
            emitNow(instance, false);
            return true;
          }
        }
        if (html && /<(?:strong|b|em|i|u|s|strike|del|code|mark|a|br|span)\b/i.test(html)) {
          const parsedHtmlRuns = parseSanitizedCellHtml(html);
          const htmlPlain = parsedHtmlRuns ? runsToPlainText(parsedHtmlRuns) : "";
          const normCompare = (s: string) => s.replace(/\u00a0/g, " ").replace(/\n+/g, "\n").trim();
          const matchesPlain = !normalized || normCompare(htmlPlain) === normCompare(normalized);
          if (parsedHtmlRuns && matchesPlain) {
            const content = runsToTipTapDoc(parsedHtmlRuns).content?.[0]?.content ?? [];
            if (content.length) {
              instance.chain().focus().insertContent(content).run();
              emitNow(instance, false);
              return true;
            }
          }
        }
        if (!normalized) return true;
        const lines = normalized.split("\n");
        const nodes: Array<{ type: string; text?: string }> = [];
        lines.forEach((line, idx) => {
          if (idx > 0) nodes.push({ type: "hardBreak" });
          if (line) nodes.push({ type: "text", text: line });
        });
        if (nodes.length) {
          instance.chain().focus().insertContent(nodes).run();
          emitNow(instance, false);
        }
        return true;
      },
      handleClick: (_view, _pos, event) => {
        const anchor = (event.target as Element | null)?.closest("a");
        const href = anchor?.getAttribute("href");
        if (!href || (!event.metaKey && !event.ctrlKey)) return false;
        const entity = entityLinkDestination(href);
        if (entity) {
          if (latest.current.onOpenEntity) latest.current.onOpenEntity(entity.id, entity.kind, entity.subId);
          else if (entity.kind === "notes") latest.current.onOpenNote?.(entity.id, entity.subId);
          event.preventDefault();
          return true;
        }
        if (/^(?:https?:\/\/|mailto:|tel:)/i.test(href)) {
          window.open(href, "_blank", "noopener,noreferrer");
          event.preventDefault();
          return true;
        }
        return false;
      },
      handleDOMEvents: {
        compositionstart: () => {
          composingRef.current = true;
          if (compositionTimer.current !== null) {
            window.clearTimeout(compositionTimer.current);
            compositionTimer.current = null;
          }
          return false;
        },
        compositionend: view => {
          if (compositionTimer.current !== null) {
            window.clearTimeout(compositionTimer.current);
            compositionTimer.current = null;
          }
          let retries = 0;
          const settle = () => {
            compositionTimer.current = null;
            if (view.isDestroyed) {
              composingRef.current = false;
              return;
            }
            if (view.composing && retries < 20) {
              retries += 1;
              compositionTimer.current = window.setTimeout(settle, 25);
              return;
            }
            composingRef.current = false;
            emitNow(editorRef.current, false);
          };
          compositionTimer.current = window.setTimeout(settle, 25);
          return false;
        },
        copy: (view, event) => {
          if (view.state.selection.empty || !event.clipboardData) return false;
          const sliceContent = view.state.selection.content().content.toJSON() as unknown[] | null;
          const runs = tipTapDocToRuns({ type: "doc", content: [{ type: "paragraph", content: (sliceContent ?? []) as never }] });
          const plain = view.state.doc.textBetween(view.state.selection.from, view.state.selection.to, "\n", "\n");
          event.clipboardData.setData("text/plain", plain);
          event.clipboardData.setData("text/html", richRunsToHtml(runs));
          event.preventDefault();
          return true;
        },
        cut: (view, event) => {
          if (!view.editable || view.composing || view.state.selection.empty || !event.clipboardData) return false;
          const sliceContent = view.state.selection.content().content.toJSON() as unknown[] | null;
          const runs = tipTapDocToRuns({ type: "doc", content: [{ type: "paragraph", content: (sliceContent ?? []) as never }] });
          const plain = view.state.doc.textBetween(view.state.selection.from, view.state.selection.to, "\n", "\n");
          event.clipboardData.setData("text/plain", plain);
          event.clipboardData.setData("text/html", richRunsToHtml(runs));
          event.preventDefault();
          nextUpdateDiscreteRef.current = true;
          view.dispatch(view.state.tr.deleteSelection().scrollIntoView());
          return true;
        },
      },
    },
    onUpdate: ({ editor: instance, transaction }) => {
      if (applyingExternalRef.current || instance.view.composing || composingRef.current) return;
      const isDiscrete = nextUpdateDiscreteRef.current
        || Boolean(transaction.getMeta("uiEvent"))
        || transaction.steps.some(step => {
          const st = step.toJSON().stepType;
          return st === "addMark" || st === "removeMark";
        });
      nextUpdateDiscreteRef.current = false;
      emitNow(instance, !isDiscrete);
      syncSelBar(instance);
    },
    onSelectionUpdate: ({ editor: instance }) => {
      if (!applyingExternalRef.current) syncSelBar(instance);
    },
    onBlur: ({ event }) => {
      const nextTarget = event?.relatedTarget as HTMLElement | null;
      if (nextTarget?.closest(".ax-selection-bar-shell, .ax-color-picker-shell, .ax-editor-inline-math-input, .ax-cell-link-popover")) {
        return;
      }
      flushCell();
      setSelBar(null);
      setLinkPopover(null);
    },
  }, [readOnly]);

  editorRef.current = editor;

  // Position caret precisely at click coordinates or edge on initial activation
  useLayoutEffect(() => {
    if (!editor || editor.isDestroyed || readOnly) return;
    lastEmittedPmDocRef.current ??= editor.state.doc;
    const doc = editor.state.doc;
    const max = Math.max(1, doc.content.size - 1);
    let targetPos = max;
    if (activation.kind === "edge") {
      targetPos = activation.edge === "start" ? 1 : max;
    } else {
      const hit = editor.view.posAtCoords({ left: activation.x, top: activation.y });
      if (hit) targetPos = Math.max(1, Math.min(max, hit.pos));
    }
    try {
      editor.view.dispatch(
        editor.state.tr.setSelection(TextSelection.create(doc, targetPos)).setMeta("addToHistory", false),
      );
    } catch { /* fallback to default focus */ }
    editor.view.focus();
  }, [editor, activation, readOnly]);

  // Reconcile external updates (e.g. Undo / Redo from NoteEditor or BlockPageEditor)
  useLayoutEffect(() => {
    if (!editor || editor.isDestroyed || editor.view.composing || composingRef.current) return;
    const incomingKey = jsonKey(runs);
    if (incomingKey === lastEmittedKeyRef.current) return;
    lastEmittedKeyRef.current = incomingKey;
    const prevFrom = editor.state.selection.from;
    const prevTo = editor.state.selection.to;
    const wasFocused = editor.view.hasFocus();
    applyingExternalRef.current = true;
    try {
      editor.commands.setContent(runsToTipTapDoc(runs), { emitUpdate: false });
      lastEmittedPmDocRef.current = editor.state.doc;
      if (wasFocused) {
        const max = Math.max(1, editor.state.doc.content.size - 1);
        const from = Math.max(1, Math.min(max, prevFrom));
        const to = Math.max(1, Math.min(max, prevTo));
        editor.view.dispatch(
          editor.state.tr.setSelection(TextSelection.create(editor.state.doc, from, to)).setMeta("addToHistory", false),
        );
      }
    } finally {
      applyingExternalRef.current = false;
    }
  }, [editor, runs]);

  useEffect(() => {
    const onPointerDown = (event: PointerEvent) => {
      if (event.button !== 0) return;
      if (event.target instanceof Element && event.target.closest(".ax-selection-bar-shell, .ax-color-picker-shell, .ax-cell-link-popover")) return;
      pointerDownRef.current = true;
    };
    const onPointerUp = () => {
      if (!pointerDownRef.current) return;
      pointerDownRef.current = false;
      const instance = editorRef.current;
      if (instance && !instance.isDestroyed && instance.view.hasFocus() && !instance.state.selection.empty) {
        syncSelBar(instance);
      }
    };
    window.addEventListener("pointerdown", onPointerDown, true);
    window.addEventListener("pointerup", onPointerUp, true);
    return () => {
      window.removeEventListener("pointerdown", onPointerDown, true);
      window.removeEventListener("pointerup", onPointerUp, true);
    };
  }, [syncSelBar]);

  useEffect(() => {
    if (!linkPopover) return;
    linkInputRef.current?.focus();
    linkInputRef.current?.select();
    const onKey = (event: KeyboardEvent) => {
      if (event.key === "Escape" && !isImeEvent(event)) {
        event.preventDefault();
        event.stopPropagation();
        setLinkPopover(null);
        editorRef.current?.view.focus();
      }
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [linkPopover !== null]);

  const applyFormat = (action: InlineFormatAction, range?: { from: number; to: number }) => {
    const instance = editorRef.current;
    if (!instance || instance.isDestroyed || readOnly) return;
    nextUpdateDiscreteRef.current = true;
    const base = range ? instance.chain().focus().setTextSelection(range) : instance.chain().focus();
    if (action === "bold") base.toggleBold().run();
    else if (action === "italic") base.toggleItalic().run();
    else if (action === "underline") base.toggleUnderline().run();
    else if (action === "strike") base.toggleStrike().run();
    else if (action === "inlineCode") base.toggleCode().run();
    else if (action === "clearFormatting") base.unsetAllMarks().run();
    emitNow(instance, false);
    syncSelBar(instance);
  };

  const applyStylePatch = (patch: JsonRecord, range?: { from: number; to: number }, focus = true) => {
    const instance = editorRef.current;
    if (!instance || instance.isDestroyed || readOnly) return;
    nextUpdateDiscreteRef.current = true;
    const current = record(instance.getAttributes("aexusStyle"));
    const nextAttrs = { ...current, ...patch };
    const hasAny = Boolean(
      nextAttrs.textColorHex || nextAttrs.highlight || nextAttrs.highlightHex
      || number(nextAttrs.fontSizeDelta) || nextAttrs.tagName || nextAttrs.mathResult,
    );
    let chain = focus ? instance.chain().focus() : instance.chain();
    if (range) chain = chain.setTextSelection(range);
    if (hasAny) chain.setMark("aexusStyle", nextAttrs).run();
    else chain.unsetMark("aexusStyle").run();
    emitNow(instance, false);
    syncSelBar(instance);
  };

  const copyCellSelection = (cut: boolean) => {
    const instance = editorRef.current;
    if (!instance || instance.isDestroyed || instance.state.selection.empty) return;
    const { from, to } = instance.state.selection;
    const plain = instance.state.doc.textBetween(from, to, "\n", "\n");
    const sliceContent = instance.state.selection.content().content.toJSON() as unknown[] | null;
    const runs = tipTapDocToRuns({ type: "doc", content: [{ type: "paragraph", content: (sliceContent ?? []) as never }] });
    const html = richRunsToHtml(runs);
    const ran = typeof document.execCommand === "function" && document.execCommand(cut ? "cut" : "copy");
    if (!ran) {
      void writeRichCellClipboard(plain, html).catch(() => undefined);
      if (cut && !readOnly) {
        nextUpdateDiscreteRef.current = true;
        instance.chain().focus().deleteRange({ from, to }).run();
        emitNow(instance, false);
        setSelBar(null);
      }
    } else if (cut) {
      setSelBar(null);
    }
  };

  return (
    <div className="ax-rich-cell-active">
      <EditorContent editor={editor} />
      {selBar && editor && !editor.isDestroyed && !readOnly && !linkPopover && (
        <SelectionFormatBar
          rect={selBar.rect}
          boundsElement={boundsElement}
          activeFormats={selBar.formats}
          activeTextColor={selBar.textColor}
          activeHighlightColor={selBar.highlightColor}
          onFormat={action => applyFormat(action, { from: selBar.from, to: selBar.to })}
          onTextColor={hex => applyStylePatch({ textColorHex: hex }, { from: selBar.from, to: selBar.to })}
          onHighlightColor={hex => applyStylePatch(resolveNoteHighlightPatch(hex), { from: selBar.from, to: selBar.to })}
          onOpenCustomColor={(kind, origin) => {
            setColorPicker({
              kind,
              origin,
              initialHex: kind === "textColor" ? selBar.textColor : selBar.highlightColor,
              from: selBar.from,
              to: selBar.to,
            });
          }}
          onLink={() => {
            const existing = inlineLinkHref(editor.getAttributes("aexusLink").target) ?? "";
            setLinkPopover({
              left: Math.max(8, Math.min(window.innerWidth - 280, Math.round(selBar.rect.left))),
              top: Math.max(8, Math.min(window.innerHeight - 96, Math.round(selBar.rect.bottom + 6))),
              from: selBar.from,
              to: selBar.to,
              draft: existing,
              error: "",
            });
          }}
          onCopy={() => copyCellSelection(false)}
          onCut={() => copyCellSelection(true)}
          onClose={() => setSelBar(null)}
        />
      )}
      {linkPopover && editor && !editor.isDestroyed && !readOnly && createPortal(
        <form
          className="ax-cell-link-popover ax-editor-floating"
          style={{ position: "fixed", left: linkPopover.left, top: linkPopover.top, width: 268 }}
          onMouseDown={e => e.stopPropagation()}
          onSubmit={event => {
            event.preventDefault();
            const raw = linkPopover.draft.trim();
            if (!raw) {
              nextUpdateDiscreteRef.current = true;
              editor.chain().focus().setTextSelection({ from: linkPopover.from, to: linkPopover.to }).unsetMark("aexusLink").run();
              emitNow(editor, false);
              setLinkPopover(null);
              return;
            }
            const candidate = /^[a-z][a-z0-9+.-]*:/i.test(raw) ? raw : `https://${raw}`;
            const href = safeURL(candidate);
            if (!href) {
              setLinkPopover(prev => prev ? { ...prev, error: t("请输入有效链接", "Enter a valid URL") } : null);
              return;
            }
            nextUpdateDiscreteRef.current = true;
            editor.chain().focus().setTextSelection({ from: linkPopover.from, to: linkPopover.to })
              .setMark("aexusLink", { target: { url: { _0: href } } }).run();
            emitNow(editor, false);
            setLinkPopover(null);
          }}
        >
          <input
            ref={linkInputRef}
            value={linkPopover.draft}
            placeholder="https://example.com"
            aria-label={t("链接地址", "Link URL")}
            onChange={e => setLinkPopover(prev => prev ? { ...prev, draft: e.target.value, error: "" } : null)}
            onKeyDown={e => { if (isImeEvent(e) && e.key === "Enter") e.preventDefault(); }}
          />
          {linkPopover.error && <p className="ax-inline-error" role="alert">{linkPopover.error}</p>}
          <div className="ax-cell-link-actions">
            <button type="button" onClick={() => { setLinkPopover(null); editor.view.focus(); }}>{t("取消", "Cancel")}</button>
            <button type="submit" className="is-primary">{t("应用", "Apply")}</button>
          </div>
        </form>,
        document.body,
      )}
      {colorPicker && editor && !editor.isDestroyed && !readOnly && (
        <UniversalColorPicker
          anchor={colorPicker.origin}
          initialHex={colorPicker.initialHex}
          kind={colorPicker.kind}
          title={colorPicker.kind === "textColor" ? t("自定义文字颜色", "Custom Text Color") : t("自定义高亮颜色", "Custom Highlight Color")}
          onChange={hex => {
            const max = Math.max(1, editor.state.doc.content.size - 1);
            const range = { from: Math.min(colorPicker.from, max), to: Math.min(colorPicker.to, max) };
            if (colorPicker.kind === "textColor") applyStylePatch({ textColorHex: hex }, range, false);
            else applyStylePatch(resolveNoteHighlightPatch(hex), range, false);
          }}
          onCommit={hex => {
            recordColorUsage(colorPicker.kind, hex);
            const max = Math.max(1, editor.state.doc.content.size - 1);
            const range = { from: Math.min(colorPicker.from, max), to: Math.min(colorPicker.to, max) };
            if (colorPicker.kind === "textColor") applyStylePatch({ textColorHex: hex }, range, true);
            else applyStylePatch(resolveNoteHighlightPatch(hex), range, true);
          }}
          onReset={() => {
            const max = Math.max(1, editor.state.doc.content.size - 1);
            const range = { from: Math.min(colorPicker.from, max), to: Math.min(colorPicker.to, max) };
            if (colorPicker.kind === "textColor") applyStylePatch({ textColorHex: null }, range, true);
            else applyStylePatch({ highlight: null, highlightHex: null }, range, true);
          }}
          onClose={() => setColorPicker(null)}
        />
      )}
    </div>
  );
}

export interface RichTableChange {
  rows: string[][];
  richRows: TableCellRuns[][];
  hasHeaderRow?: boolean;
  columnWidths?: number[];
  rowHeights?: number[];
}

export interface RichTableEditorProps {
  rows: unknown;
  richRows?: unknown;
  hasHeaderRow: boolean;
  columnWidths?: readonly unknown[];
  rowHeights?: readonly unknown[];
  readOnly: boolean;
  variant?: "note" | "page";
  notes?: readonly NoteReference[];
  beforeFlush?: Set<() => void>;
  onOpenNote?: (id: string, subId?: string) => void;
  onOpenEntity?: OpenEntity;
  onChange: (next: RichTableChange, streaming?: boolean) => void;
}

const MIN_COL_WIDTH = 64;
const MAX_COL_WIDTH = 960;
const MIN_ROW_HEIGHT = 36;
const MAX_ROW_HEIGHT = 720;

function sanitizeWidths(values: readonly unknown[] | undefined, count: number): number[] {
  if (!Array.isArray(values) || values.length === 0) return [];
  const parsed = values.map(v => Math.round(number(v)));
  if (!parsed.some(v => v >= MIN_COL_WIDTH)) return [];
  return Array.from({ length: count }, (_, idx) => {
    const w = parsed[idx] ?? 0;
    return w >= MIN_COL_WIDTH ? Math.min(MAX_COL_WIDTH, w) : 160;
  });
}

function sanitizeHeights(values: readonly unknown[] | undefined, count: number): number[] {
  if (!Array.isArray(values) || values.length === 0) return [];
  const parsed = values.map(v => Math.round(number(v)));
  if (!parsed.some(v => v >= MIN_ROW_HEIGHT)) return [];
  return Array.from({ length: count }, (_, idx) => {
    const h = parsed[idx] ?? 0;
    return h >= MIN_ROW_HEIGHT ? Math.min(MAX_ROW_HEIGHT, h) : 0;
  });
}

/**
 * Unified rich-text table editor shared by Note `TableBlock` and BlockPage `SimpleTable`.
 * Inactive cells render fast pure-DOM `<RichRunsView>`; clicking or navigating into a cell
 * mounts a single live TipTap `<RichCellEditor>` with full inline marks, KaTeX, links,
 * multiline `Enter` & `Shift/⌘/Ctrl/Option+Enter` breaks, interactive column-width &
 * row-height drag resizing, context menu, buffered IME, and unified host Undo/Redo.
 */
export function RichTableEditor({
  rows: rawRows,
  richRows: rawRichRows,
  hasHeaderRow,
  columnWidths,
  rowHeights,
  readOnly,
  variant = "note",
  notes,
  beforeFlush,
  onOpenNote,
  onOpenEntity,
  onChange,
}: RichTableEditorProps) {
  const t = useLanguage();
  const rootRef = useRef<HTMLDivElement>(null);
  const tableRef = useRef<HTMLTableElement>(null);
  const suppressNextFocusRef = useRef<string | null>(null);
  const activeFlushRef = useRef<(() => void) | null>(null);
  const discardOnUnmountRef = useRef(false);
  const [active, setActive] = useState<CellActivation | null>(null);
  const [cellMenu, setCellMenu] = useState<{ row: number; col: number; x: number; y: number } | null>(null);
  const [dragColWidths, setDragColWidths] = useState<number[] | null>(null);
  const [dragRowHeights, setDragRowHeights] = useState<number[] | null>(null);
  const [resizingCol, setResizingCol] = useState<number | null>(null);
  const [resizingRow, setResizingRow] = useState<number | null>(null);
  const [hoveredCol, setHoveredCol] = useState<number | null>(null);
  const [hoveredRow, setHoveredRow] = useState<number | null>(null);

  const normalized = useMemo(
    () => normalizeTableData(rawRows, rawRichRows, notes),
    [rawRows, rawRichRows, notes],
  );
  const normalizedRef = useRef(normalized);
  normalizedRef.current = normalized;

  const storedColWidths = useMemo(
    () => sanitizeWidths(columnWidths, normalized.columns),
    [columnWidths, normalized.columns],
  );
  const storedRowHeights = useMemo(
    () => sanitizeHeights(rowHeights, normalized.rows.length),
    [rowHeights, normalized.rows.length],
  );
  const effectiveColWidths = dragColWidths ?? storedColWidths;
  const effectiveRowHeights = dragRowHeights ?? storedRowHeights;
  const hasCustomColWidths = effectiveColWidths.length === normalized.columns && effectiveColWidths.some(w => w >= MIN_COL_WIDTH);
  const totalTableWidth = hasCustomColWidths ? effectiveColWidths.reduce((sum, w) => sum + w, 0) : undefined;
  const hasCustomRowHeights = effectiveRowHeights.some(h => h >= MIN_ROW_HEIGHT);

  useEffect(() => {
    if (readOnly && active) setActive(null);
    if (readOnly && cellMenu) setCellMenu(null);
  }, [readOnly, active, cellMenu]);

  // Keep active coordinates clamped if rows/cols shrink externally (e.g. Undo)
  useEffect(() => {
    if (!active) return;
    if (active.row >= normalized.rows.length || active.col >= normalized.columns) {
      setActive(null);
    }
  }, [active, normalized.rows.length, normalized.columns]);

  const handleCellCommit = useCallback(
    (row: number, col: number, runs: TableCellRuns, streaming: boolean) => {
      if (readOnly) return;
      const cur = normalizedRef.current;
      if (row < 0 || row >= cur.rows.length || col < 0 || col >= cur.columns) return;
      const next = setTableCell(cur, row, col, runs);
      normalizedRef.current = { ...cur, rows: next.rows, richRows: next.richRows, hasRichRows: true };
      onChange(next, streaming);
    },
    [onChange, readOnly],
  );

  const handleInsertRow = (rowIndex: number, focusCol?: number) => {
    if (readOnly) return;
    activeFlushRef.current?.();
    const cur = normalizedRef.current;
    const idx = Math.max(0, Math.min(cur.rows.length, rowIndex));
    const next = insertTableRowAt(cur, idx);
    const nextHeights = storedRowHeights.length
      ? [...storedRowHeights.slice(0, idx), 0, ...storedRowHeights.slice(idx)]
      : undefined;
    onChange({ ...next, ...(nextHeights ? { rowHeights: nextHeights } : {}) }, false);
    if (focusCol !== undefined) {
      setActive({ row: idx, col: Math.min(focusCol, cur.columns - 1), kind: "edge", edge: "start" });
    }
  };

  const handleAddRow = (focusCol?: number) => {
    handleInsertRow(normalizedRef.current.rows.length, focusCol);
  };

  const handleRemoveRow = (rowIndex: number) => {
    if (readOnly) return;
    const cur = normalizedRef.current;
    if (rowIndex < 0 || rowIndex >= cur.rows.length || cur.rows.length <= 1) return;
    if (active && active.row === rowIndex) {
      discardOnUnmountRef.current = true;
    } else if (active) {
      activeFlushRef.current?.();
      discardOnUnmountRef.current = true;
    }
    const next = removeTableRow(cur, rowIndex);
    if (!next) {
      discardOnUnmountRef.current = false;
      return;
    }
    setActive(null);
    const nextHeights = storedRowHeights.length
      ? storedRowHeights.filter((_, idx) => idx !== rowIndex)
      : undefined;
    onChange({ ...next, ...(nextHeights ? { rowHeights: nextHeights } : {}) }, false);
  };

  const handleInsertColumn = (colIndex: number) => {
    if (readOnly) return;
    activeFlushRef.current?.();
    const cur = normalizedRef.current;
    const idx = Math.max(0, Math.min(cur.columns, colIndex));
    const next = insertTableColumnAt(cur, idx);
    const nextWidths = storedColWidths.length
      ? [...storedColWidths.slice(0, idx), 160, ...storedColWidths.slice(idx)]
      : undefined;
    onChange({ ...next, ...(nextWidths ? { columnWidths: nextWidths } : {}) }, false);
    setActive({ row: active?.row ?? 0, col: idx, kind: "edge", edge: "start" });
  };

  const handleAddColumn = () => {
    handleInsertColumn(normalizedRef.current.columns);
  };

  const handleRemoveColumn = (colIndex: number) => {
    if (readOnly) return;
    const cur = normalizedRef.current;
    if (colIndex < 0 || colIndex >= cur.columns || cur.columns <= 1) return;
    if (active && active.col === colIndex) {
      discardOnUnmountRef.current = true;
    } else if (active) {
      activeFlushRef.current?.();
      discardOnUnmountRef.current = true;
    }
    const next = removeTableColumn(cur, colIndex);
    if (!next) {
      discardOnUnmountRef.current = false;
      return;
    }
    setActive(null);
    const nextWidths = storedColWidths.length
      ? storedColWidths.filter((_, idx) => idx !== colIndex)
      : undefined;
    onChange({ ...next, ...(nextWidths ? { columnWidths: nextWidths } : {}) }, false);
  };

  const measureCurrentColWidths = (): number[] => {
    const cur = normalizedRef.current;
    const firstRow = tableRef.current?.querySelector("tbody > tr");
    if (firstRow) {
      const cells = Array.from(firstRow.querySelectorAll<HTMLTableCellElement>(":scope > td"));
      if (cells.length === cur.columns) {
        return cells.map(cell => Math.max(MIN_COL_WIDTH, Math.round(cell.getBoundingClientRect().width)));
      }
    }
    if (storedColWidths.length === cur.columns) return storedColWidths.slice();
    return Array.from({ length: cur.columns }, () => 180);
  };

  const measureCurrentRowHeights = (): number[] => {
    const cur = normalizedRef.current;
    const trs = tableRef.current ? Array.from(tableRef.current.querySelectorAll<HTMLTableRowElement>("tbody > tr")) : [];
    return Array.from({ length: cur.rows.length }, (_, idx) => {
      const existing = storedRowHeights[idx] ?? 0;
      if (existing >= MIN_ROW_HEIGHT) return existing;
      const measured = trs[idx]?.getBoundingClientRect().height ?? 0;
      return Math.max(MIN_ROW_HEIGHT, Math.round(measured));
    });
  };

  const startColumnResize = (colIndex: number, event: ReactPointerEvent<HTMLDivElement>) => {
    if (readOnly || event.button !== 0) return;
    event.preventDefault();
    event.stopPropagation();
    const startX = event.clientX;
    const baseWidths = measureCurrentColWidths();
    const startWidth = baseWidths[colIndex] ?? 180;
    let latestWidths = baseWidths.slice();
    setResizingCol(colIndex);
    setDragColWidths(latestWidths);
    const onMove = (moveEvent: PointerEvent) => {
      const nextWidth = Math.max(MIN_COL_WIDTH, Math.min(MAX_COL_WIDTH, Math.round(startWidth + (moveEvent.clientX - startX))));
      latestWidths = baseWidths.slice();
      latestWidths[colIndex] = nextWidth;
      setDragColWidths(latestWidths);
    };
    const onEnd = () => {
      window.removeEventListener("pointermove", onMove, true);
      window.removeEventListener("pointerup", onEnd, true);
      window.removeEventListener("pointercancel", onEnd, true);
      setResizingCol(null);
      setDragColWidths(null);
      const cur = normalizedRef.current;
      onChange({ rows: cur.rows, richRows: cur.richRows, columnWidths: latestWidths }, false);
    };
    window.addEventListener("pointermove", onMove, true);
    window.addEventListener("pointerup", onEnd, true);
    window.addEventListener("pointercancel", onEnd, true);
  };

  const startRowResize = (rowIndex: number, event: ReactPointerEvent<HTMLDivElement>) => {
    if (readOnly || event.button !== 0) return;
    event.preventDefault();
    event.stopPropagation();
    const startY = event.clientY;
    const baseHeights = Array.from({ length: normalizedRef.current.rows.length }, (_, idx) => storedRowHeights[idx] ?? 0);
    const measured = measureCurrentRowHeights();
    const startHeight = measured[rowIndex] ?? MIN_ROW_HEIGHT;
    let latestHeights = baseHeights.slice();
    latestHeights[rowIndex] = startHeight;
    setResizingRow(rowIndex);
    setDragRowHeights(latestHeights);
    const onMove = (moveEvent: PointerEvent) => {
      const nextHeight = Math.max(MIN_ROW_HEIGHT, Math.min(MAX_ROW_HEIGHT, Math.round(startHeight + (moveEvent.clientY - startY))));
      latestHeights = baseHeights.slice();
      latestHeights[rowIndex] = nextHeight;
      setDragRowHeights(latestHeights);
    };
    const onEnd = () => {
      window.removeEventListener("pointermove", onMove, true);
      window.removeEventListener("pointerup", onEnd, true);
      window.removeEventListener("pointercancel", onEnd, true);
      setResizingRow(null);
      setDragRowHeights(null);
      const cur = normalizedRef.current;
      onChange({ rows: cur.rows, richRows: cur.richRows, rowHeights: latestHeights }, false);
    };
    window.addEventListener("pointermove", onMove, true);
    window.addEventListener("pointerup", onEnd, true);
    window.addEventListener("pointercancel", onEnd, true);
  };

  const startCornerResize = (event: ReactPointerEvent<HTMLDivElement>) => {
    if (readOnly || event.button !== 0) return;
    event.preventDefault();
    event.stopPropagation();
    const cur = normalizedRef.current;
    const lastCol = cur.columns - 1;
    const lastRow = cur.rows.length - 1;
    const startX = event.clientX;
    const startY = event.clientY;
    const baseWidths = measureCurrentColWidths();
    const startWidth = baseWidths[lastCol] ?? 180;
    const baseHeights = Array.from({ length: cur.rows.length }, (_, idx) => storedRowHeights[idx] ?? 0);
    const measuredHeights = measureCurrentRowHeights();
    const startHeight = measuredHeights[lastRow] ?? MIN_ROW_HEIGHT;
    let latestWidths = baseWidths.slice();
    let latestHeights = baseHeights.slice();
    latestHeights[lastRow] = startHeight;
    setResizingCol(lastCol);
    setResizingRow(lastRow);
    setDragColWidths(latestWidths);
    setDragRowHeights(latestHeights);
    const onMove = (moveEvent: PointerEvent) => {
      const nextWidth = Math.max(MIN_COL_WIDTH, Math.min(MAX_COL_WIDTH, Math.round(startWidth + (moveEvent.clientX - startX))));
      const nextHeight = Math.max(MIN_ROW_HEIGHT, Math.min(MAX_ROW_HEIGHT, Math.round(startHeight + (moveEvent.clientY - startY))));
      latestWidths = baseWidths.slice();
      latestWidths[lastCol] = nextWidth;
      latestHeights = baseHeights.slice();
      latestHeights[lastRow] = nextHeight;
      setDragColWidths(latestWidths);
      setDragRowHeights(latestHeights);
    };
    const onEnd = () => {
      window.removeEventListener("pointermove", onMove, true);
      window.removeEventListener("pointerup", onEnd, true);
      window.removeEventListener("pointercancel", onEnd, true);
      setResizingCol(null);
      setResizingRow(null);
      setDragColWidths(null);
      setDragRowHeights(null);
      const live = normalizedRef.current;
      onChange({ rows: live.rows, richRows: live.richRows, columnWidths: latestWidths, rowHeights: latestHeights }, false);
    };
    window.addEventListener("pointermove", onMove, true);
    window.addEventListener("pointerup", onEnd, true);
    window.addEventListener("pointercancel", onEnd, true);
  };

  const resetColumnWidths = () => {
    if (readOnly) return;
    const cur = normalizedRef.current;
    onChange({ rows: cur.rows, richRows: cur.richRows, columnWidths: [] }, false);
  };

  const resetRowHeight = (rowIndex?: number) => {
    if (readOnly) return;
    const cur = normalizedRef.current;
    if (rowIndex === undefined) {
      onChange({ rows: cur.rows, richRows: cur.richRows, rowHeights: [] }, false);
      return;
    }
    const nextHeights = storedRowHeights.map((h, idx) => (idx === rowIndex ? 0 : h));
    onChange({ rows: cur.rows, richRows: cur.richRows, rowHeights: nextHeights.some(h => h >= MIN_ROW_HEIGHT) ? nextHeights : [] }, false);
  };

  const handleNavigate = (fromRow: number, fromCol: number, direction: "next" | "prev") => {
    const cur = normalizedRef.current;
    const totalCols = cur.columns;
    const totalRows = cur.rows.length;
    const flat = fromRow * totalCols + fromCol + (direction === "prev" ? -1 : 1);
    if (flat < 0) return;
    if (flat >= totalRows * totalCols) {
      if (direction === "next") handleAddRow(0);
      return;
    }
    setActive({
      row: Math.floor(flat / totalCols),
      col: flat % totalCols,
      kind: "edge",
      edge: direction === "prev" ? "end" : "start",
    });
  };

  const handleExit = (row: number, col: number) => {
    const cellKey = `${row}:${col}`;
    suppressNextFocusRef.current = cellKey;
    setActive(null);
    requestAnimationFrame(() => {
      rootRef.current?.querySelector<HTMLElement>(`[data-cell="${cellKey}"]`)?.focus({ preventScroll: true });
    });
  };

  // Deactivate cell on outside pointerdown (ignoring portaled selection toolbar / math / color picker / link popover / cell menu)
  useEffect(() => {
    if (!active) return;
    const onPointerDown = (event: PointerEvent) => {
      const target = event.target as HTMLElement | null;
      if (!target) return;
      if (rootRef.current?.contains(target)) return;
      if (target.closest(".ax-selection-bar-shell, .ax-color-picker-shell, .ax-editor-inline-math-input, .ax-cell-link-popover, .ax-sidebar-menu")) return;
      setActive(null);
    };
    window.addEventListener("pointerdown", onPointerDown, true);
    return () => window.removeEventListener("pointerdown", onPointerDown, true);
  }, [active]);

  const boundsEl = rootRef.current?.closest<HTMLElement>(".ax-note-editor, .ax-workspace") ?? null;
  const isNote = variant === "note";
  const isResizing = resizingCol !== null || resizingRow !== null;
  const targetRowIdx = active?.row ?? normalized.rows.length - 1;
  const targetColIdx = active?.col ?? normalized.columns - 1;

  const cellMenuItems: SidebarMenuItem[] = cellMenu ? [
    { label: t("在上方插入行", "Insert Row Above"), icon: <ArrowUp size={13} />, onSelect: () => handleInsertRow(cellMenu.row, cellMenu.col) },
    { label: t("在下方插入行", "Insert Row Below"), icon: <ArrowDown size={13} />, onSelect: () => handleInsertRow(cellMenu.row + 1, cellMenu.col) },
    { label: t("在左侧插入列", "Insert Column Left"), icon: <ArrowLeft size={13} />, onSelect: () => handleInsertColumn(cellMenu.col) },
    { label: t("在右侧插入列", "Insert Column Right"), icon: <ArrowRight size={13} />, onSelect: () => handleInsertColumn(cellMenu.col + 1) },
    { type: "separator" },
    { label: t("删除当前行", "Delete Row"), icon: <Trash2 size={13} />, destructive: true, disabled: normalized.rows.length <= 1, onSelect: () => handleRemoveRow(cellMenu.row) },
    { label: t("删除当前列", "Delete Column"), icon: <Trash2 size={13} />, destructive: true, disabled: normalized.columns <= 1, onSelect: () => handleRemoveColumn(cellMenu.col) },
    ...(hasCustomColWidths || hasCustomRowHeights ? [
      { type: "separator" as const },
      ...(hasCustomColWidths ? [{ label: t("重置列宽", "Reset Column Widths"), icon: <RotateCcw size={13} />, onSelect: resetColumnWidths }] : []),
      ...(hasCustomRowHeights ? [{ label: t("重置行高", "Reset Row Heights"), icon: <RotateCcw size={13} />, onSelect: () => resetRowHeight() }] : []),
    ] : []),
  ] : [];

  return (
    <div
      className={
        (isNote ? "ax-editor-table-block ax-rich-table" : "ax-simple-table ax-rich-table")
        + (isResizing ? " is-resizing" : "")
      }
      ref={rootRef}
    >
      {!readOnly && (
        <div className={isNote ? "ax-editor-block-tools" : "ax-simple-table-tools"}>
          {isNote ? (
            <>
              <button type="button" onClick={() => handleAddRow(0)}><Rows3 size={13} />{t("添加行", "Add Row")}</button>
              <button type="button" onClick={handleAddColumn}><Columns3 size={13} />{t("添加列", "Add Column")}</button>
              <button
                type="button"
                aria-pressed={hasHeaderRow}
                onClick={() => onChange({ rows: normalized.rows, richRows: normalized.richRows, hasHeaderRow: !hasHeaderRow }, false)}
              >
                <Table2 size={13} />{t("表头", "Header")}
              </button>
              <button
                type="button"
                className="is-danger"
                disabled={normalized.rows.length <= 1}
                aria-label={t(`删除第 ${targetRowIdx + 1} 行`, `Delete Row ${targetRowIdx + 1}`)}
                title={t(`删除第 ${targetRowIdx + 1} 行`, `Delete Row ${targetRowIdx + 1}`)}
                onMouseDown={e => e.preventDefault()}
                onClick={() => handleRemoveRow(targetRowIdx)}
              >
                <Minus size={12} />{t("删行", "Del Row")}
              </button>
              <button
                type="button"
                className="is-danger"
                disabled={normalized.columns <= 1}
                aria-label={t(`删除第 ${targetColIdx + 1} 列`, `Delete Column ${targetColIdx + 1}`)}
                title={t(`删除第 ${targetColIdx + 1} 列`, `Delete Column ${targetColIdx + 1}`)}
                onMouseDown={e => e.preventDefault()}
                onClick={() => handleRemoveColumn(targetColIdx)}
              >
                <Minus size={12} />{t("删列", "Del Col")}
              </button>
            </>
          ) : (
            <>
              <label className="ax-check-line">
                <input
                  type="checkbox"
                  checked={hasHeaderRow}
                  onChange={event => onChange({ rows: normalized.rows, richRows: normalized.richRows, hasHeaderRow: event.target.checked }, false)}
                />
                {t("标题行", "Header row")}
              </label>
              <button type="button" onClick={() => handleAddRow(0)}><Plus size={12} />{t("行", "Row")}</button>
              <button type="button" onClick={handleAddColumn}><Plus size={12} />{t("列", "Column")}</button>
              <button
                type="button"
                disabled={normalized.rows.length <= 1}
                aria-label={t(`删除第 ${targetRowIdx + 1} 行`, `Delete Row ${targetRowIdx + 1}`)}
                onMouseDown={e => e.preventDefault()}
                onClick={() => handleRemoveRow(targetRowIdx)}
              >
                <Minus size={11} />{t("删行", "Row")}
              </button>
              <button
                type="button"
                disabled={normalized.columns <= 1}
                aria-label={t(`删除第 ${targetColIdx + 1} 列`, `Delete Column ${targetColIdx + 1}`)}
                onMouseDown={e => e.preventDefault()}
                onClick={() => handleRemoveColumn(targetColIdx)}
              >
                <Minus size={11} />{t("删列", "Col")}
              </button>
            </>
          )}
        </div>
      )}
      <div className={isNote ? "ax-editor-table-scroll" : "ax-simple-table-scroll"}>
        <table
          ref={tableRef}
          style={totalTableWidth !== undefined ? { width: `${totalTableWidth}px`, minWidth: `${totalTableWidth}px` } : undefined}
        >
          <colgroup>
            {Array.from({ length: normalized.columns }, (_, index) => {
              const width = hasCustomColWidths ? effectiveColWidths[index] : 0;
              return <col key={index} style={width > 0 ? { width: `${Math.max(MIN_COL_WIDTH, width)}px` } : undefined} />;
            })}
          </colgroup>
          <tbody>
            {normalized.rows.map((_row, rowIndex) => {
              const isHeader = rowIndex === 0 && hasHeaderRow;
              const rowH = effectiveRowHeights[rowIndex] ?? 0;
              const isRowResizing = resizingRow === rowIndex || (resizingRow === null && hoveredRow === rowIndex);
              return (
                <tr
                  key={rowIndex}
                  className={
                    (isHeader ? (isNote ? "is-header" : "is-heading is-header") : "")
                    + (isRowResizing ? " is-resizing-row" : "")
                  }
                  style={rowH >= MIN_ROW_HEIGHT ? { height: `${rowH}px` } : undefined}
                >
                  {Array.from({ length: normalized.columns }, (_, colIndex) => {
                    const isActive = !readOnly && active?.row === rowIndex && active?.col === colIndex;
                    const isColResizing = resizingCol === colIndex || (resizingCol === null && hoveredCol === colIndex);
                    const cellRuns = normalized.richRows[rowIndex]?.[colIndex] ?? [];
                    const cellLabel = t(
                      `第 ${rowIndex + 1} 行，第 ${colIndex + 1} 列`,
                      `Row ${rowIndex + 1}, Column ${colIndex + 1}`,
                    );
                    const isBottomRight = rowIndex === normalized.rows.length - 1 && colIndex === normalized.columns - 1;
                    return (
                      <td
                        key={colIndex}
                        className={
                          "ax-rich-table-cell"
                          + (isActive ? " is-active" : "")
                          + (isColResizing ? " is-resizing-col" : "")
                        }
                        style={rowH >= MIN_ROW_HEIGHT ? { height: `${rowH}px` } : undefined}
                        onMouseDown={event => {
                          if (readOnly || isActive || event.button !== 0) return;
                          if ((event.target as HTMLElement | null)?.closest("button, a, .ax-table-col-resizer, .ax-table-row-resizer, .ax-table-corner-resizer")) return;
                          event.preventDefault();
                          setActive({ row: rowIndex, col: colIndex, kind: "click", x: event.clientX, y: event.clientY });
                        }}
                        onContextMenu={event => {
                          if (readOnly) return;
                          event.preventDefault();
                          event.stopPropagation();
                          setCellMenu({ row: rowIndex, col: colIndex, x: event.clientX, y: event.clientY });
                        }}
                      >
                        {isActive ? (
                          <RichCellEditor
                            key={`${rowIndex}:${colIndex}`}
                            runs={cellRuns}
                            ariaLabel={cellLabel}
                            activation={active}
                            readOnly={readOnly}
                            notes={notes}
                            beforeFlush={beforeFlush}
                            flushHandleRef={activeFlushRef}
                            discardOnUnmountRef={discardOnUnmountRef}
                            boundsElement={boundsEl}
                            onCommit={(nextRuns, streaming) => handleCellCommit(rowIndex, colIndex, nextRuns, streaming)}
                            onNavigate={dir => handleNavigate(rowIndex, colIndex, dir)}
                            onExit={() => handleExit(rowIndex, colIndex)}
                            onOpenNote={onOpenNote}
                            onOpenEntity={onOpenEntity}
                          />
                        ) : (
                          <div
                            className="ax-rich-table-cell-view"
                            data-cell={`${rowIndex}:${colIndex}`}
                            role="textbox"
                            aria-label={cellLabel}
                            aria-readonly={readOnly || undefined}
                            tabIndex={readOnly ? undefined : 0}
                            style={rowH >= MIN_ROW_HEIGHT ? { minHeight: `${rowH}px` } : undefined}
                            onFocus={() => {
                              const cellKey = `${rowIndex}:${colIndex}`;
                              if (suppressNextFocusRef.current === cellKey) {
                                suppressNextFocusRef.current = null;
                                return;
                              }
                              if (!readOnly && (!active || active.row !== rowIndex || active.col !== colIndex)) {
                                setActive({ row: rowIndex, col: colIndex, kind: "edge", edge: "end" });
                              }
                            }}
                            onKeyDown={event => {
                              if (readOnly || isImeEvent(event)) return;
                              if (event.key === "Enter" || event.key === "F2") {
                                event.preventDefault();
                                setActive({ row: rowIndex, col: colIndex, kind: "edge", edge: "end" });
                              }
                            }}
                          >
                            <RichRunsView runs={cellRuns} onOpenNote={onOpenNote} onOpenEntity={onOpenEntity} />
                          </div>
                        )}
                        {!readOnly && (
                          <div
                            className="ax-table-col-resizer"
                            role="separator"
                            aria-orientation="vertical"
                            aria-label={t(`拖动调整第 ${colIndex + 1} 列宽度`, `Resize Column ${colIndex + 1} Width`)}
                            title={t("拖动调整列宽（双击重置）", "Drag to resize column width (double-click to reset)")}
                            onMouseEnter={() => setHoveredCol(colIndex)}
                            onMouseLeave={() => setHoveredCol(prev => (prev === colIndex ? null : prev))}
                            onPointerDown={e => startColumnResize(colIndex, e)}
                            onDoubleClick={e => { e.preventDefault(); e.stopPropagation(); resetColumnWidths(); }}
                          />
                        )}
                        {!readOnly && (
                          <div
                            className="ax-table-row-resizer"
                            role="separator"
                            aria-orientation="horizontal"
                            aria-label={t(`拖动调整第 ${rowIndex + 1} 行高度`, `Resize Row ${rowIndex + 1} Height`)}
                            title={t("拖动调整行高（双击重置）", "Drag to resize row height (double-click to reset)")}
                            onMouseEnter={() => setHoveredRow(rowIndex)}
                            onMouseLeave={() => setHoveredRow(prev => (prev === rowIndex ? null : prev))}
                            onPointerDown={e => startRowResize(rowIndex, e)}
                            onDoubleClick={e => { e.preventDefault(); e.stopPropagation(); resetRowHeight(rowIndex); }}
                          />
                        )}
                        {!readOnly && isBottomRight && (
                          <div
                            className="ax-table-corner-resizer"
                            aria-label={t("拖动同时调整表格宽度和高度", "Drag to resize table width and height")}
                            title={t("拖动调整宽度与高度", "Drag to resize width & height")}
                            onPointerDown={startCornerResize}
                            onDoubleClick={e => {
                              e.preventDefault();
                              e.stopPropagation();
                              const cur = normalizedRef.current;
                              onChange({ rows: cur.rows, richRows: cur.richRows, columnWidths: [], rowHeights: [] }, false);
                            }}
                          />
                        )}
                      </td>
                    );
                  })}
                </tr>
              );
            })}
          </tbody>
        </table>
        {!normalized.rows.length && (
          <button
            type="button"
            className="ax-editor-add-row"
            disabled={readOnly}
            onClick={() => handleAddRow(0)}
          >
            {t("添加第一行", "Add First Row")}
          </button>
        )}
      </div>
      {cellMenu && !readOnly && (
        <SidebarMenu
          anchor={{ left: cellMenu.x, top: cellMenu.y, bottom: cellMenu.y }}
          items={cellMenuItems}
          onClose={() => setCellMenu(null)}
          width={186}
        />
      )}
    </div>
  );
}
