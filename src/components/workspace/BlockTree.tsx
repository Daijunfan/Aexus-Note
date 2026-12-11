import { memo, useEffect, useRef, useState } from 'react';
import type { CSSProperties, MutableRefObject, ReactNode } from 'react';
import { ArrowDown, ArrowUp, Check, ChevronDown, ChevronRight, Copy, GripVertical, IndentDecrease, IndentIncrease, Palette, Plus, Trash2 } from 'lucide-react';
import type { BlockType, PageBlock } from './domain';
import { makeBlock, newId, normalizeBlockCodeLanguage } from './domain';
import { cloneBlock, walkBlocks } from './blockTreeModel';
import { blockCommands, blockTones, slashCategories, slashCommands, SlashMenu } from './BlockMenu';
import type { BlockCommand, SlashCategory } from './BlockMenu';
import { CodeBlock, EquationBlock, InlineDatabaseBlock, ReferenceBlock, SimpleTable, SyncedBlock } from './BlockEmbeds';
import type { BlockContext } from './BlockEmbeds';
import { RichBlockInput } from './RichBlockInput';
import type { BlockFocusTarget, BlockTextSelection } from './RichBlockInput';
import { IconButton, MenuRow, Popover, t } from './ui';

const calloutTones = [
  ['blue', '#007AFF'], ['green', '#34C759'], ['yellow', '#E5A900'], ['orange', '#FF9500'],
  ['purple', '#AF52DE'], ['red', '#FF3B30'], ['gray', '#8E8E93'],
] as const;
const blockMime = 'application/x-aexus-page-block';
const textTypes: BlockType[] = ['paragraph', 'heading1', 'heading2', 'heading3', 'todo', 'bulletList', 'numberedList', 'toggle', 'callout', 'quote'];
export type BlockFocusRequest = BlockTextSelection | 'start' | 'end';
interface TreeProps {
  blocks: PageBlock[]; onChange: (blocks: PageBlock[], beforeSelection?: BlockTextSelection, beforeBlockId?: string, textOnly?: boolean) => void; context: BlockContext;
  focusedId: string | null; focusTarget?: BlockFocusTarget; onFocus: (id: string, target?: BlockFocusRequest) => void;
  onSelectionChange?: (blockId: string, selection: BlockTextSelection) => void;
  depth?: number; readOnly?: boolean;
  onMove: (id: string, targetId: string) => void;
}
interface RowProps {
  treeRef: MutableRefObject<TreeProps>;
  block: PageBlock; index: number; number: number; blockCount: number;
  context: BlockContext; depth: number; readOnly: boolean;
  isFocused: boolean; rowFocusTarget?: BlockFocusTarget;
  nestedFocusedId: string | null; nestedFocusTarget?: BlockFocusTarget;
  addedForCommand: boolean; setCommandBlock: (id: string | null) => void;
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
  const onChange: TreeProps['onChange'] = (next, beforeSelection, beforeBlockId, textOnly) =>
    treeRef.current.onChange(next, beforeSelection, beforeBlockId, textOnly);
  const onFocus: TreeProps['onFocus'] = (id, target) => treeRef.current.onFocus(id, target);
  const onMove: TreeProps['onMove'] = (id, targetId) => treeRef.current.onMove(id, targetId);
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
  const update = (next: PageBlock, beforeSelection?: BlockTextSelection, beforeBlockId?: string, textOnly = false) =>
    onChange(treeRef.current.blocks.map(value => value.id === block.id ? next : value), beforeSelection, beforeBlockId, textOnly);
  const insert = (created: PageBlock, before = false) => {
    const next = [...treeRef.current.blocks]; next.splice(index + (before ? 0 : 1), 0, created); onChange(next); onFocus(created.id);
  };
  const remove = () => {
    const list = currentBlocks();
    const next = list.filter(value => value.id !== block.id);
    onChange(next.length ? next : [makeBlock()]);
    const target = list[index - 1] ?? list[index + 1]; if (target) onFocus(target.id, 'end');
  };
  const convert = (type: BlockType, action?: BlockCommand) => {
    const initial = makeBlock(type);
    const hoistChildren = block.type === 'toggle' && type !== 'toggle' && block.children.length > 0 ? block.children : [];
    const replacement: PageBlock = {
      ...block, type, text: action ? '' : block.text, richRuns: action ? [] : block.richRuns,
      colorTone: type === 'callout' && block.colorTone === 'default' ? 'blue' : block.colorTone,
      children: hoistChildren.length ? [] : (block.children.length ? block.children : initial.children),
      columns: block.columns.length ? block.columns : initial.columns,
      metadata: { ...initial.metadata, ...block.metadata },
    };
    if (action?.columnCount && !block.columns.length) {
      const count = action.columnCount;
      replacement.columns = Array.from({ length: count }, () => ({ id: newId(), widthRatio: 1 / count, blocks: [makeBlock()] }));
    }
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
  const enter = () => {
    const isListBlock = ['todo', 'bulletList', 'numberedList'].includes(block.type);
    if (!block.text.trim() && isListBlock) {
      convert('paragraph');
      return;
    }
    const nextType: BlockType = isListBlock ? block.type : 'paragraph';
    const created = { ...makeBlock(nextType), indentLevel: block.indentLevel };
    const next = [...currentBlocks()];
    next.splice(index + 1, 0, created);
    onChange(next);
    onFocus(created.id, 'start');
  };
  const backspace = () => {
    if (block.type !== 'paragraph') { convert('paragraph'); return; }
    if (currentBlocks().length > 1) remove();
  };
  const indent = (delta: number) => update({ ...block, indentLevel: Math.max(0, Math.min(6, block.indentLevel + delta)) });
  const renderChildren = (children: PageBlock[], callback: (value: PageBlock[], beforeSelection?: BlockTextSelection, beforeBlockId?: string, textOnly?: boolean) => void): ReactNode =>
    <BlockTree blocks={children} onChange={callback} context={context} focusedId={nestedFocusedId} focusTarget={nestedFocusTarget} onFocus={onFocus} onSelectionChange={(blockId, sel) => treeRef.current.onSelectionChange?.(blockId, sel)} onMove={onMove} depth={depth + 1} readOnly={readOnly} />;
  const calloutTone = block.colorTone === 'default' ? 'blue' : block.colorTone;
  const swatch = calloutTones.find(([tone]) => tone === calloutTone)?.[1]
    ?? (calloutTone === 'pink' ? '#FF2D55' : '#A27452');
  const embed = { block, update, context, focused: isFocused, onRemove: remove, readOnly, unwrap: (children: PageBlock[]) => onChange(treeRef.current.blocks.flatMap(value => value.id === block.id ? children : [value])) };
  const rich = <RichBlockInput key={commandRevision} block={block} readOnly={readOnly} focused={isFocused} focusTarget={rowFocusTarget}
    onChange={(text, richRuns, beforeSelection) => update({ ...block, text, richRuns }, beforeSelection, block.id, true)}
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
    onFocus={() => onFocus(block.id)} onEnter={enter} onBackspace={backspace} onIndent={indent} onOpenNote={id => treeRef.current.context.onOpenNote?.(id)}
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
            <div className="ax-block-type-list">{blockCommands().filter(command => command.type !== 'mindMapEmbed').map(command => <MenuRow key={command.type} icon={command.icon} selected={block.type === command.type}
              onClick={() => {
                if (command.type === 'columnList' && command.columnCount && !block.columns.length) {
                  const count = command.columnCount;
                  update({ ...block, type: 'columnList', columns: Array.from({ length: count }, (_, idx) => ({ id: newId(), widthRatio: 1 / count, blocks: idx === 0 ? [makeBlock('paragraph', block.text)] : [makeBlock()] })) });
                } else {
                  convert(command.type);
                }
                close();
              }}>{command.label}</MenuRow>)}</div>
            <div className="ax-menu-divider" /><MenuRow icon={Copy} onClick={() => { insert(cloneBlock(block)); close(); }}>{t('复制块', 'Duplicate')}</MenuRow>
            <MenuRow icon={ArrowUp} disabled={index === 0} onClick={() => { const next = [...currentBlocks()]; [next[index - 1], next[index]] = [next[index], next[index - 1]]; onChange(next); close(); }}>{t('上移', 'Move Up')}</MenuRow>
            <MenuRow icon={ArrowDown} disabled={index === blockCount - 1} onClick={() => { const next = [...currentBlocks()]; [next[index + 1], next[index]] = [next[index], next[index + 1]]; onChange(next); close(); }}>{t('下移', 'Move Down')}</MenuRow>
            <MenuRow icon={IndentIncrease} onClick={() => { indent(1); close(); }}>{t('增加缩进', 'Indent')}</MenuRow>
            <MenuRow icon={IndentDecrease} disabled={block.indentLevel === 0} onClick={() => { indent(-1); close(); }}>{t('减少缩进', 'Outdent')}</MenuRow>
            <div className="ax-menu-divider" /><div className="ax-menu-heading"><Palette size={12} />{t('背景颜色', 'Background Color')}</div>
            <div className="ax-swatch-row">{blockTones.map(([tone, zh, en, color]) => <button key={tone} className={block.colorTone === tone ? 'is-selected' : undefined} title={t(zh, en)} aria-label={t(zh, en)}
              style={{ background: color }} onClick={() => update({ ...block, colorTone: tone })}>{block.colorTone === tone && <Check size={11} />}</button>)}</div>
            <div className="ax-menu-heading">{t('文字颜色', 'Text Color')}</div><div className="ax-swatch-row">{blockTones.map(([tone, zh, en, color]) => <button key={tone}
              className={block.textColorTone === tone ? 'is-selected' : undefined} title={t(zh, en)} aria-label={t(zh, en)} style={{ background: color }} onClick={() => update({ ...block, textColorTone: tone })}>{block.textColorTone === tone ? <Check size={11} /> : 'A'}</button>)}</div>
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
            {renderChildren(column.blocks, (next, sel, bid, textOnly) => update({ ...block, columns: block.columns.map(value => value.id === column.id ? { ...value, blocks: next } : value) }, sel, bid, textOnly))}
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
          {block.type === 'toggle' && expanded && <div className="ax-toggle-children">{renderChildren(block.children, (children, sel, bid, textOnly) => update({ ...block, children }, sel, bid, textOnly))}</div>}
        </>}
    </fieldset>
    {slash && <SlashMenu anchor={row} commands={commands} selected={selected} category={category}
      onCategory={switchCategory} onHighlight={setSlashIndex} choose={command => convert(command.type, command)} onDismiss={dismiss} />}
  </div>;
}, (prev, next) => (
  prev.block === next.block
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
  && prev.context.pages === next.context.pages
  && prev.context.databases === next.context.databases
  && prev.context.revealBlockId === next.context.revealBlockId
));
export function BlockTree(props: TreeProps) {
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
      blockCount={props.blocks.length} context={props.context} depth={depth} readOnly={readOnly}
      isFocused={isFocused} rowFocusTarget={props.focusTarget?.blockId === block.id ? props.focusTarget : undefined}
      nestedFocusedId={nestedFocusedId} nestedFocusTarget={nestedFocusTarget}
      addedForCommand={commandBlock === block.id} setCommandBlock={setCommandBlock} />;
  })}
    {!readOnly && !props.blocks.length && <button className="ax-empty-block" onClick={() => { const block = makeBlock(); props.onChange([block]); props.onFocus(block.id); }}>
      <Plus size={13} />{t('添加内容…', 'Add content…')}</button>}</div>;
}
