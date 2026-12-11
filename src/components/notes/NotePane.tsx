import { useEffect, useMemo, useState } from 'react';
import { flushSync } from 'react-dom';
import type { CSSProperties } from 'react';
import { Link2, LockKeyhole, Plus, SquarePen, Trash2 } from 'lucide-react';
import { ConfirmDialog } from '../common/Dialog';
import { PadFlowchartSymbol } from '../sidebar/ui';
import { isMac, modifierLabel } from '../common/models';
import { nodeFlowReturnIndex, useWorkspaceStore } from '../../store';
import { NodeFlowReturnBanner, NoteTimestamp, NoteStatsStrip } from './NoteChrome';
import { NoteSubpages } from './NoteSubpages';
import NoteEditor from '../editor';
import { NoteEmbed } from './NoteEmbeds';
import { makeRichText } from '../editor/model';
import type { ExternalBlockKind, TaskCategoryReference } from '../editor/types';
import { createAttachment, resolveAttachment } from '../common/files';
import { EmptyState, ErrorState, LoadingState } from '../common/ResourceState';
import { useResource } from '../common/useResource';
import { useLanguage } from '../common/useLanguage';
import { formatForDisplay } from '../common/formulaDisplay';
import { items, record, text } from '../common/models';
import type { AppPreferences, NoteRecord } from '../common/models';
import { request } from '../../api';
import type { NoteVisibilityInvalidation } from '../../api';

interface Props {
  mainScene?: boolean;
  note: NoteRecord | null; selectedId: string | null; scrollTargetId?: string; loading: boolean; revalidatingMask?: boolean; error: string | null;
  saveState: string; saveError: string | null; saveConflict: boolean; revision: number; preferences: AppPreferences;
  onChange: (document: unknown) => void; onRetry: () => void; onRetrySave: () => void;
  onDiscardDraft: () => void; onSaveDraftAsNew: () => void;
  onSelectTag: (tag: string) => void;
  nativeAuthLabel?: string; nativeUnlockBusy?: boolean; onNativeUnlock?: () => void;
  onNew: () => void; onUnlock: () => void; onRestore: () => void; onOpen: (id: string, kind?: string, subId?: string) => void;
  onError: (message: string) => void; onChanged: () => void;
}
export function NotePane({ mainScene = false, note, selectedId, scrollTargetId, loading, revalidatingMask = false, error, saveState, saveError, saveConflict, revision, preferences, onChange, onRetry, onRetrySave, onDiscardDraft, onSaveDraftAsNew, onSelectTag, nativeAuthLabel, nativeUnlockBusy, onNativeUnlock, onNew, onUnlock, onRestore, onOpen, onError, onChanged }: Props) {
  const t = useLanguage();
  const [confirmPermanentDelete, setConfirmPermanentDelete] = useState(false);
  useEffect(() => { setConfirmPermanentDelete(false); }, [selectedId]);
  const focus = useWorkspaceStore((state) => state.focusMode);
  const origin = useWorkspaceStore(state => mainScene ? state.navigationHistory[nodeFlowReturnIndex(state)]?.nodeFlowOrigin : undefined);
  const previous = useWorkspaceStore(state => {
    const previousIndex = state.historyIndex - 1;
    return mainScene && previousIndex > nodeFlowReturnIndex(state) ? state.navigationHistory[previousIndex] : undefined;
  });
  const readable = !!note && (!note.isLocked || note.isUnlocked);
  const catalog = useResource<unknown>('catalog.snapshot', {}, revision, readable);
  const invalidateCatalog = catalog.invalidate;
  useEffect(() => {
    const onInvalidate = (event: Event) => {
      const detail = (event as CustomEvent<NoteVisibilityInvalidation | undefined>).detail;
      const drop = detail?.noteIds ? new Set(detail.noteIds.map((key) => key.toLowerCase())) : null;
      flushSync(() => {
        invalidateCatalog((previous) => {
          if (!previous || typeof previous !== 'object') return null;
          const snapshot = record(previous);
          const rawNotes = items(snapshot.notes);
          const nextNotes = rawNotes.map((entry) => {
            const item = record(entry);
            const entryId = text(item.id).toLowerCase();
            const affected = drop ? drop.has(entryId) : true;
            return affected ? { ...item, isLocked: true, title: '', snippet: '' } : entry;
          });
          return { ...snapshot, notes: nextNotes };
        });
      });
    };
    const onStoreReplaced = () => { flushSync(() => invalidateCatalog()); };
    window.addEventListener('aexus:note-visibility-invalidated', onInvalidate);
    window.addEventListener('aexus:store-replaced', onStoreReplaced);
    return () => {
      window.removeEventListener('aexus:note-visibility-invalidated', onInvalidate);
      window.removeEventListener('aexus:store-replaced', onStoreReplaced);
    };
  }, [invalidateCatalog]);
  const connections = useResource<unknown[]>('canvas.binding.list', { noteId: note?.id }, revision, readable);
  const categories = useResource<unknown[]>('task.category.list', {}, revision, readable);
  const taskCategories = useMemo(() => (categories.data ?? []).map(record).filter((value) => !!text(value.id)).map((value): TaskCategoryReference => ({ id: text(value.id), name: text(value.name), icon: text(value.icon), colorHex: text(value.colorHex) })), [categories.data]);
  const source = useMemo(() => record(catalog.data), [catalog.data]);
  const folders = useMemo(() => new Map(items(source.folders).map(record).map(entry => [text(entry.id), text(entry.name)])), [source.folders]);
  const summaries = useMemo(() => items(source.notes).map(record), [source.notes]);
  const defaultFolderName = t('笔记', 'Notes');
  const availableNotes = useMemo(() => summaries.filter(entry => entry.isDeleted !== true && entry.isLocked !== true)
    .map(entry => ({ id: text(entry.id), title: text(entry.title), folderName: folders.get(text(entry.folderId)) || defaultFolderName })), [summaries, folders, defaultFolderName]);
  const tags = useMemo(() => items(source.tags).map((value) => typeof value === 'string' ? value : text(record(value).name)), [source.tags]);
  const previousTitle = previous?.id && ['notes', 'tags', 'smart-folders'].includes(previous.section) && previous.id !== selectedId
    ? formatForDisplay(text(summaries.find(entry => entry.id === previous.id)?.title).trim()) || t('上一篇笔记', 'Previous Note') : undefined;
  const returnBanner = origin && <NodeFlowReturnBanner origin={origin} previousTitle={previousTitle} onError={onError} />;
  if (!selectedId) {
    const mod = modifierLabel();
    return <div className="ax-note-empty-hero">
      <div className="ax-note-empty-badge" aria-hidden="true"><SquarePen size={30} strokeWidth={1.6} /></div>
      <h2>{t('开始记录灵感', 'Capture Your Ideas')}</h2>
      <p>{t('从左侧选择一篇笔记，或新建空白笔记开始写作。', 'Select a note from the sidebar, or create a new note to start writing.')}</p>
      <div className="ax-note-empty-actions">
        <button className="ax-button ax-primary" type="button" onClick={onNew}><Plus size={14} />{t('新建笔记', 'New Note')}</button>
      </div>
      <div className="ax-note-empty-hints" aria-hidden="true">
        <span><kbd>{mod}N</kbd>{t('新建笔记', 'New Note')}</span>
        <span><kbd>{isMac() ? '⌘O' : 'Ctrl+O'}</kbd>{t('快速跳转', 'Quick Open')}</span>
        <span><kbd>/</kbd>{t('插入内容', 'Insert Block')}</span>
      </div>
    </div>;
  }
  if (error && (!note || note.id !== selectedId || !readable)) return <ErrorState error={error} onRetry={onRetry} />;
  if (!note || note.id !== selectedId) return loading ? <LoadingState /> : <section className="ax-note-pane" aria-busy="true" />;
  if (!readable) return <section className="ax-note-pane">{returnBanner}<EmptyState title={t('这篇笔记已锁定', 'This Note Is Locked')} description={t('输入主密码以查看和编辑笔记。', 'Enter your master password to view and edit this note.')} icon={<LockKeyhole size={42} strokeWidth={1.25} />}><div className="ax-unlock-actions">{onNativeUnlock && nativeAuthLabel && <button className="ax-button ax-primary" type="button" disabled={nativeUnlockBusy} onClick={onNativeUnlock}>{nativeUnlockBusy ? t('正在验证…', 'Authenticating…') : t('使用 ', 'Use ')+nativeAuthLabel}</button>}<button className="ax-button" type="button" disabled={nativeUnlockBusy} onClick={onUnlock}>{t('使用密码解锁', 'Unlock with Password')}</button></div></EmptyState></section>;
  const insertBlock = async (kind: ExternalBlockKind, options?: { preferredViewType?: string }) => {
    if (kind === 'attachment' || kind === 'audio') return null;
    if (kind === 'database') {
      const value = record(await request('workspace.database.create', { title: t('无标题数据库', 'Untitled Database'), defaultView: options?.preferredViewType ?? 'list', folderId: note.folderId }));
      onChanged();
      return { database: { id: crypto.randomUUID().toUpperCase(), databaseId: text(value.id), preferredViewType: options?.preferredViewType ?? 'list' } };
    }
    const value = record(await request('canvas.create', { autoBindNewNodes: false, syncEdgesToNoteLinks: false, title: note.title || t('无标题画板', 'Untitled Pad'), folderId: note.folderId }));
    onChanged();
    return { drawioDiagram: { id: crypto.randomUUID().toUpperCase(), diagramId: text(value.id) } };
  };
  return <section className="ax-note-pane" aria-label={revalidatingMask ? undefined : (note.title || t('笔记', 'Note'))} aria-busy={loading || revalidatingMask} aria-hidden={revalidatingMask || undefined} data-revalidating-mask={revalidatingMask ? 'true' : undefined} style={revalidatingMask ? { opacity: 0, pointerEvents: 'none' } : undefined}>
    {returnBanner}
    {error && <ErrorState error={error} onRetry={onRetry} />}
    {note.isDeleted && (() => {
      const deletedAt = typeof (note as unknown as Record<string, unknown>).deletedAt === 'number'
        ? (note as unknown as Record<string, unknown>).deletedAt as number : null;
      const elapsed = deletedAt ? Math.floor((Date.now() / 1000 - deletedAt) / 86400) : 0;
      const remaining = Math.max(0, 30 - elapsed);
      return <div className="ax-trash-banner">
        <span className="ax-trash-banner-text"><Trash2 size={15} aria-hidden="true" />{t(`此笔记位于最近删除中，将在 ${remaining} 天后永久删除。`, `This note is in Recently Deleted and will be permanently removed in ${remaining} days.`)}</span>
        <div className="ax-trash-banner-actions">
          <button type="button" className="ax-button ax-danger" onClick={() => setConfirmPermanentDelete(true)}>{t('永久删除', 'Delete Permanently')}</button>
          <button type="button" className="ax-button ax-primary" onClick={onRestore}>{t('恢复', 'Restore')}</button>
        </div>
      </div>;
    })()}
    {confirmPermanentDelete && note.isDeleted && <ConfirmDialog
      title={t('永久删除笔记？', 'Delete Note Permanently?')}
      description={t('此操作无法撤销，笔记内容将被永久移除。', 'This action cannot be undone. The note will be permanently removed.')}
      confirmLabel={t('永久删除', 'Delete Permanently')}
      destructive
      onClose={() => setConfirmPermanentDelete(false)}
      onConfirm={async () => {
        await request('trash.purge', { id: note.id, kind: 'note', expectedUpdatedAt: note.updatedAt });
        useWorkspaceStore.getState().forgetEntity(note.id, 'notes');
        onChanged();
      }}
    />}
    {mainScene && <NoteTimestamp note={note} folder={folders.get(note.folderId)} zoomScale={preferences.zoomScale} onError={onError} />}
    {(catalog.error || connections.error || categories.error) && <ErrorState error={catalog.error || connections.error || categories.error || ''} onRetry={() => { catalog.reload(); connections.reload(); categories.reload(); }} />}
    {connections.data && connections.data.length > 0 && <div className="ax-note-connections">
      <Link2 size={12} className="ax-note-connections-icon" aria-hidden="true" />
      {connections.data.map((raw) => {
        const item = record(raw);
        const diagramTitle = text(item.diagramTitle);
        const pageName = text(item.pageName);
        const label = diagramTitle ? (pageName ? `${diagramTitle} · ${pageName}` : diagramTitle) : (text(item.cellLabel) || t('关联画板', 'Linked Pad'));
        const accent = text(item.diagramAccentHex) || 'var(--ax-accent, #e5a900)';
        return <button key={text(item.diagramId) + text(item.cellId)} type="button" style={{ '--conn-accent': accent } as CSSProperties}
          onClick={() => onOpen(text(item.diagramId), 'drawio', text(item.pageId) ? text(item.pageId) + ':' + text(item.cellId) : text(item.cellId) || undefined)}>
          <PadFlowchartSymbol size={11.5} strokeWidth={1.4} /><span>{label}</span>
        </button>;
      })}
    </div>}
    {mainScene && <NoteSubpages noteId={note.id} revision={revision} readOnly={note.isDeleted} zoomScale={preferences.zoomScale} onOpen={onOpen} onChanged={onChanged} onError={onError} />}
    {saveError && <div><ErrorState error={saveError} onRetry={saveConflict ? undefined : onRetrySave} /><div className="ax-draft-recovery">{!note.isLocked && <button type="button" className="ax-button" onClick={onSaveDraftAsNew}>{t('保存草稿为新笔记', 'Save Draft as a New Note')}</button>}<button type="button" className="ax-button" onClick={onDiscardDraft}>{t('重新载入已保存版本…', 'Reload Saved Version…')}</button></div></div>}
    <div className="ax-note-editor-scroll"><NoteEditor noteId={note.id} document={note.document} scrollTargetId={scrollTargetId} readOnly={note.isDeleted} fontSize={preferences.defaultFontSize} zoom={preferences.zoomScale} enableMarkdownShortcuts={preferences.enableMarkdownShortcuts} enableMathNotes={preferences.enableMathNotes} sortCheckedItemsToBottom={preferences.sortCheckedItemsToBottom} onChange={onChange} onOpenNote={(id, subId) => onOpen(id, 'notes', subId)} onError={onError} availableNotes={availableNotes} availableTags={tags} taskCategories={taskCategories} onCreateTaskCategory={async (name, icon, colorHex) => { const category = record(await request('task.category.create', { name, icon, colorHex })); const id = text(category.id); if (!id) throw new Error(t('任务分类响应缺少有效 ID。', 'The task category response has no valid ID.')); onChanged(); categories.reload(); return { id, name: text(category.name), icon: text(category.icon), colorHex: text(category.colorHex) }; }} onSelectTag={onSelectTag} onCreateNote={async (title) => { const value = record(await request('note.create', { title, document: { schemaVersion: 1, segments: [makeRichText(title, preferences.newNoteStartsWith)] }, folderId: note.folderId })); onChanged(); return text(value.id) || null; }} onCreateAttachment={(file) => createAttachment(note.id, file)} resolveAttachment={resolveAttachment} onOpenEmbed={(kind, id) => onOpen(id, kind === 'drawioDiagram' ? 'drawio' : 'database')} onRequestInsertBlock={insertBlock} renderEmbed={(context) => <NoteEmbed context={context} revision={revision} onOpen={onOpen} />} /></div>
    {mainScene && (preferences.showWordCountBar || focus || preferences.zoomScale !== 1) &&
      <NoteStatsStrip note={note} revision={revision} saveState={saveState} onSelectTag={onSelectTag} zoomScale={preferences.zoomScale} onError={onError} />}
  </section>;
}
