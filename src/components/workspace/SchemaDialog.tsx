import { useEffect, useRef, useState } from 'react';
import { Plus, Trash2 } from 'lucide-react';
import { UniversalColorSwatchButton } from '../common/UniversalColorPicker';
import type { DatabaseConfig, FormulaSpec, PropertySchema, PropertyType, RowTemplate, WorkspaceDatabase } from './domain';
import { newId, swatches } from './domain';
import { workspaceApi } from './api';
import { fieldOptions, priorityName, stageName } from './query';
import { IconButton, Modal, Select, t } from './ui';
import { summaryName, summaryOptions } from './summaries';
import { PropertyEditor } from './ItemDetail';

type SchemaTab = 'properties' | 'formulas' | 'relations' | 'rollups' | 'templates';
export function SchemaDialog({ database, config, initialTab, onClose, onDatabase, onError }: {
  database: WorkspaceDatabase; config: DatabaseConfig; initialTab: SchemaTab; onClose: () => void;
  onDatabase: (database: WorkspaceDatabase) => Promise<void>;
  onError: (error: unknown) => void;
}) {
  const [tab, setTab] = useState(initialTab);
  const [draft, setDraft] = useState(() => structuredClone(database));
  const [advanced, setAdvanced] = useState(() => structuredClone(config));
  const initialSnapshotRef = useRef<string | null>(null);
  if (initialSnapshotRef.current === null) {
    initialSnapshotRef.current = JSON.stringify({ draft, advanced });
  }
  const [confirmDiscard, setConfirmDiscard] = useState(false);
  const [databases, setDatabases] = useState<WorkspaceDatabase[]>([database]);
  const [busy, setBusy] = useState(false);
  const [inlineError, setInlineError] = useState('');
  const [preview, setPreview] = useState<Record<string, string>>({});
  const isDirty = JSON.stringify({ draft, advanced }) !== initialSnapshotRef.current;
  const requestClose = () => {
    if (busy) return;
    if (isDirty) { setConfirmDiscard(true); return; }
    onClose();
  };
  useEffect(() => { let cancelled = false; void workspaceApi.databases().then(values => { if (!cancelled) setDatabases(values); }).catch(error => { if (!cancelled) { setInlineError(error instanceof Error ? error.message : String(error)); onError(error); } }); return () => { cancelled = true; }; }, []);
  const validateSchema = (): string | null => {
    if (draft.properties.some(prop => !prop.name.trim())) {
      setTab('properties');
      return t('所有属性名称不能为空。', 'Property names cannot be empty.');
    }
    if (advanced.formulas.some(formula => !formula.name.trim() || !formula.expression.trim())) {
      setTab('formulas');
      return t('公式名称与表达式不能为空。', 'Formula name and expression cannot be empty.');
    }
    if (advanced.relations.some(rel => !rel.name.trim())) {
      setTab('relations');
      return t('关联名称不能为空。', 'Relation names cannot be empty.');
    }
    if (advanced.rollups.some(rollup => !rollup.name.trim())) {
      setTab('rollups');
      return t('汇总名称不能为空。', 'Rollup names cannot be empty.');
    }
    if (advanced.templates.some(tpl => !tpl.name.trim())) {
      setTab('templates');
      return t('行模板名称不能为空。', 'Row template names cannot be empty.');
    }
    return null;
  };
  const save = async () => {
    const validationError = validateSchema();
    if (validationError) {
      setInlineError(validationError);
      return;
    }
    setInlineError('');
    setBusy(true);
    try { await onDatabase({ ...draft, advancedConfig: advanced }); onClose(); }
    catch (error) {
      const msg = error instanceof Error ? error.message : String(error);
      setInlineError(msg);
      onError(error);
    } finally { setBusy(false); }
  };
  const patchProperty = (value: PropertySchema) => setDraft(current => ({ ...current, properties: current.properties.map(item => item.id === value.id ? value : item) }));
  const previewFormula = async (formula: FormulaSpec) => {
    setInlineError('');
    try {
      const item = (await workspaceApi.items(database.id))[0];
      if (!item) { setPreview(current => ({ ...current, [formula.id]: t('添加一条记录以预览计算结果。', 'Add a record to preview the result.') })); return; }
      const value = await workspaceApi.formula(formula.expression, item);
      setPreview(current => ({ ...current, [formula.id]: typeof value === 'string' ? value : JSON.stringify(value) }));
    } catch (error) {
      const msg = error instanceof Error ? error.message : String(error);
      setPreview(current => ({ ...current, [formula.id]: msg }));
      setInlineError(msg);
    }
  };
  const tabs: { value: SchemaTab; label: string }[] = [
    { value: 'properties', label: t('属性', 'Properties') }, { value: 'formulas', label: t('公式', 'Formulas') },
    { value: 'relations', label: t('关联', 'Relations') }, { value: 'rollups', label: t('汇总', 'Rollups') },
    { value: 'templates', label: t('行模板', 'Templates') },
  ];
  return <Modal title={t('数据库结构与自动化', 'Database Properties & Automation')} onClose={requestClose} className="ax-schema-dialog"
    footer={<><button className="ax-secondary-button" onClick={requestClose}>{t('取消', 'Cancel')}</button>
      <button className="ax-primary-button" disabled={busy} onClick={() => void save()}>{busy ? t('保存中…', 'Saving…') : t('保存', 'Save')}</button></>}>
    <div className="ax-segmented">{tabs.map(value => <button key={value.value} className={tab === value.value ? 'is-active' : ''} onClick={() => setTab(value.value)}>{value.label}</button>)}</div>
    {inlineError && <div className="ax-workspace-error" role="alert">{inlineError}</div>}
    {tab === 'properties' && <div className="ax-schema-stack">{draft.properties.map(property => <section key={property.id} className="ax-schema-card">
      <div className="ax-control-line"><input value={property.name} aria-label={t('属性名称', 'Property name')} onChange={event => patchProperty({ ...property, name: event.target.value })} />
        <Select value={property.type} options={([
          ['text', t('文本', 'Text')], ['number', t('数字', 'Number')], ['select', t('单选', 'Select')],
          ['multiSelect', t('多选', 'Multi-Select')], ['date', t('日期', 'Date')], ['checkbox', t('复选框', 'Checkbox')], ['url', t('链接', 'URL')],
        ] as [PropertyType, string][]).map(([value, label]) => ({ value, label }))}
          onChange={value => patchProperty({ ...property, type: value as PropertyType })} />
        <IconButton icon={Trash2} label={t('删除属性', 'Delete property')} onClick={() => setDraft(current => ({ ...current, properties: current.properties.filter(value => value.id !== property.id) }))} /></div>
      <div className="ax-control-line"><label className="ax-check-line"><input type="checkbox" checked={property.isVisibleInTable} onChange={event => patchProperty({ ...property, isVisibleInTable: event.target.checked })} />{t('显示于表格', 'Show in table')}</label>
        <label className="ax-check-line"><input type="checkbox" checked={property.isVisibleInCard} onChange={event => patchProperty({ ...property, isVisibleInCard: event.target.checked })} />{t('显示于卡片', 'Show in card')}</label></div>
      {['select', 'multiSelect'].includes(property.type) && <div className="ax-option-stack">{property.options.map(option => <div key={option.id} className="ax-control-line">
        <UniversalColorSwatchButton value={option.colorHex} ariaLabel={t('选项颜色', 'Option color')} size={22}
          onChange={hex => patchProperty({ ...property, options: property.options.map(value => value.id === option.id ? { ...value, colorHex: hex } : value) })} />
        <input value={option.label} aria-label={t('选项名称', 'Option label')} onChange={event => patchProperty({ ...property, options: property.options.map(value => value.id === option.id ? { ...value, label: event.target.value } : value) })} />
        <IconButton icon={Trash2} label={t('删除选项', 'Delete option')} onClick={() => patchProperty({ ...property, options: property.options.filter(value => value.id !== option.id) })} />
      </div>)}<button className="ax-text-button" onClick={() => patchProperty({ ...property, options: [...property.options, { id: newId(), label: t('选项', 'Option'), colorHex: swatches[property.options.length % swatches.length] }] })}><Plus size={13} />{t('添加选项', 'Add Option')}</button></div>}
    </section>)}<button className="ax-secondary-button" onClick={() => setDraft(current => ({ ...current, properties: [...current.properties, {
      id: newId(), name: t('新属性', 'New Property'), type: 'text', options: [], isVisibleInTable: true, isVisibleInCard: false,
    }] }))}><Plus size={14} />{t('添加属性', 'Add Property')}</button></div>}
    {tab === 'formulas' && <div className="ax-schema-stack">{advanced.formulas.map(formula => <section key={formula.id} className="ax-schema-card">
      <div className="ax-control-line"><input value={formula.name} aria-label={t('公式名称', 'Formula name')} onChange={event => setAdvanced(current => ({ ...current, formulas: current.formulas.map(value => value.id === formula.id ? { ...value, name: event.target.value } : value) }))} />
        <Select value={typeof formula.format === 'string' ? formula.format : Object.keys(formula.format)[0] ?? 'automatic'}
          options={[
            ['automatic', t('自动', 'Automatic')], ['number', t('数字', 'Number')], ['currency', t('货币', 'Currency')],
            ['percent', t('百分比', 'Percent')], ['progressBar', t('进度条', 'Progress Bar')], ['plainText', t('纯文本', 'Plain Text')], ['isoDate', t('日期', 'Date')],
          ].map(([value, label]) => ({ value, label }))}
          onChange={format => setAdvanced(current => ({ ...current, formulas: current.formulas.map(value => value.id === formula.id
            ? { ...value, format: { [format]: format === 'number' ? { decimals: 2 } : format === 'currency' ? { symbol: '$' } : {} } } : value) }))} />
        <IconButton icon={Trash2} label={t('删除公式', 'Delete formula')} onClick={() => setAdvanced(current => ({ ...current, formulas: current.formulas.filter(value => value.id !== formula.id) }))} /></div>
      <textarea className="ax-formula-input" value={formula.expression} placeholder={'prop("Points") * 2'}
        onChange={event => setAdvanced(current => ({ ...current, formulas: current.formulas.map(value => value.id === formula.id ? { ...value, expression: event.target.value } : value) }))} />
      <div className="ax-control-line"><label className="ax-check-line"><input type="checkbox" checked={formula.isVisibleInCard} onChange={event => setAdvanced(current => ({ ...current, formulas: current.formulas.map(value => value.id === formula.id ? { ...value, isVisibleInCard: event.target.checked } : value) }))} />{t('在卡片中显示', 'Show on cards')}</label>
        <button className="ax-text-button" onClick={() => void previewFormula(formula)}>{t('预览结果', 'Preview Result')}</button></div>
      {preview[formula.id] && <output className="ax-formula-preview">{preview[formula.id]}</output>}
    </section>)}<button className="ax-secondary-button" onClick={() => setAdvanced(current => ({ ...current, formulas: [...current.formulas, {
      id: newId(), name: t('新公式', 'New Formula'), expression: '', format: { automatic: {} }, isVisibleInTable: true, isVisibleInCard: false,
    }] }))}><Plus size={14} />{t('添加公式', 'Add Formula')}</button></div>}
    {tab === 'relations' && <div className="ax-schema-stack">{advanced.relations.map(relation => <section key={relation.id} className="ax-schema-card">
      <div className="ax-control-line"><input value={relation.name} aria-label={t('关联名称', 'Relation name')} onChange={event => setAdvanced(current => ({ ...current, relations: current.relations.map(value => value.id === relation.id ? { ...value, name: event.target.value } : value) }))} />
        <Select value={relation.targetDatabaseId} options={databases.map(value => ({ value: value.id, label: value.title }))} onChange={targetDatabaseId => setAdvanced(current => ({ ...current, relations: current.relations.map(value => value.id === relation.id ? { ...value, targetDatabaseId } : value) }))} />
        <IconButton icon={Trash2} label={t('删除关联', 'Delete relation')} onClick={() => setAdvanced(current => ({ ...current, relations: current.relations.filter(value => value.id !== relation.id) }))} /></div>
      <label className="ax-check-line"><input type="checkbox" checked={relation.allowMultiple} onChange={event => setAdvanced(current => ({ ...current, relations: current.relations.map(value => value.id === relation.id ? { ...value, allowMultiple: event.target.checked } : value) }))} />{t('允许多个关联记录', 'Allow multiple linked records')}</label>
      <label className="ax-check-line"><input type="checkbox" checked={relation.isBidirectional} onChange={event => setAdvanced(current => ({ ...current, relations: current.relations.map(value => value.id === relation.id ? { ...value, isBidirectional: event.target.checked } : value) }))} />{t('双向关联', 'Bidirectional relation')}</label>
      {relation.isBidirectional && <input value={relation.reversePropertyName ?? ''} placeholder={t('反向属性名称', 'Reverse property name')} onChange={event => setAdvanced(current => ({ ...current, relations: current.relations.map(value => value.id === relation.id ? { ...value, reversePropertyName: event.target.value } : value) }))} />}
    </section>)}<button className="ax-secondary-button" onClick={() => setAdvanced(current => ({ ...current, relations: [...current.relations, {
      id: newId(), name: t('关联', 'Relation'), targetDatabaseId: database.id, allowMultiple: true, isBidirectional: false,
      isVisibleInTable: true, isVisibleInCard: false,
    }] }))}><Plus size={14} />{t('添加关联', 'Add Relation')}</button></div>}
    {tab === 'rollups' && <div className="ax-schema-stack">{advanced.rollups.map(rollup => {
      const relation = advanced.relations.find(value => value.id === rollup.relationPropertyId);
      const target = databases.find(value => value.id === relation?.targetDatabaseId) ?? database;
      return <section key={rollup.id} className="ax-schema-card"><div className="ax-control-line"><input value={rollup.name} aria-label={t('汇总名称', 'Rollup name')}
        onChange={event => setAdvanced(current => ({ ...current, rollups: current.rollups.map(value => value.id === rollup.id ? { ...value, name: event.target.value } : value) }))} />
        <IconButton icon={Trash2} label={t('删除汇总', 'Delete rollup')} onClick={() => setAdvanced(current => ({ ...current, rollups: current.rollups.filter(value => value.id !== rollup.id) }))} /></div>
        <label className="ax-field">{t('关联', 'Relation')}<Select value={rollup.relationPropertyId} options={advanced.relations.map(value => ({ value: value.id, label: value.name }))}
          onChange={relationPropertyId => setAdvanced(current => ({ ...current, rollups: current.rollups.map(value => value.id === rollup.id ? { ...value, relationPropertyId } : value) }))} /></label>
        <div className="ax-control-line"><Select value={rollup.targetField} options={fieldOptions(target, target.advancedConfig)}
          onChange={targetField => setAdvanced(current => ({ ...current, rollups: current.rollups.map(value => value.id === rollup.id ? { ...value, targetField } : value) }))} />
          <Select value={rollup.aggregation} options={summaryOptions.map(value => ({ value, label: summaryName(value) }))}
            onChange={aggregation => setAdvanced(current => ({ ...current, rollups: current.rollups.map(value => value.id === rollup.id ? { ...value, aggregation } : value) }))} /></div></section>;
    })}<button className="ax-secondary-button" disabled={!advanced.relations.length} onClick={() => setAdvanced(current => ({ ...current, rollups: [...current.rollups, {
      id: newId(), name: t('汇总', 'Rollup'), relationPropertyId: current.relations[0].id, targetField: 'builtin:isCompleted',
      aggregation: 'checked_percent', isVisibleInTable: true, isVisibleInCard: false,
    }] }))}><Plus size={14} />{t('添加汇总', 'Add Rollup')}</button></div>}
    {tab === 'templates' && <div className="ax-schema-stack">{advanced.templates.map(template => <TemplateEditor key={template.id} template={template} database={draft}
      isDefault={advanced.defaultTemplateId === template.id}
      onDefault={() => setAdvanced(current => ({ ...current, defaultTemplateId: current.defaultTemplateId === template.id ? null : template.id }))}
      onChange={next => setAdvanced(current => ({ ...current, templates: current.templates.map(value => value.id === next.id ? next : value) }))}
      onDelete={() => setAdvanced(current => ({ ...current, templates: current.templates.filter(value => value.id !== template.id),
        defaultTemplateId: current.defaultTemplateId === template.id ? null : current.defaultTemplateId }))} />)}
      <button className="ax-secondary-button" onClick={() => setAdvanced(current => ({ ...current, templates: [...current.templates, {
        id: newId(), name: t('新模板', 'New Template'), icon: 'doc.badge.plus', colorHex: '#007AFF', defaultTitle: '',
        defaultNotes: '', defaultPriority: 0, defaultIsFlagged: false, defaultTags: [], defaultSubtasks: [], defaultPropertyValuesByKey: {},
      }] }))}><Plus size={14} />{t('添加行模板', 'Add Row Template')}</button></div>}
    {confirmDiscard && <Modal title={t('放弃未保存的修改？', 'Discard unsaved changes?')} onClose={() => setConfirmDiscard(false)} footer={<>
      <button data-autofocus className="ax-secondary-button" onClick={() => setConfirmDiscard(false)}>{t('继续编辑', 'Keep Editing')}</button>
      <button className="ax-danger-button" onClick={() => { setConfirmDiscard(false); onClose(); }}>{t('放弃修改', 'Discard')}</button></>}>
      <p>{t('关闭窗口将丢失尚未保存的数据库属性与自动化配置。', 'Closing will discard unsaved database properties and automation changes.')}</p>
    </Modal>}
  </Modal>;
}
function TemplateEditor({ template, database, isDefault, onDefault, onChange, onDelete }: {
  template: RowTemplate; database: WorkspaceDatabase; isDefault: boolean; onDefault: () => void;
  onChange: (template: RowTemplate) => void; onDelete: () => void;
}) {
  const [tagsDraft, setTagsDraft] = useState(() => template.defaultTags.join(', '));
  const [tagsFocused, setTagsFocused] = useState(false);
  const serializedTags = template.defaultTags.join(', ');
  useEffect(() => { if (!tagsFocused) setTagsDraft(serializedTags); }, [serializedTags, tagsFocused]);
  const [subtasksDraft, setSubtasksDraft] = useState(() => template.defaultSubtasks.join('\n'));
  const [subtasksFocused, setSubtasksFocused] = useState(false);
  const serializedSubtasks = template.defaultSubtasks.join('\n');
  useEffect(() => { if (!subtasksFocused) setSubtasksDraft(serializedSubtasks); }, [serializedSubtasks, subtasksFocused]);
  return <section className="ax-schema-card"><div className="ax-control-line"><input value={template.name} aria-label={t('模板名称', 'Template name')}
    onChange={event => onChange({ ...template, name: event.target.value })} /><IconButton icon={Trash2} label={t('删除模板', 'Delete template')} onClick={onDelete} /></div>
    <label className="ax-field">{t('记录标题', 'Record title')}<input value={template.defaultTitle} onChange={event => onChange({ ...template, defaultTitle: event.target.value })} /></label>
    <label className="ax-field">{t('备注', 'Notes')}<textarea value={template.defaultNotes} onChange={event => onChange({ ...template, defaultNotes: event.target.value })} /></label>
    <div className="ax-control-line"><Select value={template.defaultColumnId ?? ''} options={[{ value: '', label: t('默认阶段', 'Default Stage') }, ...database.columns.map(column => ({ value: column.id, label: stageName(column.name) }))]}
      onChange={value => onChange({ ...template, defaultColumnId: value || null })} />
      <Select value={String(template.defaultPriority)} options={[0, 1, 2, 3].map(value => ({ value: String(value), label: priorityName(value) }))}
        onChange={value => onChange({ ...template, defaultPriority: Number(value) })} /></div>
    <label className="ax-field">{t('标签（逗号分隔）', 'Tags (comma separated)')}<input value={tagsDraft}
      onFocus={() => setTagsFocused(true)}
      onBlur={() => { setTagsFocused(false); setTagsDraft(template.defaultTags.join(', ')); }}
      onChange={event => {
        const raw = event.target.value;
        setTagsDraft(raw);
        onChange({ ...template, defaultTags: raw.split(/[,，]/).map(value => value.trim()).filter(Boolean) });
      }} /></label>
    <label className="ax-field">{t('子任务（每行一项）', 'Subtasks (one per line)')}<textarea value={subtasksDraft}
      onFocus={() => setSubtasksFocused(true)}
      onBlur={() => { setSubtasksFocused(false); setSubtasksDraft(template.defaultSubtasks.join('\n')); }}
      onChange={event => {
        const raw = event.target.value;
        setSubtasksDraft(raw);
        onChange({ ...template, defaultSubtasks: raw.split('\n').map(value => value.trim()).filter(Boolean) });
      }} /></label>
    <div className="ax-control-line"><label className="ax-field">{t('截止日期偏移天数', 'Due after days')}<input type="number" value={template.dueDateOffsetDays ?? ''}
      onChange={event => onChange({ ...template, dueDateOffsetDays: event.target.value === '' ? null : Number(event.target.value) })} /></label>
      <label className="ax-field">{t('计划天数', 'Duration days')}<input type="number" min={1} value={template.defaultDurationDays ?? ''}
        onChange={event => onChange({ ...template, defaultDurationDays: event.target.value === '' ? null : Math.max(1, Number(event.target.value)) })} /></label></div>
    <label className="ax-check-line"><input type="checkbox" checked={template.defaultIsFlagged} onChange={event => onChange({ ...template, defaultIsFlagged: event.target.checked })} />{t('标旗', 'Flag')}</label>
    <label className="ax-check-line"><input type="checkbox" checked={isDefault} onChange={onDefault} />{t('设为默认模板', 'Default template')}</label>
    {database.properties.length > 0 && <div className="ax-template-property-defaults"><h4>{t('默认属性', 'Default Properties')}</h4>
      {database.properties.map(schema => <label className="ax-field" key={schema.id}>{schema.name}<PropertyEditor schema={schema} value={template.defaultPropertyValuesByKey[schema.id]}
        onChange={value => { const defaults = { ...template.defaultPropertyValuesByKey }; if (value === undefined) delete defaults[schema.id]; else defaults[schema.id] = value;
          onChange({ ...template, defaultPropertyValuesByKey: defaults }); }} /></label>)}
    </div>}
  </section>;
}
