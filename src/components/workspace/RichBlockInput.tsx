import { useEffect, useRef, useState } from 'react';
import { EditorContent, Mark, useEditor } from '@tiptap/react';
import type { JSONContent } from '@tiptap/react';
import StarterKit from '@tiptap/starter-kit';
import { Color, FontSize, TextStyle } from '@tiptap/extension-text-style';
import Highlight from '@tiptap/extension-highlight';
import Placeholder from '@tiptap/extension-placeholder';
import { Bold, Code, Highlighter, Italic, Link2, Strikethrough, Underline } from 'lucide-react';
import type { PageBlock, TextRun } from './domain';
import { newId, object } from './domain';
import { IconButton, Popover, t } from './ui';

const highlightColors: Record<string, string> = { purple: '#EBD9FA', pink: '#FFD6E0', orange: '#FFE5C2', mint: '#CCF5F2', blue: '#D1E7FF' };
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
  return run.text.split('\n').flatMap((part, index) => [...(index ? [{ type: 'hardBreak' }] : []), ...(part ? [{ type: 'text', text: part, marks }] : [])]);
}
function toDocument(block: PageBlock): JSONContent {
  const runs = block.richRuns.length && (!block.text || block.richRuns.map(run => run.text).join('') === block.text) ? block.richRuns
    : [{ id: newId(), text: block.text, isBold: false, isItalic: false, isUnderline: false, isStrikethrough: false, isInlineCode: false, fontSizeDelta: 0 }];
  return { type: 'doc', content: [{ type: 'paragraph', content: runs.flatMap(runNodes) }] };
}
export function documentRuns(document: JSONContent): TextRun[] {
  const output: TextRun[] = [], usedIds = new Set<string>();
  const visit = (node: JSONContent) => {
    if (node.type === 'hardBreak') {
      output.push({ id: newId(), text: '\n', isBold: false, isItalic: false, isUnderline: false, isStrikethrough: false, isInlineCode: false, fontSizeDelta: 0 }); return;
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
export function RichBlockInput({ block, focused, readOnly = false, onChange, onEnter, onBackspace, onIndent, onFocus, onOpenNote, onSlashKey }: {
  block: PageBlock; focused?: boolean; readOnly?: boolean; onChange: (text: string, runs: TextRun[]) => void;
  onEnter: (from: number, to: number) => void; onBackspace: () => void; onIndent: (delta: number) => void;
  onFocus: () => void; onOpenNote?: (id: string) => void; onSlashKey?: (key: string) => boolean;
}) {
  const latest = useRef({ onChange, onEnter, onBackspace, onIndent, onFocus, onOpenNote, onSlashKey });
  latest.current = { onChange, onEnter, onBackspace, onIndent, onFocus, onOpenNote, onSlashKey };
  const [selection, setSelection] = useState(false), [linkOpen, setLinkOpen] = useState(false), [linkDraft, setLinkDraft] = useState(''), [formatOpen, setFormatOpen] = useState(false);
  const editor = useEditor({
    extensions: [
      StarterKit.configure({ heading: false, bulletList: false, orderedList: false, listItem: false, listKeymap: false,
        blockquote: false, codeBlock: false, horizontalRule: false, trailingNode: false,
        link: { openOnClick: false, protocols: ['aexus-note'] } }),
      RunMetadata, TextStyle, Color, FontSize, Highlight.configure({ multicolor: true }),
      Placeholder.configure({ placeholder: readOnly ? '' : block.type === 'callout'
        ? t('输入提示内容…', 'Type callout text…') : t("输入 '/' 选择块类型", "Type '/' for commands") }),
    ],
    content: toDocument(block), editable: !readOnly, immediatelyRender: true, shouldRerenderOnTransaction: true,
    editorProps: {
      attributes: { role: 'textbox', 'aria-label': t('块内容', 'Block content'), spellcheck: 'true', 'data-block-input': block.id },
      handleKeyDown: (view, event) => {
        if (readOnly || event.isComposing || event.keyCode === 229) return false;
        if (latest.current.onSlashKey?.(event.key)) { event.preventDefault(); event.stopPropagation(); return true; }
        if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k') { event.preventDefault(); setLinkDraft(String(view.state.selection.$from.marks().find(mark => mark.type.name === 'link')?.attrs.href ?? '')); setLinkOpen(true); return true; }
        if (event.key === 'Enter' && !event.shiftKey) {
          const from = view.state.doc.textBetween(0, view.state.selection.from, '\n').length;
          const to = view.state.doc.textBetween(0, view.state.selection.to, '\n').length;
          event.preventDefault(); latest.current.onEnter(from, to); return true;
        }
        if (event.key === 'Backspace' && view.state.selection.empty && view.state.selection.from === 1) { event.preventDefault(); latest.current.onBackspace(); return true; }
        if (event.key === 'Tab') { event.preventDefault(); latest.current.onIndent(event.shiftKey ? -1 : 1); return true; }
        return false;
      },
      handleClick: (_view, _position, event) => {
        const anchor = (event.target as Element)?.closest('a');
        const href = anchor?.getAttribute('href');
        if (!href || (!event.metaKey && !event.ctrlKey)) return false;
        if (href.startsWith('aexus-note://')) { latest.current.onOpenNote?.(href.slice('aexus-note://'.length)); return true; }
        if (/^https?:\/\//i.test(href)) { window.open(href, '_blank', 'noopener,noreferrer'); return true; }
        return false;
      },
    },
    onUpdate: ({ editor }) => { const runs = documentRuns(editor.getJSON()); latest.current.onChange(runs.map(run => run.text).join(''), runs); },
    onSelectionUpdate: ({ editor }) => setSelection(!editor.state.selection.empty),
    onFocus: () => latest.current.onFocus(),
    onBlur: () => setSelection(false),
  }, [block.id, block.type, readOnly]);
  useEffect(() => {
    if (!editor || editor.isFocused) return;
    const current = documentRuns(editor.getJSON()).map(run => run.text).join('');
    if (current !== block.text) editor.commands.setContent(toDocument(block), { emitUpdate: false });
  }, [block.text, block.richRuns, editor]);
  useEffect(() => { if (!readOnly && focused && editor && !editor.isFocused) editor.commands.focus('end'); }, [focused, editor, readOnly]);
  return <div className="ax-rich-block">
    {!readOnly && (selection || linkOpen || formatOpen) && <div className="ax-inline-toolbar" onPointerDown={event => { if (!(event.target as Element).closest('input')) event.preventDefault(); }}>
      <IconButton icon={Bold} label={t('粗体', 'Bold')} active={editor.isActive('bold')} onClick={() => { editor.chain().focus().toggleBold().run(); }} />
      <IconButton icon={Italic} label={t('斜体', 'Italic')} active={editor.isActive('italic')} onClick={() => { editor.chain().focus().toggleItalic().run(); }} />
      <IconButton icon={Underline} label={t('下划线', 'Underline')} active={editor.isActive('underline')} onClick={() => { editor.chain().focus().toggleUnderline().run(); }} />
      <IconButton icon={Strikethrough} label={t('删除线', 'Strikethrough')} active={editor.isActive('strike')} onClick={() => { editor.chain().focus().toggleStrike().run(); }} />
      <IconButton icon={Code} label={t('行内代码', 'Inline Code')} active={editor.isActive('code')} onClick={() => { editor.chain().focus().toggleCode().run(); }} />
      <Popover open={formatOpen} onOpenChange={setFormatOpen} title={t('高亮颜色', 'Highlight Color')} label={<Highlighter size={14} />} width={190}>{close => <div className="ax-swatch-row">
        {Object.entries(highlightColors).map(([name, color]) => <button key={name} aria-label={name} style={{ background: color }}
          onClick={() => { editor.chain().focus().toggleHighlight({ color }).run(); close(); }} />)}</div>}</Popover>
      <Popover open={linkOpen} onOpenChange={open => { setLinkOpen(open); if (open) setLinkDraft(String(editor.getAttributes('link').href ?? '')); }}
        title={t('链接', 'Link')} label={<Link2 size={14} />} width={300}>{close => <form className="ax-control-popover" onSubmit={event => {
          event.preventDefault(); const href = linkDraft.trim();
          if (href && !/^(https?:\/\/|mailto:|aexus-note:\/\/)/i.test(href)) return;
          if (href) editor.chain().focus().extendMarkRange('link').setLink({ href }).run();
          else editor.chain().focus().extendMarkRange('link').unsetLink().run();
          close();
        }}><input value={linkDraft} onChange={event => setLinkDraft(event.target.value)} placeholder="https://" aria-label={t('链接地址', 'Link URL')} />
          <button className="ax-primary-button">{t('应用', 'Apply')}</button></form>}</Popover>
    </div>}
    <EditorContent editor={editor} />
  </div>;
}
