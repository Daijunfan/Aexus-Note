import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { NodeViewWrapper } from "@tiptap/react";
import type { NodeViewProps } from "@tiptap/core";
import katex from "katex";
import { text } from "./model";
import { useLanguage } from "../common/useLanguage";
import "katex/dist/katex.min.css";

export function MathPreview({ expression, display = false }: { expression: string; display?: boolean }) {
  const result = useMemo(() => {
    try {
      return { html: katex.renderToString(expression, { displayMode: display, throwOnError: true, trust: false, strict: "ignore", maxExpand: 1000 }), error: "" };
    } catch (failure) {
      const msg = failure instanceof Error ? failure.message.replace(/^KaTeX parse error:\s*/i, "") : String(failure);
      return { html: null, error: msg };
    }
  }, [expression, display]);
  return result.html === null
    ? <span className="ax-editor-math-error" title={result.error}>{expression}{result.error ? <small className="ax-editor-math-error-msg"> ({result.error})</small> : null}</span>
    : <span className="ax-editor-math-preview" aria-label={expression} dangerouslySetInnerHTML={{ __html: result.html }} />;
}

interface PopoverCoords { left: number; top: number; width: number }

function computeMathPopoverCoords(anchor: HTMLElement, popW = 220, popH = 44): PopoverCoords {
  const rect = anchor.getBoundingClientRect();
  const pane = anchor.closest<HTMLElement>(".pad-note-pane, .map-note-pane, .ax-note-editor");
  const bounds = pane ? pane.getBoundingClientRect() : null;
  const edge = 8;
  const minLeft = Math.max(edge, (bounds?.left ?? 0) + edge);
  const maxRight = Math.min(window.innerWidth - edge, (bounds?.right ?? window.innerWidth) - edge);
  const availableW = Math.max(120, maxRight - minLeft);
  const desiredW = Math.min(Math.max(200, popW), Math.min(340, availableW));
  const left = Math.round(Math.max(minLeft, Math.min(rect.left, maxRight - desiredW)));
  const belowTop = rect.bottom + 4;
  const aboveTop = rect.top - popH - 4;
  const top = Math.round(belowTop + popH <= window.innerHeight - edge || aboveTop < edge ? belowTop : aboveTop);
  return { left, top, width: Math.round(desiredW) };
}

export function InlineMathView({ node, updateAttributes, deleteNode, editor, selected }: NodeViewProps) {
  const t = useLanguage();
  const expression = text(node.attrs.expression);
  const [editing, setEditing] = useState(false);
  const [draft, setDraft] = useState(expression);
  const triggerRef = useRef<HTMLSpanElement>(null);
  const popoverRef = useRef<HTMLSpanElement>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const [coords, setCoords] = useState<PopoverCoords | null>(null);
  const draftRef = useRef(draft);
  draftRef.current = draft;
  const closedRef = useRef(true);
  useEffect(() => { if (!editing) setDraft(expression); }, [expression, editing]);
  const openEdit = () => {
    if (!editor.isEditable) return;
    closedRef.current = false;
    setDraft(expression);
    if (triggerRef.current) setCoords(computeMathPopoverCoords(triggerRef.current));
    setEditing(true);
  };
  const commit = () => {
    if (closedRef.current) return;
    closedRef.current = true;
    const value = draftRef.current.trim();
    if (!value && editor.isEditable) {
      deleteNode();
    } else if (value && value !== expression && editor.isEditable) {
      updateAttributes({ expression: value });
    }
    setEditing(false);
  };
  const cancel = () => {
    if (closedRef.current) return;
    closedRef.current = true;
    setDraft(expression);
    setEditing(false);
  };
  useLayoutEffect(() => {
    if (!editing) { setCoords(null); return; }
    const place = () => {
      const anchor = triggerRef.current;
      if (!anchor) return;
      setCoords(computeMathPopoverCoords(anchor, popoverRef.current?.offsetWidth ?? 220, popoverRef.current?.offsetHeight ?? 44));
    };
    place();
    const input = inputRef.current;
    if (input) {
      input.focus({ preventScroll: true });
      input.select();
    }
    const onPointerDownOutside = (event: PointerEvent) => {
      if (event.target instanceof Node && popoverRef.current?.contains(event.target)) return;
      commit();
    };
    const onEscapeCapture = (event: KeyboardEvent) => {
      if (event.key !== "Escape" || event.isComposing || event.keyCode === 229) return;
      event.preventDefault();
      event.stopPropagation();
      cancel();
    };
    window.addEventListener("pointerdown", onPointerDownOutside, true);
    window.addEventListener("keydown", onEscapeCapture, true);
    window.addEventListener("resize", place);
    window.addEventListener("scroll", place, true);
    return () => {
      window.removeEventListener("pointerdown", onPointerDownOutside, true);
      window.removeEventListener("keydown", onEscapeCapture, true);
      window.removeEventListener("resize", place);
      window.removeEventListener("scroll", place, true);
    };
  }, [editing]);
  return <NodeViewWrapper as="span" className={"ax-editor-inline-math" + (selected ? " is-selected" : "")} contentEditable={false}>
    <span ref={triggerRef} role={editor.isEditable ? "button" : undefined} tabIndex={editor.isEditable ? 0 : undefined}
      title={editor.isEditable ? t("双击编辑公式", "Double-click to edit the equation") : expression}
      onMouseDown={event => { if (event.detail >= 2 && editor.isEditable) event.preventDefault(); }}
      onDoubleClick={event => { event.preventDefault(); event.stopPropagation(); openEdit(); }}
      onKeyDown={event => { if (event.key === "Enter" && editor.isEditable) { event.preventDefault(); openEdit(); } }}>
      <MathPreview expression={editing ? (draft.trim() || expression) : expression} />
    </span>
    {editing && coords && createPortal(<span ref={popoverRef} className="ax-editor-inline-math-input"
      style={{ left: coords.left, top: coords.top, width: coords.width, minWidth: 0 }}>
      <input ref={inputRef} aria-label={t("LaTeX 公式", "LaTeX Equation")} value={draft} onChange={event => setDraft(event.target.value)}
        onMouseDown={event => event.stopPropagation()} onBlur={commit}
        onKeyDown={event => {
          event.stopPropagation();
          if (event.nativeEvent.isComposing || event.keyCode === 229) return;
          if (event.key === "Enter") { event.preventDefault(); commit(); }
          if (event.key === "Escape") { event.preventDefault(); cancel(); }
        }} />
    </span>, document.body)}
  </NodeViewWrapper>;
}
