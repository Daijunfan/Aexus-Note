import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { AlignLeft, Book, BriefcaseBusiness, Bug, CalendarCheck, Check, ChevronLeft, CirclePlus, Cpu, FileChartColumn, FileText, FolderPlus, GraduationCap, LayoutGrid, Lightbulb, ListChecks, Plus, Search, Sparkles, SquareFunction, SquareTerminal, Star, Sun, Users, Workflow, X } from 'lucide-react';
import type { LucideIcon } from 'lucide-react';
import { request } from '../../api';
import { Dialog } from '../common/Dialog';
import { ErrorState, LoadingState } from '../common/ResourceState';
import { useResource } from '../common/useResource';
import { useLanguage } from '../common/useLanguage';
import { isTextInput, items, message, record, text } from '../common/models';
import { makeParagraph, makeSegment } from '../editor/model';
import { TemplatePreview } from './TemplatePreview';
import './templates.css';

interface Props {
  revision: number; sourceNoteId?: string; onClose: () => void; onCreated: (id: string) => void;
  onChanged: () => void; onBeforeMutation: () => Promise<void>; getFolderId?: () => Promise<string | undefined>;
}
type GalleryFilter = 'all' | 'built-in' | 'custom';
const ICON_OPTIONS: { name: string; Icon: LucideIcon; zh: string; en: string }[] = [
  { name: 'doc.text.fill', Icon: FileText, zh: '文档', en: 'Document' },
  { name: 'person.2.fill', Icon: Users, zh: '会议', en: 'People' },
  { name: 'sun.max.fill', Icon: Sun, zh: '太阳', en: 'Sun' },
  { name: 'doc.richtext.fill', Icon: FileText, zh: '富文本文档', en: 'Rich Document' },
  { name: 'book.closed.fill', Icon: Book, zh: '书籍', en: 'Book' },
  { name: 'ladybug.fill', Icon: Bug, zh: '问题', en: 'Bug' },
  { name: 'calendar.badge.checkmark', Icon: CalendarCheck, zh: '日历', en: 'Calendar' },
  { name: 'checklist', Icon: ListChecks, zh: '待办清单', en: 'Checklist' },
  { name: 'lightbulb.fill', Icon: Lightbulb, zh: '灵感', en: 'Idea' },
  { name: 'briefcase.fill', Icon: BriefcaseBusiness, zh: '公文包', en: 'Briefcase' },
  { name: 'star.fill', Icon: Star, zh: '星标', en: 'Star' },
  { name: 'sparkles', Icon: Sparkles, zh: '闪光', en: 'Sparkles' },
  { name: 'terminal.fill', Icon: SquareTerminal, zh: '终端', en: 'Terminal' },
  { name: 'cpu.fill', Icon: Cpu, zh: '芯片', en: 'CPU' },
  { name: 'chart.bar.doc.horizontal.fill', Icon: FileChartColumn, zh: '图表文档', en: 'Chart Document' },
  { name: 'graduationcap.fill', Icon: GraduationCap, zh: '学习', en: 'Graduation Cap' },
  { name: 'flowchart', Icon: Workflow, zh: '节点流图', en: 'Node Flow' },
  { name: 'function', Icon: SquareFunction, zh: '函数', en: 'Function' },
];
const ICON_ALIASES: Record<string, string> = {
  'doc.text': 'doc.text.fill', book: 'book.closed.fill', calendar: 'calendar.badge.checkmark',
  lightbulb: 'lightbulb.fill', star: 'star.fill',
};
function TemplateIcon({ name, size = 14.5 }: { name: string; size?: number }) {
  const symbol = Object.prototype.hasOwnProperty.call(ICON_ALIASES, name) ? ICON_ALIASES[name] : name;
  const Icon = ICON_OPTIONS.find(option => option.name === symbol)?.Icon ?? FileText;
  return <Icon size={size} aria-hidden="true" />;
}
function blankDocument(name: string): unknown {
  return { schemaVersion: 1, segments: [makeSegment('richText', { paragraphs: [makeParagraph('body', name), makeParagraph('body', '')] })] };
}

export function TemplatesDialog({ revision, sourceNoteId, onClose, onCreated, onChanged, onBeforeMutation, getFolderId }: Props) {
  const t = useLanguage(), resource = useResource<unknown[]>('template.list', {}, revision);
  const [filter, setFilter] = useState<GalleryFilter>('all'), [query, setQuery] = useState('');
  const [selectedId, setSelectedId] = useState(''), [hoveredId, setHoveredId] = useState('');
  const [creating, setCreating] = useState(false), [busy, setBusy] = useState(false), [error, setError] = useState('');
  const [name, setName] = useState(''), [description, setDescription] = useState(''), [icon, setIcon] = useState('doc.text.fill');
  const gallery = useRef<HTMLDivElement>(null), search = useRef<HTMLInputElement>(null), nameField = useRef<HTMLInputElement>(null);
  const layout = useRef<HTMLDivElement>(null), keyHandler = useRef<(event: KeyboardEvent) => void>(() => undefined);
  const mounted = useRef(true), busyRef = useRef(false);
  useEffect(() => { mounted.current = true; return () => { mounted.current = false; }; }, []);
  const templates = useMemo(() => {
    const needle = query.trim().toLocaleLowerCase();
    return items(resource.data).map(record).filter(item => text(item.id)
      && (filter === 'all' || (filter === 'built-in' ? item.isBuiltIn === true : item.isBuiltIn !== true))
      && (!needle || (text(item.name) + '\n' + text(item.description)).toLocaleLowerCase().includes(needle)));
  }, [resource.data, filter, query]);
  const builtIns = templates.filter(item => item.isBuiltIn === true), customs = templates.filter(item => item.isBuiltIn !== true);
  const ordered = [...builtIns, ...customs], selected = ordered.find(item => item.id === selectedId) ?? ordered[0];
  const preview = templates.find(item => item.id === hoveredId) ?? selected;
  const effectiveId = text(selected?.id);
  useEffect(() => {
    if (!creating && effectiveId) gallery.current?.querySelector<HTMLElement>(`[data-template-id="${CSS.escape(effectiveId)}"]`)
      ?.scrollIntoView({ block: 'center', inline: 'nearest', behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
  }, [creating, effectiveId]);
  // Focus the newly mounted form before it accepts input. Deferring to the
  // next frame can redirect a fast switch to Description back into Name.
  useLayoutEffect(() => {
    const field = creating ? nameField.current : search.current;
    field?.focus({ preventScroll: true });
  }, [creating]);
  useEffect(() => {
    const panel = layout.current?.closest<HTMLElement>('[role="dialog"]');
    const handle = (event: KeyboardEvent) => keyHandler.current(event);
    panel?.addEventListener('keydown', handle);
    return () => panel?.removeEventListener('keydown', handle);
  }, []);
  const changeFilter = (value: GalleryFilter) => { setFilter(value); setSelectedId(''); setHoveredId(''); };
  const changeQuery = (value: string) => { setQuery(value); setSelectedId(''); setHoveredId(''); };
  const beginCustom = () => { if (!busyRef.current) { setCreating(true); setError(''); setHoveredId(''); } };
  const finish = () => { busyRef.current = false; if (mounted.current) setBusy(false); };
  const apply = async (id: string) => {
    if (!id || busyRef.current) return;
    busyRef.current = true; setBusy(true); setError('');
    try {
      await onBeforeMutation();
      const folderId = await getFolderId?.();
      const result = record(await request('template.apply', { id, folderId })), noteId = text(result.id);
      if (!noteId) throw new Error(t('创建响应缺少有效笔记 ID。', 'The response has no valid note ID.'));
      onChanged(); onClose(); onCreated(noteId);
    } catch (failure: unknown) { if (mounted.current) setError(message(failure)); }
    finally { finish(); }
  };
  const saveTemplate = async () => {
    const trimmedName = name.trim();
    if (!trimmedName || busyRef.current) return;
    busyRef.current = true; setBusy(true); setError('');
    try {
      await onBeforeMutation();
      let readableSource = sourceNoteId;
      if (readableSource) {
        const note = record(await request('note.get', { id: readableSource }));
        if (note.isRedacted === true || note.isLockedRedacted === true || (note.isLocked === true && note.isUnlocked !== true)) readableSource = undefined;
      }
      const result = record(await request('template.create', {
        name: trimmedName, description: description.trim(), icon,
        ...(readableSource ? { noteId: readableSource } : { document: blankDocument(trimmedName) }),
      }));
      if (!text(result.id)) throw new Error(t('保存响应缺少有效模板 ID。', 'The response has no valid template ID.'));
      onChanged(); resource.reload();
      if (mounted.current) { setCreating(false); setName(''); setDescription(''); }
    } catch (failure: unknown) { if (mounted.current) setError(message(failure)); }
    finally { finish(); }
  };
  const onKeys = (event: KeyboardEvent) => {
    if (event.isComposing || event.keyCode === 229 || busy || event.altKey || event.ctrlKey || event.metaKey || creating) return;
    const fromSearch = event.target === search.current;
    if (fromSearch && event.key === 'ArrowDown') { event.preventDefault(); event.stopPropagation(); gallery.current?.focus(); return; }
    if (event.key === 'Enter' && (fromSearch || gallery.current?.contains(event.target as Node))) {
      event.preventDefault(); event.stopPropagation(); void apply(effectiveId); return;
    }
    if (isTextInput(event.target) || !['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(event.key) || !ordered.length) return;
    event.preventDefault(); event.stopPropagation(); setHoveredId('');
    const index = Math.max(0, ordered.findIndex(item => item.id === effectiveId));
    const next = event.key === 'Home' ? 0 : event.key === 'End' ? ordered.length - 1
      : Math.max(0, Math.min(ordered.length - 1, index + (event.key === 'ArrowDown' ? 1 : -1)));
    setSelectedId(text(ordered[next]?.id)); gallery.current?.focus();
  };
  keyHandler.current = onKeys;
  const groups = [
    { id: 'built-in', title: t('内置', 'Built-In'), values: builtIns },
    { id: 'custom', title: t('我的模板', 'My Templates'), values: customs },
  ];
  const emptyCustom = filter === 'custom' && !query.trim();
  const title = creating ? t('保存自定义模板', 'Save Custom Template') : t('从模板新建笔记', 'New Note from Template');
  return <Dialog title={title} onClose={onClose} busy={busy} className="ax-templates-dialog" footer={<>
    {(creating || sourceNoteId) && <button type="button" className={`ax-button ax-template-footer-leading${creating ? ' is-ghost' : ''}`} disabled={busy}
      onClick={() => { if (creating) { setCreating(false); setError(''); } else beginCustom(); }}>
      {creating ? <ChevronLeft size={13} /> : <FolderPlus size={13} />}{creating ? t('返回模板库', 'Back to Gallery') : t('将当前笔记存为模板…', 'Save Note as Template…')}
    </button>}<span className="ax-template-footer-spacer" />
    <button type="button" className="ax-button ax-template-ghost" disabled={busy} onClick={onClose}>{t('取消', 'Cancel')}<kbd>Esc</kbd></button>
    {creating ? <button type="submit" form="ax-new-template" className="ax-button ax-primary" disabled={busy || !name.trim()}>
      <Check size={13} />{busy ? t('保存中…', 'Saving…') : t('保存模板', 'Save Template')}<kbd>↩</kbd></button>
      : <button type="button" className="ax-button ax-primary" disabled={busy || !selected} onClick={() => void apply(effectiveId)}>
        <CirclePlus size={13} />{busy ? t('创建中…', 'Creating…') : t('使用模板', 'Use Template')}<kbd>↩</kbd></button>}
  </>}>
    <div className="ax-template-layout" ref={layout} aria-busy={busy}>
      <header className="ax-template-header"><span className="ax-template-hero">{creating ? <FolderPlus size={17} /> : <LayoutGrid size={17} />}</span><h2>{title}</h2>
        {!creating && <div className="ax-template-controls"><div className="ax-segmented" aria-label={t('模板类别', 'Template Category')}>
          {(['all', 'built-in', 'custom'] as const).map((key, index) => <button type="button" key={key} disabled={busy} aria-pressed={filter === key}
            onClick={() => changeFilter(key)}>{[t('全部', 'All'), t('内置', 'Built-In'), t('自定义', 'Custom')][index]}</button>)}
        </div><label className="ax-search-field"><Search size={13} aria-hidden="true" /><input ref={search} data-autofocus value={query} disabled={busy}
          aria-label={t('查找模板', 'Search templates')} placeholder={t('查找模板', 'Search templates')} onChange={event => changeQuery(event.target.value)} />
          {query && <button type="button" aria-label={t('清除模板搜索', 'Clear template search')} title={t('清除模板搜索', 'Clear template search')}
            disabled={busy} onClick={() => { changeQuery(''); search.current?.focus(); }}><X size={12} /></button>}
        </label></div>}
      </header>
      {error && <p role="alert" className="ax-inline-error ax-template-error">{error}</p>}
      {creating ? <div className="ax-template-custom-studio"><form id="ax-new-template" className="ax-template-custom-form"
        onKeyDown={event => { if (event.key === 'Enter' && (event.nativeEvent.isComposing || event.keyCode === 229)) event.preventDefault(); }}
        onSubmit={event => { event.preventDefault(); void saveTemplate(); }}>
        <label>{t('模板名称', 'Template Name')}<span className="ax-template-input"><FileText size={14} aria-hidden="true" />
          <input ref={nameField} value={name} disabled={busy} placeholder={t('例如：每周研发同步', 'e.g., Weekly Engineering Sync')} onChange={event => setName(event.target.value)} /></span></label>
        <label>{t('简介', 'Description')}<span className="ax-template-input"><AlignLeft size={14} aria-hidden="true" />
          <input value={description} disabled={busy} placeholder={t('选填，将显示在模板列表中', 'Optional summary shown in gallery')} onChange={event => setDescription(event.target.value)} /></span></label>
        <fieldset><legend>{t('图标', 'Icon')}</legend><div className="ax-template-icon-picker">{ICON_OPTIONS.map(option => <button type="button" key={option.name}
          aria-label={t(option.zh, option.en)} title={t(option.zh, option.en)} aria-pressed={icon === option.name} disabled={busy} onClick={() => setIcon(option.name)}>
          <option.Icon size={36 * .43} aria-hidden="true" /></button>)}</div></fieldset>
      </form><aside className="ax-template-custom-preview"><h3>{t('卡片预览', 'CARD PREVIEW')}</h3><div className="ax-template-custom-card">
        <div><span className="ax-template-hero"><TemplateIcon name={icon} size={15} /></span><div><strong>{name.trim() || t('未命名模板', 'Untitled Template')}</strong>
          <small>{t('自定义模板', 'Custom Template')}</small></div></div><p>{description.trim() || t('保存当前笔记的内容和结构。', "Saves the current note's content and structure.")}</p>
      </div></aside></div> : resource.error ? <ErrorState error={resource.error} onRetry={resource.reload} />
        : resource.loading && !resource.data ? <LoadingState /> : <div className="ax-template-body">
          <div className="ax-template-gallery" ref={gallery} role="listbox" tabIndex={0} aria-label={t('模板', 'Templates')}
            aria-activedescendant={effectiveId ? `ax-template-option-${effectiveId}` : undefined}>
            {groups.map(group => group.values.length > 0 && <section key={group.id} role="group" aria-label={group.title}>
              {filter === 'all' && <h3 aria-hidden="true">{group.title}</h3>}<div className="ax-template-grid">{group.values.map(item => <button type="button" key={text(item.id)}
                id={`ax-template-option-${text(item.id)}`} data-template-id={text(item.id)} className="ax-template-card" role="option" tabIndex={-1}
                aria-selected={item.id === effectiveId} disabled={busy} onClick={() => setSelectedId(text(item.id))} onDoubleClick={() => void apply(text(item.id))}
                onMouseEnter={() => setHoveredId(text(item.id))} onMouseLeave={() => setHoveredId('')}
                title={text(item.name) + t(' · 单击预览，双击创建', ' · Click to preview, double-click to create')}>
                <span className="ax-template-card-heading"><span className="ax-template-icon"><TemplateIcon name={text(item.icon)} /></span><strong>{text(item.name)}</strong></span>
                <span className="ax-template-card-description">{text(item.description)}</span>
              </button>)}</div></section>)}
            {!templates.length && <div className="ax-template-empty"><span className="ax-template-hero">{emptyCustom ? <FolderPlus size={21} /> : <Search size={21} />}</span>
              <h3>{emptyCustom ? t('暂无自定义模板', 'No Custom Templates') : t('没有匹配的模板', 'No Matching Templates')}</h3>
              <p>{emptyCustom ? t('可将当前笔记保存为模板。', 'Save the current note as a reusable template.') : t('试试其他关键词。', 'Try a different search keyword.')}</p>
              {emptyCustom ? (sourceNoteId && <button className="ax-button ax-template-tinted" type="button" onClick={beginCustom}><Plus size={12} />{t('将当前笔记存为模板…', 'Save Current Note as Template…')}</button>)
                : query && <button className="ax-button" type="button" onClick={() => { changeQuery(''); search.current?.focus(); }}><X size={12} />{t('清除搜索', 'Clear Search')}</button>}
            </div>}
          </div><TemplatePreview template={preview} />
        </div>}
    </div>
  </Dialog>;
}
