import { useEffect, useMemo, useState } from 'react';
import { flushSync } from 'react-dom';
import type { MapBindingRef, PairedPad, PadElementBinding } from '../../types/cross-links';
import { FilePlus2, SquarePen, Trash2 } from 'lucide-react';
import { ConfirmDialog } from '../common/Dialog';
import { NoteTextSymbol } from '../sidebar/ui';
import { isMac, modifierLabel } from '../common/models';
import { dispatchWorkspaceCommand, nodeFlowReturnIndex, useWorkspaceStore, withWorkspaceWriteBarrier } from '../../store';
import { NodeFlowReturnBanner, NoteTimestamp, NoteStatsStrip, PadLinkPicker, type PadPickerTarget } from './NoteChrome';
import { LockedNoteGate } from './LockedNoteGate';
import type { NoteUnlockActions } from './LockedNoteGate';
import { defaultConfig, selectView } from '../workspace/domain';
import NoteEditor from '../editor';
import { NoteEmbed } from './NoteEmbeds';
import { makeRichText } from '../editor/model';
import type { ExternalBlockKind, TaskCategoryReference } from '../editor/types';
import { createAttachment, resolveAttachment } from '../common/files';
import { ErrorState, LoadingState } from '../common/ResourceState';
import { useResource } from '../common/useResource';
import { useLanguage } from '../common/useLanguage';
import { formatForDisplay } from '../common/formulaDisplay';
import { message, record, text } from '../common/models';
import type { AppPreferences, NoteRecord } from '../common/models';
import { request } from '../../api';
import type { LibraryData } from '../sidebar/model';

type NoteLibrary = Pick<LibraryData, 'notes' | 'folders'>;

interface Props {
  mainScene?: boolean;
  library?: NoteLibrary;
  active?: boolean;
  note: NoteRecord | null; selectedId: string | null; scrollTargetId?: string; loading: boolean; revalidatingMask?: boolean; error: string | null;
  saveState: string; saveError: string | null; saveConflict: boolean; revision: number; preferences: AppPreferences;
  onChange: (document: unknown) => void; onRetry: () => void; onRetrySave: () => void;
  onDiscardDraft: () => void; onSaveDraftAsNew: () => void;
  onSelectTag: (tag: string) => void;
  unlock: NoteUnlockActions;
  onNew: () => void; onRestore: () => void; onOpen: (id: string, kind?: string, subId?: string) => void;
  onError: (message: string) => void; onChanged: () => void;
}
export function NotePane({ mainScene = false, library, active = true, note, selectedId, scrollTargetId, loading, revalidatingMask = false, error, saveState, saveError, saveConflict, revision, preferences, onChange, onRetry, onRetrySave, onDiscardDraft, onSaveDraftAsNew, onSelectTag, unlock, onNew, onRestore, onOpen, onError, onChanged }: Props) {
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
  // The main editor shares the tree's current projection, including synchronous redaction.
  const catalog = useResource<NoteLibrary>('catalog.snapshot', { projection: 'sidebar' }, revision, !library && readable, active);
  const invalidateCatalog = catalog.invalidate;
  useEffect(() => {
    if (library) return;
    const invalidate = () => flushSync(() => invalidateCatalog());
    window.addEventListener('aexus:note-visibility-invalidated', invalidate);
    window.addEventListener('aexus:store-replaced', invalidate);
    return () => {
      window.removeEventListener('aexus:note-visibility-invalidated', invalidate);
      window.removeEventListener('aexus:store-replaced', invalidate);
    };
  }, [library, invalidateCatalog]);
  const [picker, setPicker] = useState<PadPickerTarget | null>(null);
  useEffect(() => { setPicker(null); }, [selectedId, active, readable]);
  const mapLinks = useResource<MapBindingRef[]>('topology.bindingsByNote', { noteId: note?.id }, revision, readable && mainScene, active);
  const pair = useResource<PairedPad>('canvas.pair.getByNote', { noteId: note?.id }, revision, readable, active);
  const bindings = useResource<PadElementBinding[]>('canvas.elementBinding.list', { noteId: note?.id }, revision, readable, active);
  const categories = useResource<unknown[]>('task.category.list', {}, revision, true, active);
  const taskCategories = useMemo(() => (categories.data ?? []).map(record).filter((value) => !!text(value.id)).map((value): TaskCategoryReference => ({ id: text(value.id), name: text(value.name), icon: text(value.icon), colorHex: text(value.colorHex) })), [categories.data]);
  const source = library ?? catalog.data;
  const folders = useMemo(() => new Map(source?.folders.map(entry => [entry.id, entry.name])), [source?.folders]);
  const defaultFolderName = t('笔记', 'Notes');
  const { availableNotes, tags } = useMemo(() => {
    const availableNotes = [], tags = new Map<string, string>();
    for (const entry of source?.notes ?? []) {
      if (entry.isDeleted || entry.isLocked) continue;
      availableNotes.push({ id: entry.id, title: entry.title, folderName: folders.get(entry.folderId ?? '') || defaultFolderName });
      for (const tag of entry.tags) tags.set(tag.toLowerCase(), tag);
    }
    return { availableNotes, tags: [...tags.values()].sort((a, b) => a.localeCompare(b)) };
  }, [source?.notes, folders, defaultFolderName]);
  const previousTitle = previous?.id && ['notes', 'tags', 'smart-folders'].includes(previous.section) && previous.id !== selectedId
    ? formatForDisplay(text(availableNotes.find(entry => entry.id === previous.id)?.title).trim()) || t('上一篇笔记', 'Previous Note') : undefined;
  const returnBanner = origin && <NodeFlowReturnBanner origin={origin} previousTitle={previousTitle} onError={onError} />;
  if (!selectedId) {
    const mod = modifierLabel();
    return <div className="ax-note-empty-hero">
      <div className="ax-note-empty-badge" aria-hidden="true"><NoteTextSymbol className="ax-note-empty-symbol" size={34} /></div>
      <div><h2>{t('开始记录灵感', 'Capture Your Ideas')}</h2>
        <p>{t('在左侧选择一篇笔记，或新建空白笔记，支持富文本、数学公式、表格与双向链接。', 'Select a note on the left or create a blank one with rich text, math, tables, and bidirectional links.')}</p></div>
      <div className="ax-note-empty-actions">
        <button className="ax-button ax-primary" type="button" onClick={onNew}><SquarePen size={14} />{t('新建笔记', 'New Note')}</button>
        {mainScene && <button className="ax-button" type="button" onClick={() => void dispatchWorkspaceCommand('file.fromTemplate').catch(error => onError(message(error)))}>
          <FilePlus2 size={14} />{t('从模板新建', 'From Template')}
        </button>}
      </div>
      <div className="ax-note-empty-hints" aria-hidden="true">
        <span><kbd>{mod}N</kbd>{t('新建笔记', 'New Note')}</span>
        <span><kbd>{isMac() ? '⌘O' : 'Ctrl+O'}</kbd>{t('快速切换', 'Quick Open')}</span>
        <span><kbd>/</kbd>{t('插入块', 'Insert Block')}</span>
      </div>
    </div>;
  }
  if (error && (!note || note.id !== selectedId || !readable)) return <ErrorState error={error} onRetry={onRetry} />;
  if (!note || note.id !== selectedId) return loading ? <LoadingState /> : <section className="ax-note-pane" aria-busy="true" />;
  if (!readable) return <section className="ax-note-pane">{returnBanner}
    {active && <LockedNoteGate key={note.id} noteId={note.id} noteTitle={formatForDisplay(note.title)} {...unlock} />}
  </section>;
  const insertBlock = async (kind: ExternalBlockKind, options?: { preferredViewType?: string }) => {
    if (kind !== 'database') return null;
    const config = defaultConfig();
    const view = config.viewTabs.find(tab => tab.viewType === options?.preferredViewType) ?? config.viewTabs[0];
    const value = record(await request('workspace.database.create', { advancedConfig: selectView(config, view.id), title: t('无标题数据库', 'Untitled Database'), parentNoteId: note.id, defaultView: options?.preferredViewType ?? 'table', folderId: note.folderId }));
    if (!text(value.id)) throw new Error(t('未能创建数据库。', 'Database creation failed.'));
    onChanged();
    return { database: { id: crypto.randomUUID().toUpperCase(), databaseId: text(value.id), preferredViewType: options?.preferredViewType ?? 'table' } };
  };
  const resourceError = catalog.error || mapLinks.error || pair.error || bindings.error || categories.error;
  return <section className="ax-note-pane" data-focus-mode={focus ? 'true' : undefined} aria-label={revalidatingMask ? undefined : (note.title || t('笔记', 'Note'))} aria-busy={loading || revalidatingMask} aria-hidden={revalidatingMask || undefined} data-revalidating-mask={revalidatingMask ? 'true' : undefined} style={revalidatingMask ? { opacity: 0, pointerEvents: 'none' } : undefined}>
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
        await withWorkspaceWriteBarrier(async () => {
          await request('trash.purge', { id: note.id, kind: 'note', expectedUpdatedAt: note.updatedAt });
          useWorkspaceStore.getState().forgetEntity(note.id, 'notes');
          onChanged();
        });
      }}
    />}
    {resourceError && <ErrorState error={resourceError} onRetry={() => { catalog.reload(); mapLinks.reload(); pair.reload(); bindings.reload(); categories.reload(); }} />}
    {saveError && <div><ErrorState error={saveError} onRetry={saveConflict ? undefined : onRetrySave} /><div className="ax-draft-recovery">{!note.isLocked && <button type="button" className="ax-button" onClick={onSaveDraftAsNew}>{t('保存草稿为新笔记', 'Save Draft as a New Note')}</button>}<button type="button" className="ax-button" onClick={onDiscardDraft}>{t('重新载入已保存版本…', 'Reload Saved Version…')}</button></div></div>}
    <div className="ax-note-editor-scroll">
      {mainScene && <NoteTimestamp note={note} folder={folders.get(note.folderId)} zoomScale={preferences.zoomScale} onError={onError}
        bindings={mapLinks.data} pairedPad={pair.data} onOpen={onOpen} onChanged={onChanged}
        onPair={note.isDeleted || pair.loading || pair.error ? undefined : anchor => setPicker({ noteId: note.id, anchor })}
        onReplacePair={note.isDeleted || pair.loading || pair.error ? undefined : anchor => setPicker({ noteId: note.id, anchor, replacePair: true })} />}
      {picker?.noteId === note.id && active && !note.isDeleted && <PadLinkPicker
        key={`${note.id}:${picker.replacePair ? 'replace' : (picker.element?.elementKind ?? 'pair')}:${picker.element?.elementId ?? ''}`} target={picker} note={note}
        pairedPad={pair.data} onChanged={onChanged} onClose={() => setPicker(null)} onOpen={onOpen} />}
      <NoteEditor noteId={note.id} pairedPad={pair.data} elementBindings={bindings.data ?? undefined}
        onBindElement={(element, anchor) => setPicker({ noteId: note.id, element, anchor })}
        onUnbindElement={binding => {
          void withWorkspaceWriteBarrier(async () => {
            await request('canvas.elementBinding.delete', { id: binding.id });
            onChanged();
          }).catch(error => onError(message(error)));
        }}
        onOpenPadCell={binding => onOpen(binding.diagramId, 'drawio', binding.pageId + ':' + binding.cellId)}
        revision={revision} onOpenEntity={onOpen} onCatalogChange={onChanged} document={note.document} scrollTargetId={scrollTargetId} readOnly={note.isDeleted} fontSize={preferences.defaultFontSize} zoom={preferences.zoomScale} enableMarkdownShortcuts={preferences.enableMarkdownShortcuts} enableMathNotes={preferences.enableMathNotes} sortCheckedItemsToBottom={preferences.sortCheckedItemsToBottom} onChange={onChange} onOpenNote={(id, subId) => onOpen(id, 'notes', subId)} onError={onError} availableNotes={availableNotes} availableTags={tags} taskCategories={taskCategories} onCreateTaskCategory={async (name, icon, colorHex) => { const category = record(await request('task.category.create', { name, icon, colorHex })); const id = text(category.id); if (!id) throw new Error(t('任务分类响应缺少有效 ID。', 'The task category response has no valid ID.')); onChanged(); categories.reload(); return { id, name: text(category.name), icon: text(category.icon), colorHex: text(category.colorHex) }; }} onSelectTag={onSelectTag} onCreateNote={async (title) => { const value = record(await request('note.create', { title, document: { schemaVersion: 1, segments: [makeRichText(title, preferences.newNoteStartsWith)] }, folderId: note.folderId })); onChanged(); return text(value.id) || null; }} onCreateAttachment={(file) => createAttachment(note.id, file)} resolveAttachment={resolveAttachment} onOpenEmbed={(kind, id) => onOpen(id, kind === 'drawioDiagram' ? 'drawio' : 'database')} onRequestInsertBlock={insertBlock} renderEmbed={(context) => <NoteEmbed context={context} revision={revision} onOpen={onOpen} />} />
    </div>
    {mainScene && (preferences.showWordCountBar || focus || preferences.zoomScale !== 1) &&
      <NoteStatsStrip note={note} saveState={saveState} onSelectTag={onSelectTag} zoomScale={preferences.zoomScale} onError={onError} />}
  </section>;
}
