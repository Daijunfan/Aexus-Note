import { memo, useEffect, useRef, useState } from 'react';
import type { CSSProperties, MutableRefObject, ReactNode } from 'react';
import { ArrowDown, ArrowUp, Check, ChevronDown, ChevronRight, Copy, GripVertical, IndentDecrease, IndentIncrease, Palette, Plus, Trash2 } from 'lucide-react';
import type { BlockType, PageBlock } from './domain';
import { makeBlock, newId, normalizeBlockCodeLanguage } from './domain';
import { blockRuns, cloneBlock, sliceRuns, walkBlocks } from './blockTreeModel';
import { blockCommands, blockTones, slashCategories, slashCommands, SlashMenu } from './BlockMenu';
import type { BlockCommand, SlashCategory } from './BlockMenu';
import { CodeBlock, EquationBlock, InlineDatabaseBlock, ReferenceBlock, SimpleTable, SyncedBlock } from './BlockEmbeds';
import type { BlockChange, BlockFocusRequest, useBlockHistory } from './useBlockHistory';
import type { BlockContext } from './BlockEmbeds';
import { RichBlockInput } from './RichBlockInput';
import type { BlockFocusTarget, BlockTextSelection } from './RichBlockInput';
import { IconButton, MenuRow, Popover, t } from './ui';
import { useLanguage } from '../common/useLanguage';

const calloutTones = [
  ['blue', '#007AFF'], ['green', '#34C759'], ['yellow', '#E5A900'], ['orange', '#FF9500'],
  ['purple', '#AF52DE'], ['red', '#FF3B30'], ['gray', '#8E8E93'],
] as const;
const blockMimePrefix = 'application/x-aexus-page-block-';
const textTypes: BlockType[] = ['paragraph', 'heading1', 'heading2', 'heading3', 'todo', 'bulletList', 'numberedList', 'toggle', 'callout', 'quote'];
interface TreeProps {
  blocks: PageBlock[]; onChange: BlockChange; context: BlockContext;
  focusedId: string | null; focusTarget?: BlockFocusTarget; onFocus: (id: string, target?: BlockFocusRequest) => void;
  onSelectionChange?: (blockId: string, selection: BlockTextSelection) => void;
  depth?: number; readOnly?: boolean;
  onMove: (id: string, targetId: string, after: boolean) => void;
}
interface RowProps {
  treeRef: MutableRefObject<TreeProps>;
  block: PageBlock; index: number; number: number; blockCount: number;
  context: BlockContext; depth: number; readOnly: boolean;
  isFocused: boolean; rowFocusTarget?: BlockFocusTarget;
  nestedFocusedId: string | null; nestedFocusTarget?: BlockFocusTarget;
  addedForCommand: boolean; setCommandBlock: (id: string | null) => void;
  lang: string;
}
function containsBlock(block: PageBlock, targetId: string | null): boolean {
  if (!targetId) return false;
  if (block.id === targetId) return true;
  if (block.children.some(child => containsBlock(child, targetId))) return true;
  return block.columns.some(column => column.blocks.some(child => containsBlock(child, targetId)));
}
const BlockRow = memo(function BlockRow(props: RowProps) {
  const { treeRef, block, index, number, blockCount, context, depth, readOnly, isFocused, rowFocusTarget, nestedFocusedId, nestedFocusTarget } = props;
  const focusedId = isFocused ? block.id : nestedFocusedId;
  const currentBlocks = () => treeRef.current.blocks;
  const onChange: TreeProps['onChange'] = (next, beforeSelection, beforeBlockId, textGroup) =>
    treeRef.current.onChange(next, beforeSelection, beforeBlockId, textGroup);
  const onFocus: TreeProps['onFocus'] = (id, target) => treeRef.current.onFocus(id, target);
  const onMove: TreeProps['onMove'] = (id, targetId, after) => treeRef.current.onMove(id, targetId, after);
  // The drag payload is unreadable until drop. Its type can reject a different page or sync source up front.
  const blockMime = blockMimePrefix + context.pageId.toLowerCase();
  const row = useRef<HTMLDivElement>(null);
  const [menuOpen, setMenuOpen] = useState(false), [slashIndex, setSlashIndex] = useState(0), [slashDismissed, setSlashDismissed] = useState(false);
  const [category, setCategory] = useState<SlashCategory>('all');
  const [commandRevision, setCommandRevision] = useState(0);
  const [drop, setDrop] = useState<'before' | 'after' | null>(null), [revealed, setRevealed] = useState(false);
  const [previewExpanded, setPreviewExpanded] = useState<boolean>();
  const expanded = (readOnly ? previewExpanded ?? block.isExpanded : block.isExpanded) || revealed;
  useEffect(() => {
    if (context.revealBlockId && walkBlocks(block.children).some(child => child.id === context.revealBlockId)) setRevealed(true);
  }, [context.revealBlockId, block.children]);
  const query = block.text.startsWith('/') ? block.text.slice(1) : null;
  const typedSlash = query !== null && !/[ \n]/.test(query) && Array.from(query).length <= 24;
  const slash = !readOnly && focusedId === block.id && textTypes.includes(block.type) && !slashDismissed
    && (typedSlash || (props.addedForCommand && !block.text));
  // Entity creation in Notes belongs to the host editor, which supplies the parent note.
  const commands = slash
    ? slashCommands(query ?? '', category).filter(command => !(context.insideSynced && command.type === 'syncedBlock'))
    : [];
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
  const update = (next: PageBlock, beforeSelection?: BlockTextSelection, beforeBlockId?: string, textGroup?: symbol) =>
    onChange(treeRef.current.blocks.map(value => value.id === block.id ? next : value), beforeSelection, beforeBlockId, textGroup);
  const insert = (created: PageBlock, before = false) => {
    const next = [...treeRef.current.blocks]; next.splice(index + (before ? 0 : 1), 0, created); onChange(next); onFocus(created.id);
  };
  const remove = () => {
    const list = currentBlocks();
    const next = list.filter(value => value.id !== block.id);
    onChange(next.length ? next : [makeBlock()]);
    const target = list[index - 1] ?? list[index + 1]; if (target) onFocus(target.id, 'end');
  };
  const hasSyncedDescendant = (candidate: PageBlock): boolean =>
    candidate.type === 'syncedBlock'
    || candidate.children.some(hasSyncedDescendant)
    || candidate.columns.some(column => column.blocks.some(hasSyncedDescendant));
  const convert = (type: BlockType, action?: BlockCommand) => {
    if (type === 'syncedBlock' && (context.insideSynced || hasSyncedDescendant(block))) return;
    const initial = makeBlock(type);
    if (type === 'columnList' || (type === 'syncedBlock' && !action)) {
      if (block.type === type) return;
      if (action?.columnCount === 3) {
        initial.columns.push({ id: newId(), widthRatio: 1 / 3, blocks: [makeBlock()] });
        for (const column of initial.columns) column.widthRatio = 1 / 3;
      }
      // Keep the row identity on the container. A menu conversion wraps
      // the original block, while a slash command consumes the typed query
      // and transfers any nested children into the first column/container.
      const contents = type === 'columnList' ? initial.columns[0].blocks : initial.children;
      if (!action) {
        contents[0] = { ...block, id: newId(), indentLevel: 0 };
      } else if (block.children.length > 0) {
        const preserved = block.children.map(child => ({ ...child, indentLevel: 0 }));
        if (type === 'columnList') initial.columns[0].blocks = preserved;
        else initial.children = preserved;
      }
      const focusFirst = (type === 'columnList' ? initial.columns[0].blocks : initial.children)[0];
      dismiss();
      update({ ...initial, id: block.id, indentLevel: block.indentLevel });
      onFocus(focusFirst.id, 'end');
      return;
    }
    const hoistChildren = block.type === 'columnList' ? block.columns.flatMap(col => col.blocks)
      : (block.type === 'toggle' || block.type === 'syncedBlock') && type !== block.type ? block.children : [];
    // A previous version could leave text on the wrapper. Keep it ahead
    // of the column content, and never flatten an embedded block to a string.
    const first = block.type === 'columnList' && !block.text && textTypes.includes(type)
      && hoistChildren[0]?.type === 'paragraph' ? hoistChildren.shift() : undefined;
    const source = first ?? block;
    const replacement: PageBlock = {
      ...source, id: block.id, indentLevel: block.indentLevel, type,
      text: action ? '' : source.text, richRuns: action ? [] : source.richRuns,
      colorTone: type === 'callout' && source.colorTone === 'default' ? 'blue' : source.colorTone,
      children: source.type === type ? source.children : initial.children,
      columns: [], metadata: { ...initial.metadata, ...source.metadata },
    };
    dismiss();
    if (action && (type === 'divider' || type === 'tableOfContents')) {
      const next = [...currentBlocks()], paragraph = makeBlock();
      next.splice(index, 1, replacement, paragraph, ...hoistChildren); onChange(next); onFocus(paragraph.id, 'start');
    } else if (hoistChildren.length) {
      const next = [...currentBlocks()];
      next.splice(index, 1, replacement, ...hoistChildren); onChange(next); onFocus(block.id);
    } else {
      // Recreate a focused same-type editor so a consumed "/" cannot reappear on the next edit.
      if (action && type === block.type) setCommandRevision(value => value + 1);
      update(replacement); onFocus(block.id);
    }
  };
  const enter = (selection: BlockTextSelection) => {
    const isListBlock = ['todo', 'bulletList', 'numberedList'].includes(block.type);
    const runs = blockRuns(block), text = runs.map(run => run.text).join('');
    if (!text.trim() && isListBlock) {
      convert('paragraph');
      return;
    }
    const nextType: BlockType = isListBlock ? block.type : 'paragraph';
    const { from, to } = selection;
    const created = { ...makeBlock(nextType, text.slice(to)), richRuns: sliceRuns(runs, to), indentLevel: block.indentLevel };
    const next = [...currentBlocks()];
    if (from < text.length) next[index] = { ...block, text: text.slice(0, from), richRuns: sliceRuns(runs, 0, from) };
    next.splice(index + 1, 0, created);
    onChange(next, selection, block.id);
    onFocus(created.id, 'start');
  };
  const boundary = (key: string, offset: number, leftPosition?: number) => {
    const backward = key === 'Backspace' || key === 'ArrowLeft' || key === 'ArrowUp';
    const list = currentBlocks(), neighbor = list[index + (backward ? -1 : 1)];
    if (key.startsWith('Arrow')) {
      if (!neighbor || !textTypes.includes(neighbor.type)) return false;
      onFocus(neighbor.id, { edge: backward ? 'end' : 'start', left: leftPosition });
      return true;
    }
    if (key === 'Backspace' && block.type !== 'paragraph') { convert('paragraph'); return true; }
    if (key === 'Backspace' && !blockRuns(block).length && list.length > 1) { remove(); return true; }
    if (!neighbor || !textTypes.includes(neighbor.type)) return false;
    const start = backward ? index - 1 : index;
    const left = list[start], right = list[start + 1];
    if (right.type !== 'paragraph' || right.children.length || right.columns.length || left.type === 'toggle') return false;
    const before = blockRuns(left), richRuns = [...before, ...blockRuns(right)];
    const text = richRuns.map(run => run.text).join(''), caret = before.reduce((size, run) => size + run.text.length, 0);
    const next = [...list];
    next.splice(start, 2, { ...left, text, richRuns });
    onChange(next, { from: offset, to: offset }, block.id);
    onFocus(left.id, { from: caret, to: caret });
    return true;
  };
  const indent = (delta: number) => update({ ...block, indentLevel: Math.max(0, Math.min(6, block.indentLevel + delta)) });
  const renderChildren = (children: PageBlock[], callback: BlockChange, source?: ReturnType<typeof useBlockHistory>['tree'], beforeFlush?: Set<() => void>): ReactNode =>
    <BlockTree blocks={children} onChange={callback} depth={depth + 1} readOnly={readOnly}
      context={source ? { ...context, pageId: block.syncedSourceId!, allBlocks: children, beforeFlush, insideSynced: true, insideNote: false }
        : block.type === 'syncedBlock' ? { ...context, insideSynced: true, insideNote: false } : context}
      focusedId={nestedFocusedId} focusTarget={nestedFocusTarget} onFocus={onFocus}
      onSelectionChange={(blockId, sel) => treeRef.current.onSelectionChange?.(blockId, sel)} onMove={onMove} {...source} />;
  const calloutTone = block.colorTone === 'default' ? 'blue' : block.colorTone;
  const swatch = calloutTones.find(([tone]) => tone === calloutTone)?.[1]
    ?? (calloutTone === 'pink' ? '#FF2D55' : '#A27452');
  const embed = { block, update, context, focused: isFocused, onRemove: remove, readOnly, unwrap: (children: PageBlock[]) => onChange(treeRef.current.blocks.flatMap(value => value.id === block.id ? children : [value])) };
  const rich = <RichBlockInput key={commandRevision} block={block} readOnly={readOnly} focused={isFocused} focusTarget={rowFocusTarget} beforeFlush={context.beforeFlush}
    onChange={(text, richRuns, beforeSelection, textGroup) => update({ ...block, text, richRuns }, beforeSelection, block.id, textGroup)}
    onSelectionChange={sel => treeRef.current.onSelectionChange?.(block.id, sel)}
    onMarkdownConvert={(match, remainingText, remainingRuns, beforeSelection) => {
      const initial = makeBlock(match.type);
      const hoistChildren = block.type === 'toggle' && match.type !== 'toggle' && block.children.length > 0 ? block.children : [];
      const replacement: PageBlock = {
        ...block,
        type: match.type,
        isChecked: match.type === 'todo' ? match.isChecked === true : false,
        text: match.type === 'divider' || match.type === 'codeBlock' ? '' : remainingText,
        richRuns: match.type === 'divider' || match.type === 'codeBlock' ? [] : remainingRuns,
        codeLanguage: match.type === 'codeBlock' && match.codeLanguage ? normalizeBlockCodeLanguage(match.codeLanguage) : block.codeLanguage,
        children: hoistChildren.length ? [] : (block.children.length ? block.children : initial.children),
        metadata: { ...initial.metadata, ...block.metadata },
      };
      if (match.type === 'divider') {
        const next = [...currentBlocks()], paragraph = makeBlock();
        next.splice(index, 1, replacement, paragraph, ...hoistChildren);
        onChange(next, beforeSelection, block.id);
        onFocus(paragraph.id, 'start');
      } else if (hoistChildren.length) {
        const next = [...currentBlocks()];
        next.splice(index, 1, replacement, ...hoistChildren);
        onChange(next, beforeSelection, block.id);
        onFocus(block.id, 'start');
      } else {
        update(replacement, beforeSelection, block.id);
        onFocus(block.id, 'start');
      }
    }}
    onFocus={() => onFocus(block.id)} onEnter={enter} onBoundary={boundary} onIndent={indent} onOpenNote={id => treeRef.current.context.onOpenNote?.(id)}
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
    className={`ax-block-row block-${block.type} tone-${block.colorTone} ink-${block.textColorTone} ${drop ? 'is-drop-target drop-' + drop : ''} ${focusedId === block.id ? 'is-focused' : ''}`}
    style={{ marginInlineStart: Math.max(0, block.indentLevel) * 24, '--callout-swatch': swatch } as CSSProperties} onContextMenu={event => {
      if (event.defaultPrevented) return;
      if (!readOnly && !(event.target as Element).closest('input,textarea,[contenteditable="true"]')) { event.preventDefault(); event.stopPropagation(); setMenuOpen(true); }
    }} onDragOver={event => {
      if (!event.dataTransfer.types.some(type => type.startsWith(blockMimePrefix))) return;
      event.preventDefault(); event.stopPropagation();
      if (readOnly || !event.dataTransfer.types.includes(blockMime)) { event.dataTransfer.dropEffect = 'none'; setDrop(null); return; }
      const bounds = event.currentTarget.getBoundingClientRect();
      setDrop(event.clientY > bounds.top + bounds.height / 2 ? 'after' : 'before');
    }}
    onDragLeave={event => { if (!event.currentTarget.contains(event.relatedTarget as Node | null)) setDrop(null); }}
    onDrop={event => {
      if (!event.dataTransfer.types.some(type => type.startsWith(blockMimePrefix))) return;
      event.preventDefault(); event.stopPropagation(); setDrop(null);
      const id = event.dataTransfer.getData(blockMime);
      if (!readOnly && id) onMove(id, block.id, drop === 'after');
    }}>
    {!readOnly && <div className="ax-block-gutter"><IconButton icon={Plus} label={t('在下方添加块', 'Add block below')} onClick={() => {
        const created = makeBlock(); props.setCommandBlock(created.id); insert(created);
      }} />
      <div draggable onDragStart={event => { event.stopPropagation(); event.dataTransfer.setData(blockMime, block.id); event.dataTransfer.effectAllowed = 'move'; }}>
        <Popover open={menuOpen} onOpenChange={setMenuOpen} title={t('块选项', 'Block Options')} label={<GripVertical size={15} />} width={260}>
          {close => <>{!block.syncedSourceId && <><div className="ax-menu-heading">{t('转换为', 'Turn Into')}</div>
            <div className="ax-block-type-list">{blockCommands().filter(command => command.type !== 'mindMapEmbed' && !((context.insideSynced || hasSyncedDescendant(block)) && command.type === 'syncedBlock')).map(command => <MenuRow key={command.type} icon={command.icon} selected={block.type === command.type}
              onClick={() => { convert(command.type); close(); }}>{command.label}</MenuRow>)}</div>
            <div className="ax-menu-divider" /></>}<MenuRow icon={Copy} onClick={() => { insert(cloneBlock(block)); close(); }}>{t('复制块', 'Duplicate')}</MenuRow>
            <MenuRow icon={ArrowUp} disabled={index === 0} onClick={() => { const next = [...currentBlocks()]; [next[index - 1], next[index]] = [next[index], next[index - 1]]; onChange(next); close(); }}>{t('上移', 'Move Up')}</MenuRow>
            <MenuRow icon={ArrowDown} disabled={index === blockCount - 1} onClick={() => { const next = [...currentBlocks()]; [next[index + 1], next[index]] = [next[index], next[index + 1]]; onChange(next); close(); }}>{t('下移', 'Move Down')}</MenuRow>
            <MenuRow icon={IndentIncrease} onClick={() => { indent(1); close(); }}>{t('增加缩进', 'Indent')}</MenuRow>
            <MenuRow icon={IndentDecrease} disabled={block.indentLevel === 0} onClick={() => { indent(-1); close(); }}>{t('减少缩进', 'Outdent')}</MenuRow>
            <div className="ax-menu-divider" /><div className="ax-menu-heading"><Palette size={12} />{t('背景颜色', 'Background Color')}</div>
            <div className="ax-swatch-row">{blockTones.map(([tone, zh, en, bgColor]) => <button key={tone} className={block.colorTone === tone ? 'is-selected' : undefined} title={t(zh, en)} aria-label={t(zh, en)}
              style={{ background: bgColor }} onClick={() => update({ ...block, colorTone: tone })}>{block.colorTone === tone && <Check size={11} />}</button>)}</div>
            <div className="ax-menu-heading">{t('文字颜色', 'Text Color')}</div><div className="ax-swatch-row">{blockTones.map(([tone, zh, en, , inkColor]) => <button key={tone}
              className={'ax-ink-swatch' + (block.textColorTone === tone ? ' is-selected' : '')} title={t(zh, en)} aria-label={t(zh, en)}
              style={{ color: inkColor }} onClick={() => update({ ...block, textColorTone: tone })}>{block.textColorTone === tone ? <Check size={11} /> : 'A'}</button>)}</div>
            <MenuRow icon={Trash2} danger onClick={() => { remove(); close(); }}>{t('删除块', 'Delete Block')}</MenuRow>
          </>}</Popover></div></div>}
    <fieldset className="ax-block-content" disabled={readOnly && block.type !== 'inlineDatabase'
      && block.type !== 'codeBlock' && block.type !== 'tableOfContents' && block.type !== 'columnList'
      && block.type !== 'toggle' && block.type !== 'syncedBlock' && !(block.type === 'subpageLink' && block.targetPageId)}>
      {block.type === 'divider' ? <hr /> : block.type === 'codeBlock' ? <CodeBlock {...embed} focusTarget={rowFocusTarget}
        onFocus={() => onFocus(block.id)} onSelect={sel => treeRef.current.onSelectionChange?.(block.id, sel)}
        onEdit={(text, selection, group) => update({ ...block, text, richRuns: [] }, selection, block.id, group)} /> : block.type === 'equation' ? <EquationBlock {...embed} />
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
            {renderChildren(column.blocks, (next, sel, bid, textGroup) => update({ ...block, columns: block.columns.map(value => value.id === column.id ? { ...value, blocks: next } : value) }, sel, bid, textGroup))}
          </div>)}</div>
        : <><div className={`ax-text-block ${block.isChecked && block.type === 'todo' ? 'is-completed' : ''}`}>
          {block.type === 'todo' && <button className="ax-block-checkbox" aria-label={t('切换待办状态', 'Toggle to-do')} aria-pressed={block.isChecked}
            onClick={() => update({ ...block, isChecked: !block.isChecked })}>{block.isChecked && <Check size={12} />}</button>}
          {block.type === 'bulletList' && <span className="ax-list-marker is-bullet">•</span>}{block.type === 'numberedList' && <span className="ax-list-marker is-number">{number}.</span>}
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
          {block.type === 'toggle' && expanded && <div className="ax-toggle-children">{renderChildren(block.children, (children, sel, bid, textGroup) => update({ ...block, children }, sel, bid, textGroup))}</div>}
        </>}
    </fieldset>
    {slash && <SlashMenu anchor={row} commands={commands} selected={selected} category={category}
      onCategory={switchCategory} onHighlight={setSlashIndex} choose={command => convert(command.type, command)} onDismiss={dismiss} />}
  </div>;
}, (prev, next) => (
  // An acknowledged save returns fresh JSON for every row. Keep unchanged leaf text editors mounted without recursively stringifying toggle subtrees.
  (prev.block === next.block || (next.block.type !== 'toggle' && textTypes.includes(next.block.type) && JSON.stringify(prev.block) === JSON.stringify(next.block)))
  && prev.index === next.index
  && prev.number === next.number
  && prev.blockCount === next.blockCount
  && prev.depth === next.depth
  && prev.readOnly === next.readOnly
  && prev.isFocused === next.isFocused
  && prev.rowFocusTarget === next.rowFocusTarget
  && prev.nestedFocusedId === next.nestedFocusedId
  && prev.nestedFocusTarget === next.nestedFocusTarget
  && prev.addedForCommand === next.addedForCommand
  && prev.context.pageId === next.context.pageId
  && ((textTypes.includes(next.block.type) && next.block.type !== 'toggle')
    || (prev.context.pages === next.context.pages && prev.context.databases === next.context.databases))
  && prev.context.revealBlockId === next.context.revealBlockId
  && prev.lang === next.lang
));
export function BlockTree(props: TreeProps) {
  const lang = useLanguage()('zh', 'en');
  const [commandBlock, setCommandBlock] = useState<string | null>(null);
  const treeRef = useRef(props);
  treeRef.current = props;
  const depth = props.depth ?? 0;
  const readOnly = props.readOnly ?? false;
  if (depth > 24) return <p className="ax-workspace-error">{t('嵌套层级过深，请在源页面编辑此块。', 'Open the source page to edit this deeply nested block.')}</p>;
  let runningNumber = 0;
  return <div className="ax-block-stack">{props.blocks.map((block, index) => {
    runningNumber = block.type === 'numberedList' ? runningNumber + 1 : 0;
    const isFocused = props.focusedId === block.id;
    const hasNested = (block.children.length > 0 || block.columns.length > 0);
    const nestedFocusedId = !isFocused && hasNested && containsBlock(block, props.focusedId) ? props.focusedId : null;
    const nestedFocusTarget = nestedFocusedId && props.focusTarget?.blockId === nestedFocusedId ? props.focusTarget : undefined;
    return <BlockRow key={block.id} treeRef={treeRef} block={block} index={index} number={runningNumber || 1}
      blockCount={props.blocks.length} context={props.context} depth={depth} readOnly={readOnly} lang={lang}
      isFocused={isFocused} rowFocusTarget={props.focusTarget?.blockId === block.id ? props.focusTarget : undefined}
      nestedFocusedId={nestedFocusedId} nestedFocusTarget={nestedFocusTarget}
      addedForCommand={commandBlock === block.id} setCommandBlock={setCommandBlock} />;
  })}
    {!readOnly && !props.blocks.length && <button className="ax-empty-block" onClick={() => { const block = makeBlock(); props.onChange([block]); props.onFocus(block.id); }}>
      <Plus size={13} />{t('添加内容…', 'Add content…')}</button>}</div>;
}
