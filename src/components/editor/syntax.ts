import { Extension } from "@tiptap/core";
import type { Node as ProseMirrorNode } from "@tiptap/pm/model";
import { Plugin, PluginKey } from "@tiptap/pm/state";
import { Decoration, DecorationSet } from "@tiptap/pm/view";
import { text } from "./model";

type Family = "swift" | "python" | "javascript" | "json" | "sql" | "rust" | "shell";
type Color = "type" | "number" | "keyword" | "string" | "json-key" | "comment";
const WORDS: Record<Family, string> = {
  swift: "import struct class enum protocol extension func let var if else guard switch case default for while repeat in return throw throws try catch async await public private internal fileprivate open static final override mutating init self Self nil true false some any where typealias",
  python: "def class import from as if elif else for while in return yield try except finally with lambda pass break continue and or not is None True False async await raise",
  javascript: "function const let var class extends import export from default if else switch case for while of in return try catch finally throw new this async await type interface enum implements readonly null undefined true false",
  json: "true false null",
  sql: "SELECT FROM WHERE INSERT INTO VALUES UPDATE SET DELETE CREATE TABLE INDEX DROP ALTER JOIN LEFT RIGHT INNER OUTER ON GROUP BY ORDER ASC DESC LIMIT OFFSET AS AND OR NOT NULL PRIMARY KEY UNIQUE INTEGER TEXT REAL BLOB DISTINCT HAVING UNION",
  rust: "fn let mut const struct enum trait impl pub mod use crate self Self super if else match for while loop in return break continue async await where type unsafe move ref true false Some None Ok Err",
  shell: "if then else elif fi for do done while case esac in function export local echo cd ls grep awk sed cat rm mkdir cp mv exit return true false",
};
const KEYWORDS = Object.fromEntries(Object.entries(WORDS).map(([family, words]) => [family, new RegExp("\\b(?:" + words.split(" ").join("|") + ")\\b", family === "sql" ? "gi" : "g")])) as Record<Family, RegExp>;
function familyFor(raw: unknown, sample: string): Family {
  const language = text(raw).trim().toLowerCase();
  if (language === "swift") return "swift";
  if (["python", "py"].includes(language)) return "python";
  if (["javascript", "js", "typescript", "ts", "jsx", "tsx"].includes(language)) return "javascript";
  if (language === "json") return "json";
  if (["sql", "sqlite", "postgres", "mysql"].includes(language)) return "sql";
  if (["rust", "rs"].includes(language)) return "rust";
  if (["shell", "sh", "bash", "zsh"].includes(language)) return "shell";
  const value = sample.trim();
  if (value.startsWith("{") || value.startsWith("[") || value.includes('":')) return "json";
  if (/\b(SELECT|INSERT|UPDATE|DELETE|CREATE TABLE|FROM|WHERE)\b/i.test(value)) return "sql";
  if (/\b(fn |impl |pub fn|let mut|match )\b/.test(value)) return "rust";
  if (/\b(def |elif |from .+ import)\b/.test(value)) return "python";
  if (/\b(function |const |=>|console\.)/.test(value)) return "javascript";
  if (value.startsWith("#!") || value.startsWith("$ ") || /\b(echo |export |grep |chmod )\b/.test(value)) return "shell";
  return "swift";
}
interface Span { from: number; to: number; color: Color }
/** Matches RichNoteDecorations.swift rules and precedence without changing persisted TextRun marks. */
function spansFor(paragraph: ProseMirrorNode): Span[] {
  let content = "";
  const offsets: number[] = [], explicit: boolean[] = [];
  paragraph.descendants((node, pos) => {
    if (node.isText && node.text) {
      const custom = node.marks.some(mark => mark.type.name === "aexusStyle" && !!text(mark.attrs.textColorHex));
      for (let index = 0; index < node.text.length; index += 1) { offsets.push(1 + pos + index); explicit.push(custom); }
      content += node.text;
    } else if (node.isLeaf) { content += "\uFFFC"; offsets.push(1 + pos); explicit.push(true); }
  });
  const family = familyFor(paragraph.attrs.codeLanguage, content), colors: (Color | undefined)[] = Array(content.length);
  const apply = (pattern: RegExp, color: Color) => {
    pattern.lastIndex = 0;
    for (let match = pattern.exec(content); match; match = pattern.exec(content)) {
      if (!match[0].length) break;
      for (let offset = match.index; offset < match.index + match[0].length; offset += 1) colors[offset] = color;
    }
  };
  if (["swift", "rust", "javascript", "python"].includes(family)) apply(/\b[A-Z][A-Za-z0-9_]+\b/g, "type");
  apply(/\b\d+(?:\.\d+)?\b/g, "number"); apply(KEYWORDS[family], "keyword");
  apply(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'/g, "string");
  if (family === "json") apply(/"(?:\\.|[^"\\])*"(?=\s*:)/g, "json-key");
  if (family === "python" || family === "shell") apply(/#.*/g, "comment");
  else if (family === "sql") apply(/--.*/g, "comment");
  else if (family !== "json") apply(/\/\/.*|\/\*[\s\S]*?\*\//g, "comment");
  const spans: Span[] = [];
  for (let index = 0; index < colors.length;) {
    const color = colors[index];
    if (!color || explicit[index]) { index += 1; continue; }
    let end = index + 1;
    while (end < colors.length && colors[end] === color && !explicit[end] && offsets[end] === offsets[end - 1] + 1) end += 1;
    spans.push({ from: offsets[index], to: offsets[end - 1] + 1, color }); index = end;
  }
  return spans;
}
export const syntaxKey = new PluginKey<DecorationSet>("aexusSyntax");
export const SyntaxHighlighting = Extension.create({
  name: "aexusSyntax",
  addProseMirrorPlugins() {
    const editor = this.editor, cache = new WeakMap<ProseMirrorNode, Span[]>();
    const decorationsForParagraph = (node: ProseMirrorNode, pos: number): Decoration[] => {
      if (node.attrs.style !== "monostyled") return [];
      let spans = cache.get(node);
      if (!spans) { spans = spansFor(node); cache.set(node, spans); }
      return spans.map(span => Decoration.inline(pos + span.from, pos + span.to, { class: "ax-editor-syntax-" + span.color }));
    };
    const decorate = (document: ProseMirrorNode) => {
      const decorations: Decoration[] = [];
      document.forEach((node, pos) => {
        if (node.attrs.style !== "monostyled") return;
        decorations.push(...decorationsForParagraph(node, pos));
      });
      return DecorationSet.create(document, decorations);
    };
    return [new Plugin<DecorationSet>({
      key: syntaxKey,
      state: { init: (_config, state) => decorate(state.doc), apply: (tr, previous) => {
        if (!tr.docChanged && !tr.getMeta(syntaxKey)) return previous;
        if (tr.getMeta(syntaxKey)) return decorate(tr.doc);
        let mapped = previous.map(tr.mapping, tr.doc);
        if (editor.view.composing) return mapped;
        const size = tr.doc.content.size;
        const visited = new Set<number>();
        const stale: Decoration[] = [];
        const added: Decoration[] = [];
        const visitPos = (node: ProseMirrorNode, pos: number) => {
          if (visited.has(pos)) return false;
          visited.add(pos);
          const found = mapped.find(pos, pos + node.nodeSize);
          if (found.length) stale.push(...found);
          if (node.attrs.style === "monostyled") added.push(...decorationsForParagraph(node, pos));
          return false;
        };
        const scanRange = (rawFrom: number, rawTo: number, sliceIndex: number) => {
          const rest = tr.mapping.slice(sliceIndex);
          const from = Math.max(0, Math.min(size, rest.map(rawFrom, -1) - 1));
          const to = Math.max(from, Math.min(size, rest.map(rawTo, 1) + 1));
          tr.doc.nodesBetween(from, to, visitPos);
        };
        for (let i = 0; i < tr.mapping.maps.length; i += 1) {
          tr.mapping.maps[i].forEach((_oldStart, _oldEnd, newStart, newEnd) => {
            scanRange(newStart, newEnd, i + 1);
          });
          const step = tr.steps[i] as { from?: unknown; to?: unknown; pos?: unknown } | undefined;
          if (step && typeof step.from === "number" && typeof step.to === "number") {
            scanRange(step.from, step.to, i);
          } else if (step && typeof step.pos === "number") {
            scanRange(step.pos, step.pos, i);
          }
        }
        if (stale.length) mapped = mapped.remove(stale);
        if (added.length) mapped = mapped.add(tr.doc, added);
        return mapped;
      } },
      props: { decorations: state => syntaxKey.getState(state) ?? DecorationSet.empty },
    })];
  },
});
