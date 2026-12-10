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

/** Split only the active rich segment; untouched records retain their original identities and fields. */
export function insertSegmentsAtSelection(segments: unknown[], activeId: string | null, editor: Editor | null, inserted: unknown[]): { segments: unknown[]; focusId: string } {
  const index = segments.findIndex((value, index) => segmentKey(value, index) === activeId);
  if (index < 0 || !editor || editor.isDestroyed || readSegment(segments[index]).kind !== "richText") {
    const trailing = makeRichText();
    return { segments: [...segments, ...inserted, trailing], focusId: readSegment(trailing).id };
  }
  const current = readSegment(segments[index]);
  const { from, to } = editor.state.selection;
  const before = tipTapToParagraphs(editor.state.doc.cut(0, from).toJSON());
  const after = uniqueParagraphs(tipTapToParagraphs(editor.state.doc.cut(to).toJSON()), before);
  const beforeSegment = { ...current.wrapper, richText: { ...current.data, paragraphs: before.length ? before : [makeParagraph()] } };
  const tailId = newId();
  const afterSegment = { ...current.wrapper, richText: { ...current.data, id: tailId, paragraphs: after.length ? after : [makeParagraph()] } };
  return { segments: [...segments.slice(0, index), beforeSegment, ...inserted, afterSegment, ...segments.slice(index + 1)], focusId: tailId };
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
