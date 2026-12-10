import { useEffect, useRef, useState } from 'react';
import type { CSSProperties, ReactNode } from 'react';
import { ArrowDown, ArrowUp, Check, ChevronDown, ChevronRight, Copy, GripVertical, IndentDecrease, IndentIncrease, Palette, Plus, Trash2 } from 'lucide-react';
import type { BlockType, PageBlock, TextRun } from './domain';
import { makeBlock, newId } from './domain';
import { cloneBlock, sliceRuns, walkBlocks } from './blockTreeModel';
import { blockCommands, blockTones, slashCategories, slashCommands, SlashMenu } from './BlockMenu';
import type { BlockCommand, SlashCategory } from './BlockMenu';
import { CodeBlock, EquationBlock, InlineDatabaseBlock, ReferenceBlock, SimpleTable, SyncedBlock } from './BlockEmbeds';
import type { BlockContext } from './BlockEmbeds';
import { RichBlockInput } from './RichBlockInput';
import { IconButton, MenuRow, Popover, t } from './ui';

const calloutTones = [
  ['blue', '#007AFF'], ['green', '#34C759'], ['yellow', '#E5A900'], ['orange', '#FF9500'],
  ['purple', '#AF52DE'], ['red', '#FF3B30'], ['gray', '#8E8E93'],
] as const;
const blockMime = 'application/x-aexus-page-block';
const plainRuns = (text: string): TextRun[] => text ? [{ id: newId(), text, isBold: false, isItalic: false, isUnderline: false, isStrikethrough: false, isInlineCode: false, fontSizeDelta: 0 }] : [];
const textTypes: BlockType[] = ['paragraph', 'heading1', 'heading2', 'heading3', 'todo', 'bulletList', 'numberedList', 'toggle', 'callout', 'quote'];
interface TreeProps {
  blocks: PageBlock[]; onChange: (blocks: PageBlock[]) => void; context: BlockContext;
  focusedId: string | null; onFocus: (id: string) => void; depth?: number; readOnly?: boolean;
  onMove: (id: string, targetId: string) => void;
}
interface RowProps extends TreeProps {
  block: PageBlock; index: number; addedForCommand: boolean; setCommandBlock: (id: string | null) => void;
}
function BlockRow(props: RowProps) {
  const { block, blocks, index, onChange, context, focusedId, onFocus, depth = 0, onMove, readOnly = false } = props;
  const row = useRef<HTMLDivElement>(null);
  const [menuOpen, setMenuOpen] = useState(false), [slashIndex, setSlashIndex] = useState(0), [slashDismissed, setSlashDismissed] = useState(false);
  const [category, setCategory] = useState<SlashCategory>('all');
  const [commandRevision, setCommandRevision] = useState(0);
  const [drop, setDrop] = useState(false), [revealed, setRevealed] = useState(false);
  const [previewExpanded, setPreviewExpanded] = useState<boolean>();
  const expanded = (readOnly ? previewExpanded ?? block.isExpanded : block.isExpanded) || revealed;
  useEffect(() => {
    if (context.revealBlockId && walkBlocks(block.children).some(child => child.id === context.revealBlockId)) setRevealed(true);
  }, [context.revealBlockId, block.children]);
  const query = block.text.startsWith('/') ? block.text.slice(1) : null;
  const typedSlash = query !== null && !/[ \n]/.test(query) && Array.from(query).length <= 24;
  const slash = !readOnly && focusedId === block.id && textTypes.includes(block.type) && !slashDismissed
    && (typedSlash || (props.addedForCommand && !block.text));
  const commands = slash ? slashCommands(query ?? '', category) : [];
  const selected = Math.min(slashIndex, Math.max(0, commands.length - 1));
  const switchCategory = (next: SlashCategory) => { setCategory(next); setSlashIndex(0); };
  const dismiss = () => {
    setSlashDismissed(true);
    switchCategory('all');
    if (props.addedForCommand) props.setCommandBlock(null);
  };
  useEffect(() => { setSlashIndex(0); setSlashDismissed(false); }, [block.text]);
  useEffect(() => {
    if (!slash) setCategory('all');
    if (props.addedForCommand && (block.text || readOnly || focusedId !== block.id)) props.setCommandBlock(null);
  }, [slash, props.addedForCommand, props.setCommandBlock, block.text, readOnly, focusedId, block.id]);
  const update = (next: PageBlock) => onChange(blocks.map(value => value.id === block.id ? next : value));
  const insert = (created: PageBlock, before = false) => {
    const next = [...blocks]; next.splice(index + (before ? 0 : 1), 0, created); onChange(next); onFocus(created.id);
  };
  const remove = () => {
    const next = blocks.filter(value => value.id !== block.id);
    onChange(next.length ? next : [makeBlock()]);
    const target = blocks[index - 1] ?? blocks[index + 1]; if (target) onFocus(target.id);
  };
  const convert = (type: BlockType, action?: BlockCommand) => {
    const initial = makeBlock(type);
    const replacement: PageBlock = {
      ...block, type, text: action ? '' : block.text, richRuns: action ? [] : block.richRuns,
      colorTone: type === 'callout' && block.colorTone === 'default' ? 'blue' : block.colorTone,
      children: block.children.length ? block.children : initial.children,
      columns: block.columns.length ? block.columns : initial.columns,
      metadata: { ...initial.metadata, ...block.metadata },
    };
    if (action?.columnCount && !block.columns.length) {
      const count = action.columnCount;
      replacement.columns = Array.from({ length: count }, () => ({ id: newId(), widthRatio: 1 / count, blocks: [makeBlock()] }));
    }
    dismiss();
    if (action && (type === 'divider' || type === 'tableOfContents')) {
      const next = [...blocks], paragraph = makeBlock();
      next.splice(index, 1, replacement, paragraph); onChange(next); onFocus(paragraph.id);
    } else {
      // Recreate a focused same-type editor so a consumed "/" cannot reappear on the next edit.
      if (action && type === block.type) setCommandRevision(value => value + 1);
      update(replacement); onFocus(block.id);
    }
  };
  const enter = (from: number, to: number) => {
    if (!block.text && ['todo', 'bulletList', 'numberedList'].includes(block.type)) { convert('paragraph'); return; }
    const nextType = ['heading1', 'heading2', 'heading3'].includes(block.type) ? 'paragraph' : block.type;
    const created = { ...makeBlock(nextType), text: block.text.slice(to), richRuns: sliceRuns(block.richRuns, to), indentLevel: block.indentLevel };
    const next = [...blocks]; next.splice(index, 1, { ...block, text: block.text.slice(0, from), richRuns: sliceRuns(block.richRuns, 0, from) }, created);
    onChange(next); onFocus(created.id);
  };
  const backspace = () => {
    if (block.type !== 'paragraph') { convert('paragraph'); return; }
    if (block.indentLevel > 0) { update({ ...block, indentLevel: block.indentLevel - 1 }); return; }
    const previous = blocks[index - 1];
    if (!previous || !textTypes.includes(previous.type)) { if (!block.text && blocks.length > 1) remove(); return; }
    const next = blocks.filter(value => value.id !== block.id).map(value => value.id !== previous.id ? value
      : { ...value, text: previous.text + block.text, richRuns: [...(previous.richRuns.length ? previous.richRuns : plainRuns(previous.text)), ...(block.richRuns.length ? block.richRuns : plainRuns(block.text))] });
    onChange(next); onFocus(previous.id);
  };
  const indent = (delta: number) => update({ ...block, indentLevel: Math.max(0, Math.min(8, block.indentLevel + delta)) });
  const renderChildren = (children: PageBlock[], callback: (value: PageBlock[]) => void): ReactNode =>
    <BlockTree blocks={children} onChange={callback} context={context} focusedId={focusedId} onFocus={onFocus} onMove={onMove} depth={depth + 1} readOnly={readOnly} />;
  const calloutTone = block.colorTone === 'default' ? 'blue' : block.colorTone;
  const swatch = calloutTones.find(([tone]) => tone === calloutTone)?.[1]
    ?? (calloutTone === 'pink' ? '#FF2D55' : '#A27452');
  const embed = { block, update, context, onRemove: remove, readOnly, unwrap: (children: PageBlock[]) => onChange(blocks.flatMap(value => value.id === block.id ? children : [value])) };
  let number = 1;
  if (block.type === 'numberedList') for (let cursor = index - 1; cursor >= 0; cursor--) {
    const previous = blocks[cursor]; if (previous.type !== 'numberedList' || previous.indentLevel < block.indentLevel) break;
    if (previous.indentLevel === block.indentLevel) number++;
  }
  const rich = <RichBlockInput key={commandRevision} block={block} readOnly={readOnly} focused={focusedId === block.id} onChange={(text, richRuns) => update({ ...block, text, richRuns })}
    onFocus={() => onFocus(block.id)} onEnter={enter} onBackspace={backspace} onIndent={indent} onOpenNote={context.onOpenNote}
    onSlashKey={key => {
      if (!slash) return false;
      if (key === 'Escape') { dismiss(); return true; }
      if ((key === 'ArrowLeft' || key === 'ArrowRight') && !query?.trim()) {
        const offset = key === 'ArrowLeft' ? -1 : 1;
        switchCategory(slashCategories[(slashCategories.indexOf(category) + offset + slashCategories.length) % slashCategories.length]);
        return true;
      }
      if (key === 'ArrowDown' || key === 'ArrowUp') {
        const count = commands.length;
        if (count) setSlashIndex(value => (Math.min(value, count - 1) + (key === 'ArrowDown' ? 1 : -1) + count) % count);
        return true;
      }
      if (key === 'Enter') {
        const action = commands[selected];
        if (action) convert(action.type, action);
        else dismiss();
        return true;
      }
      return false;
    }} />;
  return <div ref={row} id={'ax-block-' + block.id} data-block-id={block.id}
    className={`ax-block-row block-${block.type} tone-${block.colorTone} ink-${block.textColorTone} ${drop ? 'is-drop-target' : ''} ${focusedId === block.id ? 'is-focused' : ''}`}
    style={{ marginInlineStart: Math.max(0, block.indentLevel) * 24, '--callout-swatch': swatch } as CSSProperties} onContextMenu={event => {
      if (!readOnly && !(event.target as Element).closest('input,textarea,[contenteditable="true"]')) { event.preventDefault(); setMenuOpen(true); }
    }} onDragOver={event => { if (!readOnly && event.dataTransfer.types.includes(blockMime)) { event.preventDefault(); event.stopPropagation(); setDrop(true); } }}
    onDragLeave={event => { if (!event.currentTarget.contains(event.relatedTarget as Node | null)) setDrop(false); }}
    onDrop={event => {
      if (readOnly || !event.dataTransfer.types.includes(blockMime)) return; event.preventDefault(); event.stopPropagation(); setDrop(false);
      try { const data: unknown = JSON.parse(event.dataTransfer.getData(blockMime)); const raw = data as { pageId?: string; id?: string };
        if (raw.pageId === context.pageId && typeof raw.id === 'string') onMove(raw.id, block.id); } catch { /* Ignore unrelated drops. */ }
    }}>
    {!readOnly && <div className="ax-block-gutter"><IconButton icon={Plus} label={t('在下方添加块', 'Add block below')} onClick={() => {
        const created = makeBlock(); props.setCommandBlock(created.id); insert(created);
      }} />
      <div draggable onDragStart={event => { event.stopPropagation(); event.dataTransfer.setData(blockMime, JSON.stringify({ pageId: context.pageId, id: block.id })); event.dataTransfer.effectAllowed = 'move'; }}>
        <Popover open={menuOpen} onOpenChange={setMenuOpen} title={t('块选项', 'Block Options')} label={<GripVertical size={15} />} width={260}>
          {close => <><div className="ax-menu-heading">{t('转换为', 'Turn Into')}</div>
            <div className="ax-block-type-list">{blockCommands().map(command => <MenuRow key={command.type} icon={command.icon} selected={block.type === command.type}
              onClick={() => { convert(command.type); close(); }}>{command.label}</MenuRow>)}</div>
            <div className="ax-menu-divider" /><MenuRow icon={Copy} onClick={() => { insert(cloneBlock(block)); close(); }}>{t('复制块', 'Duplicate')}</MenuRow>
            <MenuRow icon={ArrowUp} disabled={index === 0} onClick={() => { const next = [...blocks]; [next[index - 1], next[index]] = [next[index], next[index - 1]]; onChange(next); close(); }}>{t('上移', 'Move Up')}</MenuRow>
            <MenuRow icon={ArrowDown} disabled={index === blocks.length - 1} onClick={() => { const next = [...blocks]; [next[index + 1], next[index]] = [next[index], next[index + 1]]; onChange(next); close(); }}>{t('下移', 'Move Down')}</MenuRow>
            <MenuRow icon={IndentIncrease} onClick={() => { indent(1); close(); }}>{t('增加缩进', 'Indent')}</MenuRow>
            <MenuRow icon={IndentDecrease} disabled={block.indentLevel === 0} onClick={() => { indent(-1); close(); }}>{t('减少缩进', 'Outdent')}</MenuRow>
            <div className="ax-menu-divider" /><div className="ax-menu-heading"><Palette size={12} />{t('背景颜色', 'Background Color')}</div>
            <div className="ax-swatch-row">{blockTones.map(([tone, zh, en, color]) => <button key={tone} title={t(zh, en)} aria-label={t(zh, en)}
              style={{ background: color }} onClick={() => update({ ...block, colorTone: tone })}>{block.colorTone === tone && <Check size={11} />}</button>)}</div>
            <div className="ax-menu-heading">{t('文字颜色', 'Text Color')}</div><div className="ax-swatch-row">{blockTones.map(([tone, zh, en, color]) => <button key={tone}
              title={t(zh, en)} aria-label={t(zh, en)} style={{ background: color }} onClick={() => update({ ...block, textColorTone: tone })}>{block.textColorTone === tone ? <Check size={11} /> : 'A'}</button>)}</div>
            <MenuRow icon={Trash2} danger onClick={() => { remove(); close(); }}>{t('删除块', 'Delete Block')}</MenuRow>
          </>}</Popover></div></div>}
    <fieldset className="ax-block-content" disabled={readOnly && block.type !== 'inlineDatabase'
      && block.type !== 'tableOfContents' && block.type !== 'columnList' && block.type !== 'toggle'
      && !(block.type === 'subpageLink' && block.targetPageId)}>
      {block.type === 'divider' ? <hr /> : block.type === 'codeBlock' ? <CodeBlock {...embed} /> : block.type === 'equation' ? <EquationBlock {...embed} />
        : block.type === 'simpleTable' ? <SimpleTable {...embed} /> : block.type === 'inlineDatabase' ? <InlineDatabaseBlock {...embed} />
        : ['subpageLink', 'mindMapEmbed', 'bookmark', 'tableOfContents'].includes(block.type) ? <ReferenceBlock {...embed} />
        : block.type === 'syncedBlock' ? <SyncedBlock {...embed}>{renderChildren}</SyncedBlock>
        : block.type === 'columnList' ? <div className="ax-block-columns">
          {!readOnly && <div className="ax-column-tools"><button onClick={() => { const columns = [...block.columns, { id: newId(), widthRatio: 1, blocks: [makeBlock()] }]; update({ ...block, columns: columns.map(column => ({ ...column, widthRatio: 1 / columns.length })) }); }}><Plus size={12} />{t('添加列', 'Add column')}</button></div>}
          {block.columns.map((column, columnIndex) => <div key={column.id} className="ax-block-column" style={{ flex: Math.max(.15, column.widthRatio) }}>
            {!readOnly && <div className="ax-column-controls"><input type="range" min="15" max="85" value={Math.round(column.widthRatio * 100)} aria-label={t('列宽', 'Column width')}
              onChange={event => update({ ...block, columns: block.columns.map(value => value.id === column.id ? { ...value, widthRatio: Number(event.target.value) / 100 } : value) })} />
              {block.columns.length > 1 && <IconButton icon={Trash2} label={t('移除列并保留内容', 'Remove column and preserve content')} onClick={() => {
                const remaining = block.columns.filter(value => value.id !== column.id), target = Math.max(0, columnIndex - 1);
                remaining[target] = { ...remaining[target], blocks: [...remaining[target].blocks, ...column.blocks] }; update({ ...block, columns: remaining });
              }} />}</div>}
            {renderChildren(column.blocks, next => update({ ...block, columns: block.columns.map(value => value.id === column.id ? { ...value, blocks: next } : value) }))}
          </div>)}</div>
        : <><div className={`ax-text-block ${block.isChecked && block.type === 'todo' ? 'is-completed' : ''}`}>
          {block.type === 'todo' && <button className="ax-block-checkbox" aria-label={t('切换待办状态', 'Toggle to-do')} aria-pressed={block.isChecked}
            onClick={() => update({ ...block, isChecked: !block.isChecked })}>{block.isChecked && <Check size={12} />}</button>}
          {block.type === 'bulletList' && <span className="ax-list-marker">•</span>}{block.type === 'numberedList' && <span className="ax-list-marker">{number}.</span>}
          {block.type === 'toggle' && <button className="ax-toggle-marker" aria-expanded={expanded} aria-label={t('展开或收起', 'Expand or collapse')}
            onClick={() => { setRevealed(false); if (readOnly) setPreviewExpanded(!expanded); else update({ ...block, isExpanded: !expanded }); }}>{expanded ? <ChevronDown size={16} /> : <ChevronRight size={16} />}</button>}
          {block.type === 'callout' && <Popover className="ax-callout-icon" title={t('标注图标', 'Callout Icon')} label={block.calloutIcon || '💡'} width={200}>
            <input value={block.calloutIcon} aria-label={t('标注图标', 'Callout icon')} onChange={event => update({ ...block, calloutIcon: event.target.value })} /></Popover>}
          {rich}
          {block.type === 'callout' && !readOnly && <div className="ax-callout-palette">
            {calloutTones.map(([tone, color]) => {
              const label = blockTones.find(([name]) => name === tone);
              return <button key={tone} type="button" aria-pressed={tone === calloutTone}
                title={label ? t(label[1], label[2]) : tone} aria-label={label ? t(label[1], label[2]) : tone}
                style={{ background: color }} onClick={() => update({ ...block, colorTone: tone })} />;
            })}
          </div>}
        </div>
          {block.type === 'toggle' && expanded && <div className="ax-toggle-children">{renderChildren(block.children, children => update({ ...block, children }))}</div>}
        </>}
    </fieldset>
    {slash && <SlashMenu anchor={row} commands={commands} selected={selected} category={category}
      onCategory={switchCategory} onHighlight={setSlashIndex} choose={command => convert(command.type, command)} onDismiss={dismiss} />}
  </div>;
}
export function BlockTree(props: TreeProps) {
  const [commandBlock, setCommandBlock] = useState<string | null>(null);
  if ((props.depth ?? 0) > 24) return <p className="ax-workspace-error">{t('嵌套层级过深，请在源页面编辑此块。', 'Open the source page to edit this deeply nested block.')}</p>;
  return <div className="ax-block-stack">{props.blocks.map((block, index) => <BlockRow {...props} block={block} index={index} key={block.id}
    addedForCommand={commandBlock === block.id} setCommandBlock={setCommandBlock} />)}
    {!props.readOnly && !props.blocks.length && <button className="ax-empty-block" onClick={() => { const block = makeBlock(); props.onChange([block]); props.onFocus(block.id); }}>
      <Plus size={13} />{t('添加内容…', 'Add content…')}</button>}</div>;
}
