import { useEffect, useMemo, useRef, useState } from "react";
import type { Editor } from "@tiptap/core";
import type { Transaction } from "@tiptap/pm/state";
import { ChevronDown, ChevronRight, ChevronUp, RefreshCw, Search } from "lucide-react";
import { segmentKey } from "./documentEditing";
import { findRanges, showFindRanges } from "./find";
import type { FindRange } from "./find";
import { useLanguage } from "../common/useLanguage";

interface Match extends FindRange { editor: Editor; id: string; index: number }
export function FindBar({ editors, segments, focusRequest, readOnly, onReplace, onClose }: {
  onReplace: (edit: () => void) => void;
  editors: ReadonlyMap<string, Editor>; segments: readonly unknown[]; focusRequest: number; readOnly: boolean; onClose: () => void;
}) {
  const t = useLanguage();
  const open = focusRequest !== 0;
  const [query, setQuery] = useState(""), [replacement, setReplacement] = useState(""), [showReplace, setShowReplace] = useState(false);
  const [active, setActive] = useState(0);
  const [editorRevision, setEditorRevision] = useState(0);
  const input = useRef<HTMLInputElement>(null);
  useEffect(() => {
    if (!open) return;
    const changed = ({ editor: instance, transaction }: { editor: Editor; transaction: Transaction }) => {
      if (transaction.docChanged && !instance.view.composing) setEditorRevision(value => value + 1);
    };
    for (const editor of editors.values()) editor.on("transaction", changed);
    return () => { for (const editor of editors.values()) editor.off("transaction", changed); };
  }, [editors, open]);
  const matches = useMemo(() => {
    const result: Match[] = [];
    if (!open || !query) return result;
    segments.forEach((segment, segmentIndex) => {
      const id = segmentKey(segment, segmentIndex);
      const editor = editors.get(id);
      if (editor) findRanges(editor, query).forEach((range, index) => result.push({ ...range, editor, id, index }));
    });
    return result;
  }, [editorRevision, editors, open, query, segments]);
  const selected = active < matches.length ? active : 0;
  const current = matches[selected];
  useEffect(() => { if (open) input.current?.focus({ preventScroll: true }); }, [focusRequest, open]);
  useEffect(() => { if (open && active !== selected) setActive(selected); }, [open, active, selected]);
  useEffect(() => {
    if (!open) return;
    for (const [id, editor] of editors) showFindRanges(editor, matches.filter(match => match.id === id), current?.id === id ? current.index : -1);
    if (current && !current.editor.isDestroyed) {
      current.editor.view.dom.querySelector(".ax-editor-find-match.is-current")?.scrollIntoView({ block: "nearest" });
    }
    return () => { for (const editor of editors.values()) showFindRanges(editor, []); };
  }, [editors, open, matches, current]);
  const move = (direction: number) => {
    if (!matches.length) return;
    setActive((selected + direction + matches.length) % matches.length);
  };
  const replace = (all: boolean) => {
    if (readOnly || !matches.length) return;
    const chosen = all ? matches : current ? [current] : [];
    const groups = new Map<Editor, Match[]>();
    for (const match of chosen) {
      const ranges = groups.get(match.editor);
      if (ranges) ranges.push(match);
      else groups.set(match.editor, [match]);
    }
    onReplace(() => {
      for (const [editor, ranges] of groups) {
        if (editor.isDestroyed || !editor.isEditable || editor.view.composing) continue;
        const tr = editor.state.tr;
        for (const range of ranges.reverse()) tr.insertText(replacement, range.from, range.to);
        editor.view.dispatch(tr);
        if (!all) {
          // Resume after the replacement, even if it contains the search term.
          const end = current.from + replacement.length;
          const before = findRanges(editor, query).filter(range => range.from < end).length;
          setActive(selected - current.index + before);
        }
      }
    });
  };
  const expanded = showReplace && !readOnly;
  return <div className="ax-editor-find-shell ax-editor-collapse" data-open={open} inert={!open} aria-hidden={!open}>
    <div className="ax-editor-collapse-clip">
      <div className="ax-editor-findbar" role="search" aria-label={t("查找与替换", "Find and Replace")}
        onKeyDown={event => {
          if (event.key === "Escape" && !event.nativeEvent.isComposing && event.nativeEvent.keyCode !== 229) { event.preventDefault(); event.stopPropagation(); onClose(); }
        }}>
        <div className="ax-editor-find-row">
          <button className="ax-editor-find-toggle" type="button" disabled={readOnly} aria-label={t("展开/收起替换", "Toggle Replace")} aria-expanded={expanded}
            onClick={() => setShowReplace(value => !value)}><ChevronRight size={13} /></button>
          <div className="ax-editor-search-field"><Search size={13} /><input ref={input} value={query} placeholder={t("在笔记中查找…", "Find in note…")} aria-label={t("查找内容", "Find Text")}
            onChange={event => { setQuery(event.target.value); setActive(0); }} onKeyDown={event => {
              if (event.nativeEvent.isComposing || event.nativeEvent.keyCode === 229) return;
              if (event.key === "Enter") { event.preventDefault(); move(event.shiftKey ? -1 : 1); }
            }} /><span className="ax-editor-find-count" aria-live="polite">{query && (matches.length
              ? t(`第 ${selected + 1} / ${matches.length} 项`, `${selected + 1} of ${matches.length}`)
              : t("0 项匹配", "0 matches"))}</span></div>
          <div className="ax-editor-find-step">
            <button type="button" disabled={!matches.length} aria-label={t("上一个匹配项", "Previous Match")} onClick={() => move(-1)}><ChevronUp size={12} /></button>
            <button type="button" disabled={!matches.length} aria-label={t("下一个匹配项", "Next Match")} onClick={() => move(1)}><ChevronDown size={12} /></button>
          </div>
          <button className="ax-editor-find-action ax-editor-find-done" type="button" onClick={onClose}>{t("完成", "Done")}</button>
        </div>
        <div className="ax-editor-collapse" data-open={expanded} inert={!expanded} aria-hidden={!expanded}>
          <div className="ax-editor-collapse-clip">
            <div className="ax-editor-find-row ax-editor-replace-row">
              <div className="ax-editor-search-field"><RefreshCw size={13} />
                <input value={replacement} aria-label={t("替换内容", "Replace With")} placeholder={t("替换为…", "Replace with…")}
                  onChange={event => setReplacement(event.target.value)} onKeyDown={event => {
                    if (event.key === "Enter" && !event.nativeEvent.isComposing && event.nativeEvent.keyCode !== 229) { event.preventDefault(); replace(false); }
                  }} />
              </div>
              <button className="ax-editor-find-action" type="button" disabled={!matches.length} onClick={() => replace(false)}>{t("替换", "Replace")}</button>
              <button className="ax-editor-find-action" type="button" disabled={!matches.length} onClick={() => replace(true)}>{t("全部替换", "All")}</button>
            </div>
          </div>
        </div>
      </div>
    </div>
  </div>;
}
