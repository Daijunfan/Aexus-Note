import { useMemo } from 'react';
import type { CSSProperties } from 'react';
import type { NoteRelations, RelatedNote } from './models';

interface GraphPoint extends RelatedNote { x: number; y: number; center: boolean; }
interface LocalGraphProps {
  noteId: string; title: string; color: string; relations: NoteRelations;
  onOpenNote: (id: string) => void; label: string;
}

/** KnowledgeGraphView.swift uses ten direct neighbors on a responsive 34% × 33% ellipse. */
export function LocalGraph({ noteId, title, color, relations, onOpenNote, label }: LocalGraphProps) {
  const points = useMemo(() => {
    const noteMap = new Map([...relations.outgoing, ...relations.backlinks].map((note) => [note.id, note]));
    const seen = new Set([noteId]), neighbors: RelatedNote[] = [];
    for (const link of relations.links) {
      const id = link.sourceNoteId === noteId ? link.targetNoteId : link.targetNoteId === noteId ? link.sourceNoteId : '';
      const note = noteMap.get(id);
      if (note && !seen.has(id)) { seen.add(id); neighbors.push(note); }
      if (neighbors.length >= 10) break;
    }
    const center: GraphPoint = { id: noteId, title, folderId: '', colorHex: color, x: 50, y: 50, center: true };
    return [center, ...neighbors.map((note, index): GraphPoint => {
      const angle = index / Math.max(1, neighbors.length) * Math.PI * 2 - Math.PI / 2;
      return { ...note, x: 50 + Math.cos(angle) * 34, y: 50 + Math.sin(angle) * 33, center: false };
    })];
  }, [noteId, title, color, relations]);
  return <div className="ax-inspector-local-graph" role="group" aria-label={label}>
    <svg className="ax-inspector-graph-edges" width="100%" height="100%" aria-hidden="true">
      {points.filter((point) => !point.center).map((point) => <line key={point.id} x1="50%" y1="50%"
        x2={`${point.x}%`} y2={`${point.y}%`} className="ax-inspector-graph-edge" />)}
    </svg>
    {points.map((point) => <button key={point.id} type="button" aria-label={point.title} title={point.title}
      className={`ax-inspector-graph-node${point.center ? ' is-center' : ''}`}
      style={{ left: `${point.x}%`, top: `${point.y}%`, '--node-color': point.center ? '#E5A900' : point.colorHex } as CSSProperties}
      onClick={() => { if (!point.center) onOpenNote(point.id); }}>
      <span className="ax-inspector-graph-dot" /><span className="ax-inspector-graph-label">{point.title}</span>
    </button>)}
  </div>;
}
