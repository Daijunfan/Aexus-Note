import { useEffect, useRef, useState } from 'react';
import { withWorkspaceWriteBarrier } from '../../store';
import { workspaceRequest } from './api';
import type { BlockEmbedProps } from './BlockEmbeds';
import { DatabaseWorkspace } from './DatabaseWorkspace';
import { assertWorkspaceGeneration, workspaceGeneration } from './lifecycle';
import { t } from './ui';

const defaultHeight = 440;
const clamped = (height: number) => Math.max(240, Math.min(920, height));

/** As in InlineDatabaseBlockView, height belongs to the chosen database, not the page. */
export function PageDatabaseEmbed({ id, block, update, context, onRemove, readOnly = false }: BlockEmbedProps & { id: string }) {
  const key = 'aexus.inlineDbHeight.' + id.toUpperCase();
  const owner = useRef(workspaceGeneration());
  const [height, setHeight] = useState(defaultHeight);
  const [dragging, setDragging] = useState(false);
  const changed = useRef(false);
  const drag = useRef<{ pointer: number; y: number; height: number; ratio: number } | null>(null);
  const queue = useRef(Promise.resolve());
  useEffect(() => {
    let live = true;
    void workspaceRequest<Record<string, unknown>>('settings.get').then(settings => {
      const saved = settings[key];
      if (live && !changed.current && typeof saved === 'number' && Number.isFinite(saved)) setHeight(clamped(saved));
    }).catch(() => { /* An absent preference leaves the default content height. */ });
    return () => { live = false; };
  }, [key]);
  const commitHeight = (value: number) => {
    if (readOnly) return;
    const next = clamped(value);
    changed.current = true; setHeight(next);
    queue.current = queue.current.then(async () => {
      assertWorkspaceGeneration(owner.current);
      await workspaceRequest('settings.update', { settings: { [key]: next } });
    }).catch(context.onError);
  };
  const mutate = (action: () => void) => {
    if (readOnly) return;
    void withWorkspaceWriteBarrier(() => { assertWorkspaceGeneration(owner.current); action(); }).catch(context.onError);
  };
  const reset = () => commitHeight(defaultHeight);
  const help = t('上下拖动调整高度，双击重置默认高度', 'Drag vertically to resize height; double-click to reset');
  return <div className={'ax-inline-database ax-page-database' + (dragging ? ' is-resizing' : '')}
    style={{ height: height + 38 + 14 + 1 }}>
    <DatabaseWorkspace id={id} compact readOnly={readOnly} onOpenNote={context.onOpenNote} inline={{
      onOpen: context.onOpenPage, databases: context.databases, onResetHeight: reset,
      onSwitch: database => mutate(() => update({ ...block, inlineDatabaseId: database.id, text: database.title })),
      onRemove: onRemove ? () => mutate(onRemove) : undefined,
    }} />
    <button type="button" className="ax-inline-resize" title={help} aria-label={help} disabled={readOnly}
      onDoubleClick={reset} onKeyDown={event => {
        if (event.key === 'ArrowUp' || event.key === 'ArrowDown') {
          event.preventDefault(); event.stopPropagation(); commitHeight(height + (event.key === 'ArrowUp' ? -10 : 10));
        } else if (event.key === 'Home') { event.preventDefault(); reset(); }
      }}
      onPointerDown={event => {
        if (event.button !== 0 || !event.isPrimary || drag.current) return;
        const node = event.currentTarget;
        const ratio = node.offsetHeight / (node.getBoundingClientRect().height || node.offsetHeight || 1);
        node.setPointerCapture(event.pointerId); changed.current = true;
        drag.current = { pointer: event.pointerId, y: event.clientY, height, ratio };
        setDragging(true);
      }}
      onPointerMove={event => {
        const start = drag.current;
        if (start?.pointer === event.pointerId) setHeight(clamped(start.height + (event.clientY - start.y) * start.ratio));
      }}
      onPointerUp={event => {
        const start = drag.current;
        if (start?.pointer !== event.pointerId) return;
        drag.current = null; setDragging(false);
        commitHeight(start.height + (event.clientY - start.y) * start.ratio);
      }}
      onLostPointerCapture={() => {
        if (drag.current) setHeight(drag.current.height);
        drag.current = null; setDragging(false);
      }}><span /></button>
  </div>;
}
