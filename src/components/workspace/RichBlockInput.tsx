import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { flushSync } from 'react-dom';
import { registerWorkspaceFlush } from '../../store';
import { Extension } from '@tiptap/core';
import { Plugin, TextSelection } from '@tiptap/pm/state';
import { Fragment, Slice } from '@tiptap/pm/model';
import type { Node as ProseMirrorNode } from '@tiptap/pm/model';
import { EditorContent, Mark, useEditor } from '@tiptap/react';
import type { JSONContent } from '@tiptap/react';
import StarterKit from '@tiptap/starter-kit';
import { Color, FontSize, TextStyle } from '@tiptap/extension-text-style';
import Highlight from '@tiptap/extension-highlight';
import Placeholder from '@tiptap/extension-placeholder';
import { Bold, Clipboard, Code, Copy, Highlighter, Italic, Link2, Scissors, Strikethrough, Underline } from 'lucide-react';
import { canonicalEditorTextColor, EDITOR_TEXT_COLORS } from '../../styles/colors';
import { InlineFormatColorMenu, SmartColorStrip } from '../common/InlineFormatColorMenu';
import type { ContextMenuEntry, InlineFormatAction } from '../common/InlineFormatColorMenu';
import { isImeEvent, isModKey, isNewlineShortcut, isPlainEnter } from '../common/keyboard';
import { isMac, modifierLabel } from '../common/models';
import { AexusMath } from '../editor/extensions';
import { looksLikeMarkdownOrLaTeX, parseCellMarkdown } from '../editor/markdown';
import { recordColorUsage } from '../common/smartColorPalette';
import type { SmartColorPaletteKind } from '../common/smartColorPalette';
import { UniversalColorPicker } from '../common/UniversalColorPicker';
import type { BlockType, PageBlock, TextRun } from './domain';
import { newId, object } from './domain';
import { blockRuns } from './blockTreeModel';
import { readClipboardText, writeClipboardText } from '../common/clipboard';
import { IconButton, Popover, t } from './ui';

const highlightColors: Record<string, string> = { purple: '#EBD9FA', pink: '#FFD6E0', orange: '#FFE5C2', mint: '#CCF5F2', blue: '#D1E7FF' };
const PRESET_COLOR_VARS = new Map<string, string>(
  EDITOR_TEXT_COLORS.filter(preset => preset.lightHex).flatMap(preset => [
    [preset.lightHex!.toUpperCase(), `var(--ax-editor-color-${preset.id}, ${preset.lightHex})`] as [string, string],
    ...(preset.darkHex ? [[preset.darkHex.toUpperCase(), `var(--ax-editor-color-${preset.id}, ${preset.lightHex})`] as [string, string]] : []),
  ]),
);
const AdaptiveColor = Color.extend({
  addGlobalAttributes() {
    return [{
      types: this.options.types,
      attributes: {
        color: {
          default: null,
          parseHTML: element => element.getAttribute('data-color') || element.style.color?.replace(/['"]+/g, '') || null,
          renderHTML: attributes => {
            if (!attributes.color) return {};
            const raw = String(attributes.color);
            const canonical = canonicalEditorTextColor(raw) ?? raw;
            const cssColor = PRESET_COLOR_VARS.get(canonical.toUpperCase()) ?? raw;
            return { 'data-color': canonical, style: `color: ${cssColor}` };
          },
        },
      },
    }];
  },
});
const AdaptiveHighlight = Highlight.extend({
  renderHTML({ HTMLAttributes }) {
    const color = typeof HTMLAttributes['data-color'] === 'string' ? HTMLAttributes['data-color'] : undefined;
    const attrs = { ...this.options.HTMLAttributes, ...HTMLAttributes };
    if (color) attrs.style = `--mark-bg:${color}`;
    return ['mark', attrs, 0];
  },
});
const RunMetadata = Mark.create({
  name: 'aexusRun',
  inclusive: true,
  addAttributes() { return { source: { default: null, rendered: false } }; },
  parseHTML() { return [{ tag: 'span[data-aexus-run]' }]; },
  renderHTML() { return ['span', { 'data-aexus-run': 'true' }, 0]; },
});
function runNodes(run: TextRun): JSONContent[] {
  const marks: NonNullable<JSONContent['marks']> = [{ type: 'aexusRun', attrs: { source: run } }];
  if (run.isBold) marks.push({ type: 'bold' });
  if (run.isItalic) marks.push({ type: 'italic' });
  if (run.isUnderline) marks.push({ type: 'underline' });
  if (run.isStrikethrough) marks.push({ type: 'strike' });
  if (run.isInlineCode) marks.push({ type: 'code' });
  const color = run.highlightHex || (run.highlight ? highlightColors[run.highlight] : undefined);
  if (color) marks.push({ type: 'highlight', attrs: { color } });
  if (run.textColorHex || run.fontSizeDelta) marks.push({ type: 'textStyle', attrs: {
    color: run.textColorHex ?? null, fontSize: run.fontSizeDelta ? `calc(1em + ${run.fontSizeDelta}px)` : null,
  } });
  const url = run.link?.url?._0;
  const note = run.link?.note;
  if (url || note) marks.push({ type: 'link', attrs: { href: note ? 'aexus-note://' + note.noteId : url, target: '_blank', rel: 'noopener noreferrer' } });
  if (typeof run.latexExpression === 'string' && run.latexExpression.length > 0) {
    return [{ type: 'aexusMath', attrs: { raw: run, expression: run.latexExpression }, marks }];
  }
  return run.text.split('\n').flatMap((part, index) => [...(index ? [{ type: 'hardBreak' }] : []), ...(part ? [{ type: 'text', text: part, marks }] : [])]);
}
function toDocument(block: PageBlock): JSONContent {
  return { type: 'doc', content: [{ type: 'paragraph', content: blockRuns(block).flatMap(runNodes) }] };
}
export function documentRuns(document: JSONContent): TextRun[] {
  const output: TextRun[] = [], usedIds = new Set<string>();
  const visit = (node: JSONContent) => {
    if (node.type === 'hardBreak') {
      output.push({ id: newId(), text: '\n', isBold: false, isItalic: false, isUnderline: false, isStrikethrough: false, isInlineCode: false, fontSizeDelta: 0 }); return;
    }
    if (node.type === 'aexusMath') {
      const expr = typeof node.attrs?.expression === 'string' ? node.attrs.expression : '';
      if (expr) {
        const source = object(node.attrs?.raw);
        let id = typeof source.id === 'string' ? source.id : newId();
        if (usedIds.has(id)) id = newId();
        usedIds.add(id);
        output.push({
          ...source,
          id,
          text: `$${expr}$`,
          latexExpression: expr,
          isBold: false,
          isItalic: false,
          isUnderline: false,
          isStrikethrough: false,
          isInlineCode: false,
          fontSizeDelta: 0,
        });
      }
      return;
    }
    if (node.type === 'text' && node.text) {
      const marks = node.marks ?? [], mark = (type: string) => marks.find(value => value.type === type);
      const source = object(mark('aexusRun')?.attrs?.source);
      let id = typeof source.id === 'string' ? source.id : newId();
      if (usedIds.has(id)) id = newId();
      usedIds.add(id);
      const style = mark('textStyle')?.attrs, color = mark('highlight')?.attrs?.color as string | undefined;
      const previousHighlight = source.highlight as string | null | undefined;
      const href = mark('link')?.attrs?.href as string | undefined;
      const noteId = href?.startsWith('aexus-note://') ? href.slice('aexus-note://'.length) : null;
      const previousLink = object(source.link);
      const previousNote = object(previousLink.note);
      const run: TextRun = { ...source, id, text: node.text,
        isBold: !!mark('bold'), isItalic: !!mark('italic'), isUnderline: !!mark('underline'),
        isStrikethrough: !!mark('strike'), isInlineCode: !!mark('code'),
        highlight: previousHighlight && color === highlightColors[previousHighlight] ? previousHighlight : null,
        highlightHex: previousHighlight && color === highlightColors[previousHighlight] ? null : color ?? null,
        textColorHex: typeof style?.color === 'string' ? style.color : null,
        fontSizeDelta: typeof style?.fontSize === 'string' ? Number(/([+-]?\d+(?:\.\d+)?)px/.exec(style.fontSize)?.[1] ?? source.fontSizeDelta ?? 0) : 0,
        link: href ? noteId ? { note: { noteId, title: typeof previousNote.title === 'string' ? previousNote.title : node.text } } : { url: { _0: href } } : null,
      };
      output.push(run); return;
    }
    node.content?.forEach((child, index) => {
      if (node.type === 'doc' && index > 0) visit({ type: 'hardBreak' });
      visit(child);
    });
  };
  visit(document);
  return output;
}
export interface BlockTextSelection {
  from: number;
  to: number;
}
export type BlockFocusTarget =
  | { blockId: string; from: number; to: number; seq: number }
  | { blockId: string; edge: 'start' | 'end'; left?: number; seq: number };
export interface BlockMarkdownMatch {
  type: BlockType;
  isChecked?: boolean;
  codeLanguage?: string;
  removeLength: number;
}

function docText(doc: ProseMirrorNode, from = 0, to = doc.content.size): string {
  const safeFrom = Math.max(0, Math.min(from, doc.content.size));
  const safeTo = Math.max(safeFrom, Math.min(to, doc.content.size));
  return doc.textBetween(safeFrom, safeTo, '\n', '\n');
}
function docOffset(doc: ProseMirrorNode, pos: number): number {
  return docText(doc, 0, pos).length;
}
function offsetToPmPos(doc: ProseMirrorNode, targetOffset: number): number {
  const max = Math.max(1, doc.content.size - 1);
  if (targetOffset <= 0) return 1;
  let seen = 0;
  let result = max;
  let found = false;
  doc.nodesBetween(0, doc.content.size, (node, pos) => {
    if (found) return false;
    if (node.isText && node.text) {
      if (seen + node.text.length >= targetOffset) {
        result = pos + (targetOffset - seen);
        found = true;
        return false;
      }
      seen += node.text.length;
    } else if (node.type.name === 'hardBreak') {
      if (seen + 1 >= targetOffset) {
        result = pos + node.nodeSize;
        found = true;
        return false;
      }
      seen += 1;
    }
    return true;
  });
  return Math.max(1, Math.min(max, result));
}
function detectBlockPrefixOnSpace(before: string): BlockMarkdownMatch | null {
  const normalized = before.replace(/\u00A0/g, ' ');
  if (normalized === '###') return { type: 'heading3', removeLength: before.length };
  if (normalized === '##') return { type: 'heading2', removeLength: before.length };
  if (normalized === '#') return { type: 'heading1', removeLength: before.length };
  if (normalized === '[]' || normalized === '[ ]') return { type: 'todo', isChecked: false, removeLength: before.length };
  if (normalized === '[x]' || normalized === '[X]') return { type: 'todo', isChecked: true, removeLength: before.length };
  if (normalized === '-' || normalized === '*') return { type: 'bulletList', removeLength: before.length };
  if (normalized === '1.') return { type: 'numberedList', removeLength: before.length };
  if (normalized === '>>') return { type: 'toggle', removeLength: before.length };
  if (normalized === '>') return { type: 'quote', removeLength: before.length };
  if (normalized.startsWith('```') && normalized.length >= 3) {
    return { type: 'codeBlock', codeLanguage: normalized.slice(3).trim() || undefined, removeLength: before.length };
  }
  return null;
}

function placeholderForBlockType(type: BlockType): string {
  switch (type) {
    case 'heading1': return t('标题 1', 'Heading 1');
    case 'heading2': return t('标题 2', 'Heading 2');
    case 'heading3': return t('标题 3', 'Heading 3');
    case 'bulletList':
    case 'numberedList': return t('列表项', 'List item');
    case 'todo': return t('待办事项', 'To-do');
    case 'toggle': return t('折叠标题', 'Toggle');
    case 'quote': return t('引用内容…', 'Quote…');
    case 'callout': return t('输入提示内容…', 'Type callout text…');
    default: return t("输入 '/' 选择块类型", "Type '/' for commands");
  }
}

export function RichBlockInput({ block, focused, focusTarget, readOnly = false, beforeFlush, onChange, onSelectionChange, onEnter, onBoundary, onIndent, onFocus, onOpenNote, onSlashKey, onMarkdownConvert }: {
  block: PageBlock; focused?: boolean; focusTarget?: BlockFocusTarget; readOnly?: boolean;
  beforeFlush?: Set<() => void>;
  onChange: (text: string, runs: TextRun[], beforeSelection: BlockTextSelection, textGroup: symbol) => void;
  onSelectionChange?: (selection: BlockTextSelection) => void;
  onEnter: (selection: BlockTextSelection) => void;
  onBoundary: (key: string, offset: number, left?: number) => boolean;
  onIndent: (delta: number) => void;
  onFocus: () => void; onOpenNote?: (id: string) => void; onSlashKey?: (key: string) => boolean;
  onMarkdownConvert?: (match: Omit<BlockMarkdownMatch, 'removeLength'>, remainingText: string, remainingRuns: TextRun[], beforeSelection?: BlockTextSelection) => void;
}) {
  const latest = useRef({ onChange, onSelectionChange, onEnter, onBoundary, onIndent, onFocus, onOpenNote, onSlashKey, onMarkdownConvert, block, readOnly });
  latest.current = { onChange, onSelectionChange, onEnter, onBoundary, onIndent, onFocus, onOpenNote, onSlashKey, onMarkdownConvert, block, readOnly };
  const lastExternalSig = useRef(JSON.stringify([block.text, block.richRuns]));
  const preDocSelection = useRef<BlockTextSelection>({ from: 0, to: 0 });
  const typing = useRef<{ group: symbol; kind: string; caret: number } | null>(null);
  const appliedFocusSeq = useRef(-1);
  const convertingRef = useRef(false);
  const composingRef = useRef(false);
  const compositionTimer = useRef<number | null>(null);
  const pendingCompositionView = useRef<import('@tiptap/pm/view').EditorView | null>(null);
  const commitComposedView = (view: import('@tiptap/pm/view').EditorView) => {
    if (view.isDestroyed || convertingRef.current || latest.current.readOnly) return;
    const runs = documentRuns(view.state.doc.toJSON());
    const plain = runs.map(run => run.text).join('');
    const sig = JSON.stringify([plain, runs]);
    if (sig === lastExternalSig.current) return;
    lastExternalSig.current = sig;
    const before = preDocSelection.current;
    const after = {
      from: docOffset(view.state.doc, view.state.selection.from),
      to: docOffset(view.state.doc, view.state.selection.to),
    };
    latest.current.onChange(plain, runs, before, Symbol());
    latest.current.onSelectionChange?.(after);
  };
  const flushComposing = useCallback(() => {
    if (compositionTimer.current === null && !composingRef.current) return;
    if (compositionTimer.current !== null) {
      window.clearTimeout(compositionTimer.current);
      compositionTimer.current = null;
    }
    const view = pendingCompositionView.current;
    pendingCompositionView.current = null;
    composingRef.current = false;
    if (view) commitComposedView(view);
  }, []);
  useEffect(() => {
    const unregister = registerWorkspaceFlush(flushComposing, { priority: -5 });
    beforeFlush?.add(flushComposing);
    return () => {
      unregister();
      beforeFlush?.delete(flushComposing);
      flushComposing();
    };
  }, [beforeFlush, flushComposing]);
  const [selection, setSelection] = useState(false), [linkOpen, setLinkOpen] = useState(false), [linkDraft, setLinkDraft] = useState(''), [linkError, setLinkError] = useState(''), [formatOpen, setFormatOpen] = useState(false), [textColorOpen, setTextColorOpen] = useState(false);
  const editorRef = useRef<import('@tiptap/core').Editor | null>(null);
  const [ctxMenu, setCtxMenu] = useState<{ x: number; y: number } | null>(null);
  const [, bumpToolbar] = useState(0);
  const toolbarUiOpenRef = useRef(false);
  toolbarUiOpenRef.current = selection || formatOpen || textColorOpen || linkOpen || ctxMenu !== null;
  const [colorPicker, setColorPicker] = useState<{ kind: SmartColorPaletteKind; origin: { x: number; y: number }; initialHex: string | null; from: number; to: number } | null>(null);
  const tryPrefixConvert = (view: import('@tiptap/pm/view').EditorView, from: number, to: number, inserted: string): boolean => {
    if (latest.current.readOnly || view.composing || !latest.current.onMarkdownConvert || latest.current.block.type !== 'paragraph') return false;
    const replacedText = docText(view.state.doc, from, to);
    const isSpace = (from === to && (inserted === ' ' || inserted === '\u00A0'))
      || (from < to && (inserted.endsWith(' ') || inserted.endsWith('\u00A0')) && inserted.slice(0, -1) === replacedText);
    if (!isSpace) return false;
    const before = docText(view.state.doc, 1, to);
    if (before.includes('\n')) return false;
    const match = detectBlockPrefixOnSpace(before);
    if (!match) return false;
    const after = docText(view.state.doc, to, view.state.doc.content.size);
    if (match.type === 'codeBlock' && after.length > 0) return false;
    const beforeSelection: BlockTextSelection = { from: docOffset(view.state.doc, to), to: docOffset(view.state.doc, to) };
    convertingRef.current = true;
    try {
      const tr = view.state.tr.delete(1, to);
      view.dispatch(tr);
      const remainingText = docText(view.state.doc);
      const nextText = match.type === 'codeBlock' ? '' : remainingText;
      const currentRuns = documentRuns(view.state.doc.toJSON());
      lastExternalSig.current = JSON.stringify([nextText, currentRuns]);
      latest.current.onMarkdownConvert({ type: match.type, isChecked: match.isChecked, codeLanguage: match.codeLanguage }, nextText, currentRuns, beforeSelection);
    } finally {
      convertingRef.current = false;
    }
    return true;
  };
  const extensions = useMemo(() => [
    StarterKit.configure({ heading: false, bulletList: false, orderedList: false, listItem: false, listKeymap: false,
      undoRedo: false, blockquote: false, codeBlock: false, horizontalRule: false, trailingNode: false,
      link: {
        openOnClick: false,
        isAllowedUri: (url, ctx) => /^aexus-note:\/\//i.test(url) || ctx.defaultValidate(url),
      } }),
    RunMetadata, TextStyle, AdaptiveColor, FontSize, AdaptiveHighlight.configure({ multicolor: true }), AexusMath,
    Placeholder.configure({ placeholder: () => latest.current.readOnly ? '' : placeholderForBlockType(latest.current.block.type) }),
    Extension.create({
      name: 'aexusBlockPreSelection',
      addProseMirrorPlugins() {
        return [new Plugin({
          state: {
            init: (_, state) => {
              preDocSelection.current = { from: docOffset(state.doc, state.selection.from), to: docOffset(state.doc, state.selection.to) };
              return null;
            },
            apply: (tr, _prev, oldState) => {
              if (tr.docChanged && !tr.getMeta('appendedTransaction') && !composingRef.current) {
                preDocSelection.current = { from: docOffset(oldState.doc, oldState.selection.from), to: docOffset(oldState.doc, oldState.selection.to) };
              }
              return null;
            },
          },
        })];
      },
    }),
  ], []);
  const editor = useEditor({
    extensions,
    get content() { return toDocument(latest.current.block); }, editable: !readOnly, immediatelyRender: true, shouldRerenderOnTransaction: false,
    onTransaction: ({ editor: instance, transaction }) => {
      if (transaction.storedMarksSet && !transaction.docChanged) typing.current = null;
      if (!instance.state.selection.empty || toolbarUiOpenRef.current) bumpToolbar(value => value + 1);
    },
    editorProps: {
      attributes: { role: 'textbox', 'aria-label': t('块内容', 'Block content'), spellcheck: 'true', 'data-block-input': block.id },
      handleTextInput: (view, from, to, inserted) => tryPrefixConvert(view, from, to, inserted),
      handleKeyDown: (view, event) => {
        if (readOnly || view.composing || isImeEvent(event)) return false;
        if (composingRef.current) flushComposing();
        if (latest.current.onSlashKey?.(event.key)) { event.preventDefault(); event.stopPropagation(); return true; }
        if (event.key === ' ' && !event.metaKey && !event.ctrlKey && !event.altKey && view.state.selection.empty) {
          if (tryPrefixConvert(view, view.state.selection.from, view.state.selection.to, ' ')) {
            event.preventDefault();
            return true;
          }
        }
        if (isModKey(event) && event.shiftKey && !event.altKey && event.key.toLowerCase() === 'x') {
          event.preventDefault();
          editorRef.current?.chain().focus().toggleStrike().run();
          return true;
        }
        if (isNewlineShortcut(event)) {
          event.preventDefault();
          event.stopPropagation();
          editorRef.current?.commands.setHardBreak();
          return true;
        }
        if (isPlainEnter(event)) {
          event.preventDefault();
          const { doc, selection } = view.state;
          const range = { from: docOffset(doc, selection.from), to: docOffset(doc, selection.to) };
          flushSync(() => latest.current.onEnter(range));
          return true;
        }
        if (!event.metaKey && !event.ctrlKey && !event.altKey && !event.shiftKey && view.state.selection.empty) {
          const { doc, selection } = view.state;
          const boundary = (event.key === 'Backspace' || event.key === 'ArrowLeft') && selection.from === 1
            || (event.key === 'Delete' || event.key === 'ArrowRight') && selection.from === doc.content.size - 1
            || event.key === 'ArrowUp' && view.endOfTextblock('up')
            || event.key === 'ArrowDown' && view.endOfTextblock('down');
          const left = boundary && (event.key === 'ArrowUp' || event.key === 'ArrowDown') ? view.coordsAtPos(selection.from).left : undefined;
          if (boundary && flushSync(() => latest.current.onBoundary(event.key, docOffset(doc, selection.from), left))) {
            event.preventDefault();
            return true;
          }
        }
        if (event.key === 'Tab') { event.preventDefault(); latest.current.onIndent(event.shiftKey ? -1 : 1); return true; }
        return false;
      },
      handleDOMEvents: {
        compositionstart: view => {
          composingRef.current = true;
          pendingCompositionView.current = view;
          if (compositionTimer.current !== null) { window.clearTimeout(compositionTimer.current); compositionTimer.current = null; }
          preDocSelection.current = {
            from: docOffset(view.state.doc, view.state.selection.from),
            to: docOffset(view.state.doc, view.state.selection.to),
          };
          return false;
        },
        compositionend: view => {
          typing.current = null;
          pendingCompositionView.current = view;
          if (compositionTimer.current !== null) { window.clearTimeout(compositionTimer.current); compositionTimer.current = null; }
          let retries = 0;
          const flushComposed = () => {
            compositionTimer.current = null;
            if (view.isDestroyed || convertingRef.current || latest.current.readOnly) {
              composingRef.current = false;
              pendingCompositionView.current = null;
              return;
            }
            // ProseMirror keeps view.composing true briefly across Safari/WKWebView's grace period; cap retries to prevent timer leaks.
            if (view.composing && retries < 20) {
              retries += 1;
              compositionTimer.current = window.setTimeout(flushComposed, 25);
              return;
            }
            composingRef.current = false;
            pendingCompositionView.current = null;
            commitComposedView(view);
          };
          queueMicrotask(flushComposed);
          return false;
        },
      },
      handlePaste: (view, event) => {
        if (latest.current.readOnly || view.composing || !event.clipboardData) return false;
        const raw = event.clipboardData.getData('text/plain');
        if (!raw) return false;
        const normalized = raw.replace(/\r\n?/g, '\n').replace(/\uFFFC/g, '');
        if (!normalized) return false;
        const hasMarkup = looksLikeMarkdownOrLaTeX(normalized, true)
          || /<br\s*\/?>/i.test(normalized)
          || /(?<![A-Za-z0-9])_[^_\s](?:[^_\n]*[^_\s])?_(?![A-Za-z0-9])|\*[^*\s](?:[^*\n]*[^*\s])?\*/.test(normalized);
        if (!hasMarkup) return false;
        const instance = editorRef.current;
        if (!instance || instance.isDestroyed) return false;
        const parsed = parseCellMarkdown(normalized) as unknown as TextRun[];
        const content = parsed.flatMap(runNodes);
        if (!content.length) return false;
        event.preventDefault();
        event.stopPropagation();
        instance.chain().focus().insertContent(content).run();
        return true;
      },
      handleClick: (_view, _position, event) => {
        const anchor = (event.target as Element)?.closest('a');
        const href = anchor?.getAttribute('href');
        if (!href || (!event.metaKey && !event.ctrlKey)) return false;
        if (href.startsWith('aexus-note://')) { latest.current.onOpenNote?.(href.slice('aexus-note://'.length)); return true; }
        if (/^(https?:\/\/|mailto:)/i.test(href)) { window.open(href, '_blank', 'noopener,noreferrer'); return true; }
        return false;
      },
    },
    onUpdate: ({ editor: instance, transaction }) => {
      if (instance.view.composing || convertingRef.current) return;
      const runs = documentRuns(instance.getJSON());
      const plain = runs.map(run => run.text).join('');
      if (latest.current.block.type === 'paragraph' && (plain === '---' || plain === '***') && latest.current.onMarkdownConvert && !latest.current.readOnly) {
        const beforeSelection = { ...preDocSelection.current };
        convertingRef.current = true;
        try {
          instance.view.dispatch(instance.state.tr.delete(1, instance.state.doc.content.size - 1));
        } finally {
          convertingRef.current = false;
        }
        lastExternalSig.current = JSON.stringify(['', []]);
        latest.current.onMarkdownConvert({ type: 'divider' }, '', [], beforeSelection);
        return;
      }
      const sig = JSON.stringify([plain, runs]);
      if (sig === lastExternalSig.current) return;
      lastExternalSig.current = sig;
      // Only adjacent typing or consecutive deletions share one page undo step.
      // A replacement starts a new typing group. Pastes and formatting stand alone.
      const before = preDocSelection.current;
      const after = { from: docOffset(instance.state.doc, instance.state.selection.from),
        to: docOffset(instance.state.doc, instance.state.selection.to) };
      const previous = typing.current;
      const selected = before.from !== before.to;
      const kind = after.from > before.from ? 'insert' : after.from < before.from ? 'backspace' : 'delete';
      const isolated = transaction.getMeta('uiEvent') || transaction.getMeta('composition') || after.from !== after.to
        || (selected ? kind !== 'insert' : transaction.before.content.size === instance.state.doc.content.size);
      const group = !isolated && !selected && previous?.kind === kind && previous.caret === before.from ? previous.group : Symbol();
      typing.current = isolated ? null : { group, kind, caret: after.from };
      latest.current.onChange(plain, runs, before, group);
      latest.current.onSelectionChange?.(after);
    },
    onSelectionUpdate: ({ editor: instance, transaction }) => {
      if (!transaction.docChanged) typing.current = null;
      setSelection(!instance.state.selection.empty);
      latest.current.onSelectionChange?.({
        from: docOffset(instance.state.doc, instance.state.selection.from),
        to: docOffset(instance.state.doc, instance.state.selection.to),
      });
    },
    onFocus: ({ editor: instance }) => {
      latest.current.onFocus();
      latest.current.onSelectionChange?.({
        from: docOffset(instance.state.doc, instance.state.selection.from),
        to: docOffset(instance.state.doc, instance.state.selection.to),
      });
    },
    onBlur: () => { typing.current = null; setSelection(false); },
  }, [block.id, readOnly]);
  editorRef.current = editor;
  useEffect(() => {
    if (!editor || editor.isDestroyed) return;
    editor.view.dispatch(editor.state.tr.setMeta('placeholder', true).setMeta('addToHistory', false));
  }, [block.type, editor]);
  useLayoutEffect(() => {
    if (!editor || editor.isDestroyed || editor.view.composing || composingRef.current) return;
    const sig = JSON.stringify([block.text, block.richRuns]);
    if (sig === lastExternalSig.current) return;
    lastExternalSig.current = sig;
    const prevFrom = docOffset(editor.state.doc, editor.state.selection.from);
    const prevTo = docOffset(editor.state.doc, editor.state.selection.to);
    const wasFocused = editor.view.hasFocus();
    editor.commands.setContent(toDocument(block), { emitUpdate: false });
    if (wasFocused && (!focusTarget || focusTarget.seq === appliedFocusSeq.current)) {
      const pmFrom = offsetToPmPos(editor.state.doc, prevFrom);
      const pmTo = offsetToPmPos(editor.state.doc, prevTo);
      editor.view.dispatch(editor.state.tr.setSelection(TextSelection.create(editor.state.doc, pmFrom, pmTo)).setMeta('addToHistory', false));
    }
  }, [block.text, block.richRuns, editor, focusTarget]);
  useLayoutEffect(() => {
    if (readOnly || !focused || !editor || editor.isDestroyed) return;
    const matchingTarget = focusTarget?.blockId === block.id ? focusTarget : undefined;
    const hasNewRequest = matchingTarget !== undefined && matchingTarget.seq !== appliedFocusSeq.current;
    if (!hasNewRequest && editor.view.hasFocus()) return;
    if (matchingTarget !== undefined) appliedFocusSeq.current = matchingTarget.seq;
    const doc = editor.state.doc;
    const max = Math.max(1, doc.content.size - 1);
    let pmFrom = max, pmTo = max;
    if (matchingTarget && 'edge' in matchingTarget) {
      pmFrom = matchingTarget.edge === 'start' ? 1 : max;
      if (matchingTarget.left !== undefined) {
        const line = editor.view.coordsAtPos(pmFrom);
        const hit = editor.view.posAtCoords({ left: matchingTarget.left, top: (line.top + line.bottom) / 2 });
        if (hit) pmFrom = Math.max(1, Math.min(max, hit.pos));
      }
      pmTo = pmFrom;
    } else if (matchingTarget) {
      pmFrom = offsetToPmPos(doc, matchingTarget.from);
      pmTo = offsetToPmPos(doc, matchingTarget.to);
    }
    editor.view.dispatch(editor.state.tr.setSelection(TextSelection.create(doc, pmFrom, pmTo)).setMeta('addToHistory', false));
    if (!editor.view.hasFocus()) editor.view.focus();
    if (hasNewRequest) editor.view.dispatch(editor.state.tr.scrollIntoView());
    latest.current.onSelectionChange?.({ from: docOffset(doc, pmFrom), to: docOffset(doc, pmTo) });
  }, [block.id, focused, focusTarget, editor, readOnly]);
  const targetRange = () => {
    if (!editor || editor.isDestroyed) return null;
    const { from, to, empty } = editor.state.selection;
    if (!empty) return { from, to };
    const size = editor.state.doc.content.size;
    return size > 2 ? { from: 1, to: size - 1 } : { from, to };
  };
  const applyInlineFormat = (action: InlineFormatAction, range = targetRange()) => {
    if (!editor || editor.isDestroyed || readOnly || !range) return;
    const chain = editor.chain().focus().setTextSelection(range);
    if (action === 'bold') chain.toggleBold().run();
    else if (action === 'italic') chain.toggleItalic().run();
    else if (action === 'underline') chain.toggleUnderline().run();
    else if (action === 'strike') chain.toggleStrike().run();
    else if (action === 'inlineCode') chain.toggleCode().run();
    else if (action === 'clearFormatting') chain.unsetAllMarks().run();
  };
  const applyBlockTextColor = (hex: string | null, range = targetRange(), shouldFocus = true) => {
    if (!editor || editor.isDestroyed || readOnly || !range) return;
    const base = editor.chain();
    const chain = (shouldFocus ? base.focus() : base).setTextSelection(range);
    if (hex) chain.setColor(hex).run();
    else chain.unsetColor().run();
  };
  const applyBlockHighlight = (hex: string | null, range = targetRange(), shouldFocus = true) => {
    if (!editor || editor.isDestroyed || readOnly || !range) return;
    const base = editor.chain();
    const chain = (shouldFocus ? base.focus() : base).setTextSelection(range);
    if (hex) chain.setHighlight({ color: hex }).run();
    else chain.unsetHighlight().run();
  };
  const activeTextColor = (editor?.getAttributes('textStyle')?.color as string | undefined) ?? null;
  const activeHighlightColor = (editor?.getAttributes('highlight')?.color as string | undefined) ?? null;
  const activeFormats = new Set<InlineFormatAction>();
  if (editor?.isActive('bold')) activeFormats.add('bold');
  if (editor?.isActive('italic')) activeFormats.add('italic');
  if (editor?.isActive('underline')) activeFormats.add('underline');
  if (editor?.isActive('strike')) activeFormats.add('strike');
  if (editor?.isActive('code')) activeFormats.add('inlineCode');
  const mod = modifierLabel();
  const hasSelection = !!editor && !editor.state.selection.empty;
  const pastePlain = () => {
    if (!editor || editor.isDestroyed || readOnly) return;
    void readClipboardText().then(raw => {
      if (!raw || editor.isDestroyed || readOnly) return;
      const lines = raw.replace(/\r\n?/g, '\n').split('\n');
      const { schema } = editor.state;
      const nodes: ProseMirrorNode[] = [];
      const hardBreak = schema.nodes.hardBreak;
      lines.forEach((line, index) => {
        if (index > 0 && hardBreak) nodes.push(hardBreak.create());
        if (line) nodes.push(schema.text(line));
      });
      if (!nodes.length) return;
      editor.view.focus();
      editor.view.dispatch(editor.state.tr.replaceSelection(new Slice(Fragment.fromArray(nodes), 0, 0)).setMeta('uiEvent', 'paste').scrollIntoView());
    }).catch(() => undefined);
  };
  const cutSelection = () => {
    if (!editor || editor.isDestroyed || editor.state.selection.empty) return;
    const { from, to } = editor.state.selection;
    const plain = editor.state.doc.textBetween(from, to, '\n', '\n');
    if (document.execCommand?.('cut')) return;
    const docAtCopy = editor.state.doc;
    void writeClipboardText(plain).then(() => {
      if (editor.isDestroyed || readOnly || editor.state.doc !== docAtCopy) return;
      editor.view.dispatch(editor.state.tr.delete(from, to).setMeta('uiEvent', 'cut').scrollIntoView());
    }).catch(() => undefined);
  };
  const ctxItems: ContextMenuEntry[] = editor ? [
    { id: 'cut', label: t('剪切', 'Cut'), icon: <Scissors size={13} />, shortcut: `${mod}X`, disabled: !hasSelection, onSelect: cutSelection },
    { id: 'copy', label: t('拷贝', 'Copy'), icon: <Copy size={13} />, shortcut: `${mod}C`, disabled: !hasSelection, onSelect: () => { if (!document.execCommand?.('copy')) void writeClipboardText(editor.state.doc.textBetween(editor.state.selection.from, editor.state.selection.to, '\n')).catch(() => undefined); } },
    { id: 'paste', label: t('粘贴', 'Paste'), icon: <Clipboard size={13} />, shortcut: `${mod}V`, onSelect: () => { if (!document.execCommand?.('paste')) pastePlain(); } },
    { id: 'paste-plain', label: t('粘贴并匹配样式', 'Paste and Match Style'), shortcut: isMac() ? '⇧⌥⌘V' : 'Ctrl+Shift+V', onSelect: pastePlain },
    { type: 'separator' },
    { id: 'select-all', label: t('全选', 'Select All'), shortcut: `${mod}A`, onSelect: () => { editor.chain().focus().selectAll().run(); } },
  ] : [];
  return <div className="ax-rich-block"
    onMouseDown={event => {
      if (event.button === 2 && editor && !editor.isDestroyed && !editor.state.selection.empty) {
        const hit = editor.view.posAtCoords({ left: event.clientX, top: event.clientY });
        const { from, to } = editor.state.selection;
        if (hit && hit.pos >= from && hit.pos <= to) event.preventDefault();
      }
    }}
    onContextMenu={event => {
      if (readOnly || !editor || editor.isDestroyed) return;
      event.preventDefault();
      event.stopPropagation();
      setColorPicker(null);
      setCtxMenu({ x: event.clientX, y: event.clientY });
    }}>
    {!readOnly && !ctxMenu && (selection || linkOpen || formatOpen || textColorOpen) && <div className="ax-inline-toolbar" onPointerDown={event => { if (!(event.target as Element).closest('input')) event.preventDefault(); }}>
      <IconButton icon={Bold} label={t('粗体', 'Bold')} active={editor.isActive('bold')} onClick={() => { editor.chain().focus().toggleBold().run(); }} />
      <IconButton icon={Italic} label={t('斜体', 'Italic')} active={editor.isActive('italic')} onClick={() => { editor.chain().focus().toggleItalic().run(); }} />
      <IconButton icon={Underline} label={t('下划线', 'Underline')} active={editor.isActive('underline')} onClick={() => { editor.chain().focus().toggleUnderline().run(); }} />
      <IconButton icon={Strikethrough} label={t('删除线', 'Strikethrough')} active={editor.isActive('strike')} onClick={() => { editor.chain().focus().toggleStrike().run(); }} />
      <IconButton icon={Code} label={t('行内代码', 'Inline Code')} active={editor.isActive('code')} onClick={() => { editor.chain().focus().toggleCode().run(); }} />
      <Popover open={textColorOpen} onOpenChange={setTextColorOpen} title={t('文字颜色', 'Text Color')}
        label={<span className="ax-inline-color-letter">A<i style={{ background: activeTextColor ?? 'currentColor' }} /></span>} width={290}>{close => <div className="ax-block-color-popover">
          <SmartColorStrip title={t('文字颜色', 'Text Color')} kind="textColor" activeHex={activeTextColor}
            onPickColor={hex => { applyBlockTextColor(hex); close(); }}
            onOpenUniversalPicker={origin => { const r = targetRange(); close(); if (r) setColorPicker({ kind: 'textColor', origin, initialHex: activeTextColor, ...r }); }} />
        </div>}</Popover>
      <Popover open={formatOpen} onOpenChange={setFormatOpen} title={t('高亮颜色', 'Highlight Color')} label={<Highlighter size={14} />} width={290}>{close => <div className="ax-block-color-popover">
          <SmartColorStrip title={t('高亮', 'Highlight')} kind="highlight" activeHex={activeHighlightColor}
            onPickColor={hex => { applyBlockHighlight(hex); close(); }}
            onOpenUniversalPicker={origin => { const r = targetRange(); close(); if (r) setColorPicker({ kind: 'highlight', origin, initialHex: activeHighlightColor, ...r }); }} />
        </div>}</Popover>
      <Popover open={linkOpen} onOpenChange={open => { setLinkOpen(open); setLinkError(''); if (open) setLinkDraft(String(editor.getAttributes('link').href ?? '')); }}
        title={t('链接', 'Link')} label={<Link2 size={14} />} width={300}>{close => <form className="ax-control-popover" onSubmit={event => {
          event.preventDefault();
          const raw = linkDraft.trim();
          let href = raw;
          if (href && !/^(https?:\/\/|mailto:|aexus-note:\/\/)/i.test(href)) {
            if (/^[a-z][a-z0-9+.-]*:/i.test(href)) {
              setLinkError(t('仅支持 http(s)、mailto 或 aexus-note 链接', 'Only http(s), mailto, or aexus-note URLs are supported'));
              return;
            }
            href = `https://${href}`;
          }
          setLinkError('');
          if (href) editor.chain().focus().extendMarkRange('link').setLink({ href }).run();
          else editor.chain().focus().extendMarkRange('link').unsetLink().run();
          close();
        }}><input value={linkDraft} onChange={event => { setLinkDraft(event.target.value); if (linkError) setLinkError(''); }} placeholder="https://" aria-label={t('链接地址', 'Link URL')}
          onKeyDown={event => { if (event.key === 'Enter' && isImeEvent(event)) event.preventDefault(); }} />
          {linkError && <p className="ax-inline-error" role="alert">{linkError}</p>}
          <button className="ax-primary-button">{t('应用', 'Apply')}</button></form>}</Popover>
    </div>}
    <EditorContent editor={editor} />
    {ctxMenu && editor && !editor.isDestroyed && !readOnly && <InlineFormatColorMenu
      point={ctxMenu}
      activeFormats={activeFormats}
      activeTextColor={activeTextColor}
      activeHighlightColor={activeHighlightColor}
      onFormat={action => applyInlineFormat(action)}
      onTextColor={hex => applyBlockTextColor(hex)}
      onHighlightColor={hex => applyBlockHighlight(hex)}
      onOpenCustomColor={(kind, origin) => {
        const range = targetRange();
        if (range) setColorPicker({ kind, origin, initialHex: kind === 'textColor' ? activeTextColor : activeHighlightColor, ...range });
      }}
      items={ctxItems}
      onClose={() => setCtxMenu(null)}
    />}
    {colorPicker && editor && !editor.isDestroyed && !readOnly && <UniversalColorPicker
      anchor={colorPicker.origin}
      initialHex={colorPicker.initialHex}
      kind={colorPicker.kind}
      title={colorPicker.kind === 'textColor' ? t('自定义文字颜色', 'Custom Text Color') : t('自定义高亮颜色', 'Custom Highlight Color')}
      onChange={hex => {
        const range = { from: Math.min(colorPicker.from, editor.state.doc.content.size), to: Math.min(colorPicker.to, editor.state.doc.content.size) };
        if (colorPicker.kind === 'textColor') applyBlockTextColor(hex, range, false);
        else applyBlockHighlight(hex, range, false);
      }}
      onCommit={hex => {
        recordColorUsage(colorPicker.kind, hex);
        const range = { from: Math.min(colorPicker.from, editor.state.doc.content.size), to: Math.min(colorPicker.to, editor.state.doc.content.size) };
        if (colorPicker.kind === 'textColor') applyBlockTextColor(hex, range);
        else applyBlockHighlight(hex, range);
      }}
      onReset={() => {
        const range = { from: Math.min(colorPicker.from, editor.state.doc.content.size), to: Math.min(colorPicker.to, editor.state.doc.content.size) };
        if (colorPicker.kind === 'textColor') applyBlockTextColor(null, range);
        else applyBlockHighlight(null, range);
      }}
      onClose={() => setColorPicker(null)}
    />}
  </div>;
}
