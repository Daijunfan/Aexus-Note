import { useEffect, useMemo, useRef, useState } from 'react';
import { formatForDisplay } from '../common/formulaDisplay';
import type { BlockSegmentProps } from '../editor/BlockSegments';
import { array, headingLevel, paragraphText, readSegment, record, text } from '../editor/model';
import { BlockTree } from './BlockTree';
import { DeferredHeadingsContext, type BlockContext } from './BlockEmbeds';
import { headingList, moveBlock, walkBlocks } from './blockTreeModel';
import { makeBlock } from './domain';
import type { PageBlock } from './domain';
import type { BlockFocusTarget } from './RichBlockInput';
import './workspace.css';
import './blocks.css';

// Older extension segments keep their content directly on the segment.
function blocksFor(segment: unknown): PageBlock[] {
  const { kind, data } = readSegment(segment);
  if (Array.isArray(data.blocks)) return data.blocks as PageBlock[];
  const block = makeBlock(kind === 'columns' ? 'columnList' : kind === 'toc' ? 'tableOfContents' : kind === 'toggle' ? 'toggle' : 'callout', text(data.text) || text(data.title));
  if (kind === 'toggle') {
    block.isExpanded = !data.collapsed;
    if (Array.isArray(data.children)) block.children = data.children.map(child => makeBlock('paragraph', text(record(child).text)));
  }
  if (kind === 'columns' && Array.isArray(data.columns)) block.columns = data.columns.map(col => ({
    id: crypto.randomUUID(), widthRatio: 1 / array(data.columns).length,
    blocks: array(record(col).blocks).map(child => makeBlock('paragraph', text(record(child).text))),
  }));
  return [block];
}

function noteHeadings(segments: unknown[]) {
  return segments.flatMap(segment => {
    const { data } = readSegment(segment);
    if (Array.isArray(data.blocks)) return headingList(array(data.blocks) as PageBlock[]);
    return array(data.paragraphs).flatMap(p => {
      const level = headingLevel(record(p).style);
      const title = level ? formatForDisplay(paragraphText(p).trim()) : '';
      return level && title ? [{ id: text(record(p).id), level, title }] : [];
    });
  });
}

// The containing Note owns history, revision checks and saves, including nested edits.
export default function NoteBlocks(props: BlockSegmentProps) {
  const [focusedId, setFocused] = useState<string | null>(null);
  const [focusTarget, setTarget] = useState<BlockFocusTarget>();
  const seq = useRef(0);
  const sources = useRef<BlockContext['sources']>(new Map());
  const blocks = useMemo(() => blocksFor(props.segment), [props.segment]);
  const consumedAutoFocusRef = useRef(false);
  useEffect(() => {
    if (!props.autoFocusBlock || props.readOnly || consumedAutoFocusRef.current) return;
    const first = blocks[0];
    if (!first) return;
    const targetId = first.type === 'columnList'
      ? (first.columns[0]?.blocks[0]?.id ?? first.id)
      : first.id;
    consumedAutoFocusRef.current = true;
    setFocused(targetId);
    setTarget({ blockId: targetId, edge: 'end', seq: ++seq.current });
    props.onAutoFocusConsumed?.();
  }, [props.autoFocusBlock, props.readOnly, blocks, props.onAutoFocusConsumed]);
  const hasToc = useMemo(() => walkBlocks(blocks).some(block => block.type === 'tableOfContents'), [blocks]);
  const headings = useMemo(() => hasToc ? noteHeadings(props.segments ?? []) : null, [hasToc, props.segments]);
  const context: BlockContext = {
    pageId: props.noteId, insideNote: true, allBlocks: blocks, sources: sources.current,
    pages: [], databases: [], beforeFlush: props.beforeFlush,
    onOpenPage: id => props.onOpenEntity?.(id, 'notion'), onOpenNote: props.onOpenNote,
    onOpenMap: id => props.onOpenEntity?.(id, 'map'), onCatalogChange: () => props.onCatalogChange?.(),
    onError: error => props.onError(error instanceof Error ? error.message : String(error)),
  };
  return <div className="ax-workspace ax-note-blocks">
    <DeferredHeadingsContext.Provider value={headings}>
      <BlockTree blocks={blocks} context={context} readOnly={props.readOnly} focusedId={focusedId} focusTarget={focusTarget}
        onChange={(next, _selection, _id, group) => next.length ? props.onChange({ blocks: next }, !!group) : props.onReplace(null)}
        onMove={(from, to, after) => props.onChange({ blocks: moveBlock(blocks, from, to, after) })}
        onFocus={(blockId, request) => {
          setFocused(blockId);
          setTarget(request ? { blockId, seq: ++seq.current, ...(typeof request === 'string' ? { edge: request } : request) } : undefined);
        }} />
    </DeferredHeadingsContext.Provider>
  </div>;
}
