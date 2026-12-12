import { useEffect, useRef, useState } from 'react';
import type { CSSProperties } from 'react';
import { File, FileText, Image, LayoutGrid, Paperclip, PencilLine, Trash2, Waves } from 'lucide-react';
import { request } from '../../api';
import { formatForDisplay } from '../common/formulaDisplay';
import type { SidebarProps } from './props';
import type { SidebarNote } from './model';
import { errorMessage, loadNotes } from './sidebarApi';
import { DocTextSymbol, NoteTextSymbol, useSidebarLabels } from './ui';

interface AttachmentSummary { id: string; noteId: string; filename: string; kind: string; byteSize: number }
interface DeletedSummary { id: string; kind: 'notes' | 'notion' }
function byteSize(bytes: number, english: boolean): string {
  const safe = Math.max(0, Number.isFinite(bytes) ? bytes : 0);
  const units = [safe === 1 ? 'byte' : 'bytes', 'KB', 'MB', 'GB', 'TB'];
  const power = safe > 0 ? Math.min(units.length - 1, Math.floor(Math.log10(safe) / 3)) : 0;
  return new Intl.NumberFormat(english ? 'en' : 'zh-CN', { maximumFractionDigits: power > 0 ? 1 : 0 }).format(safe / (1000 ** power)) + ' ' + units[power];
}
export function AttachmentsSidebar({ revision, selectedId, onSelect, onError, onFilterChange, initialKind }: SidebarProps & { initialKind?: string | null }) {
  const l = useSidebarLabels();
  const [attachments, setAttachments] = useState<AttachmentSummary[]>([]);
  const [notes, setNotes] = useState<SidebarNote[]>([]);
  const kind = initialKind ?? null;
  const [error, setError] = useState<string | null>(null);
  const [epoch, setEpoch] = useState(0);
  useEffect(() => {
    let active = true;
    setAttachments([]);
    void Promise.all([request<AttachmentSummary[]>('attachment.list'), loadNotes({ projection: 'sidebar' })])
      .then(([items, nextNotes]) => {
        if (!active) return;
        const visibleSourceIds = new Set(nextNotes.filter(note => !note.isLocked && !note.isDeleted).map(note => note.id));
        setAttachments(items.filter(item => visibleSourceIds.has(item.noteId)));
        setNotes(nextNotes); setError(null);
      })
      .catch(reason => { if (active) { const message = errorMessage(reason); setError(message); onError?.(message); } });
    return () => { active = false; };
  }, [revision, epoch, onError]);
  const choose = (value: string | null) => { onFilterChange?.({ attachmentKind: value }); };
  const categories = [
    { kind: null, title: l('全部附件', 'All Attachments'), icon: LayoutGrid, color: '#E5A900' },
    { kind: 'image', title: l('图片与扫描件', 'Photos & Scans'), icon: Image, color: '#007AFF' },
    { kind: 'sketch', title: l('手绘', 'Sketches'), icon: PencilLine, color: '#E5A900' },
    { kind: 'pdf', title: 'PDF', icon: FileText, color: '#FF3B30' },
    { kind: 'audio', title: l('录音', 'Audio'), icon: Waves, color: '#AF52DE' },
    { kind: 'file', title: l('其他文件', 'Files'), icon: File, color: '#00C7BE' },
  ];
  const english = l('zh', 'en') === 'en';
  const recent = attachments.filter(item => kind === null || item.kind === kind).slice(0, 6);
  const noteById = new Map(notes.map(note => [note.id, note]));
  return <section className="ax-sidebar-panel ax-attachments-sidebar" aria-label={l('附件中心', 'Attachments')}>
    <header className="ax-sidebar-header ax-sidebar-tall-header"><h2>{l('附件中心', 'Attachments')}</h2>
      {kind ? <button type="button" className="ax-sidebar-text-button" onClick={() => choose(null)}>{l('显示全部', 'Show All')}</button> : attachments.length > 0 && <span className="ax-sidebar-size">{byteSize(attachments.reduce((total, item) => total + item.byteSize, 0), english)}</span>}</header>
    <div className="ax-sidebar-hairline" />
    {error && <div className="ax-sidebar-error" role="alert"><span>{error}</span><button type="button" onClick={() => setEpoch(value => value + 1)}>{l('重试', 'Retry')}</button></div>}
    <div className="ax-utility-scroll"><div className="ax-attachment-categories">{categories.map(category => {
      const items = attachments.filter(item => category.kind === null || item.kind === category.kind);
      const Icon = category.icon;
      return <button type="button" key={category.kind ?? 'all'} className={'ax-attachment-category' + (kind === category.kind ? ' is-selected' : '')} aria-pressed={kind === category.kind} onClick={() => choose(category.kind)} style={{ '--category-tint': category.color } as CSSProperties}>
        <span className="ax-attachment-category-icon"><Icon size={14} /></span><span className="ax-attachment-category-text"><strong>{category.title}</strong>{items.length > 0 && <small>{byteSize(items.reduce((total, item) => total + item.byteSize, 0), english)}</small>}</span><span className="ax-attachment-count">{items.length}</span>
      </button>;
    })}</div>
      {recent.length > 0 && <><div className="ax-sidebar-hairline" /><h3 className="ax-utility-section-title">{l('最近使用', 'Recent')}</h3><div className="ax-recent-attachments">{recent.map(item => {
        const Icon = categories.find(category => category.kind === item.kind)?.icon ?? Paperclip;
        const title = formatForDisplay(noteById.get(item.noteId)?.title ?? '') || l('未命名笔记', 'Untitled Note');
        return <button type="button" className={selectedId === item.id ? 'is-selected' : undefined} key={item.id} onClick={() => onSelect(item.id, 'attachment')} title={item.filename}><Icon size={14} /><span><strong>{item.filename}</strong><small>{title + ' · ' + byteSize(item.byteSize, english)}</small></span></button>;
      })}</div></>}
    </div>
  </section>;
}
export function TrashSidebar({ revision, onError, onFilterChange, initialKind }: SidebarProps & { initialKind?: 'notes' | 'notion' | null }) {
  const l = useSidebarLabels();
  const [items, setItems] = useState<DeletedSummary[] | null>(null);
  const [kind, setKind] = useState<'notes' | 'notion' | null>(initialKind ?? null);
  const initialFilter = useRef(initialKind ?? null);
  const [error, setError] = useState<string | null>(null);
  const [epoch, setEpoch] = useState(0);
  useEffect(() => {
    let active = true;
    void request<DeletedSummary[]>('trash.list').then(value => { if (active) { setItems(value); setError(null); } })
      .catch(reason => { if (active) { const message = errorMessage(reason); setError(message); onError?.(message); } });
    return () => { active = false; };
  }, [revision, epoch, onError]);
  useEffect(() => { onFilterChange?.({ trashKind: initialFilter.current }); }, [onFilterChange]);
  const filters = [{ kind: null, title: l('全部', 'All'), icon: Trash2 }, { kind: 'notes' as const, title: l('笔记', 'Notes'), icon: NoteTextSymbol }, { kind: 'notion' as const, title: l('块页面', 'Block Pages'), icon: DocTextSymbol }];
  return <section className="ax-sidebar-panel ax-trash-sidebar" aria-label={l('最近删除', 'Recently Deleted')}>
    <header className="ax-sidebar-header ax-sidebar-tall-header"><h2>{l('最近删除', 'Recently Deleted')}</h2></header><div className="ax-sidebar-hairline" />
    {error && <div className="ax-sidebar-error" role="alert"><span>{error}</span><button type="button" onClick={() => setEpoch(value => value + 1)}>{l('重试', 'Retry')}</button></div>}
    <div className="ax-trash-filters">{filters.map(filter => {
      const Icon = filter.icon;
      const count = items && !error ? items.filter(item => filter.kind === null || item.kind === filter.kind).length.toLocaleString() : '—';
      return <button type="button" className={kind === filter.kind ? 'is-selected' : undefined} key={filter.kind ?? 'all'} aria-pressed={kind === filter.kind} onClick={() => { setKind(filter.kind); onFilterChange?.({ trashKind: filter.kind }); }}><span className="ax-trash-filter-icon" aria-hidden="true"><Icon size={15} /></span><span>{filter.title}</span><span className="ax-sidebar-count">{count}</span></button>;
    })}</div>
  </section>;
}
