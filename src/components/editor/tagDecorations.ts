import type { Node as ProseMirrorNode } from "@tiptap/pm/model";
import { Decoration } from "@tiptap/pm/view";
import { text } from "./model";

// Match RichNoteDecorations.swift. Preserve the delimiter outside the decoration.
const inlineTag = /(?:^|[\s(\[{"'“‘])#([A-Za-z0-9_\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}][A-Za-z0-9_/\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}-]*)/gu;
interface Range { from: number; to: number; tag: string }
interface Run { start: number; end: number; offset: number; protectedText: boolean; explicitTag: boolean }
const detected = new WeakMap<ProseMirrorNode, Range[]>();

function isColorOrDigits(tag: string): boolean {
  if (/^\p{Number}+$/u.test(tag)) return true;
  if (![3, 4, 6, 8].includes(tag.length) || !/^[0-9a-f]+$/i.test(tag)) return false;
  return /\d/.test(tag) || tag === tag.toUpperCase() || new Set(tag.toLowerCase()).size === 1;
}

function detect(node: ProseMirrorNode): Range[] {
  const ranges: Range[] = [], runs: Run[] = [];
  let source = "";
  node.forEach((child, offset) => {
    // An empty stored run takes one editor position but contributes no visible text.
    if (child.type.name === "aexusOpaqueInline" && child.attrs.empty) return;
    const start = source.length;
    source += child.text ?? "\uFFFC";
    const protectedText = child.marks.some(mark => mark.type.name === "code" || mark.type.name === "aexusLink");
    const explicitTag = child.marks.some(mark => mark.type.name === "aexusStyle" && !!text(mark.attrs.tagName));
    runs.push({ start, end: source.length, offset, protectedText, explicitTag });
  });
  let cursor = 0;
  for (const match of source.matchAll(inlineTag)) {
    const tag = match[1];
    if (isColorOrDigits(tag)) continue;
    const end = match.index + match[0].length, start = end - tag.length - 1;
    while (cursor < runs.length && runs[cursor].end <= start) cursor++;
    if (runs[cursor]?.protectedText) continue;
    for (let i = cursor; i < runs.length && runs[i].start < end; i++) {
      const run = runs[i];
      if (run.protectedText || run.explicitTag) continue;
      const from = run.offset + Math.max(start - run.start, 0);
      const to = run.offset + Math.min(run.end, end) - run.start;
      ranges.push({ from, to, tag });
    }
  }
  return ranges;
}

/** ProseMirror nodes are immutable. Cache relative UTF-16 ranges across selection changes. */
export function tagDecorations(node: ProseMirrorNode, position: number): Decoration[] {
  if (node.attrs.style === "monostyled") return [];
  let ranges = detected.get(node);
  if (!ranges) {
    ranges = node.textContent.includes("#") ? detect(node) : [];
    detected.set(node, ranges);
  }
  return ranges.map(({ from, to, tag }) => Decoration.inline(position + 1 + from, position + 1 + to,
    { class: "ax-editor-detected-tag", "data-tag": tag }, { inlineKind: "tagOrWiki" }));
}

const inlineWiki = /\[\[([^\n\]]+(?:\](?!\])[^\n\]]*)*)\]\]/g;
const detectedWiki = new WeakMap<ProseMirrorNode, Range[]>();

function detectWiki(node: ProseMirrorNode): Range[] {
  const ranges: Range[] = [], runs: { start: number; end: number; offset: number; protectedText: boolean }[] = [];
  let source = "";
  node.forEach((child, offset) => {
    if (child.type.name === "aexusOpaqueInline" && child.attrs.empty) return;
    const start = source.length;
    source += child.text ?? "\uFFFC";
    const protectedText = !child.isText || child.marks.some(mark => mark.type.name === "code" || mark.type.name === "aexusLink");
    runs.push({ start, end: source.length, offset, protectedText });
  });
  for (const match of source.matchAll(inlineWiki)) {
    const title = match[1].trim();
    if (!title || title.includes("\uFFFC")) continue;
    const start = match.index, end = start + match[0].length;
    const spanRuns = runs.filter(run => run.end > start && run.start < end);
    if (!spanRuns.length || spanRuns.some(run => run.protectedText)) continue;
    for (const run of spanRuns) {
      ranges.push({ from: run.offset + Math.max(start - run.start, 0), to: run.offset + Math.min(run.end, end) - run.start, tag: title });
    }
  }
  return ranges;
}

export function wikiLinkDecorations(node: ProseMirrorNode, position: number): Decoration[] {
  if (node.attrs.style === "monostyled") return [];
  let ranges = detectedWiki.get(node);
  if (!ranges) {
    ranges = node.textContent.includes("[[") ? detectWiki(node) : [];
    detectedWiki.set(node, ranges);
  }
  return ranges.map(({ from, to, tag }) => Decoration.inline(position + 1 + from, position + 1 + to,
    { class: "ax-editor-note-link ax-editor-wiki-link", "data-wiki-title": tag }, { inlineKind: "tagOrWiki" }));
}
