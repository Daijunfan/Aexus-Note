import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { flushSync } from 'react-dom';
import { CircleCheck, CircleEllipsis, File, FileImage, LockKeyhole, Trash2, Undo2, X } from 'lucide-react';
import { request } from '../../api';
import { ConfirmDialog } from '../common/Dialog';
import { EmptyState, ErrorState, LoadingState } from '../common/ResourceState';
import { useResource } from '../common/useResource';
import { useLanguage } from '../common/useLanguage';
import { dateLabel, message } from '../common/models';
import { Dropdown } from '../common/Dropdown';
import { formatForDisplay } from '../common/formulaDisplay';
import './trash-view.css';

type Kind = 'notes' | 'notion';
interface Ref { id: string; kind: Kind }
interface TreeItem extends Ref { title: string }
interface DeletedEntry extends TreeItem {
  icon: string; updatedAt: number; folderId: string;
  isLocked?: boolean;
  originalParent?: Ref | null; parent?: Ref | null;
}
interface Props {
  revision: number; kind?: Kind | null;
  onChanged: () => void; onOpen: (id: string, kind: string) => void; onBeforeMutation: () => Promise<void>;
}
type Deletion = { row: DeletedEntry } | { scope: Kind | null; versions: Record<string, number> };

function key(row: Ref) { return `${row.kind}:${row.id}`; }
function inScope(entries: DeletedEntry[], kind: Kind | null) {
  return kind ? entries.filter((entry) => entry.kind === kind) : entries;
}

// A 30-day expiry or a restore in another window can invalidate a dialog even
// when the count stays the same. Compare identities and versions, not order.
function stillDeleted(selection: Deletion, entries: DeletedEntry[]): boolean {
  if ('row' in selection) {
    const { row } = selection;
    return entries.some((item) => key(item) === key(row) && item.updatedAt === row.updatedAt);
  }
  const current = inScope(entries, selection.scope);
  return current.length === Object.keys(selection.versions).length
    && current.every((item) => selection.versions[key(item)] === item.updatedAt);
}

function TrashSymbol({ entry }: { entry: DeletedEntry }) {
  if (entry.isLocked) return <LockKeyhole size={15} />;
  if (entry.kind === 'notion') {
    if (entry.icon && !entry.icon.includes('.') && !entry.icon.includes(':') && /[^\x00-\x7F]/.test(entry.icon)) return <>{entry.icon}</>;
    return entry.icon === 'doc.richtext' ? <FileImage size={15} /> : <File size={15} />;
  }
  return <svg width="15" height="15" viewBox="0 0 15 15" fill="none" stroke="currentColor" strokeLinecap="round">
    <rect x="1.25" y="1.75" width="12.5" height="11.5" rx="1.5" strokeWidth="1.25" />
    <path fill="currentColor" d="M2 2.3h11v2H2z" />
    <path d="M3.7 6.6h7.6M3.7 8.6h7.6M3.7 10.6h4" strokeWidth="1" />
  </svg>;
}

export function TrashView(props: Props) {
  const [session, setSession] = useState(0);
  useLayoutEffect(() => {
    const replace = () => flushSync(() => setSession(value => value + 1));
    window.addEventListener('aexus:store-replaced', replace);
    window.addEventListener('aexus:note-visibility-invalidated', replace);
    return () => {
      window.removeEventListener('aexus:store-replaced', replace);
      window.removeEventListener('aexus:note-visibility-invalidated', replace);
    };
  }, []);
  return <TrashSession key={session} {...props} />;
}

function TrashSession({ revision, kind = null, onChanged, onOpen, onBeforeMutation }: Props) {
  const t = useLanguage();
  const { data, loading, error: loadError, reload } = useResource<DeletedEntry[]>('trash.list', {}, revision);
  const [confirm, setConfirm] = useState<Deletion | null>(null);
  const [error, setError] = useState('');
  const [restored, setRestored] = useState<DeletedEntry | null>(null);
  const [busy, setBusy] = useState(false);
  const rows = useMemo(() => inScope(data ?? [], kind), [data, kind]);
  const mounted = useRef(true);
  useLayoutEffect(() => { mounted.current = true; return () => { mounted.current = false; }; }, []);
  const folders = useResource<{ id: string; name: string }[]>('folder.list', {}, revision, rows.length > 0);
  const active = useResource<TreeItem[]>('tree.list', {}, revision, rows.some(row => row.originalParent || row.parent));
  const folderNames = useMemo(() => new Map(folders.data?.map(folder => [folder.id, folder.name] as const)), [folders.data]);
  const titles = useMemo(() => {
    const index = new Map<string, string>();
    for (const row of active.data ?? []) index.set(key(row), row.title);
    for (const row of data ?? []) index.set(key(row), row.title);
    return index;
  }, [active.data, data]);
  const unavailable = busy || loading || !!loadError;
  const stale = t('最近删除中的项目已更改，请重新选择。', 'Recently Deleted has changed. Select the items again.');
  useEffect(() => {
    if (!restored) return;
    const timer = window.setTimeout(() => setRestored(null), 6000);
    return () => window.clearTimeout(timer);
  }, [restored]);
  useEffect(() => {
    if (confirm && !busy && !loading && (loadError || !data || !stillDeleted(confirm, data))) {
      setConfirm(null);
      if (!loadError) setError(stale);
    }
  }, [confirm, busy, loading, loadError, data, stale]);

  const restore = async (row: DeletedEntry) => {
    setBusy(true); setError('');
    try {
      await onBeforeMutation();
      if (!mounted.current) return;
      await request('trash.restore', { id: row.id, kind: row.kind, expectedUpdatedAt: row.updatedAt });
      if (mounted.current) setRestored(row);
    } catch (failure) { if (mounted.current) setError(message(failure)); }
    finally { if (mounted.current) { setBusy(false); onChanged(); } }
  };
  const purge = async () => {
    if (!confirm) return;
    setBusy(true); setError('');
    try {
      await onBeforeMutation();
      if (!mounted.current) return;
      // The write barrier may have waited behind another window's mutation.
      const latest = await request<DeletedEntry[]>('trash.list');
      if (!mounted.current) return;
      if (!stillDeleted(confirm, latest)) {
        setError(stale);
        return;
      }
      if ('row' in confirm) {
        const { id, kind: rowKind, updatedAt } = confirm.row;
        await request('trash.purge', { id, kind: rowKind, expectedUpdatedAt: updatedAt });
      } else {
        await request('trash.empty', { kind: confirm.scope ?? undefined, expectedUpdatedAts: confirm.versions });
      }
      if (mounted.current) setRestored(null);
    } finally { if (mounted.current) { setBusy(false); onChanged(); } }
  };

  const title = kind === 'notes' ? t('已删除的笔记', 'Deleted Notes') : kind === 'notion'
    ? t('已删除的页面', 'Deleted Pages') : t('最近删除', 'Recently Deleted');
  const displayTitle = (row: TreeItem) => {
    const raw = formatForDisplay(row.title);
    if (row.kind === 'notes' && (!raw || raw === 'New Note')) return t('无标题笔记', 'New Note');
    return raw || t('未命名', 'Untitled');
  };
  const originalLocation = (row: DeletedEntry) => {
    const parent = row.originalParent ?? row.parent;
    if (parent) {
      const name = titles.get(key(parent));
      if (name !== undefined) return formatForDisplay(name) || t('未命名', 'Untitled');
    }
    const folderName = folderNames.get(row.folderId);
    return folderName ? formatForDisplay(folderName) : undefined;
  };
  const single = confirm && 'row' in confirm ? confirm.row : null;
  const scope = confirm && 'scope' in confirm ? confirm.scope : null;
  return <section className="ax-utility-workspace ax-trash-workspace" aria-busy={loading || busy}>
    <header className="ax-utility-header">
      <div className="ax-trash-caption"><h1>{title}</h1>
      <span aria-live="polite">{data && !loadError ? t(`${rows.length} 项`, `${rows.length} ${rows.length === 1 ? 'item' : 'items'}`) : '—'}</span></div>
      <div className="ax-header-spacer" />
      <button type="button" className="ax-trash-empty" disabled={rows.length === 0 || unavailable}
        onClick={() => setConfirm({ scope: kind, versions: Object.fromEntries(rows.map((row) => [key(row), row.updatedAt])) })}>
        <Trash2 size={13} strokeWidth={2.3} aria-hidden="true" />{kind === 'notes' ? t('清空笔记…', 'Empty Notes…') : kind === 'notion'
          ? t('清空页面…', 'Empty Pages…') : t('清倒废纸篓…', 'Empty Trash…')}
      </button>
    </header>
    {restored && <div className="ax-restored-notice" role="status">
      <CircleCheck size={14} aria-hidden="true" />
      <span>{t(`已恢复“${displayTitle(restored)}”`, `Restored "${displayTitle(restored)}"`)}</span>
      <button type="button" onClick={() => onOpen(restored.id, restored.kind)}>
        {restored.kind === 'notes' ? t('打开笔记', 'Open Note') : t('打开页面', 'Open Page')}
      </button>
      <button type="button" className="ax-restored-dismiss" aria-label={t('关闭提示', 'Dismiss')} onClick={() => setRestored(null)}>
        <X size={13} aria-hidden="true" />
      </button>
    </div>}
    {error && <ErrorState error={error} />}
    {loadError ? <ErrorState error={loadError} onRetry={reload} /> : loading && !data ? <LoadingState /> : rows.length === 0
      ? <EmptyState title={kind === 'notes' ? t('没有已删除的笔记', 'No Recently Deleted Notes') : kind === 'notion' ? t('没有已删除的页面', 'No Recently Deleted Pages') : t('最近删除为空', 'No Recently Deleted Items')} icon={<Trash2 size={38} strokeWidth={1.2} />} />
      : <div className="ax-trash-scroll">
        {(['notes', 'notion'] as const).map((group) => {
          const entries = inScope(rows, group);
          if (entries.length === 0) return null;
          return <section key={group} className="ax-trash-group">
            <h2>{group === 'notes' ? t('笔记', 'Notes') : t('页面', 'Pages')}
              {group === 'notes' && <span>{t('保留 30 天', 'Kept for 30 days')}</span>}
            </h2>
            {entries.map((row) => {
              const name = displayTitle(row);
              const location = originalLocation(row);
              const timestamp = dateLabel(row.updatedAt, true);
              const restoreLabel = t('恢复 ', 'Restore ') + name;
              return <article key={key(row)} className="ax-trash-row">
                <span className="ax-trash-symbol" aria-hidden="true"><TrashSymbol entry={row} /></span>
                <div title={[name, location, timestamp].filter(Boolean).join('\n')}>
                  <strong>{name}</strong>
                  {(location || timestamp) && <small>{[location, timestamp].filter(Boolean).join(' · ')}</small>}
                </div>
                <button type="button" className="ax-trash-restore" disabled={unavailable} onClick={() => void restore(row)}
                  aria-label={restoreLabel} title={restoreLabel}>
                  <Undo2 size={15} aria-hidden="true" />{t('恢复', 'Restore')}
                </button>
                <Dropdown className="ax-trash-actions" align="end" minWidth={168} maxWidth={210} disabled={unavailable}
                  label={(row.kind === 'notes' ? t('笔记操作：', 'Note Actions: ') : t('页面操作：', 'Page Actions: ')) + name} trigger={<CircleEllipsis size={15} strokeWidth={1.75} aria-hidden="true" />}
                  items={[{ id: 'purge', label: t('永久删除…', 'Delete Permanently…'), danger: true,
                    icon: <Trash2 size={14} aria-hidden="true" />, onSelect: () => setConfirm({ row }) }]} />
              </article>;
            })}
          </section>;
        })}
      </div>}
    {confirm && <ConfirmDialog
      title={single
        ? (single.kind === 'notes' ? t('永久删除笔记？', 'Delete Note Permanently?') : t('永久删除页面？', 'Delete Page Permanently?'))
        : scope === 'notes' ? t('清空已删除的笔记？', 'Empty Deleted Notes?')
        : scope === 'notion' ? t('清空已删除的页面？', 'Empty Deleted Pages?') : t('清空最近删除？', 'Empty Recently Deleted?')}
      description={single ? t(`将永久删除“${displayTitle(single)}”。`, `"${displayTitle(single)}" will be permanently deleted.`)
        : scope === 'notes' ? t('将永久删除最近删除中的所有笔记，此操作无法撤销。', 'All deleted Notes in Recently Deleted will be permanently removed.')
        : scope === 'notion' ? t('将永久删除最近删除中的所有页面，此操作无法撤销。', 'All deleted Pages in Recently Deleted will be permanently removed.')
        : t('将永久删除最近删除中的所有笔记和页面，此操作无法撤销。', 'All deleted Notes and Pages in Recently Deleted will be permanently removed.')}
      confirmLabel={t('永久删除', 'Delete Permanently')} destructive onClose={() => setConfirm(null)} onConfirm={purge} />}
  </section>;
}
