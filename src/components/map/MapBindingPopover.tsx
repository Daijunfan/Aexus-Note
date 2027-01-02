import { useState } from 'react';
import { Check, FilePlus2, FileText, Link2Off, LockKeyhole, Search, StickyNote } from 'lucide-react';
import { MapPopover } from './MapPopover';
import { formatForDisplay } from '../common/formulaDisplay';
import type { PopoverAnchor } from './MapPopover';
import type { MapNode, NoteSummary, Translate } from './types';

export type BindingChoice = { kind: 'existing'; noteId: string } | { kind: 'notes' } | { kind: 'detached' } | { kind: 'none' };
interface Props {
  nodes?: readonly MapNode[];
  anchor: PopoverAnchor; node: MapNode; notes: NoteSummary[]; busy: boolean; translate: Translate;
  onChoose: (choice: BindingChoice) => void; onClose: () => void;
}
export function MapBindingPopover({ anchor, node, nodes = [], notes, busy, translate: t, onChoose, onClose }: Props) {
  const [query, setQuery] = useState('');
  const needle = query.trim().toLocaleLowerCase();
  const linkedId = node.noteBinding.kind === 'linkedNote' ? node.noteBinding.noteId : null;
  const linkedUpper = linkedId?.toUpperCase() ?? null;
  const linked = linkedUpper && notes.find(note => note.id.toUpperCase() === linkedUpper);
  const owners = new Map<string, string>();
  for (const item of nodes) {
    if (item.id !== node.id && item.noteBinding.kind === 'linkedNote') owners.set(item.noteBinding.noteId.toUpperCase(), item.title);
  }
  const matches = notes.filter(note => !note.isDeleted && (!needle ||
    [note.path, note.title, formatForDisplay(note.title)].join(' / ').toLocaleLowerCase().includes(needle)));
  return <MapPopover anchor={anchor} onClose={onClose} className="map-binding-popover" label={t('节点笔记绑定', 'Node Note Binding')}>
    <h3>{node.noteBinding.kind === 'none' ? t('节点笔记绑定', 'Node Note Binding') : node.noteBinding.kind === 'linkedNote'
      ? t('笔记库联动', 'Notes-linked') : t('Map 独立笔记', 'Map-local')}</h3>
    {linked && <p className="map-muted">{[formatForDisplay(linked.path || ''), formatForDisplay(linked.title)].filter(Boolean).join(' / ')}</p>}
    <button className="map-binding-choice is-detached" disabled={busy} onClick={() => onChoose({ kind: 'detached' })}>
      <StickyNote size={17} /><span><strong>{t('新建 Map 独立笔记', 'New Map-local note')}</strong>
        <small>{t('由当前 Map 管理，不影响 Notes 页面', 'Managed by Map only, hidden from Notes')}</small></span>
    </button>
    <button className="map-binding-choice" disabled={busy} onClick={() => onChoose({ kind: 'notes' })}>
      <FilePlus2 size={17} /><span><strong>{t('新建笔记库联动笔记', 'New Notes-linked note')}</strong>
        <small>{t('在 Notes 页面生成新笔记并关联', 'Creates a Note in Notes library')}</small></span>
    </button>
    <div className="map-menu-divider" /><h4>{t('或绑定已存在的 Notes 笔记', 'Or Bind an Existing Note')}</h4>
    <label className="map-binding-search"><Search size={13} /><input value={query} onChange={event => setQuery(event.target.value)}
      placeholder={t('搜索 Notes 笔记…', 'Search Notes…')} aria-label={t('搜索 Notes 笔记', 'Search Notes')} /></label>
    <div className="map-binding-results" role="list">
      {matches.map(note => {
        const owner = owners.get(note.id.toUpperCase());
        const title = formatForDisplay(note.title) || t('未命名笔记', 'Untitled Note');
        const path = formatForDisplay(note.path || '');
        const fullTitle = [path, title].filter(Boolean).join(' / ');
        const isCurrent = linkedUpper !== null && note.id.toUpperCase() === linkedUpper;
        return <button key={note.id} title={fullTitle} disabled={busy || owner !== undefined} className={'map-menu-row ' + (isCurrent ? 'is-selected' : '')}
        onClick={() => onChoose({ kind: 'existing', noteId: note.id })}>
        {note.isLocked ? <LockKeyhole size={13} /> : <FileText size={13} />}<span>{title}
          {path && <small>{path}</small>}
          {owner !== undefined && <small>{t('已绑定其他节点，请先解绑', 'Already bound. Unbind first')} · {formatForDisplay(owner)}</small>}</span>
        {isCurrent && <Check size={12} />}
      </button>;
      })}
      {!matches.length && <p className="map-muted">{t('没有匹配的笔记', 'No matching notes')}</p>}
    </div>
    {node.noteBinding.kind !== 'none' && <button className="map-menu-row is-destructive" disabled={busy} onClick={() => onChoose({ kind: 'none' })}>
      <Link2Off size={14} /><span>{node.noteBinding.kind === 'detachedMapNote' ? t('解除绑定并删除独立 Map 笔记…', 'Unbind & Delete Map Note…') : t('解除当前绑定', 'Unbind Current Note')}</span>
    </button>}
  </MapPopover>;
}
