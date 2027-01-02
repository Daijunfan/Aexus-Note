import { useEffect, useMemo, useRef, useState } from 'react';
import type { CSSProperties, ReactNode } from 'react';
import { Check, CheckCircle2, Circle, Flag, Link2, Plus, Trash2, X } from 'lucide-react';
import { DatePickerButton, InlineCalendar, TimePickerButton } from '../common/CustomDateTimePicker';
import { formatForDisplay } from '../common/formulaDisplay';
import { UniversalColorSwatchButton } from '../common/UniversalColorPicker';
import { workspaceRequest as request } from './api';
import type { DatabaseConfig, PropertySchema, PropertyValue, RelationSpec, WorkspaceDatabase, WorkspaceItem } from './domain';
import { newId, nowSeconds, priorityColors, propertyValue, readProperty, swatches } from './domain';
import { workspaceApi } from './api';
import { addDays, formatDueDate, fromDateInput, startOfDay, toDateInput } from './dates';
import { priorityName, stageName } from './query';
import { IconButton, MenuRow, Modal, Popover, Select, t } from './ui';
import { ImeInput, ImeTextarea } from './DeferredField';
import { useDurableDraft } from './useDurableDraft';
import { acknowledged, renderSnapshot } from './persistence';

export function PropertyEditor({ schema, value, disabled = false, onChange }: { schema: PropertySchema; value?: PropertyValue; disabled?: boolean; onChange: (value: PropertyValue | undefined) => void }) {
  const raw = readProperty(value);
  if (schema.type === 'checkbox') return <input type="checkbox" disabled={disabled} aria-label={schema.name} checked={raw === true} onChange={event => onChange(propertyValue('checkbox', event.target.checked))} />;
  if (schema.type === 'select') return <Select disabled={disabled} value={typeof raw === 'string' ? raw : ''} label={schema.name} search={t('搜索选项…', 'Search options…')}
    options={[{ value: '', label: t('清除', 'Clear') }, ...schema.options.map(option => ({ value: option.id, label: option.label, color: option.colorHex }))]}
    onChange={next => onChange(propertyValue('select', next || null))} />;
  if (schema.type === 'multiSelect') {
    const selected = Array.isArray(raw) ? raw as string[] : [];
    const chosen = schema.options.filter(option => selected.includes(option.id));
    return <Popover disabled={disabled} className="ax-select" label={chosen.length > 0 ? <span className="ax-multi-pills">{chosen.map(option => (
      <span key={option.id} className="ax-multi-pill" style={{ '--pill-color': option.colorHex } as CSSProperties}>
        <i className="ax-multi-pill-dot" aria-hidden="true" />{option.label}
      </span>
    ))}</span> : '—'} title={schema.name}>
      {schema.options.map(option => <MenuRow key={option.id} selected={selected.includes(option.id)} onClick={() => onChange(propertyValue('multiSelect',
        selected.includes(option.id) ? selected.filter(id => id !== option.id) : [...selected, option.id]))}><i className="ax-color-dot" style={{ background: option.colorHex }} />{option.label}</MenuRow>)}
    </Popover>;
  }
  if (schema.type === 'date') return <DatePickerButton disabled={disabled} ariaLabel={schema.name} value={toDateInput(typeof raw === 'number' ? raw : null)}
    onChange={nextIso => onChange(propertyValue('date', fromDateInput(nextIso)))} />;
  return <TextPropertyInput schema={schema} raw={raw} disabled={disabled} onChange={onChange} />;
}
function TextPropertyInput({ schema, raw, disabled = false, onChange }: { schema: PropertySchema; raw: unknown; disabled?: boolean; onChange: (value: PropertyValue | undefined) => void }) {
  const [text, setText] = useState(raw == null ? '' : String(raw));
  const focused = useRef(false), composing = useRef(false), cancelled = useRef(false);
  const invalid = schema.type === 'number' && text.trim() !== '' && !Number.isFinite(Number(text));
  useEffect(() => { if (!focused.current && !invalid) setText(raw == null ? '' : String(raw)); }, [raw, invalid]);
  const commit = (value: string) => {
    if (disabled) return;
    if (schema.type === 'number') {
      if (!value.trim()) {
        if (raw != null && raw !== '') onChange(undefined);
      } else if (Number.isFinite(Number(value))) {
        const parsed = Number(value);
        if (raw !== parsed) onChange(propertyValue('number', parsed));
      }
    } else {
      const current = raw == null ? '' : String(raw);
      if (value !== current) onChange(propertyValue(schema.type, value));
    }
  };
  return <input type={schema.type === 'url' ? 'url' : 'text'} disabled={disabled} inputMode={schema.type === 'number' ? 'decimal' : undefined}
    className={invalid ? 'is-invalid' : undefined} aria-invalid={invalid || undefined}
    aria-label={schema.name} value={text} onFocus={() => { focused.current = true; }}
    onChange={event => { setText(event.target.value); if (!composing.current) commit(event.target.value); }}
    onCompositionStart={() => { composing.current = true; }} onCompositionEnd={event => { composing.current = false; setText(event.currentTarget.value); commit(event.currentTarget.value); }}
    onKeyDown={event => {
      if (composing.current || event.nativeEvent.isComposing || event.keyCode === 229) return;
      if (event.key === 'Escape' && invalid) {
        event.preventDefault();
        event.stopPropagation();
        cancelled.current = true;
        setText(raw == null ? '' : String(raw));
        event.currentTarget.blur();
      }
    }}
    onBlur={event => {
      focused.current = false;
      composing.current = false;
      if (cancelled.current) {
        cancelled.current = false;
        return;
      }
      setText(event.currentTarget.value);
      commit(event.currentTarget.value);
    }} />;
}
export function RelationCell({ relation, item, config, disabled = false, onConfig, onError, itemsPool, itemsById }: {
  relation: RelationSpec; item: WorkspaceItem; config: DatabaseConfig; disabled?: boolean;
  onConfig: (config: DatabaseConfig) => Promise<void>; onError: (error: unknown) => void;
  itemsPool?: WorkspaceItem[]; itemsById?: Map<string, WorkspaceItem>;
}) {
  const [fetchedPool, setFetchedPool] = useState<WorkspaceItem[]>([]);
  const [open, setOpen] = useState(false);
  useEffect(() => {
    if (itemsPool !== undefined) return;
    let cancelled = false;
    void workspaceApi.items(relation.targetDatabaseId).then(values => { if (!cancelled) setFetchedPool(values); }).catch(onError);
    return () => { cancelled = true; };
  }, [relation.targetDatabaseId, itemsPool]);
  const pool = itemsPool ?? fetchedPool;
  const ids = config.itemRelationsByKey[item.id]?.[relation.id] ?? [];
  const labelText = ids.length
    ? (itemsById
        ? ids.map(id => itemsById.get(id)?.title).filter((value): value is string => value !== undefined)
        : pool.filter(value => ids.includes(value.id)).map(value => value.title)
      ).join(', ')
    : '';
  return <Popover disabled={disabled} open={open} onOpenChange={setOpen} title={relation.name} className="ax-relation-cell"
    label={<><Link2 size={12} /><span>{labelText || (disabled ? '—' : t('+ 关联', '+ Link'))}</span></>}>
    {() => <>
      {!pool.length && <p className="ax-muted">{t('目标数据库中暂无记录', 'No records in target database')}</p>}
      {pool.map(candidate => <MenuRow key={candidate.id} selected={ids.includes(candidate.id)} onClick={() => {
        const next = ids.includes(candidate.id) ? ids.filter(id => id !== candidate.id) : relation.allowMultiple ? [...ids, candidate.id] : [candidate.id];
        void onConfig({ ...config, itemRelationsByKey: { ...config.itemRelationsByKey,
          [item.id]: { ...config.itemRelationsByKey[item.id], [relation.id]: next } } }).catch(onError);
      }}>{candidate.title || t('无标题', 'Untitled')}</MenuRow>)}
    </>}
  </Popover>;
}
export function DueDateControl({ value, hasTime, onChange, trigger, onCommit }: {
  trigger?: ReactNode; onCommit?: () => void;
  value?: number | null; hasTime: boolean; onChange: (value: number | null, hasTime: boolean) => void;
}) {
  const [open, setOpen] = useState(false);
  const commit = (day: number | null) => {
    if (day != null && hasTime && value != null) {
      const date = new Date(day * 1000), previous = new Date(value * 1000);
      date.setHours(previous.getHours(), previous.getMinutes(), 0, 0);
      day = date.getTime() / 1000;
    }
    onChange(day, day != null && hasTime); setOpen(false); onCommit?.();
  };
  return <Popover className="ax-select ax-due-control" width={268} open={open} onOpenChange={setOpen}
    title={t('截止日期', 'Due Date')} label={trigger ?? (value == null ? t('设置日期', 'Set date') : formatDueDate(value, hasTime))}>
    <div className="ax-control-popover"><div className="ax-control-line">
      <button className="ax-text-button" onClick={() => commit(startOfDay())}>{t('今天', 'Today')}</button>
      <button className="ax-text-button" onClick={() => commit(addDays(startOfDay(), 1))}>{t('明天', 'Tomorrow')}</button>
      <button className="ax-text-button" onClick={() => commit(addDays(startOfDay(), 7))}>{t('一周后', 'In a week')}</button>
    </div><InlineCalendar value={toDateInput(value)} onChange={nextIso => {
      const next = fromDateInput(nextIso); if (next == null) { onChange(null, false); return; }
      const date = new Date(next * 1000), previous = value == null ? new Date() : new Date(value * 1000);
      if (hasTime) date.setHours(previous.getHours(), previous.getMinutes(), 0, 0);
      onChange(+date / 1000, hasTime);
    }} />
      <label className="ax-check-line"><input type="checkbox" checked={hasTime} onChange={event => onChange(event.target.checked ? value ?? startOfDay() : startOfDay(value ?? undefined), event.target.checked)} />{t('包含时间', 'Include time')}{hasTime && <TimePickerButton ariaLabel={t('时间', 'Time')} value={value == null ? '09:00' : new Date(value * 1000).toTimeString().slice(0, 5)} onChange={nextTime => {
        const [hours, minutes] = nextTime.split(':').map(Number);
        if (!Number.isFinite(hours) || !Number.isFinite(minutes)) return;
        const date = new Date((value ?? startOfDay()) * 1000); date.setHours(hours, minutes, 0, 0); onChange(+date / 1000, true);
      }} />}</label>
      {value != null && <button className="ax-text-button is-danger" onClick={() => commit(null)}>{t('移除日期', 'Remove date')}</button>}
    </div>
  </Popover>;
}
export function ItemDetail({ item, database, onClose, onSave, onDelete, onDiscard, onError, onOpenNote, onRetry }: {
  item: WorkspaceItem; database: WorkspaceDatabase; onClose: () => void; onSave: (item: WorkspaceItem) => Promise<WorkspaceItem | void>;
  onDelete: (id: string) => Promise<void>; onDiscard: (id: string) => Promise<void>; onError: (error: unknown) => void; onOpenNote?: (id: string) => void; onRetry: (itemId?: string) => Promise<void>;
}) {
  const beforeFlushRef = useRef(new Set<() => void>());
  const runBeforeFlush = () => { for (const callback of beforeFlushRef.current) callback(); };
  const { draft, change, flush, cancelTimer, setSuppressUnmountFlush, discard, reconcileRetried, syncExternal, status } = useDurableDraft(item, onSave, onError, 400, undefined, 'item', runBeforeFlush);
  useEffect(() => {
    syncExternal((current, clean) => (clean && item.updatedAt > current.updatedAt ? renderSnapshot(item) : current));
  }, [item, syncExternal]);
  const [browseNotes, setBrowseNotes] = useState(false);
  const [notes, setNotes] = useState<{ id: string; title: string }[]>([]);
  const linkedId = browseNotes ? null : draft.linkedNoteId;
  const noteOptions = useMemo(() => [{ value: '', label: t('无', 'None') },
    ...notes.map(note => ({ value: note.id, label: formatForDisplay(note.title) || t('无标题', 'Untitled') }))], [notes]);
  const [tag, setTag] = useState(''), [subtask, setSubtask] = useState('');
  const [confirmDelete, setConfirmDelete] = useState(false);
  useEffect(() => {
    if (!browseNotes && !linkedId) return;
    let cancelled = false;
    void request<typeof notes>('note.list', { projection: 'sidebar', matchingId: linkedId }).then(values => {
      if (!cancelled) setNotes(values);
    }).catch(onError);
    return () => { cancelled = true; };
  }, [browseNotes, linkedId]);
  const close = () => {
    const active = document.activeElement;
    if (active instanceof HTMLInputElement && active.getAttribute('aria-invalid') === 'true') {
      onError(t('请修正无效的数字格式后再关闭。', 'Please fix the invalid number format before closing.'));
      return;
    }
    const invalidField = document.querySelector<HTMLInputElement>('.ax-item-detail input[aria-invalid="true"]');
    if (invalidField) {
      invalidField.focus();
      onError(t('请修正无效的数字格式后再关闭。', 'Please fix the invalid number format before closing.'));
      return;
    }
    const pendingTag = tag.trim().replace(/^#/, '');
    const pendingSubtask = subtask.trim();
    if (pendingTag || pendingSubtask) {
      change(current => ({
        ...current,
        ...(pendingTag && !current.tags.includes(pendingTag) ? { tags: [...current.tags, pendingTag] } : {}),
        ...(pendingSubtask ? { subtasks: [...current.subtasks, { id: newId(), title: pendingSubtask, isCompleted: false, sortOrder: current.subtasks.length }] } : {}),
      }));
      setTag('');
      setSubtask('');
    }
    void flush().then(onClose).catch(onError);
  };
  const discardAndClose = () => {
    cancelTimer();
    setSuppressUnmountFlush(true);
    void onDiscard(draft.id).then(() => { discard(); onClose(); }, err => { setSuppressUnmountFlush(false); onError(err); });
  };
  const addTag = () => {
    const text = tag.trim().replace(/^#/, '');
    if (text) change(current => current.tags.includes(text) ? current : { ...current, tags: [...current.tags, text] });
    setTag('');
  };
  const addSubtask = () => {
    const text = subtask.trim();
    if (!text) return;
    change(current => ({ ...current, subtasks: [...current.subtasks, { id: newId(), title: text, isCompleted: false, sortOrder: current.subtasks.length }] }));
    setSubtask('');
  };
  return <Modal title={t('记录详情', 'Record Details')} onClose={close} className="ax-item-detail" footer={<>
    <span className={`ax-save-status ${status}`}>{status === 'saving' ? t('保存中…', 'Saving…') : status === 'error' ? t('保存失败', 'Save failed') : t('已保存', 'Saved')}</span>
    {status === 'error' && <>
      <button className="ax-secondary-button" onClick={() => {
        cancelTimer();
        void onRetry(draft.id).then(() => {
          const ack = acknowledged<WorkspaceItem>('item', draft.id);
          if (ack) reconcileRetried(ack);
          return flush();
        }).catch(onError);
      }}>{t('重新载入并重试编辑', 'Reload and Retry Edits')}</button>
      <button className="ax-text-button is-danger" onClick={discardAndClose}>{t('放弃更改并关闭', 'Discard & Close')}</button>
    </>}
    <button className="ax-text-button is-danger" onClick={() => setConfirmDelete(true)}><Trash2 size={13} />{t('删除', 'Delete')}</button>
    <button className="ax-primary-button" onClick={close}>{t('完成', 'Done')}</button>
  </>}>
    {draft.coverColorHex && <div className="ax-item-cover" style={{ background: `linear-gradient(90deg,${draft.coverColorHex}75,${draft.coverColorHex}24)` }} />}
    <div className="ax-item-title-line"><button className="ax-completion" title={t('切换完成状态', 'Toggle completion')}
      onClick={() => change(current => ({ ...current, isCompleted: !current.isCompleted, completedAt: current.isCompleted ? null : nowSeconds() }))}>{draft.isCompleted ? <CheckCircle2 size={23} /> : <Circle size={23} />}</button>
      <ImeInput data-autofocus className={draft.isCompleted ? 'is-completed' : ''} value={draft.title} beforeFlush={beforeFlushRef.current} aria-label={t('记录标题', 'Record title')}
        placeholder={t('无标题项目', 'Untitled Item')} onValueChange={title => { change(current => ({ ...current, title })); }} onBlur={() => { if (status !== 'error') void flush().catch(onError); }} /></div>
    <div className="ax-item-properties">
      <label>{t('状态', 'Status')}</label><Select value={draft.columnId} label={t('状态', 'Status')} search={t('搜索阶段…', 'Search stages…')} options={database.columns.map(column => ({ value: column.id, label: stageName(column.name), color: column.colorHex }))}
        onChange={columnId => { const column = database.columns.find(value => value.id === columnId); change(current => current.columnId === columnId ? current : ({ ...current, columnId,
          isCompleted: column?.isCompletedStage ?? current.isCompleted, completedAt: column?.isCompletedStage ? nowSeconds() : null })); }} />
      <label>{t('截止日期', 'Due Date')}</label><DueDateControl value={draft.dueDate} hasTime={draft.hasTime} onChange={(dueDate, hasTime) => change(current => ({ ...current, dueDate, hasTime }))} />
      <label>{t('优先级', 'Priority')}</label><Select value={String(draft.priority)} options={[0, 1, 2, 3].map(value => ({ value: String(value), label: priorityName(value), color: priorityColors[value] }))}
        onChange={value => change(current => ({ ...current, priority: Number(value) }))} />
      <label>{t('标旗', 'Flag')}</label><button className={`ax-text-button ${draft.isFlagged ? 'is-flagged' : ''}`} onClick={() => change(current => ({ ...current, isFlagged: !current.isFlagged }))}><Flag size={14} fill={draft.isFlagged ? 'currentColor' : 'none'} />{draft.isFlagged ? t('已标旗', 'Flagged') : t('标旗记录', 'Flag record')}</button>
      <label>{t('卡片颜色', 'Cover Color')}</label><div className="ax-cover-swatches">
        {swatches.map(hex => <button key={hex} type="button" className={'ax-cover-swatch' + (draft.coverColorHex?.toLowerCase() === hex.toLowerCase() ? ' is-active' : '')}
          style={{ backgroundColor: hex }} aria-label={hex} onClick={() => change(current => ({ ...current, coverColorHex: hex }))}>
          {draft.coverColorHex?.toLowerCase() === hex.toLowerCase() && <Check size={10} strokeWidth={3} />}
        </button>)}
        <UniversalColorSwatchButton value={draft.coverColorHex || database.colorHex} ariaLabel={t('自定义卡片颜色', 'Custom Cover Color')} size={20}
          onChange={hex => change(current => ({ ...current, coverColorHex: hex }))} onReset={() => change(current => ({ ...current, coverColorHex: null }))} />
        {draft.coverColorHex && <IconButton icon={X} label={t('移除颜色', 'Remove color')} onClick={() => change(current => ({ ...current, coverColorHex: null }))} />}</div>
      <label>{t('标签', 'Tags')}</label><div className="ax-tag-editor">{draft.tags.map(value => <span key={value} className="ax-tag">{value}<button aria-label={t('删除标签', 'Remove tag')} onClick={() => change(current => ({ ...current, tags: current.tags.filter(itemTag => itemTag !== value) }))}><X size={10} /></button></span>)}
        <input value={tag} placeholder={t('添加标签…', 'Add tag…')} onChange={event => setTag(event.target.value)}
          onCompositionStart={event => { event.currentTarget.dataset.imeComposing = '1'; }}
          onCompositionEnd={event => { delete event.currentTarget.dataset.imeComposing; }}
          onKeyDown={event => { if (event.key === 'Enter' && !event.currentTarget.dataset.imeComposing && !event.nativeEvent.isComposing && event.keyCode !== 229) { event.preventDefault(); addTag(); } }}
          onBlur={event => { if (!event.currentTarget.dataset.imeComposing) addTag(); }} /></div>
      <label>{t('关联笔记', 'Linked Note')}</label><div className="ax-control-line"><Select value={draft.linkedNoteId ?? ''}
        options={noteOptions} label={t('关联笔记', 'Linked Note')} search={t('搜索笔记…', 'Search notes…')}
        onOpenChange={open => { if (open) setBrowseNotes(true); }}
        onChange={value => change(current => ({ ...current, linkedNoteId: value || null, linkedChecklistItemId: null }))} />
        {draft.linkedNoteId && onOpenNote && <button className="ax-text-button" onClick={() => { const id = draft.linkedNoteId; if (id) void flush().then(() => { onClose(); onOpenNote(id); }).catch(onError); }}>{t('打开笔记', 'Open Note')}<Link2 size={13} /></button>}</div>
      {database.properties.map(schema => <div className="ax-property-pair" key={schema.id}><label>{schema.name}</label><PropertyEditor schema={schema} value={draft.propertyValues[schema.id]}
        onChange={value => { change(current => { const propertyValues = { ...current.propertyValues }; if (value === undefined) delete propertyValues[schema.id]; else propertyValues[schema.id] = value; return { ...current, propertyValues }; }); }} /></div>)}
    </div>
    <section className="ax-detail-section"><h3>{t('子任务', 'Subtasks')} <span>{draft.subtasks.filter(value => value.isCompleted).length}/{draft.subtasks.length}</span></h3>
      {draft.subtasks.map(task => <div key={task.id} className="ax-control-line"><button className="ax-completion" aria-label={t('切换子任务完成状态', 'Toggle subtask')} onClick={() => change(current => ({ ...current,
        subtasks: current.subtasks.map(value => value.id === task.id ? { ...value, isCompleted: !value.isCompleted } : value) }))}>{task.isCompleted ? <Check size={15} /> : <Circle size={15} />}</button>
        <ImeInput value={task.title} beforeFlush={beforeFlushRef.current} className={task.isCompleted ? 'is-completed' : ''} aria-label={t('子任务标题', 'Subtask title')}
          onValueChange={title => { change(current => ({ ...current, subtasks: current.subtasks.map(value => value.id === task.id ? { ...value, title } : value) })); }} />
        <IconButton icon={X} label={t('删除子任务', 'Remove subtask')} onClick={() => change(current => ({ ...current, subtasks: current.subtasks.filter(value => value.id !== task.id) }))} /></div>)}
      <div className="ax-control-line"><Plus size={14} /><input value={subtask} onChange={event => setSubtask(event.target.value)} placeholder={t('新建子任务…', 'New subtask…')}
        onCompositionStart={event => { event.currentTarget.dataset.imeComposing = '1'; }}
        onCompositionEnd={event => { delete event.currentTarget.dataset.imeComposing; }}
        onKeyDown={event => { if (event.key === 'Enter' && !event.currentTarget.dataset.imeComposing && !event.nativeEvent.isComposing && event.keyCode !== 229) { event.preventDefault(); addSubtask(); } }} /><button className="ax-text-button" onClick={addSubtask}>{t('添加', 'Add')}</button></div>
    </section>
    <section className="ax-detail-section"><h3>{t('备注', 'Notes')}</h3><ImeTextarea className="ax-item-notes" value={draft.notes} beforeFlush={beforeFlushRef.current}
      placeholder={t('添加备注…', 'Add notes…')} onValueChange={notesText => { change(current => ({ ...current, notes: notesText })); }} onBlur={() => { if (status !== 'error') void flush().catch(onError); }} /></section>
    {confirmDelete && <Modal title={t('删除这条记录？', 'Delete this record?')} onClose={() => setConfirmDelete(false)} footer={<>
      <button data-autofocus className="ax-secondary-button" onClick={() => setConfirmDelete(false)}>{t('取消', 'Cancel')}</button>
      <button className="ax-danger-button" onClick={() => {
        cancelTimer();
        setSuppressUnmountFlush(true);
        void onDelete(draft.id).then(() => { discard(); onClose(); }, err => { setSuppressUnmountFlush(false); onError(err); });
      }}>{status === 'error' ? t('丢弃更改并删除', 'Discard & Delete') : t('删除', 'Delete')}</button></>}>
      <p>{draft.title}</p>
      {status === 'error' && <p className="ax-workspace-error">{t('此记录有未保存的更改，删除后将一并丢弃。', 'This record has unsaved changes that will be lost on deletion.')}</p>}
    </Modal>}
  </Modal>;
}
