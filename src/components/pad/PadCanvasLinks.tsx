import { useState } from 'react';
import { Search, Workflow } from 'lucide-react';
import { formatForDisplay } from '../common/formulaDisplay';
import { withWorkspaceWriteBarrier } from '../../store/transitions';
import type { PadController } from './PadController';
import { PadModal } from './PadDialogs';
import { getPadDiagramSpec } from './padDiagramCatalog';
import type { PadDiagram, Translate } from './types';

interface Props {
  controller: PadController;
  diagram: PadDiagram;
  catalog: PadDiagram[];
  open: boolean;
  onClose: () => void;
  t: Translate;
}

function typeLabel(item: PadDiagram, t: Translate) {
  if (item.padKind !== 'code') return t('画板', 'Pad');
  if (!item.diagramType) return t('图表', 'Diagram');
  const spec = getPadDiagramSpec(item.diagramType);
  return t(spec.labelZh, spec.labelEn);
}

export function PadCanvasLinks({ controller, diagram, catalog, open, onClose, t }: Props) {
  const [query, setQuery] = useState('');
  const [placing, setPlacing] = useState<PadDiagram | null>(null);
  const pageId = controller.getSnapshot().pageId;
  const current = () => controller.isCurrent && controller.options.isActive && controller.getSnapshot().diagram?.id === diagram.id
    && controller.getSnapshot().pageId === pageId && !controller.getSnapshot().privacyPending;

  const place = async (x: number, y: number) => {
    setPlacing(null);
    if (!placing || !current()) return;
    const title = Array.from(formatForDisplay(placing.title.trim()) || t('未命名', 'Untitled'));
    const short = title.length > 20 ? title.slice(0, 19).join('') + '…' : title.join('');
    const card = { aexusLinkTarget: placing.id, title: short, subtitle: typeLabel(placing, t), width: 204, height: 60 };
    await withWorkspaceWriteBarrier(async () => {
      if (!current()) return;
      const count = await controller.run('insertNotesOnCanvas', [[card], [], { x, y }]);
      if (count !== 1) throw new Error(t('插入子图失败。', 'Could not place sub-diagram.'));
      if (!current()) return;
      // The isolated engine hardcodes its initial geometry. Reproject the
      // normalized XML once, keeping the generated cell and page IDs.
      const snapshot = await controller.run('flushSnapshotNow', [true]);
      if (!current()) return;
      const cellId = controller.getSnapshot().selection.cellId;
      await controller.receiveSnapshot(snapshot);
      if (!current()) return;
      await controller.mountDiagram();
      if (cellId && controller.getSnapshot().diagram?.id === diagram.id) await controller.locate(diagram.id, { pageId, cellId });
    });
  };

  if (!open && !placing) return null;
  const needle = query.trim().toLowerCase();
  const other = catalog.filter(item => item.id !== diagram.id && (!needle || item.title.toLowerCase().includes(needle) || formatForDisplay(item.title).toLowerCase().includes(needle)));
  const groups = [
    { label: t('子页面', 'Child pages'), items: other.filter(item => item.parentDiagramId === diagram.id) },
    { label: t('其他画板与图表', 'Other Pads & Diagrams'), items: other.filter(item => item.parentDiagramId !== diagram.id) },
  ];
  const close = () => { setQuery(''); onClose(); };
  return <>
    {open && <PadModal title={t('插入子图节点', 'Place Sub-Page Mini-Node')} closeLabel={t('关闭', 'Close')} onClose={close}>
      <div className="pad-note-picker pad-element-picker">
        <label className="pad-search-field"><Search size={14}/><input autoFocus placeholder={t('搜索子图或画板', 'Find a Diagram or Pad')} value={query} onChange={e => setQuery(e.target.value)}/></label>
        <div className="pad-picker-list">
          {groups.map(group => group.items.length > 0 && <div key={group.label}>
            <div className="pad-menu-section">{group.label}</div>
            {group.items.map(item => <button key={item.id} onClick={() => { close(); setPlacing(item); }}>
              <Workflow size={14}/><span>{formatForDisplay(item.title)}</span><small>{typeLabel(item, t)}</small>
            </button>)}
          </div>)}
          {!other.length && <p>{t('没有可插入的子图或画板', 'No matching diagrams or Pads')}</p>}
        </div>
      </div>
    </PadModal>}
    {placing && <button type="button" autoFocus className="pad-link-placement"
      onKeyDown={e => { if (e.key === 'Escape') setPlacing(null); }}
      onContextMenu={e => { e.preventDefault(); setPlacing(null); }}
      onClick={e => {
        const rect = e.currentTarget.getBoundingClientRect();
        void place(e.clientX - rect.left, e.clientY - rect.top).catch(controller.report);
      }}><span>{t('点击放置子图 · Esc 取消', 'Click to place · Esc to cancel')}</span></button>}
  </>;
}
