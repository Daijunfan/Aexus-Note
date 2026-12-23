import { useState } from 'react';
import { FileText, Link2, Workflow } from 'lucide-react';
import { withWorkspaceWriteBarrier } from '../../store/transitions';
import type { PadController } from './PadController';
import { PadMenu, PadMenuItem } from './PadMenu';
import { handlePadIdentifierDrop } from './padDropController';
import { padApi } from './padApi';
import { isPrivateNote } from './types';
import type { PadDiagram, PadNoteSummary, Translate } from './types';

interface Props {
  controller: PadController;
  diagram: PadDiagram;
  catalog: PadDiagram[];
  onOpen: (id: string) => void;
  t: Translate;
}

export function PadCanvasLinks({ controller, diagram, catalog, onOpen, t }: Props) {
  const [notes, setNotes] = useState<PadNoteSummary[]>([]);
  const [query, setQuery] = useState('');
  const [placing, setPlacing] = useState<PadDiagram | PadNoteSummary | null>(null);
  const selection = controller.getSnapshot().selection;
  const pageId = controller.getSnapshot().pageId;
  const current = () => controller.isCurrent && controller.options.isActive && controller.getSnapshot().diagram?.id === diagram.id
    && controller.getSnapshot().pageId === pageId && !controller.getSnapshot().privacyPending;

  const target = selection.selectionCount === 1 && selection.aexusLinkTarget;

  const place = async (x: number, y: number) => {
    setPlacing(null);
    if (!placing || !current()) return;
    if (!('padKind' in placing)) {
      await handlePadIdentifierDrop(controller, { type: 'dropIdentifierString', payload: {
        diagramId: diagram.id, token: 'note:' + placing.id, dropPoint: { x, y },
      } });
      return;
    }
    const kind = placing.padKind === 'code' ? 'Diagram' : 'Pad';
    const card = { aexusLinkTarget: placing.id, title: '↗ ' + placing.title, subtitle: kind };
    await withWorkspaceWriteBarrier(async () => {
      if (!current()) return;
      const count = await controller.run('insertNotesOnCanvas', [[card], [], { x, y }]);
      if (count !== 1) throw new Error(t('插入链接失败。', 'Could not insert link.'));
      await controller.flush();
    });
  };

  const matches = (item: { title: string }) => item.title.toLocaleLowerCase().includes(query.trim().toLocaleLowerCase());
  const other = catalog.filter(item => item.id !== diagram.id && matches(item));
  const groups = [
    { label: t('子页面', 'Child pages'), items: other.filter(item => item.parentDiagramId === diagram.id) },
    { label: t('其他画板与图表', 'Other Pads & Diagrams'), items: other.filter(item => item.parentDiagramId !== diagram.id) },
    { label: t('笔记', 'Notes'), items: notes.filter(matches) },
  ];
  return <>
    {target && <button type="button" className="pad-link-open" onClick={() => onOpen(target)}><Link2 size={13}/>{t('打开链接', 'Open link')}</button>}
    <PadMenu className="pad-link-trigger" title={t('插入画布链接', 'Insert canvas link')} label={<Link2 size={16}/>} width={288}
      onPresent={() => {
        setQuery('');
        void padApi.notes().then(list => { if (current()) setNotes(list.filter(n => !n.isDeleted && !isPrivateNote(n))); }).catch(controller.report);
      }}>
      {close => <>
        <input className="pad-link-search" placeholder={t('搜索子图、画板或笔记', 'Find a Diagram, Pad or Note')} value={query} onChange={e => setQuery(e.target.value)}/>
        {groups.map(group => group.items.length > 0 && <div key={group.label}>
          <div className="pad-menu-section">{group.label}</div>
          {group.items.map(item => <PadMenuItem key={item.id} icon={'padKind' in item ? <Workflow size={14}/> : <FileText size={14}/>}
            onClick={() => { close(); setPlacing(item); }}>{item.title}</PadMenuItem>)}
        </div>)}
      </>}
    </PadMenu>
    {placing && <button type="button" autoFocus className="pad-link-placement"
      onKeyDown={e => { if (e.key === 'Escape') setPlacing(null); }}
      onContextMenu={e => { e.preventDefault(); setPlacing(null); }}
      onClick={e => {
        const rect = e.currentTarget.getBoundingClientRect();
        void place(e.clientX - rect.left, e.clientY - rect.top).catch(controller.report);
      }}><span>{t('点击放置链接 · Esc 取消', 'Click to place link · Esc to cancel')}</span></button>}
  </>;
}
