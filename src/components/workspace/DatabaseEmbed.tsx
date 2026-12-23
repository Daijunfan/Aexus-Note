import { DatabaseWorkspace } from './DatabaseWorkspace';
import { t } from './ui';
import { useWorkspaceGeneration } from './lifecycle';
import './workspace.css';
import './calendar-timeline.css';

export interface DatabaseEmbedProps {
  databaseId: string;
  readOnly?: boolean;
  height?: number;
  revision?: number;
  onOpenNote?: (id: string) => void;
  onOpenDatabase?: (id: string) => void;
}
/** One database surface; it uses the same API queue and flush owner as Pages. */
export function DatabaseEmbed({ databaseId, readOnly = false, height, revision, onOpenNote, onOpenDatabase }: DatabaseEmbedProps) {
  const generation = useWorkspaceGeneration();
  const resolvedHeight = height !== undefined && Number.isFinite(height) ? Math.max(240, Math.min(1200, height)) : undefined;
  return <section className="ax-workspace ax-database-embed" style={{ height: resolvedHeight }} aria-label={t('内嵌数据库', 'Embedded database')}>
    <DatabaseWorkspace key={databaseId + ':' + generation} id={databaseId} compact readOnly={readOnly}
      refreshRevision={revision} inline={{ onOpen: onOpenDatabase }} onOpenNote={onOpenNote} />
  </section>;
}
export default DatabaseEmbed;
