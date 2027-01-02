import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { flushSync } from 'react-dom';
import type { NoteVisibilityInvalidation } from '../../api/visibility-events';
import type { ReactNode } from 'react';
import { ExternalLink, FileText, LockKeyhole, RefreshCw, X } from 'lucide-react';
import NoteEditor from '../editor';
import type { TaskCategoryReference } from '../editor/types';
import { useResource } from '../common/useResource';
import { formatForDisplay } from '../common/formulaDisplay';
import { preferences as readPreferences } from '../common/models';
import type { NoteActionTarget } from '../common/models';
import { useNoteActionTarget } from '../common/useNoteActionTarget';
import { makeRichText } from '../editor/model';
import { PadEmbed } from './PadEmbed';
import { PadNoteUnlockForm } from './PadNoteUnlockForm';
import { DatabaseEmbed } from '../workspace';
import { defaultConfig, selectView } from '../workspace/domain';
import { useWorkspaceStore } from '../../store';
import { assertPadStore, padRequest as request, padStoreVersion, trackPadTask } from './padStore';
import { registerWorkspaceFlush, withWorkspaceWriteBarrier } from '../../store/transitions';
import { padApi } from './padApi';
import { PadWriteQueue } from './padPersistence';
import { padVersion } from './padVersion';
import { isPadConflict } from './padErrors';
import { errorMessage, isPrivateNote, record, stringValue } from './types';
import type { PadNoteSummary, Translate } from './types';
import type { OpenEntity, PadElement, PadElementBinding, PairedPad } from '../../types/cross-links';

function taskCategory(value: unknown): TaskCategoryReference | null {
  const category = record(value);
  const id = stringValue(category.id);
  if (!id) return null;
  return { id, name: stringValue(category.name), icon: stringValue(category.icon), colorHex: stringValue(category.colorHex) };
}

interface Props {
  noteId: string;
  detached: boolean;
  revision: number;
  summary?: PadNoteSummary;
  t: Translate;
  availableNotes: PadNoteSummary[];
  onClose: () => void;
  onOpenNote: (id: string) => void;
  onOpenNoteInNotes?: (id: string) => void;
  onSelectTag?: (tag: string) => void;
  onSaved: () => void;
  onError: (reason: unknown) => void;
  onSelectNote: (id: string, detached: boolean) => void;
  inlineVisible?: boolean;
  active?: boolean;
  onActionNoteChange?: (note: NoteActionTarget | null) => void;
  renderFloating?: (body: ReactNode, title: string) => ReactNode;
  pairedPad?: PairedPad | null;
  elementBindings?: readonly PadElementBinding[];
  onBindElement?: (element: PadElement, anchor: DOMRect) => void;
  onUnbindElement?: (binding: PadElementBinding) => void;
  onOpenPadCell?: (binding: PadElementBinding) => void;
  onOpenEntity?: OpenEntity;
  scrollTargetId?: string;
}

interface RetainedDraft {
  document: unknown;
  updatedAt?: number;
}

interface SessionProps extends Props {
  retained: { current: RetainedDraft | null };
  resetSession: () => void;
  sessionFlush: { current: (() => void | Promise<void>) | null };
}

/** A visibility change retires both editors and their queue. Only the unsaved
 * document and its original CAS version survive in this owner's memory. */
export function PadNotePane(props: Props) {
  return <PadNoteOwner key={String(props.detached) + ':' + props.noteId} {...props}/>;
}

function PadNoteOwner(props: Props) {
  const retained = useRef<RetainedDraft | null>(null);
  const [generation, setGeneration] = useState(0);
  const resetSession = useCallback(() => flushSync(() => setGeneration((value) => value + 1)), []);
  const sessionFlush = useRef<(() => void | Promise<void>) | null>(null);
  const translate = useRef(props.t); translate.current = props.t;
  // Keep this registration across revocations. An already pending navigation
  // must still notice a draft retained while its previous read was in flight.
  useLayoutEffect(() => registerWorkspaceFlush(() => {
    const verify = () => {
      if (retained.current) throw new Error(translate.current(
        '请先解锁并恢复保留的草稿，或将它另存为副本。',
        'Unlock the note and recover the retained draft or save a copy first.',
      ));
    };
    const pending = sessionFlush.current?.();
    if (pending) return pending.then(verify);
    verify();
  }), []);
  return <PadNoteSession key={generation} {...props} retained={retained} resetSession={resetSession} sessionFlush={sessionFlush}/>;
}

function PadNoteSession({ noteId, detached, revision, summary, t, availableNotes, onClose, onOpenNote, onOpenNoteInNotes = onOpenNote, onSelectTag, onSaved, onError, onSelectNote, inlineVisible = true, active = true, onActionNoteChange, renderFloating, pairedPad, elementBindings, onBindElement, onUnbindElement, onOpenPadCell, onOpenEntity, scrollTargetId, retained, resetSession, sessionFlush }: SessionProps) {
  const storeVersion = useRef(padStoreVersion()).current;
  const settings = useResource<unknown>('settings.get', {}, revision, active, active);
  const preferences = readPreferences(settings.data);
  const [note, setNote] = useState<PadNoteSummary | null>(null);
  const [checkedRevision, setCheckedRevision] = useState(-1);
  const [error, setError] = useState('');
  const [conflict, setConflict] = useState(false);
  const [saving, setSaving] = useState(false);
  const draft = useRef<unknown>(undefined);
  const dirty = useRef(false);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const alive = useRef(true);
  const accessEpoch = useRef(0);
  const retired = useRef(false);
  const readSequence = useRef(0);
  const epoch = accessEpoch.current;
  const current = useCallback(() => alive.current && !retired.current && epoch === accessEpoch.current
    && storeVersion === padStoreVersion(), [epoch, storeVersion]);
  const reportError = useCallback((reason: unknown) => {
    if (!current()) return;
    setError(errorMessage(reason)); setConflict(isPadConflict(reason));
  }, [current]);
  const acknowledged = useRef<{ updatedAt?: number } | null>(null);
  const pendingSave = useRef(false);
  const unconfirmed = useRef(false);
  const flushFlight = useRef<Promise<void> | null>(null);
  const savedCallback = useRef(onSaved);
  const errorCallback = useRef(onError);
  savedCallback.current = onSaved; errorCallback.current = onError;
  const [writes] = useState(() => new PadWriteQueue((pending, reason) => {
    if (pending) pendingSave.current = true;
    else if (!flushFlight.current) pendingSave.current = false;
    if (!alive.current || retired.current) return;
    setSaving(pending);
    if (reason) reportError(reason);
  }));
  const getNote = useCallback(async () => {
    assertPadStore(storeVersion);
    const value = detached ? await padApi.detachedNote(noteId) : await padApi.note(noteId);
    if (value.id.toUpperCase() !== noteId.toUpperCase()) throw new Error(t('载入期间笔记已变更。', 'The note changed while loading.'));
    return value;
  }, [detached, noteId, storeVersion, t]);

  const retire = useCallback((replaceStore: boolean) => {
    if (retired.current) return;
    retired.current = true; alive.current = false;
    accessEpoch.current += 1; readSequence.current += 1;
    if (timer.current) { clearTimeout(timer.current); timer.current = null; }
    if (replaceStore) retained.current = null;
    else if ((dirty.current || unconfirmed.current) && draft.current != null) {
      retained.current = { document: draft.current, updatedAt: acknowledged.current?.updatedAt };
    }
    acknowledged.current = null; draft.current = undefined;
    dirty.current = false; unconfirmed.current = false; pendingSave.current = false; flushFlight.current = null;
    writes.invalidate(new Error(t('上一个笔记会话已结束。', 'The previous note session has ended.')));
    if (!replaceStore) resetSession();
    else { setNote(null); setError(''); setConflict(false); setCheckedRevision(-1); }
  }, [resetSession, retained, t, writes]);

  const flush = useCallback((): void | Promise<void> => {
    if (retired.current || storeVersion !== padStoreVersion()) return;
    if (retained.current) return;
    if (timer.current) { clearTimeout(timer.current); timer.current = null; }
    if (flushFlight.current) return flushFlight.current;
    if (!writes.hasPending && (!dirty.current || draft.current === undefined)) return;
    const operation = (async () => {
      await writes.wait();
      while (!retired.current && storeVersion === padStoreVersion() && dirty.current && draft.current !== undefined) {
        pendingSave.current = true;
        const writeEpoch = accessEpoch.current;
        if (!dirty.current || draft.current === undefined) continue;
        const document = draft.current;
        dirty.current = false; unconfirmed.current = true;
        try {
          await writes.enqueue(async () => {
            if (writeEpoch !== accessEpoch.current || storeVersion !== padStoreVersion()) return;
            const expectedUpdatedAt = padVersion(acknowledged.current);
            const saved = detached ? await padApi.updateDetachedNote(noteId, { document }, expectedUpdatedAt) : await request<PadNoteSummary>('note.update', { id: noteId, document, expectedUpdatedAt });
            if (writeEpoch !== accessEpoch.current || storeVersion !== padStoreVersion()) return;
            unconfirmed.current = false;
            acknowledged.current = { updatedAt: saved.updatedAt };
            // Keep the editor's own document identity. A serialized echo can
            // otherwise replace newer, still-buffered keystrokes in the editor.
            if (draft.current === document) {
              dirty.current = false;
              if (alive.current) setNote(isPrivateNote(saved) || saved.document == null ? saved : { ...saved, document });
            }
            if (!('__TAURI_INTERNALS__' in window)) savedCallback.current();
          });
        } catch (reason) {
          if (writeEpoch === accessEpoch.current && storeVersion === padStoreVersion()) {
            dirty.current = true;
            const msg = reason instanceof Error ? reason.message : String(reason ?? '');
            if (/\blocked\b|unlock this note|已锁定|请先解锁/i.test(msg)) retire(false);
          }
          throw reason;
        }
      }
    })();
    const flight: Promise<void> = operation.finally(() => {
      if (flushFlight.current === flight) { flushFlight.current = null; pendingSave.current = false; }
    });
    flushFlight.current = flight;
    return flight;
  }, [detached, noteId, retained, retire, storeVersion, writes]);

  useLayoutEffect(() => {
    alive.current = true;
    sessionFlush.current = flush;
    const replace = () => retire(true);
    const invalidate = (event: Event) => {
      if (detached || retired.current) return;
      const ids = (event as CustomEvent<NoteVisibilityInvalidation>).detail?.noteIds;
      if (ids?.length && !ids.some((id) => id.toUpperCase() === noteId.toUpperCase())) return;
      retire(false);
    };
    window.addEventListener('aexus:store-replaced', replace);
    window.addEventListener('aexus:note-visibility-invalidated', invalidate);
    return () => {
      window.removeEventListener('aexus:store-replaced', replace);
      window.removeEventListener('aexus:note-visibility-invalidated', invalidate);
      if (sessionFlush.current === flush) sessionFlush.current = null;
      if (!retired.current && storeVersion === padStoreVersion() && !retained.current) {
        void Promise.resolve(flush()).catch((reason: unknown) => { if (!retired.current) errorCallback.current(reason); });
      }
      alive.current = false;
    };
  }, [detached, flush, noteId, retained, retire, sessionFlush, storeVersion]);

  const acceptRead = useCallback((value: PadNoteSummary) => {
    if (!current()) return;
    if (isPrivateNote(value) || value.document == null) {
      if (acknowledged.current || draft.current != null || pendingSave.current) {
        retire(false);
        return;
      }
      setNote(value);
    } else if (!dirty.current && !pendingSave.current) {
      // Ignore an old read or the same revision echoed by a catalog refresh.
      if (typeof value.updatedAt === 'number' && typeof acknowledged.current?.updatedAt === 'number'
        && value.updatedAt <= acknowledged.current.updatedAt) {
        setCheckedRevision(revision);
        return;
      }
      acknowledged.current = { updatedAt: value.updatedAt }; draft.current = value.document; setNote(value);
    } else {
      setNote({ ...value, document: draft.current });
    }
    setCheckedRevision(revision);
    if (!dirty.current && !pendingSave.current) { setError(''); setConflict(false); }
  }, [current, retire, revision]);

  useEffect(() => {
    if (!active) return;
    const sequence = ++readSequence.current;
    void getNote().then((value) => {
      if (sequence === readSequence.current) acceptRead(value);
    }).catch((reason: unknown) => {
      if (sequence === readSequence.current && current()) { setCheckedRevision(-1); reportError(reason); }
    });
    return () => { readSequence.current += 1; };
  }, [active, acceptRead, current, getNote, reportError]);

  const privateNote = note ? isPrivateNote(note) || note.document == null : false;
  const summaryPrivate = summary?.isDeleted === true || (summary?.isRedacted === true && !note?.isUnlocked);
  const readable = note && !privateNote && note.document != null;
  // A same-owner refresh can follow our own partial transcript save. Preserve
  // the live editor until the read reports a change in access or fails. Explicit
  // revocation and store replacement still retire it synchronously above.
  const checking = checkedRevision !== revision && (!readable || checkedRevision < 0);
  const hidden = checking || summaryPrivate || privateNote || !note;
  const actionNote = inlineVisible && !detached && current() && !checking && !summary?.isDeleted
    && note && !note.isDeleted && (!hidden || note.isLocked) ? note : null;
  useNoteActionTarget(actionNote, onActionNoteChange);
  const categories = useResource<unknown[]>('task.category.list', {}, revision, active && !hidden && !retained.current, active);
  const taskCategories = useMemo(() => (categories.data ?? []).map(taskCategory)
    .filter((value): value is TaskCategoryReference => value !== null), [categories.data]);
  const noteOptions = useMemo(() => availableNotes.map(({ id, title }) => ({ id, title })), [availableNotes]);
  const tagOptions = useMemo(() => [...new Set(availableNotes.flatMap(item =>
    Array.isArray(item.tags) ? item.tags.filter((tag): tag is string => typeof tag === 'string') : []))], [availableNotes]);
  const recoverable = !hidden && retained.current !== null;
  const recovering = useRef(false);
  const assertReadable = () => {
    if (!current() || hidden || retained.current) throw new Error(t('请重新打开笔记。', 'Reopen this note.'));
  };
  const navigate = (action: () => void) => {
    if (!current()) return;
    void withWorkspaceWriteBarrier(() => { if (current()) action(); }).catch(reportError);
  };

  const recover = async (copy: boolean) => {
    if (!current() || recovering.current || (copy && hidden)) return;
    recovering.current = true;
    try {
      const latest = await getNote();
      if (!current()) return;
      if (isPrivateNote(latest) || latest.document == null || hidden) {
        acceptRead(latest);
        return;
      }
      const retainedDraft = retained.current;
      if (copy) {
        const document = retainedDraft?.document ?? draft.current;
        if (document == null) throw new Error(t('没有可恢复的草稿。', 'No draft is available to recover.'));
        const title = (latest.title || t('笔记', 'Note')) + t(' — 草稿副本', ' — Draft Copy');
        const created = detached
          ? await request<PadNoteSummary>('canvas.detached.clone', { id: noteId, diagramId: latest.diagramId, title, document })
          : await request<PadNoteSummary>('note.create', { folderId: latest.folderId ?? null, title, document });
        if (!current()) return;
        if (!retainedDraft && draft.current !== document) {
          savedCallback.current();
          throw new Error(t('已另存副本，最新修改仍在当前草稿中。', 'A copy was saved. Your newer edits remain in this draft.'));
        }
        writes.discard(new Error(t('草稿已另存为独立笔记。', 'The draft was preserved as a separate note.')));
        if (timer.current) { clearTimeout(timer.current); timer.current = null; }
        retained.current = null; dirty.current = false; unconfirmed.current = false; draft.current = undefined;
        setError(''); setConflict(false); savedCallback.current(); onSelectNote(created.id, detached);
        return;
      }
      if (retainedDraft) {
        // Authorization permits recovery, never a silent rebase onto a newer body.
        acknowledged.current = { updatedAt: padVersion(retainedDraft) };
        draft.current = retainedDraft.document; dirty.current = true; retained.current = null;
        setNote({ ...latest, document: draft.current });
      }
      setError('');
      await writes.retry();
      if (!current()) return;
      await flush();
      if (!current()) return;
      const sequence = ++readSequence.current;
      const saved = await getNote();
      if (sequence === readSequence.current) acceptRead(saved);
    } catch (reason) {
      reportError(reason);
    } finally {
      recovering.current = false;
    }
  };
  const displayTitle = formatForDisplay(note?.title || '');
  const header = <header>
      <span className={`pad-note-pane-icon ${detached ? 'is-detached' : ''}`} aria-hidden="true">
        {privateNote && !detached ? <LockKeyhole size={13.5}/> : <FileText size={13.5}/>}
      </span>
      <div className="pad-note-pane-heading">
        <strong>{hidden ? t('关联笔记', 'Bound note') : displayTitle || t('关联笔记', 'Bound note')}</strong>
        <span className={detached && !saving ? 'is-detached' : undefined}>{saving ? t('保存中…', 'Saving…') : detached ? t('Pad 独立笔记 · 与 Notes 解耦', 'Pad-only note · Detached from Notes') : 'Notes'}</span>
      </div>
      {!detached && <button type="button" className="pad-icon-button" title={t('在 Notes 中打开', 'Open in Notes')} aria-label={t('在 Notes 中打开', 'Open in Notes')} onClick={() => onOpenNoteInNotes(noteId)}><ExternalLink size={13}/></button>}
      <button type="button" className="pad-icon-button" title={t('关闭分屏', 'Close split pane')} aria-label={t('关闭分屏', 'Close split pane')} onClick={() => navigate(onClose)}><X size={14}/></button>
    </header>;
  const body = <>
    {(error || recoverable) && <div className="pad-inline-error" role="alert">
      {error || t('已保留锁定前的草稿。请选择如何恢复。', 'Your draft was retained when access changed. Choose how to recover it.')}
      <button type="button" onClick={() => { void recover(false); }}><RefreshCw size={12}/>
        {recoverable ? t('按原版本重试保存', 'Retry with original version') : t('重试', 'Retry')}
      </button>
      {!hidden && (conflict || recoverable) && <button type="button" onClick={() => { void recover(true); }}>
        {t('将草稿保存为副本', 'Save draft as a copy')}
      </button>}
    </div>}
    {(checking || !note) && !error && <div className="pad-pane-loading" role="status">{t('正在读取笔记…', 'Loading note…')}</div>}
    {!checking && note?.isDeleted ? <div className="pad-pane-loading">{t('这篇笔记已移入最近删除。', 'This note is in Recently Deleted.')}</div> : !checking && privateNote && !detached ? <PadNoteUnlockForm noteId={noteId} t={t}
      passwordHint={stringValue(note?.passwordHint) || null} onError={reportError} onUnlocked={(value) => {
        if (!current() || value.id.toUpperCase() !== noteId.toUpperCase() || isPrivateNote(value) || value.document == null) return;
        readSequence.current += 1;
        acknowledged.current = { updatedAt: value.updatedAt }; draft.current = value.document;
        setNote(value); setError(''); setConflict(false);
        savedCallback.current();
      }}/> : null}
    {categories.error && !hidden && !retained.current && <div className="pad-inline-error" role="alert">
      {categories.error}
      <button type="button" onClick={categories.reload}><RefreshCw size={12}/>{t('重试加载任务分类', 'Retry loading task categories')}</button>
    </div>}
    {readable && !retained.current && <div className="pad-note-editor-region" style={{ visibility: hidden ? 'hidden' : 'visible', height: hidden ? 0 : undefined }} inert={hidden} aria-hidden={hidden}>
      <NoteEditor noteId={noteId} document={note.document} revision={revision} className="pad-bound-editor" fontSize={preferences.defaultFontSize} zoom={preferences.zoomScale} enableMarkdownShortcuts={preferences.enableMarkdownShortcuts} enableMathNotes={preferences.enableMathNotes} sortCheckedItemsToBottom={preferences.sortCheckedItemsToBottom} availableNotes={noteOptions}
        pairedPad={detached ? undefined : pairedPad}
        elementBindings={detached ? undefined : elementBindings}
        onBindElement={detached ? undefined : onBindElement}
        onUnbindElement={detached ? undefined : onUnbindElement}
        onOpenPadCell={detached ? undefined : onOpenPadCell}
        onOpenEntity={onOpenEntity}
        scrollTargetId={scrollTargetId}
        taskCategories={taskCategories}
        onCreateTaskCategory={async (name, icon, colorHex) => {
          // The editor already owns the workspace barrier. Only refresh the
          // category projection here so it can apply the returned ID first.
          assertReadable();
          const category = taskCategory(await request('task.category.create', { name, icon, colorHex }));
          assertReadable();
          if (!category) throw new Error(t('任务分类响应缺少有效 ID。', 'The task category response has no valid ID.'));
          categories.reload();
          return category;
        }}
        onChange={(document) => {
          // Keep an authorized editor's final, in-flight change even if its
          // latest background read failed. Flush rechecks access before CAS.
          if (!readable || summaryPrivate || !current() || retained.current) return;
          draft.current = document; dirty.current = true;
          setNote((current) => current ? { ...current, document } : null);
          if (timer.current) clearTimeout(timer.current);
          timer.current = setTimeout(() => { void Promise.resolve(flush()).catch(reportError); }, 250);
        }} onOpenNote={onOpenNote} onSelectTag={onSelectTag} onError={reportError}
        availableTags={tagOptions}
        onCreateNote={async (title) => {
          assertReadable();
          const created = await request<PadNoteSummary>('note.create', { title, folderId: note.folderId ?? null, document: { schemaVersion: 1, segments: [makeRichText(title, preferences.newNoteStartsWith)] } });
          assertReadable();
          savedCallback.current(); return created.id;
        }}
        onOpenEmbed={(kind, id) => navigate(() => useWorkspaceStore.getState().navigateTo(kind === 'drawioDiagram' ? 'pad' : 'pages', id))}
        renderEmbed={(context) => context.kind === 'drawioDiagram' ? <PadEmbed diagramId={context.id} revision={revision} readOnly={context.readOnly}
          caption={stringValue(record(record(context.segment).drawioDiagram).caption)}
          onChange={(id, caption) => context.onChange({ ...record(context.segment), drawioDiagram: { ...record(record(context.segment).drawioDiagram), diagramId: id, caption } })}/>
          : <DatabaseEmbed databaseId={context.id} revision={revision} readOnly={context.readOnly} onOpenNote={onOpenNote}
            onOpenDatabase={(id) => navigate(() => { assertReadable(); useWorkspaceStore.getState().navigateTo('pages', id); })}/>}
        onRequestInsertBlock={async (kind, options) => {
          if (kind === 'attachment' || kind === 'audio') return null;
          assertReadable();
          await flush();
          assertReadable();
          if (kind === 'database') {
            const config = defaultConfig();
            const preferred = config.viewTabs.find((tab) => tab.viewType === (options?.preferredViewType ?? 'list'));
            if (!preferred) throw new Error(t('无法识别数据库视图。', 'Unknown database view.'));
            const database = record(await request('workspace.database.create', {
              title: t('无标题数据库', 'Untitled Database'), defaultViewType: preferred.viewType === 'timeline' ? 'table' : preferred.viewType,
              advancedConfig: selectView(config, preferred.id), folderId: note.folderId ?? null,
            }));
            assertReadable();
            savedCallback.current(); return { database: { id: crypto.randomUUID().toUpperCase(), databaseId: stringValue(database.id), preferredViewType: preferred.viewType } };
          }
          const diagram = await padApi.create(note.title || t('未命名画板', 'Untitled Pad'), null, note.folderId ?? null);
          assertReadable();
          savedCallback.current(); return { drawioDiagram: { id: crypto.randomUUID().toUpperCase(), diagramId: diagram.id, caption: diagram.title } };
        }}
        resolveAttachment={async (id) => {
          if (hidden || !current() || retained.current) return null;
          const value = record(await request('attachment.get', { id, includeData: true }));
          if (!current() || retained.current) return null;
          const mimeType = stringValue(value.mimeType, 'application/octet-stream');
          const data = stringValue(value.dataBase64);
          return data ? { id, url: `data:${mimeType};base64,${data}`, mimeType, name: stringValue(value.filename, stringValue(value.name)) } : null;
        }}
        onCreateAttachment={(file) => trackPadTask(async () => {
          assertReadable();
          const bytes = new Uint8Array(await file.arrayBuffer());
          assertReadable();
          let binary = '';
          for (let offset = 0; offset < bytes.length; offset += 8192) binary += String.fromCharCode(...bytes.subarray(offset, offset + 8192));
          const value = record(await request('attachment.import', { noteId, filename: file.name, mimeType: file.type, dataBase64: btoa(binary) }));
          assertReadable();
          const id = stringValue(value.id);
          if (!id) throw new Error(t('附件未能保存。', 'The attachment was not saved.'));
          return { id, name: file.name, mimeType: file.type };
        })}/>
    </div>}
  </>;
  return <>
    {inlineVisible && <section className="pad-note-pane" data-workspace-focus="editor" aria-label={t('关联笔记', 'Bound note')}>{header}{body}</section>}
    {renderFloating?.(<section className="pad-note-pane" data-workspace-focus="editor" aria-label={t('节点笔记', 'Node Note')}>{body}</section>, hidden ? t('关联笔记', 'Bound note') : displayTitle || t('节点笔记', 'Node Note'))}
  </>;
}
