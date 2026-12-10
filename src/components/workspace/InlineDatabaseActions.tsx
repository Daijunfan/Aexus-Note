import { useRef, useState } from 'react';
import { ArrowUpDown, Maximize2, MoreHorizontal, Pencil, Plus, Trash2 } from 'lucide-react';
import type { WorkspaceDatabase } from './domain';
import { EntityIcon, IconButton, MenuRow, Modal, Popover, t } from './ui';

export interface InlineDatabaseOptions {
  onOpen?: (id: string) => void;
  onRemove?: () => void;
  onResetHeight?: () => void;
  databases?: WorkspaceDatabase[];
  onSwitch?: (next: WorkspaceDatabase) => void;
}

export function RecordTitlePopover({ databaseTitle, className, triggerTitle, onCreate, onError }: {
  databaseTitle: string; className: string; triggerTitle?: string;
  onCreate: (title: string) => Promise<void>; onError: (error: unknown) => void;
}) {
  const [draft, setDraft] = useState('');
  const [creating, setCreating] = useState(false);
  const flight = useRef(false);
  const create = async (close: () => void) => {
    if (flight.current) return;
    flight.current = true; setCreating(true);
    try { await onCreate(draft.trim()); setDraft(''); close(); }
    catch (error) { onError(error); }
    finally { flight.current = false; setCreating(false); }
  };
  const title = t('在「' + databaseTitle + '」中新建记录', 'New Record in ' + databaseTitle);
  return <Popover className={className} align="end" width={264}
      label={<><Plus size={12} strokeWidth={2.8} />{t('新建', 'New')}</>}
      title={triggerTitle ?? title}>
      {close => <div className="ax-control-popover ax-quick-record">
        <strong>{title}</strong>
        <input autoFocus value={draft} disabled={creating} onChange={event => setDraft(event.target.value)}
          placeholder={t('记录标题…', 'Record title…')} aria-label={t('记录标题', 'Record title')}
          onKeyDown={event => {
            if (event.key === 'Enter' && !event.nativeEvent.isComposing && event.keyCode !== 229) {
              event.preventDefault(); event.stopPropagation(); void create(close);
            }
          }} />
        <button type="button" className="ax-primary-button" disabled={creating} onClick={() => void create(close)}>{t('创建', 'Create')}</button>
      </div>}
    </Popover>;
}

export function InlineDatabaseActions({ database, options, readOnly, count, onRename, onCreate, onError }: {
  database: WorkspaceDatabase; options?: InlineDatabaseOptions; readOnly: boolean; count: number;
  onRename: () => void; onCreate: (title: string) => Promise<void>; onError: (error: unknown) => void;
}) {
  const [confirm, setConfirm] = useState(false);
  const remove = options?.onRemove;
  const askRemove = () => { if (!readOnly && remove) { if (count) setConfirm(true); else remove(); } };
  const open = options?.onOpen;
  if (readOnly) return open ? <IconButton icon={Maximize2} label={t('全屏查看', 'Open Full Screen')} onClick={() => open(database.id)} /> : null;
  return <>
    <RecordTitlePopover className="ax-inline-add" databaseTitle={database.title} onCreate={onCreate} onError={onError} />
    <Popover align="end" className="ax-inline-more" label={<MoreHorizontal size={15} />} title={t('更多操作', 'More actions')}>
      {close => <>
        <MenuRow icon={Pencil} onClick={() => { close(); onRename(); }}>{t('重命名数据库', 'Rename Database')}</MenuRow>
        {options?.onResetHeight && <MenuRow icon={ArrowUpDown} onClick={() => { close(); options.onResetHeight?.(); }}>{t('重置高度', 'Reset Height')}</MenuRow>}
        {open && <MenuRow icon={Maximize2} onClick={() => { close(); open(database.id); }}>{t('全屏查看', 'Open Full Screen')}</MenuRow>}
        {options?.onSwitch && !!options.databases?.length && <>
          <div className="ax-menu-divider" /><span className="ax-menu-heading">{t('切换数据库', 'Switch Database')}</span>
          {options.databases.map(next => <MenuRow key={next.id} selected={next.id === database.id}
            onClick={() => { close(); if (next.id !== database.id) options.onSwitch?.(next); }}>
            <EntityIcon icon={next.icon} database size={13} /> {next.title}
          </MenuRow>)}
        </>}
        {remove && <><div className="ax-menu-divider" /><MenuRow icon={Trash2} danger onClick={() => { close(); askRemove(); }}>
          {t('移除嵌入数据库', 'Remove Database Block')}</MenuRow></>}
      </>}
    </Popover>
    {remove && <IconButton icon={Trash2} className="ax-inline-remove" label={t('删除此数据库块', 'Delete this database block')} onClick={askRemove} />}
    {confirm && remove && <Modal title={t('删除内嵌数据库？', 'Delete Inline Database?')} onClose={() => setConfirm(false)} footer={<>
      <button type="button" className="ax-secondary-button" onClick={() => setConfirm(false)}>{t('取消', 'Cancel')}</button>
      <button type="button" className="ax-danger-button" onClick={() => { setConfirm(false); remove(); }}>{t('移除', 'Remove')}</button>
    </>}><p>{t('确定从当前页面中移除内嵌数据库「' + database.title + '」吗？', 'Remove “' + database.title + '” from this page?')}</p></Modal>}
  </>;
}
