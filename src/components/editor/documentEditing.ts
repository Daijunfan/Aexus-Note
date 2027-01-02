import type { Editor } from "@tiptap/core";
import { tipTapToParagraphs } from "./codec";
import { array, isRecord, makeParagraph, makeRichText, newId, readSegment, record, text } from "./model";

export function segmentKey(value: unknown, index: number): string { return readSegment(value).id || "unkeyed-segment-" + index; }

function uniqueParagraphs(values: unknown[], previous: unknown[]): unknown[] {
  const paragraphIds = new Set(previous.map(value => text(record(value).id)));
  const runIds = new Set(previous.flatMap(value => array(record(value).runs).map(run => text(record(run).id))));
  return values.map(value => {
    const paragraph = record(value), id = text(paragraph.id);
    const nextId = !id || paragraphIds.has(id) ? newId() : id; paragraphIds.add(nextId);
    const runs = array(paragraph.runs).map(value => {
      if (!isRecord(value)) return value;
      const run = value, id = text(run.id);
      const nextId = !id || runIds.has(id) ? newId() : id; runIds.add(nextId);
      return { ...run, id: nextId };
    });
    return { ...paragraph, id: nextId, runs };
  });
}

function mergeAdjacentRichTextTracked(segments: unknown[], trackedId?: string): { segments: unknown[]; focusId: string; focusParagraphIndex: number } {
  const merged: unknown[] = [];
  let focusId = trackedId ?? "";
  let focusParagraphIndex = 0;
  for (const entry of segments) {
    const current = readSegment(entry);
    const previous = merged.length ? readSegment(merged[merged.length - 1]) : null;
    if (current.kind === "richText" && previous?.kind === "richText") {
      const prevParagraphs = array(previous.data.paragraphs);
      const nextParagraphs = uniqueParagraphs(array(current.data.paragraphs), prevParagraphs);
      if (focusId && current.id === focusId) {
        focusId = previous.id;
        focusParagraphIndex += prevParagraphs.length;
      }
      merged[merged.length - 1] = {
        ...previous.wrapper,
        richText: { ...previous.data, paragraphs: [...prevParagraphs, ...nextParagraphs] },
      };
    } else {
      merged.push(entry);
    }
  }
  if (!merged.length) {
    const fallback = makeRichText();
    return { segments: [fallback], focusId: readSegment(fallback).id, focusParagraphIndex: 0 };
  }
  return { segments: merged, focusId, focusParagraphIndex };
}

/** Merge adjacent richText segments after removing a divider/table/embed block (matches Swift mergeAdjacentRichText). */
export function mergeAdjacentRichText(segments: unknown[]): unknown[] {
  return mergeAdjacentRichTextTracked(segments).segments;
}

function isSingleEmptyParagraph(paragraphs: unknown[]): boolean {
  if (paragraphs.length !== 1) return false;
  const p = record(paragraphs[0]);
  return text(p.style, "body") === "body" && array(p.runs).every(run => !isRecord(run) ? false : !text(run.text) && !text(run.latexExpression));
}

function isParagraphBlank(paragraph: unknown): boolean {
  const p = record(paragraph);
  return array(p.runs).every(run => !isRecord(run) ? false : !text(run.text).trim() && !text(run.latexExpression).trim());
}

/** Split only the active rich segment; untouched records retain their original identities and fields.
 *  When spliceAtParagraphBoundary is true (mixed Markdown paste), matches Swift NoteEditorView.spliceDocument. */
export function insertSegmentsAtSelection(segments: unknown[], activeId: string | null, editor: Editor | null, inserted: unknown[], spliceAtParagraphBoundary = false): { segments: unknown[]; focusId: string; focusParagraphIndex: number; focusEdge?: "start" | "end" } {
  const index = segments.findIndex((value, index) => segmentKey(value, index) === activeId);
  if (index < 0 || !editor || editor.isDestroyed || readSegment(segments[index]).kind !== "richText") {
    const trailing = makeRichText();
    return mergeAdjacentRichTextTracked([...segments, ...inserted, trailing], readSegment(trailing).id);
  }
  const current = readSegment(segments[index]);
  const existingId = current.id;
  if (spliceAtParagraphBoundary && inserted.length > 0) {
    // Compute the replacement without dispatching a separate deletion. The
    // parent journals the selection and the complete splice as one edit.
    const { doc, selection } = editor.state.tr.deleteSelection();
    const allParagraphs = tipTapToParagraphs(doc.toJSON());
    const rawIdx = selection.$from.index(0);
    const clamped = Math.min(Math.max(0, rawIdx), Math.max(0, allParagraphs.length - 1));
    const blank = clamped < allParagraphs.length && isParagraphBlank(allParagraphs[clamped]);
    const before = allParagraphs.slice(0, blank ? clamped : clamped + 1);
    const after = clamped + 1 < allParagraphs.length ? uniqueParagraphs(allParagraphs.slice(clamped + 1), before) : [];
    const rep: unknown[] = [];
    if (before.length) rep.push({ ...current.wrapper, richText: { ...current.data, id: existingId, paragraphs: before } });
    const pasted = inserted.map(entry => {
      const seg = readSegment(entry);
      return seg.kind === "richText" && !seg.id
        ? { ...seg.wrapper, richText: { ...seg.data, id: newId() } }
        : entry;
    });
    if (index === 0 && !before.length && pasted.length > 0 && readSegment(pasted[0]).kind !== "richText") {
      rep.push({ ...current.wrapper, richText: { ...current.data, id: existingId, paragraphs: [makeParagraph()] } });
    }
    rep.push(...pasted);
    const lastPasted = readSegment(pasted[pasted.length - 1]);
    let trackId = "";
    let extraParagraphIndex = 0;
    let focusEdge: "start" | "end" = "start";
    if (after.length) {
      const tailId = newId();
      rep.push({ ...current.wrapper, richText: { ...current.data, id: tailId, paragraphs: after } });
      trackId = tailId;
    } else if (lastPasted.kind !== "richText" && !(index + 1 < segments.length && readSegment(segments[index + 1]).kind === "richText")) {
      const trailing = makeRichText();
      rep.push(trailing);
      trackId = readSegment(trailing).id;
    } else if (lastPasted.kind !== "richText" && index + 1 < segments.length) {
      trackId = segmentKey(segments[index + 1], index + 1);
    }
    if (!before.length && rep.length) {
      const firstSeg = readSegment(rep[0]);
      if (firstSeg.kind === "richText") {
        const replacedId = existingId || firstSeg.id;
        if (lastPasted.kind === "richText" && pasted.length === 1) {
          trackId = replacedId;
        }
        rep[0] = { ...firstSeg.wrapper, richText: { ...firstSeg.data, id: replacedId } };
      }
    }
    if (lastPasted.kind === "richText") {
      if (!before.length && pasted.length === 1) {
        trackId = existingId || lastPasted.id;
      } else {
        trackId = lastPasted.id;
      }
      extraParagraphIndex = Math.max(0, array(lastPasted.data.paragraphs).length - 1);
      focusEdge = "end";
    }
    const resolved = mergeAdjacentRichTextTracked([...segments.slice(0, index), ...rep, ...segments.slice(index + 1)], trackId);
    return {
      segments: resolved.segments,
      focusId: resolved.focusId,
      focusParagraphIndex: resolved.focusParagraphIndex + extraParagraphIndex,
      focusEdge,
    };
  }
  const { from, to } = editor.state.selection;
  const before = tipTapToParagraphs(editor.state.doc.cut(0, from).toJSON());
  const after = uniqueParagraphs(tipTapToParagraphs(editor.state.doc.cut(to).toJSON()), before);
  const lastInserted = inserted.length ? readSegment(inserted[inserted.length - 1]) : null;
  if (lastInserted?.kind === "richText" && isSingleEmptyParagraph(after)) {
    const lastParas = array(lastInserted.data.paragraphs);
    const middle = isSingleEmptyParagraph(before)
      ? [...inserted]
      : [{ ...current.wrapper, richText: { ...current.data, paragraphs: before.length ? before : [makeParagraph()] } }, ...inserted];
    const resolved = mergeAdjacentRichTextTracked([...segments.slice(0, index), ...middle, ...segments.slice(index + 1)], lastInserted.id);
    return {
      segments: resolved.segments,
      focusId: resolved.focusId,
      focusParagraphIndex: resolved.focusParagraphIndex + Math.max(0, lastParas.length - 1),
      focusEdge: "end",
    };
  }
  const tailId = newId();
  const afterSegment = { ...current.wrapper, richText: { ...current.data, id: tailId, paragraphs: after.length ? after : [makeParagraph()] } };
  const keepLeadingEmpty = index === 0 && inserted.length > 0 && readSegment(inserted[0]).kind !== "richText";
  const middle = isSingleEmptyParagraph(before) && !keepLeadingEmpty
    ? [...inserted, afterSegment]
    : [{ ...current.wrapper, richText: { ...current.data, paragraphs: before.length ? before : [makeParagraph()] } }, ...inserted, afterSegment];
  return mergeAdjacentRichTextTracked([...segments.slice(0, index), ...middle, ...segments.slice(index + 1)], tailId);
}

/** Keep insertion locations stable while a file chooser or backend request is in flight. */
export function rememberInsertion(editor: Editor | null) {
  if (!editor || editor.isDestroyed) return null;
  let bookmark = editor.state.selection.getBookmark();
  const map = ({ transaction }: { transaction: import("@tiptap/pm/state").Transaction }) => { bookmark = bookmark.map(transaction.mapping); };
  editor.on("transaction", map);
  return {
    editor,
    restore: () => {
      if (editor.isDestroyed) return false;
      try { editor.view.dispatch(editor.state.tr.setSelection(bookmark.resolve(editor.state.doc))); return true; }
      catch { return false; }
    },
    dispose: () => { editor.off("transaction", map); },
  };
}
