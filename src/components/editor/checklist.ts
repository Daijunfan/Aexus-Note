import type { Node as ProseMirrorNode } from "@tiptap/pm/model";
import type { EditorState, Transaction } from "@tiptap/pm/state";
import { TextSelection } from "@tiptap/pm/state";
import { text } from "./model";

/** Stable partition, independently for each contiguous checklist run, as in RichNoteConverter. */
export function sortChangedChecklists(previous: EditorState, current: EditorState): Transaction | null {
  const states = new Map<string, boolean>();
  previous.doc.forEach(node => { if (node.attrs.style === "checklist") states.set(text(node.attrs.id), node.attrs.isChecked === true); });
  const nodes: ProseMirrorNode[] = [];
  let changed = false;
  current.doc.forEach(node => {
    nodes.push(node);
    if (node.attrs.style === "checklist" && states.has(text(node.attrs.id))
      && states.get(text(node.attrs.id)) !== (node.attrs.isChecked === true)) changed = true;
  });
  if (!changed) return null;
  const sorted: ProseMirrorNode[] = [];
  for (let index = 0; index < nodes.length;) {
    if (nodes[index].attrs.style !== "checklist") { sorted.push(nodes[index++]); continue; }
    const group: ProseMirrorNode[] = [];
    while (index < nodes.length && nodes[index].attrs.style === "checklist") group.push(nodes[index++]);
    sorted.push(...group.filter(node => !node.attrs.isChecked), ...group.filter(node => node.attrs.isChecked));
  }
  if (sorted.every((node, index) => node === nodes[index])) return null;
  const paragraphId = text(current.selection.$from.parent.attrs.id);
  const offset = current.selection.$from.parentOffset;
  const tr = current.tr.replaceWith(0, current.doc.content.size, sorted);
  let pos = 0;
  for (const node of sorted) {
    if (text(node.attrs.id) === paragraphId) {
      tr.setSelection(TextSelection.near(tr.doc.resolve(pos + 1 + Math.min(offset, node.content.size))));
      break;
    }
    pos += node.nodeSize;
  }
  return tr.scrollIntoView();
}
