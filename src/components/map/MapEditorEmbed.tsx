import { PadEmbed } from '../pad';
import { DatabaseEmbed } from '../workspace';
import { changeSegment, readSegment, text } from '../editor/model';
import type { EmbedContext } from '../editor';

interface Props {
  context: EmbedContext;
  revision: number;
  onOpen: (kind: 'database' | 'drawioDiagram', id: string) => void;
  onOpenNote: (id: string) => void;
}
export function MapEditorEmbed({ context, revision, onOpen, onOpenNote }: Props) {
  if (context.kind === 'database') return <DatabaseEmbed databaseId={context.id} revision={revision} readOnly={context.readOnly}
    onOpenNote={onOpenNote} onOpenDatabase={id => onOpen('database', id)} />;
  const { data } = readSegment(context.segment);
  return <PadEmbed diagramId={context.id} caption={text(data.caption)} revision={revision} readOnly={context.readOnly}
    onOpen={id => onOpen('drawioDiagram', id)}
    onChange={(diagramId, caption) => context.onChange(changeSegment(context.segment, { diagramId, caption }))} />;
}
