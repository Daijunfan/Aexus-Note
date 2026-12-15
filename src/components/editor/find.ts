import { Extension } from "@tiptap/core";
import type { Editor } from "@tiptap/core";
import { Plugin, PluginKey } from "@tiptap/pm/state";
import { Decoration, DecorationSet } from "@tiptap/pm/view";

export interface FindRange { from: number; to: number }
interface FindState { ranges: FindRange[]; active: number }
export const findPluginKey = new PluginKey<DecorationSet>("aexusNoteFind");

export const FindHighlights = Extension.create({
  name: "aexusFind",
  addProseMirrorPlugins() {
    return [new Plugin<DecorationSet>({
      key: findPluginKey,
      state: {
        init: () => DecorationSet.empty,
        apply: (tr, previous) => {
          const update = tr.getMeta(findPluginKey) as FindState | undefined;
          if (!update) return previous.map(tr.mapping, tr.doc);
          return DecorationSet.create(tr.doc, update.ranges.map((range, index) =>
            Decoration.inline(range.from, range.to, { class: index === update.active ? "ax-editor-find-match is-current" : "ax-editor-find-match" })));
        },
      },
      props: { decorations: state => findPluginKey.getState(state) ?? DecorationSet.empty },
    })];
  },
});

export function findRanges(editor: Editor, query: string): FindRange[] {
  if (!query || editor.isDestroyed) return [];
  const escaped = query.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const pattern = new RegExp(escaped, "giu");
  const results: FindRange[] = [];
  editor.state.doc.forEach((paragraph, start) => {
    let content = "";
    const offsets: number[] = [];
    paragraph.descendants((node, pos) => {
      if (node.isText && node.text) {
        for (let index = 0; index < node.text.length; index += 1) offsets.push(start + 1 + pos + index);
        content += node.text;
      } else if (node.isLeaf) {
        content += "\uFFFC";
        offsets.push(start + 1 + pos);
      }
    });
    pattern.lastIndex = 0;
    for (let match = pattern.exec(content); match; match = pattern.exec(content)) {
      if (match[0].length === 0) break;
      const from = offsets[match.index];
      const end = offsets[match.index + match[0].length - 1];
      if (from !== undefined && end !== undefined) results.push({ from, to: end + 1 });
    }
  });
  return results;
}

export function showFindRanges(editor: Editor, ranges: FindRange[], active = -1) {
  if (!editor.isDestroyed && !editor.view.composing) editor.view.dispatch(editor.state.tr.setMeta(findPluginKey, { ranges, active }).setMeta("addToHistory", false));
}
