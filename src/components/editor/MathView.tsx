import { useEffect, useMemo, useState } from "react";
import { NodeViewWrapper } from "@tiptap/react";
import type { NodeViewProps } from "@tiptap/core";
import katex from "katex";
import { text } from "./model";
import { useLanguage } from "../common/useLanguage";
import "katex/dist/katex.min.css";

export function MathPreview({ expression, display = false }: { expression: string; display?: boolean }) {
  const html = useMemo(() => {
    try {
      return katex.renderToString(expression, { displayMode: display, throwOnError: false, trust: false, strict: "ignore", maxExpand: 1000 });
    } catch { return null; }
  }, [expression, display]);
  return html === null
    ? <span className="ax-editor-math-error">{expression}</span>
    : <span className="ax-editor-math-preview" aria-label={expression} dangerouslySetInnerHTML={{ __html: html }} />;
}

export function InlineMathView({ node, updateAttributes, editor, selected }: NodeViewProps) {
  const t = useLanguage();
  const expression = text(node.attrs.expression);
  const [editing, setEditing] = useState(false);
  const [draft, setDraft] = useState(expression);
  useEffect(() => { if (!editing) setDraft(expression); }, [expression, editing]);
  const commit = () => {
    const value = draft.trim();
    if (value && value !== expression && editor.isEditable) updateAttributes({ expression: value });
    setEditing(false);
  };
  return <NodeViewWrapper as="span" className={"ax-editor-inline-math" + (selected ? " is-selected" : "")} contentEditable={false}>
    <span role={editor.isEditable ? "button" : undefined} tabIndex={editor.isEditable ? 0 : undefined}
      title={editor.isEditable ? t("双击编辑公式", "Double-click to edit the equation") : expression}
      onDoubleClick={() => { if (editor.isEditable) setEditing(true); }}
      onKeyDown={event => { if (event.key === "Enter" && editor.isEditable) { event.preventDefault(); setEditing(true); } }}>
      <MathPreview expression={expression} />
    </span>
    {editing && <span className="ax-editor-inline-math-input">
      <input autoFocus aria-label={t("LaTeX 公式", "LaTeX Equation")} value={draft} onChange={event => setDraft(event.target.value)}
        onMouseDown={event => event.stopPropagation()} onBlur={commit}
        onKeyDown={event => {
          event.stopPropagation();
          if (event.nativeEvent.isComposing || event.keyCode === 229) return;
          if (event.key === "Enter") { event.preventDefault(); commit(); }
          if (event.key === "Escape") { event.preventDefault(); setDraft(expression); setEditing(false); }
        }} />
    </span>}
  </NodeViewWrapper>;
}
