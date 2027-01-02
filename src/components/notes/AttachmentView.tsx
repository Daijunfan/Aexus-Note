import { useCallback, useEffect, useId, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { AudioLines, CircleX, Eye, File, FileText, Folder, Image, LayoutGrid, NotebookText, PencilLine, ScanText, Search, Trash2, Upload } from 'lucide-react';
import { isTauri } from '@tauri-apps/api/core';
import { request } from '../../api';
import { revealAttachment } from '../../api/attachment-output';
import { useWorkspaceStore, withWorkspaceWriteBarrier } from '../../store';
import { Dialog, ConfirmDialog } from '../common/Dialog';
import { EmptyState, ErrorState, LoadingState } from '../common/ResourceState';
import { useLanguage } from '../common/useLanguage';
import { exportAttachment, resolveAttachment } from '../common/files';
import { dateValue, isMac, message } from '../common/models';
import { formatForDisplay } from '../common/formulaDisplay';
import { SidebarMenu } from '../sidebar/ui';
import type { MenuAnchor } from '../sidebar/ui';
import './AttachmentView.css';
import { checkAttachmentOwner, loadAttachmentPreview, matchingAttachments, sizeLabel, useAttachmentViewData } from './AttachmentViewData';
import type { AttachmentPreview, AttachmentRow } from './AttachmentViewData';

interface Props {
  revision: number;
  selectedId: string | null;
  kind?: string | null;
  query?: string;
  showsCategoryTabs?: boolean;
  onQueryChange?: (query: string) => void;
  onKindChange?: (kind: string | null) => void;
  onSelect: (id: string | null) => void;
  onOpenNote: (id: string, current?: () => boolean) => void;
  onChanged: () => void;
}
type Guard = (row: AttachmentRow) => boolean;

function AttachmentIcon({ row, nativeIcon, onError, size = 48 }: { row: AttachmentRow; nativeIcon?: string; onError?: () => void; size?: number }) {
  const t = useLanguage();
  const ext = row.filename.match(/[^.]\.([^./\\]+)$/u)?.[1]?.toUpperCase() ?? '';
  const file = row.kind === 'file', audio = row.kind === 'audio';
  const label = file ? ext : audio ? ext || t('音频', 'AUDIO') : row.kind === 'image' ? t('图片', 'IMAGE')
    : row.kind === 'sketch' ? t('手绘', 'SKETCH') : 'PDF';
  const Icon = audio ? AudioLines : row.kind === 'image' ? Image : row.kind === 'sketch' ? PencilLine : FileText;
  const documentType = /^(DOCX?|ODT|RTF)$/.test(ext) ? 'word' : /^(XLSX?|CSV|ODS)$/.test(ext) ? 'sheet'
    : /^(PPTX?|ODP)$/.test(ext) ? 'slides' : /^(ZIP|7Z|TAR|GZ|RAR)$/.test(ext) ? 'archive'
    : row.mimeType.startsWith('text/') || /^(TXT|MD|JSON|XML|LOG)$/.test(ext) ? 'text' : 'other';
  return <span className="ax-file-art" data-kind={row.kind} aria-hidden="true">
    {file && nativeIcon ? <img className="ax-file-system-icon" alt="" src={nativeIcon} onError={onError} /> : file ? <svg viewBox="0 0 48 48" width={size} height={size} data-type={documentType}>
      <path d="M12 3h16l11 11v28a3 3 0 0 1-3 3H12a3 3 0 0 1-3-3V6a3 3 0 0 1 3-3Z" fill="#f4f4f4" stroke="#c5c5c5" strokeWidth=".65" />
      <path d="M28 3v9a2 2 0 0 0 2 2h9" fill="#d2d2d2" stroke="#bababa" strokeWidth=".55" />
      {documentType === 'archive' ? <path d="M21 5v22m-3 2h6v9h-6z" stroke="#888" strokeWidth="3" strokeDasharray="3 1" fill="none" />
        : documentType === 'sheet' ? <path d="M14 18h20v18H14zM14 24h20M14 30h20M20 18v18M27 18v18" stroke="currentColor" fill="none" />
        : documentType === 'slides' ? <path d="M13 17h22v15H13zM24 32v5m-6 0h12" stroke="currentColor" strokeWidth="2" fill="none" />
        : documentType !== 'other' && <path d="M14 10h9M14 13h7M14 19h20M14 22h20M14 25h16M14 28h19M14 31h20M14 34h15M14 37h18" stroke="currentColor" strokeWidth=".95" />}
    </svg> : <Icon size={audio ? 32 : 30} strokeWidth={audio ? 2.2 : 1.3} />}
    {label && <span>{label}</span>}
  </span>;
}

interface TileContentsProps {
  row: AttachmentRow;
  owns: Guard;
  date: string;
  title: string;
  pending: boolean;
  openLabel: string;
  openNote: (row: AttachmentRow) => void;
}

function TileContents({ row, owns, date, title, pending, openLabel, openNote }: TileContentsProps) {
  const t = useLanguage();
  const [art, setArt] = useState<AttachmentPreview | null>(null);
  const host = useRef<HTMLSpanElement>(null);
  useEffect(() => {
    const node = host.current;
    if (!node || row.kind === 'audio') return;
    let live = true;
    const observer = new IntersectionObserver(entries => {
      if (!live || !owns(row) || !entries.some(entry => entry.isIntersecting)) return;
      observer.disconnect();
      void loadAttachmentPreview(row).then(value => {
        if (live && owns(row)) setArt(value);
      }).catch(() => { /* Keep the type-specific artwork if native rendering is unavailable. */ });
    }, { rootMargin: '160px' });
    observer.observe(node);
    return () => { live = false; observer.disconnect(); };
  }, [row.token, owns]);
  const unavailable = () => { if (owns(row)) setArt(null); };
  return <>
    <span ref={host} className="ax-attachment-preview" aria-hidden="true">
      {art && row.kind !== 'file' ? <img src={art.url} alt="" loading="lazy" onError={unavailable} />
        : <AttachmentIcon row={row} nativeIcon={art?.url} onError={unavailable} />}
      {art && row.kind === 'pdf' && <span className="ax-file-pdf-badge">PDF</span>}
      {row.ocrText.trim() && <span className="ax-file-ocr"><ScanText size={11} /></span>}
    </span>
    <div className="ax-file-info">
      <strong title={row.filename}>{row.filename}</strong>
      <button type="button" disabled={pending} title={openLabel} aria-label={openLabel + ' ' + title}
        onClick={event => { event.stopPropagation(); openNote(row); }} onDoubleClick={event => event.stopPropagation()}>
        <NotebookText size={11} /><span>{title}</span>
      </button>
      <small>{sizeLabel(row.byteSize)}{date && <> <span>•</span> {date}</>}
        {art?.pageCount && <> <span>•</span> {art.pageCount + t(' 页', 'p')}</>}</small>
    </div>
  </>;
}

function Preview({ row, owns, canAct, close }: { row: AttachmentRow; owns: Guard; canAct: Guard; close: () => void }) {
  const t = useLanguage();
  const [source, setSource] = useState<Awaited<ReturnType<typeof resolveAttachment>> | null>(null);
  const [error, setError] = useState(''), [busy, setBusy] = useState(false);
  const live = useRef(false);
  useLayoutEffect(() => {
    live.current = true;
    return () => { live.current = false; };
  }, []);
  useEffect(() => {
    let active = true;
    if (owns(row)) void resolveAttachment(row.id).then(value => {
      if (active && owns(row)) setSource(value);
    }).catch((failure: unknown) => { if (active && owns(row)) setError(message(failure)); });
    return () => { active = false; };
  }, [row.token, owns]);
  const exportFile = async () => {
    const current = () => live.current && canAct(row);
    if (busy || !current()) return;
    setBusy(true); setError('');
    try {
      await checkAttachmentOwner(row, t('附件已不可用。', 'This attachment is no longer available.'));
      if (current()) await exportAttachment(row.id, row.filename || 'attachment', current);
    } catch (failure) {
      if (current()) setError(message(failure));
    } finally {
      if (live.current && owns(row)) setBusy(false);
    }
  };
  return <Dialog title={row.filename} onClose={close} busy={busy} className="ax-attachment-dialog"
    footer={<button type="button" className="ax-button" disabled={busy || !canAct(row)} onClick={() => void exportFile()}>
      <Upload size={14} />{t('导出…', 'Export…')}</button>}>
    {error ? <ErrorState error={error} /> : !source ? <LoadingState />
      : source.mimeType.startsWith('image/') ? <img className="ax-attachment-full-image" src={source.url} alt={source.name} />
      : source.mimeType.startsWith('audio/') ? <audio controls src={source.url} />
      : source.mimeType === 'application/pdf' ? (() => {
        const safePdfUrl = /^(blob:|data:application\/pdf|asset:|https?:\/\/(?:localhost|127\.0\.0\.1)|\/)/i.test(source.url) ? source.url : null;
        return safePdfUrl
          ? <iframe title={source.name} src={safePdfUrl} className="ax-attachment-pdf" />
          : <div className="ax-file-preview"><AttachmentIcon row={row} size={72} /><strong>{source.name}</strong><span>{sizeLabel(row.byteSize)}</span></div>;
      })()
      : <div className="ax-file-preview"><AttachmentIcon row={row} size={72} /><strong>{source.name}</strong><span>{sizeLabel(row.byteSize)}</span></div>}
  </Dialog>;
}

interface MenuState { token: number; anchor: MenuAnchor }
interface PendingSubmit { revision: number; query: string; category: string | null }

export function AttachmentView({ revision, selectedId, kind, query, onQueryChange, onKindChange, showsCategoryTabs = false, onSelect, onOpenNote, onChanged }: Props) {
  const t = useLanguage();
  const [localQuery, setLocalQuery] = useState(''), [localKind, setLocalKind] = useState<string | null>(null);
  const [dialog, setDialog] = useState<{ token: number; type: 'preview' | 'remove' } | null>(null);
  const [menu, setMenu] = useState<MenuState | null>(null);
  const [revealFailure, setRevealFailure] = useState<{ token: number; reason: string } | null>(null);
  const grid = useRef<HTMLDivElement>(null), gridId = useId(), search = useRef<HTMLInputElement>(null);
  const submitted = useRef<PendingSubmit | null>(null);
  const { rows, error, pending, retired, owns, canSelect, canAct, reload } = useAttachmentViewData(revision);
  const term = query ?? localQuery, category = kind === undefined ? localKind : kind;
  const changeQuery = onQueryChange ?? setLocalQuery, changeKind = onKindChange ?? setLocalKind;
  const visible = useMemo(() => matchingAttachments(rows, category, term), [rows, category, term]);
  const selected = visible.find(row => row.id === selectedId);
  const activeDialog = selected && selected.token === dialog?.token ? dialog : null;
  const activeMenu = !pending && selected && selected.token === menu?.token ? menu : null;
  const closeMenu = useCallback(() => setMenu(null), []);
  const locale = t('zh-Hans', 'en');
  const date = useMemo(() => new Intl.DateTimeFormat(locale, { dateStyle: 'short' }), [locale]);
  const select = useCallback((row: AttachmentRow) => {
    if (!canSelect(row)) return false;
    if (!canAct(row)) onSelect(row.id);
    return canAct(row);
  }, [canSelect, canAct, onSelect]);
  const selectFirst = useCallback(() => {
    if (visible[0] && select(visible[0])) grid.current?.focus({ preventScroll: true });
  }, [visible, select]);
  useEffect(() => {
    const submission = submitted.current;
    if (!submission) return;
    if (error || retired || submission.revision !== revision || submission.query !== term || submission.category !== category) {
      submitted.current = null;
    } else if (!pending) {
      submitted.current = null;
      if (document.activeElement === search.current) selectFirst();
    }
  }, [category, term, error, pending, retired, revision, selectFirst]);
  useEffect(() => {
    if (dialog && !activeDialog) setDialog(null);
    if (menu && !activeMenu) closeMenu();
    if (revealFailure && revealFailure.token !== selected?.token) setRevealFailure(null);
  }, [activeDialog, dialog, activeMenu, menu, closeMenu, selected?.token, revealFailure]);
  useEffect(() => {
    const state = useWorkspaceStore.getState();
    if (!pending && !error && !retired && selectedId && !rows.some(row => row.id === selectedId)
      && state.section === 'attachments' && state.revision === revision && state.selectedId === selectedId) onSelect(null);
  }, [pending, error, retired, selectedId, rows, revision, onSelect]);
  useLayoutEffect(() => {
    if (selected) grid.current?.querySelector('[aria-selected="true"]')?.scrollIntoView({ block: 'nearest', inline: 'nearest' });
  }, [selected?.token]);
  if (retired) return null;

  const tabs = [
    { value: null, title: t('全部', 'All'), icon: LayoutGrid },
    { value: 'image', title: t('图片与扫描件', 'Photos & Scans'), icon: Image },
    { value: 'sketch', title: t('手绘', 'Sketches'), icon: PencilLine },
    { value: 'pdf', title: t('PDF', 'PDFs'), icon: FileText },
    { value: 'audio', title: t('录音', 'Audio'), icon: AudioLines },
    { value: 'file', title: t('文件', 'Files'), icon: File },
  ];
  const EmptyIcon = tabs.find(tab => tab.value === category)?.icon ?? LayoutGrid;
  const total = sizeLabel(visible.reduce((sum, row) => sum + Math.max(0, row.byteSize), 0));
  const previewLabel = t('预览', 'Quick Look'), openLabel = t('打开源笔记', 'Open Source Note'), deleteLabel = t('删除附件', 'Delete Attachment');
  const openNote = (row: AttachmentRow) => {
    if (select(row)) onOpenNote(row.noteId, () => canAct(row));
  };
  const reveal = async (row: AttachmentRow) => {
    if (!isTauri() || !canAct(row)) return;
    try {
      await checkAttachmentOwner(row, t('附件已不可用。', 'This attachment is no longer available.'));
      if (canAct(row)) await revealAttachment(row.id);
    } catch (failure) {
      if (canAct(row)) setRevealFailure({ token: row.token, reason: message(failure) });
    }
  };
  const preview = (row: AttachmentRow) => {
    if (select(row)) setDialog({ token: row.token, type: 'preview' });
  };
  const requestRemoval = (row: AttachmentRow) => {
    if (select(row)) setDialog({ token: row.token, type: 'remove' });
  };
  const remove = async (row: AttachmentRow) => {
    if (!canAct(row)) return;
    await withWorkspaceWriteBarrier(async () => {
      if (!canAct(row)) return;
      const expectedUpdatedAt = await checkAttachmentOwner(row, t('附件已不可用。', 'This attachment is no longer available.'));
      if (!canAct(row)) return;
      await request('attachment.delete', { id: row.id, expectedUpdatedAt });
      if (!canAct(row)) return;
      onSelect(null); onChanged();
    });
  };
  const close = () => setDialog(previous => previous === activeDialog ? null : previous);
  return <section className="ax-utility-workspace ax-attachment-workspace">
    <header className="ax-utility-header">
      <div>
        <h1>{t('附件中心', 'Attachments')}</h1>
        <span role="status">{pending ? t('正在搜索…', 'Searching…')
          : visible.length + t(' 个附件', visible.length === 1 ? ' attachment' : ' attachments') + ' · ' + total}</span>
      </div>
      <label className="ax-search-field"><Search aria-hidden="true" size={13} />
        <input ref={search} value={term} onChange={event => changeQuery(event.target.value)}
          placeholder={t('搜索文件名或识别文字', 'Search filename or OCR')} aria-label={t('搜索附件', 'Search Attachments')}
          onKeyDown={event => {
            if (event.key !== 'Enter' || event.nativeEvent.isComposing || event.keyCode === 229) return;
            event.preventDefault();
            if (pending) submitted.current = { revision, query: term, category };
            else selectFirst();
          }} />
        {term && <button type="button" aria-label={t('清除附件搜索', 'Clear attachment search')} onClick={() => { changeQuery(''); search.current?.focus(); }}><CircleX size={13} /></button>}
      </label>
    </header>
    {showsCategoryTabs && <div className="ax-file-tabs">{tabs.map(({ value, title, icon: Icon }) =>
      <button type="button" key={value ?? 'all'} aria-pressed={category === value} onClick={() => changeKind(value)}>
        <Icon size={13} />{title}<span>{value ? rows.filter(row => row.kind === value).length : rows.length}</span>
      </button>)}</div>}
    {error ? <ErrorState error={error} onRetry={reload} /> : pending && !visible.length ? <LoadingState />
      : !visible.length ? <div className="ax-file-empty">
        <EmptyState title={rows.length ? t('没有匹配的附件', 'No Matching Attachments') : t('暂无附件', 'No Attachments Yet')}
          description={rows.length ? t('可更换分类或清除搜索。', 'Try choosing another category or clearing your search.')
            : t('笔记中的图片、PDF、录音和其他文件会显示在这里。', 'Images, PDFs, audio recordings, and other files from your notes will appear here.')}
          icon={<EmptyIcon size={26} />}>
          {(term || category) && <button type="button" onClick={() => { changeQuery(''); changeKind(null); }}>{t('重置筛选', 'Reset Filters')}</button>}
        </EmptyState>
      </div>
      : <div ref={grid} className="ax-attachment-grid" role="listbox" aria-label={t('附件', 'Attachments')} tabIndex={0}
        aria-activedescendant={selected ? gridId + '-' + selected.token : undefined}
        onKeyDown={event => {
          if (event.nativeEvent.isComposing || event.keyCode === 229 || pending || event.target !== grid.current) return;
          const index = visible.findIndex(row => row.id === selectedId);
          if (['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(event.key)) {
            event.preventDefault();
            let stride = 1;
            if ((event.key === 'ArrowUp' || event.key === 'ArrowDown') && grid.current) {
              const cols = getComputedStyle(grid.current).gridTemplateColumns.split(/\s+/).filter(Boolean).length;
              if (cols > 0) stride = cols;
            }
            const delta = event.key === 'ArrowLeft' ? -1 : event.key === 'ArrowRight' ? 1 : event.key === 'ArrowUp' ? -stride : stride;
            const targetIndex = index < 0
              ? (delta < 0 ? visible.length - 1 : 0)
              : Math.max(0, Math.min(visible.length - 1, index + delta));
            const next = visible[targetIndex];
            if (next) select(next);
          }
          if (event.key === ' ' && selected) { event.preventDefault(); preview(selected); }
          if (event.key === 'Enter' && selected) { event.preventDefault(); openNote(selected); }
          if ((event.key === 'ContextMenu' || (event.key === 'F10' && event.shiftKey)) && selected && canAct(selected)) {
            event.preventDefault();
            const bounds = document.getElementById(gridId + '-' + selected.token)?.getBoundingClientRect();
            if (bounds) setMenu({ token: selected.token, anchor: { left: bounds.left, top: bounds.top, bottom: bounds.bottom } });
          }
        }}>
        {visible.map(row => {
          const created = dateValue(row.createdAt), title = formatForDisplay(row.title) || t('未命名笔记', 'Untitled Note');
          return <div className="ax-attachment-tile" role="option" aria-selected={row.id === selectedId}
            aria-label={row.filename + ', ' + title} key={row.token} id={gridId + '-' + row.token}
            onClick={() => { if (select(row)) grid.current?.focus({ preventScroll: true }); }}
            onDoubleClick={() => preview(row)}
            onContextMenu={event => {
              event.preventDefault();
              if (select(row)) setMenu({ token: row.token, anchor: { left: event.clientX, top: event.clientY, bottom: event.clientY } });
            }}>
            <TileContents row={row} owns={owns} date={created ? date.format(created) : ''} title={title}
              pending={pending} openLabel={openLabel} openNote={openNote} />
            <div className="ax-file-actions" onClick={event => event.stopPropagation()} onDoubleClick={event => event.stopPropagation()}>
              <button type="button" title={previewLabel} aria-label={previewLabel} disabled={pending} onClick={() => preview(row)}><Eye size={13} /></button>
              <button type="button" title={openLabel} aria-label={openLabel} disabled={pending} onClick={() => openNote(row)}><FileText size={13} /></button>
              <button type="button" title={deleteLabel} aria-label={deleteLabel} disabled={pending} onClick={() => requestRemoval(row)}><Trash2 size={13} /></button>
            </div>
          </div>;
        })}
      </div>}
    {selected && <footer className="ax-attachment-footer">
      <div>
        <div><strong>{selected.filename}</strong><span>{sizeLabel(selected.byteSize)}</span></div>
        {selected.ocrText.trim() && <span>{selected.ocrText.trim()}</span>}
      </div>
      <button type="button" className="ax-button" disabled={pending} onClick={() => preview(selected)}><Eye size={13} />{previewLabel}</button>
      <button type="button" className="ax-button ax-file-open" disabled={pending} onClick={() => openNote(selected)}><FileText size={13} />{openLabel}</button>
      <button type="button" className="ax-icon-button ax-destructive" disabled={pending} aria-label={deleteLabel}
        onClick={() => requestRemoval(selected)}><Trash2 size={14} /></button>
    </footer>}
    {activeMenu && selected && <SidebarMenu anchor={activeMenu.anchor} onClose={closeMenu} width={214} items={[
      { label: previewLabel, icon: <Eye size={14} />, onSelect: () => preview(selected) },
      { label: openLabel, icon: <FileText size={14} />, onSelect: () => openNote(selected) },
      ...(isTauri() ? [{
        label: isMac() ? t('在访达中显示', 'Reveal in Finder') : t('在文件资源管理器中显示', 'Show in File Explorer'),
        icon: <Folder size={14} />, onSelect: () => void reveal(selected),
      }] : []),
      { type: 'separator' },
      { label: deleteLabel, icon: <Trash2 size={14} />, destructive: true, onSelect: () => requestRemoval(selected) },
    ]} />}
    {revealFailure && selected?.token === revealFailure.token && <Dialog title={selected.filename} onClose={() => setRevealFailure(null)}>
      <ErrorState error={revealFailure.reason} />
    </Dialog>}
    {activeDialog?.type === 'preview' && selected && <Preview key={selected.token} row={selected} owns={owns} canAct={canAct} close={close} />}
    {activeDialog?.type === 'remove' && selected && <ConfirmDialog key={selected.token} title={t('删除附件？', 'Delete Attachment?')}
      description={t('将从笔记库永久移除“' + selected.filename + '”。', 'This will permanently remove “' + selected.filename + '” from your library.')}
      destructive confirmLabel={t('删除附件', 'Delete Attachment')} onClose={close} onConfirm={() => remove(selected)} />}
  </section>;
}
