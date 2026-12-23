import { lazy, Suspense } from 'react';
import { changeSegment, readSegment } from '../editor/model';
import type { EmbedContext } from '../editor/types';
import { text } from '../common/models';

const PadEmbed = lazy(() => import('../pad').then(m => ({ default: m.PadEmbed })));
const DatabaseEmbed = lazy(() => import('../workspace').then(m => ({ default: m.DatabaseEmbed })));

interface Props {
  context: EmbedContext;
  revision: number;
  onOpen: (id: string, kind?: string) => void;
}

/** Inline blocks share their studio's real data owner and preserve the source segment. */
export function NoteEmbed({ context, revision, onOpen }: Props) {
  const segment = readSegment(context.segment);
  if (context.kind === 'database') return <Suspense><DatabaseEmbed revision={revision} databaseId={context.id}
    height={typeof segment.data.height === 'number' ? segment.data.height : undefined}
    readOnly={context.readOnly} onOpenNote={(id) => onOpen(id, 'notes')}
    onOpenDatabase={(id) => onOpen(id, 'database')} /></Suspense>;
  return <Suspense><PadEmbed diagramId={context.id} caption={text(segment.data.caption)} revision={revision}
    readOnly={context.readOnly} onOpen={(id) => onOpen(id, 'drawio')}
    onChange={(diagramId, caption) => context.onChange(changeSegment(context.segment, { diagramId, caption }))}
    onDelete={() => context.onChange(null)} /></Suspense>;
}
