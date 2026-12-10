import type { PageBlock, TextRun } from './domain';
import { newId } from './domain';

export function walkBlocks(blocks: PageBlock[]): PageBlock[] {
  return blocks.flatMap(block => [block, ...walkBlocks(block.children), ...block.columns.flatMap(column => walkBlocks(column.blocks))]);
}
export function updateBlock(blocks: PageBlock[], id: string, transform: (block: PageBlock) => PageBlock): PageBlock[] {
  return blocks.map(block => block.id === id ? transform(block) : {
    ...block, children: updateBlock(block.children, id, transform),
    columns: block.columns.map(column => ({ ...column, blocks: updateBlock(column.blocks, id, transform) })),
  });
}
export function removeBlock(blocks: PageBlock[], id: string): PageBlock[] {
  return blocks.filter(block => block.id !== id).map(block => ({
    ...block, children: removeBlock(block.children, id),
    columns: block.columns.map(column => ({ ...column, blocks: removeBlock(column.blocks, id) })),
  }));
}
function insertBefore(blocks: PageBlock[], target: string, inserted: PageBlock): PageBlock[] {
  return blocks.flatMap(block => block.id === target ? [inserted, block] : [{ ...block,
    children: insertBefore(block.children, target, inserted),
    columns: block.columns.map(column => ({ ...column, blocks: insertBefore(column.blocks, target, inserted) })),
  }]);
}
export function moveBlockBefore(blocks: PageBlock[], id: string, target: string): PageBlock[] {
  const source = walkBlocks(blocks).find(block => block.id === id);
  if (!source || id === target || walkBlocks([source]).some(block => block.id === target)) return blocks;
  return insertBefore(removeBlock(blocks, id), target, source);
}
export function cloneBlock(block: PageBlock): PageBlock {
  return { ...structuredClone(block), id: newId(), richRuns: block.richRuns.map(run => ({ ...run, id: newId() })),
    children: block.children.map(cloneBlock), columns: block.columns.map(column => ({ ...column, id: newId(), blocks: column.blocks.map(cloneBlock) })) };
}
export function sliceRuns(runs: TextRun[], from: number, to = Infinity): TextRun[] {
  let offset = 0;
  return runs.flatMap(run => {
    const start = offset; offset += run.text.length;
    const text = run.text.slice(Math.max(0, from - start), Math.max(0, Math.min(run.text.length, to - start)));
    return text ? [{ ...run, id: newId(), text }] : [];
  });
}
export function headingList(blocks: PageBlock[]) {
  return walkBlocks(blocks).filter(block => ['heading1', 'heading2', 'heading3'].includes(block.type))
    .map(block => ({ id: block.id, title: block.text || block.richRuns.map(run => run.text).join(''), level: Number(block.type.slice(-1)) }));
}
