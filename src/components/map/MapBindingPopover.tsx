import { useState } from 'react';
import { Check, FilePlus2, FileText, Link2Off, LockKeyhole, Search, StickyNote } from 'lucide-react';
import { MapPopover } from './MapPopover';
import type { PopoverAnchor } from './MapPopover';
import type { MapNode, NoteSummary, Translate } from './types';

export type BindingChoice = { kind: 'existing'; noteId: string } | { kind: 'notes' } | { kind: 'detached' } | { kind: 'none' };
interface Props {
  anchor: PopoverAnchor; node: MapNode; notes: NoteSummary[]; busy: boolean; translate: Translate;
  onChoose: (choice: BindingChoice) => void; onClose: () => void;
}
export function MapBindingPopover({ anchor, node, notes, busy, translate: t, onChoose, onClose }: Props) {
  const [query, setQuery] = useState('');
  const needle = query.trim().toLocaleLowerCase();
  const matches = notes.filter(note => !note.isDeleted && (!needle || note.title.toLocaleLowerCase().includes(needle))).slice(0, 25);
  return <MapPopover anchor={anchor} onClose={onClose} className="map-binding-popover" label={t('节点笔记绑定', 'Node Note Binding')}>
    <h3>{t('节点笔记绑定', 'Node Note Binding')}</h3>
    <button className="map-binding-choice is-detached" disabled={busy} onClick={() => onChoose({ kind: 'detached' })}>
      <StickyNote size={17} /><span><strong>{t('新建独立 Map 笔记', 'New Decoupled Map Note')}</strong>
        <small>{t('由当前 Map 管理，不影响 Notes 页面', 'Managed by Map only, hidden from Notes')}</small></span>
    </button>
    <button className="map-binding-choice" disabled={busy} onClick={() => onChoose({ kind: 'notes' })}>
      <FilePlus2 size={17} /><span><strong>{t('在 Notes 中新建笔记并绑定', 'Create & Bind Note in Notes')}</strong>
        <small>{t('在 Notes 页面生成新笔记并关联', 'Creates a Note in Notes library')}</small></span>
    </button>
    <div className="map-menu-divider" /><h4>{t('或绑定已存在的 Notes 笔记', 'Or Bind an Existing Note')}</h4>
    <label className="map-binding-search"><Search size={13} /><input value={query} onChange={event => setQuery(event.target.value)}
      placeholder={t('搜索 Notes 笔记…', 'Search Notes…')} aria-label={t('搜索 Notes 笔记', 'Search Notes')} /></label>
    <div className="map-binding-results" role="list">
      {matches.map(note => <button key={note.id} disabled={busy} className={'map-menu-row ' + (node.noteBinding.kind === 'linkedNote' && node.noteBinding.noteId === note.id ? 'is-selected' : '')}
        onClick={() => onChoose({ kind: 'existing', noteId: note.id })}>
        {note.isLocked ? <LockKeyhole size={13} /> : <FileText size={13} />}<span>{note.title || t('未命名笔记', 'Untitled Note')}</span>
        {node.noteBinding.kind === 'linkedNote' && node.noteBinding.noteId === note.id && <Check size={12} />}
      </button>)}
      {!matches.length && <p className="map-muted">{t('没有匹配的笔记', 'No matching notes')}</p>}
    </div>
    {node.noteBinding.kind !== 'none' && <button className="map-menu-row is-destructive" disabled={busy} onClick={() => onChoose({ kind: 'none' })}>
      <Link2Off size={14} /><span>{node.noteBinding.kind === 'detachedMapNote' ? t('解除绑定并删除独立 Map 笔记…', 'Unbind & Delete Map Note…') : t('解除当前绑定', 'Unbind Current Note')}</span>
    </button>}
  </MapPopover>;
}
