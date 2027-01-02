import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { ArrowUpRight, FileText, LockKeyhole, StickyNote, X } from 'lucide-react';
import { subscribeMapStore, useMapStoreLease } from './storeLifetime';
import { mapVisibility, mapVisibilityAffects, useMapVisibility } from './mapVisibility';
import { useWorkspaceStore } from '../../store';
import { flushWorkspaceChanges, registerWorkspaceFlush, withWorkspaceWriteBarrier } from '../../store/transitions';
import NoteEditor from '../editor';
import type { ExternalBlockKind, TaskCategoryReference } from '../editor';
import { defaultPreferences, preferences as readPreferences } from '../common/models';
import { formatForDisplay } from '../common/formulaDisplay';
import type { NoteActionTarget } from '../common/models';
import { useNoteActionTarget } from '../common/useNoteActionTarget';
import { defaultConfig, selectView } from '../workspace/domain';
import { importMapAttachment, resolveMapAttachment } from './MapNoteAssets';
import { MapEditorEmbed } from './MapEditorEmbed';
import { errorText, mapApi, requireEntityToken } from './mapApi';
import { copyMapText } from './platform';
import { readEntityConflict } from './conflicts';
import { bindingId } from './types';
import type { DetachedNote, MapDocument, MapNode, NoteSummary, Translate } from './types';

interface NoteResult {
  id: string; title: string; updatedAt: number; folderId?: string | null; document?: unknown; isLocked?: boolean; isUnlocked?: boolean; isDeleted?: boolean; isRedacted?: boolean;
}
interface PendingSave { id: string; detached: boolean; document: unknown; sequence: number }
interface Props {
  mapId?: string;
  node: MapNode; notes: NoteSummary[]; revision: number; translate: Translate; masked: boolean;
  onClose: () => void; onOpenNote: (id: string) => void; onDetachedSaved: (note: DetachedNote) => void;
  onNoteSaved: (note: NoteSummary) => void;
  onPromoteToNote?: (result: { note: NoteSummary; map: MapDocument }) => Promise<void> | void;
  onActionNoteChange?: (note: NoteActionTarget | null) => void;
}
const isReadable = (note: NoteResult): boolean => !note.isDeleted && !note.isRedacted && (!note.isLocked || Boolean(note.isUnlocked));
export function MapNotePane({ mapId, node, notes, revision, translate: t, masked, onClose, onOpenNote, onDetachedSaved, onNoteSaved, onPromoteToNote, onActionNoteChange }: Props) {
  const store = useMapStoreLease();
  const visibility = useMapVisibility();
  const [verifiedVisibility, setVerifiedVisibility] = useState(-1);
  const request = store.request;
  const id = bindingId(node.noteBinding);
  const detached = node.noteBinding.kind === 'detachedMapNote';
  const active = useWorkspaceStore(state => state.section === 'map');
  const [note, setNote] = useState<NoteResult | null>(null);
  const [document, setDocument] = useState<unknown>(null);
  const [categories, setCategories] = useState<TaskCategoryReference[]>([]);
  const [tags, setTags] = useState<string[]>([]);
  const [preferences, setPreferences] = useState(defaultPreferences);
  const [password, setPassword] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [promoting, setPromoting] = useState(false);
  const [saving, setSaving] = useState(false);
  const [recovery, setRecovery] = useState<{ document: unknown } | null>(null);
  const acknowledged = useRef(new Map<string, NoteResult>());
  const currentId = useRef(id); currentId.current = id;
  const pending = useRef<PendingSave | null>(null);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const tail = useRef<Promise<void>>(Promise.resolve());
  const failure = useRef<unknown>(null);
  const sequence = useRef(0);
  const mounted = useRef(true);
  const savedCallback = useRef({ detached: onDetachedSaved, ordinary: onNoteSaved });
  savedCallback.current = { detached: onDetachedSaved, ordinary: onNoteSaved };
  const summary = useMemo(() => detached ? undefined : notes.find(item => item.id.toUpperCase() === id?.toUpperCase()), [notes, id, detached]);
  const availableNotes = useMemo(() => notes.filter(item => !item.isDeleted && !item.isRedacted), [notes]);
  const awaiting = verifiedVisibility < 0
    || (!detached && verifiedVisibility !== visibility && mapVisibilityAffects(id, verifiedVisibility))
    || note?.id.toUpperCase() !== id?.toUpperCase();
  const conflict = readEntityConflict(failure.current);
  const blocked = !note || !isReadable(note) || (!detached && !summary) || Boolean(summary?.isDeleted)
    || Boolean((summary?.isRedacted || summary?.isLocked) && !note.isUnlocked);
  const actionNote = active && !detached && !masked && !awaiting && store.current() && summary && !summary.isDeleted
    && note && !note.isDeleted && (!blocked || note.isLocked) ? note : null;
  useNoteActionTarget(actionNote, onActionNoteChange);

  const lastVisibilityRef = useRef(visibility);
  const tRef = useRef(t); tRef.current = t;
  const flush = useCallback(async (retrying = false): Promise<void> => {
    if (timer.current) { clearTimeout(timer.current); timer.current = null; }
    if (!store.current()) { pending.current = null; return; }
    if (retrying) { await tail.current.catch(() => undefined); store.assert(); failure.current = null; }
    if (failure.current) {
      if (mounted.current) { setError(errorText(failure.current)); setSaving(false); }
      throw failure.current;
    }
    const draft = pending.current;
    const startedAt = mapVisibility();
    if (!retrying && draft && !draft.detached && mapVisibilityAffects(draft.id, lastVisibilityRef.current)) {
      const revoked = new Error(tRef.current('访问权限已变化，草稿已保留。请解锁笔记后重试保存。', 'Access changed. Your draft is still here. Unlock the note and retry the save.'));
      failure.current = revoked;
      if (mounted.current && currentId.current === draft.id) { setError(errorText(revoked)); setSaving(false); }
      throw revoked;
    }
    if (!draft) { await tail.current; if (failure.current) throw failure.current; return; }
    pending.current = null;
    if (mounted.current && currentId.current === draft.id) setSaving(true);
    const work = tail.current.catch(() => undefined).then(async () => {
      store.assert();
      if (failure.current) {
      if (mounted.current) { setError(errorText(failure.current)); setSaving(false); }
      throw failure.current;
    }
      const expectedUpdatedAt = requireEntityToken(acknowledged.current.get(draft.id)?.updatedAt);
      const saved = draft.detached ? await mapApi.saveDetached(draft.id, draft.document, expectedUpdatedAt)
        : await request<NoteResult>('note.update', { id: draft.id, document: draft.document, expectedUpdatedAt });
      acknowledged.current.set(draft.id, saved);
      failure.current = null;
      // The durable ACK remains valid, but a pre-revocation reply cannot publish its body.
      if (!draft.detached && mapVisibilityAffects(draft.id, startedAt)) {
        if (mounted.current && currentId.current === draft.id) setSaving(false);
        return;
      }
      if (draft.detached) savedCallback.current.detached(saved as DetachedNote);
      else {
        savedCallback.current.ordinary({ ...saved, isLocked: Boolean((saved as NoteResult).isLocked), isDeleted: Boolean((saved as NoteResult).isDeleted) });
        if (!('__TAURI_INTERNALS__' in window)) useWorkspaceStore.getState().refresh();
      }
      if (mounted.current && currentId.current === draft.id && sequence.current === draft.sequence) {
        setSaving(false); setError(null); setNote(saved);
      }
    }).catch((cause: unknown) => {
      if (!store.current()) throw cause;
      failure.current = cause;
      if (!pending.current || pending.current.sequence < draft.sequence) pending.current = draft;
      if (mounted.current && currentId.current === draft.id) { setError(errorText(cause)); setSaving(false); }
      throw cause;
    });
    tail.current = work;
    await work;
  }, []);
  useEffect(() => {
    mounted.current = true;
    const reset = () => {
      if (timer.current) clearTimeout(timer.current);
      timer.current = null; pending.current = null; acknowledged.current.clear(); failure.current = null;
      currentId.current = null; sequence.current += 1; tail.current = Promise.resolve();
      setNote(null); setDocument(null); setVerifiedVisibility(-1); setPassword(''); setRecovery(null); setCategories([]);
      setTags([]); setPreferences(defaultPreferences); setError(null); setBusy(false); setSaving(false);
    };
    const unsubscribe = subscribeMapStore(reset);
    const unregister = registerWorkspaceFlush(flush);
    return () => {
      mounted.current = false;
      useWorkspaceStore.getState().setComposing(false);
      unregister(); unsubscribe();
      if (!store.current()) reset(); else void flush().catch(() => undefined);
    };
  }, [flush, store]);
  useEffect(() => {
    let current = true;
    void Promise.all([request<Array<{ name: string }>>('tag.list'), request('settings.get')]).then(([result, settings]) => {
      if (current && store.current() && visibility === mapVisibility()) { setTags(result.map(tag => tag.name)); setPreferences(readPreferences(settings)); }
    })
      .catch((cause: unknown) => { if (current && store.current()) setError(errorText(cause)); });
    return () => { current = false; };
  }, [revision, visibility]);
  useEffect(() => {
    if (!active || masked || awaiting || blocked) return;
    let current = true;
    void request<TaskCategoryReference[]>('task.category.list').then(result => {
      if (current && store.current() && visibility === mapVisibility()) setCategories(result.filter(item => Boolean(item.id)));
    }).catch((cause: unknown) => {
      if (current && store.current() && visibility === mapVisibility()) setError(errorText(cause));
    });
    return () => { current = false; };
  }, [active, masked, awaiting, blocked, revision, visibility, request, store]);
  useEffect(() => {
    let current = true;
    const prevVisibility = lastVisibilityRef.current;
    const visibilityChanged = visibility !== prevVisibility;
    const affected = !detached && visibilityChanged && mapVisibilityAffects(id, prevVisibility);
    lastVisibilityRef.current = visibility;
    if (affected) {
      if (timer.current) { clearTimeout(timer.current); timer.current = null; }
      if (pending.current && !failure.current) {
        const revoked = new Error(tRef.current('访问权限已变化，草稿已保留。请解锁笔记后重试保存。', 'Access changed. Your draft is still here. Unlock the note and retry the save.'));
        failure.current = revoked;
        setError(errorText(revoked));
        setSaving(false);
      }
    } else if (visibilityChanged && verifiedVisibility >= 0 && note?.id.toUpperCase() === id?.toUpperCase()) {
      setVerifiedVisibility(visibility);
    }
    // A catalog refresh is not an owner change. Keep the recorder, task panel and editor mounted.
    // A real revocation has already hidden them synchronously via useMapVisibility.
    if (awaiting) {
      setNote(null); setDocument(null); setPassword('');
      if (!failure.current) setError(null);
      setBusy(true); setTags([]); setCategories([]);
    }
    const load = async () => {
      const issuedAt = sequence.current;
      const saveError = affected || (!detached && mapVisibilityAffects(id, visibility))
        ? null
        : await flush().then(() => null, (cause: unknown) => cause);
      store.assert();
      if (!current || !id || (!detached && mapVisibilityAffects(id, visibility))) return;
      const loaded: NoteResult = detached ? await mapApi.detachedNote(id) : await request<NoteResult>('note.get', { id });
      if (!current || !store.current() || (!detached && mapVisibilityAffects(id, visibility))) return;
      if (!isReadable(loaded) || loaded.document == null) {
        setVerifiedVisibility(visibility); setNote(loaded); setDocument(null); setPassword('');
        if (saveError) setError(errorText(saveError));
        return;
      }
      // A partial transcript may have been saved while the final transcript was still arriving.
      // A read issued before that final edit must never advance its CAS token or replace its text.
      if (!awaiting && issuedAt !== sequence.current) return;
      if (!awaiting && acknowledged.current.get(id)?.updatedAt === loaded.updatedAt) {
        setVerifiedVisibility(visibility);
        return;
      }
      setVerifiedVisibility(visibility);
      if (!failure.current && !pending.current) acknowledged.current.set(id, loaded);
      setNote(loaded); setSaving(Boolean(pending.current && !failure.current));
      setDocument(pending.current?.id === id ? pending.current.document : loaded.document);
      if (saveError) setError(errorText(saveError));
    };
    void load().catch((cause: unknown) => {
      if (!current || !store.current() || (!detached && mapVisibilityAffects(id, visibility))) return;
      const message = errorText(cause);
      // M1 util::not_found reports the requested ID; transport errors alone do not revoke access.
      if (id && message.toLowerCase().endsWith('not found: ' + id.toLowerCase())) {
        setNote(null); setDocument(null); setPassword(''); setTags([]); setCategories([]);
      }
      setError(message);
    }).finally(() => { if (current && store.current() && (detached || !mapVisibilityAffects(id, visibility)) && awaiting) setBusy(false); });
    return () => {
      current = false;
      if (detached || !mapVisibilityAffects(id, visibility)) {
        void flush().catch(() => undefined);
      } else if (timer.current) {
        clearTimeout(timer.current);
        timer.current = null;
      }
    };
  }, [id, detached, revision, visibility, flush]);
  const changeDocument = (next: unknown) => {
    if (!mounted.current || !store.current() || visibility !== mapVisibility() || !id || !active || awaiting || blocked || next == null) return;
    setDocument(next); setSaving(true);
    pending.current = { id, detached, document: next, sequence: ++sequence.current };
    if (timer.current) clearTimeout(timer.current);
    timer.current = setTimeout(() => { timer.current = null; void flush().catch(() => undefined); }, 250);
  };
  const close = () => {
    void withWorkspaceWriteBarrier(() => {
      store.assert();
      onClose();
    }).catch((cause: unknown) => { if (store.current()) setError(errorText(cause)); });
  };
  const open = (target: string) => {
    void withWorkspaceWriteBarrier(() => {
      store.assert();
      onOpenNote(target);
    }).catch((cause: unknown) => { if (store.current()) setError(errorText(cause)); });
  };
  const selectTag = (value: string) => {
    const tag = value.trim().replace(/^#+|#+$/g, '');
    if (!tag || !store.current() || !active || awaiting || blocked) return;
    void withWorkspaceWriteBarrier(() => {
      store.assert();
      const workspace = useWorkspaceStore.getState();
      workspace.navigateTo('tags', detached ? null : id);
      workspace.setSidebarVisible(true); workspace.setFocusMode(false);
      requestAnimationFrame(() => {
        if (store.current() && useWorkspaceStore.getState().section === 'tags') window.dispatchEvent(new CustomEvent('aexus:select-tag', { detail: { tag } }));
      });
    }).catch((cause: unknown) => { if (store.current()) setError(errorText(cause)); });
  };
  const unlock = async () => {
    if (!id || !password) return;
    setBusy(true); setError(null);
    try {
      const unlocked = await request<NoteResult>('note.unlock', { id, password });
      if (!mounted.current || !store.current() || currentId.current !== id || visibility !== mapVisibility()) return;
      setVerifiedVisibility(visibility);
      if (!failure.current) acknowledged.current.set(id, unlocked);
      setPassword(''); setNote(unlocked);
      if (isReadable(unlocked)) {
        setDocument(pending.current?.id === id ? pending.current.document : unlocked.document ?? null);
        if (failure.current) {
          if (pending.current?.id === id) void flush(true).catch(() => undefined);
          else setError(errorText(failure.current));
        }
      }
      useWorkspaceStore.getState().refresh();
    } catch (cause) { if (mounted.current && store.current() && currentId.current === id && visibility === mapVisibility()) setError(errorText(cause)); }
    finally { if (mounted.current && store.current() && currentId.current === id && visibility === mapVisibility()) setBusy(false); }
  };
  const reload = async () => {
    if (!id) return;
    setBusy(true);
    if (timer.current) { clearTimeout(timer.current); timer.current = null; }
    const previous = tail.current, version = sequence.current;
    const stillCurrent = () => mounted.current && store.current() && visibility === mapVisibility()
      && currentId.current === id && tail.current === previous && sequence.current === version;
    try {
      await previous.catch(() => undefined);
      if (!stillCurrent()) return;
      const draft = pending.current?.document ?? document;
      const latest: NoteResult = detached ? await mapApi.detachedNote(id) : await request<NoteResult>('note.get', { id });
      if (!stillCurrent()) return;
      // Only a successful, same-owner reload retires the failed save barrier.
      tail.current = Promise.resolve();
      setVerifiedVisibility(visibility);
      if (draft != null) setRecovery({ document: draft });
      pending.current = null; failure.current = null; sequence.current += 1;
      acknowledged.current.set(id, latest); setNote(latest);
      setDocument(isReadable(latest) ? latest.document ?? null : null); setError(null); setSaving(false);
    } catch (cause) { if (stillCurrent()) setError(errorText(cause)); }
    finally { if (mounted.current && store.current() && visibility === mapVisibility() && currentId.current === id) setBusy(false); }
  };
  const promoteToNote = async () => {
    if (!detached || !id || !mapId || !note || blocked || promoting || !onPromoteToNote) return;
    setPromoting(true);
    setError(null);
    try {
      await flush(true);
      store.assert();
      if (visibility !== mapVisibility()) return;
      const promoted = await mapApi.promoteDetachedToNote({
        mapId,
        nodeId: node.id,
        detachedId: id,
      });
      store.assert();
      if (visibility !== mapVisibility()) return;
      savedCallback.current.ordinary(promoted.note);
      await onPromoteToNote(promoted);
      useWorkspaceStore.getState().refresh();
      window.dispatchEvent(new CustomEvent('aexus:toast', {
        detail: { message: t('已转正为正式笔记，标题与附件已完整保留', 'Promoted to Notes with title and attachments preserved') },
      }));
    } catch (cause) {
      if (mounted.current && store.current() && visibility === mapVisibility()) {
        setError(errorText(cause));
      }
    } finally {
      if (mounted.current && store.current()) setPromoting(false);
    }
  };
  const copyRecovery = () => {
    if (!store.current() || visibility !== mapVisibility() || !active || awaiting || blocked) return;
    const draft = recovery?.document ?? pending.current?.document ?? document;
    void copyMapText(JSON.stringify(draft, null, 2) ?? '').catch((cause: unknown) => setError(errorText(cause)));
  };
  const openEmbed = (kind: 'database' | 'drawioDiagram', targetId: string) => {
    if (!store.current()) return;
    void flushWorkspaceChanges().then(() => { store.assert(); useWorkspaceStore.getState().navigateTo(kind === 'database' ? 'pages' : 'pad', targetId); })
      .catch((cause: unknown) => { if (store.current()) setError(errorText(cause)); });
  };
  const insertExternalBlock = async (kind: ExternalBlockKind, options?: { preferredViewType?: string }): Promise<unknown | null> => {
    if (kind === 'attachment' || kind === 'audio' || !note || awaiting || blocked) return null;
    await flush();
    store.assert();
    if (visibility !== mapVisibility()) return null;
    if (kind === 'database') {
      const advancedConfig = defaultConfig();
      const viewType = options?.preferredViewType ?? 'list';
      const view = advancedConfig.viewTabs.find(tab => tab.viewType === viewType);
      if (!view) throw new Error(t('不支持的数据库视图：', 'Unsupported database view: ') + viewType);
      const created = await request<{ id: string }>('workspace.database.create', {
        title: t('无标题数据库', 'Untitled Database'), folderId: note.folderId ?? null,
        defaultView: view.viewType === 'timeline' ? 'table' : view.viewType, advancedConfig: selectView(advancedConfig, view.id),
      });
      useWorkspaceStore.getState().refresh();
      return { database: { id: crypto.randomUUID().toUpperCase(), databaseId: created.id, preferredViewType: view.viewType } };
    }
    const created = await request<{ id: string }>('canvas.create', {
      title: note.title || t('未命名画板', 'Untitled Pad'), folderId: note.folderId ?? null,
      autoBindNewNodes: false, syncEdgesToNoteLinks: false,
    });
    useWorkspaceStore.getState().refresh();
    return { drawioDiagram: { id: crypto.randomUUID().toUpperCase(), diagramId: created.id } };
  };
  // Keep the save owner alive, but mount no editor portals until the projection is safe.
  if (!active || masked) return null;
  return <aside className="map-note-pane" data-workspace-focus="editor" aria-label={detached ? t('Map 独立笔记', 'Map-local') : t('笔记库联动', 'Notes-linked')}
    onKeyDownCapture={event => {
      if (event.defaultPrevented || event.nativeEvent.isComposing || event.keyCode === 229 || event.key !== 'Escape') return;
      if (event.currentTarget.querySelector('.ax-editor-find-shell[data-open="true"], .ax-editor-inline-math-input')) return;
      const hasVisibleOverlay = Array.from(window.document.querySelectorAll(
        '.ax-editor-floating, .ax-editor-smart-menu, .ax-color-picker-popover, .ax-date-popover, .ax-time-popover, .map-popover, [role="menu"], [aria-modal="true"]',
      )).some(el => !el.closest('[hidden], [inert]'));
      if (hasVisibleOverlay) return;
      const target = event.target instanceof Element ? event.target : null;
      if (target?.closest('.ax-editor-find-shell, .ax-editor-inline-math-input, .ax-editor-latex-block, .ax-editor-table-block')) return;
      if (target && (target.tagName === 'INPUT' || target.tagName === 'TEXTAREA') && !target.closest('.ProseMirror')) return;
      if (target?.closest('.ProseMirror') && window.getSelection()?.isCollapsed === false) return;
      event.preventDefault();
      event.stopPropagation();
      close();
    }}
    onCompositionStart={() => { if (useWorkspaceStore.getState().section === 'map') useWorkspaceStore.getState().setComposing(true); }}
    onCompositionEnd={() => { if (useWorkspaceStore.getState().section === 'map') useWorkspaceStore.getState().setComposing(false); }}
    onBlurCapture={event => {
      if (!event.currentTarget.contains(event.relatedTarget as Node | null)) useWorkspaceStore.getState().setComposing(false);
    }}>
    <header><span title={!masked && !detached && summary?.path ? formatForDisplay(summary.path) : undefined} className={'map-note-badge ' + (detached ? 'is-detached' : '')}>
      {detached ? <StickyNote size={11} /> : <FileText size={11} />}{detached ? t('Map 独立笔记', 'Map-local') : t('笔记库联动', 'Notes-linked')}
    </span><strong>{awaiting || blocked ? t('绑定笔记', 'Bound Note') : formatForDisplay(node.isRedacted && note && isReadable(note) ? (note.title.trim() || t('无标题笔记', 'Untitled Note')) : node.title)}</strong>
      {saving && <span className="map-save-dot" title={t('正在保存', 'Saving')} />}
      {detached && id && note && !blocked && document != null && onPromoteToNote && (
        <button type="button" className="map-pill is-accent" disabled={busy || promoting}
          onClick={() => { void promoteToNote(); }}
          title={t('将此独立笔记转正为正式笔记库笔记', 'Promote this Map-local note into your Notes library')}>
          <ArrowUpRight size={12} /><span>{promoting ? t('转正中…', 'Promoting…') : t('转正入笔记库', 'Promote to Notes')}</span>
        </button>
      )}
      {!detached && id && <button className="map-icon-button" onClick={() => open(id)} title={t('在 Notes 页面中打开', 'Open in Notes')} aria-label={t('在 Notes 页面中打开', 'Open in Notes')}><ArrowUpRight size={15} /></button>}
      <button className="map-icon-button" onClick={close} aria-label={t('关闭笔记面板', 'Close Note Pane')} title={t('关闭笔记面板 (Esc)', 'Close Note Pane (Esc)')}><X size={14} /></button>
    </header>
    {error && <div className="map-error" role="alert" data-conflict-entity={conflict?.entity}><span>{conflict ? t('笔记已有较新版本；本地草稿已保留。 ', 'A newer note version exists; your local draft is retained. ') : ''}{error}</span>
      {pending.current && <button onClick={() => { void flush(true).catch(() => undefined); }}>{t('重试保存', 'Retry Save')}</button>}
      <button onClick={() => { void reload(); }}>{t('载入最新版本', 'Reload Latest')}</button>
      {pending.current && !awaiting && !blocked && <button onClick={copyRecovery}>{t('复制本地草稿', 'Copy Local Draft')}</button>}
    </div>}
    {recovery && !awaiting && !blocked && <div className="map-recovery"><span>{t('旧草稿已保留，当前显示最新版本。', 'Your draft is retained. The latest version is displayed.')}</span>
      <button onClick={copyRecovery}>{t('复制草稿', 'Copy Draft')}</button></div>}
    {busy || awaiting ? <div className="map-pane-status">{error ? t('笔记当前不可用', 'Note is currently unavailable') : t('正在载入…', 'Loading…')}</div>
      : note?.isDeleted || summary?.isDeleted ? <div className="map-pane-status">{t('此笔记已移入最近删除', 'This note is in Recently Deleted')}</div>
      : note?.isLocked && !note.isUnlocked ? <form className="map-locked-note"
        onKeyDown={event => { if (event.key === 'Enter' && (event.nativeEvent.isComposing || event.keyCode === 229)) event.preventDefault(); }}
        onSubmit={event => { event.preventDefault(); void unlock(); }}>
        <LockKeyhole size={32} strokeWidth={1.4} /><h3>{t('此笔记已锁定', 'This Note Is Locked')}</h3>
        <input type="password" autoComplete="current-password" value={password} onChange={event => setPassword(event.target.value)} placeholder={t('输入密码', 'Enter password')} aria-label={t('笔记密码', 'Note password')} />
        <button className="map-button is-primary" disabled={busy || !password}>{t('解锁笔记', 'Unlock Note')}</button>
      </form> : id && note && !blocked && document != null ? <NoteEditor key={id} noteId={id} document={document} onChange={changeDocument}
        className="map-bound-editor" onOpenNote={open} onSelectTag={selectTag} onError={setError}
        fontSize={preferences.defaultFontSize} zoom={preferences.zoomScale} enableMarkdownShortcuts={preferences.enableMarkdownShortcuts}
        enableMathNotes={preferences.enableMathNotes} sortCheckedItemsToBottom={preferences.sortCheckedItemsToBottom}
        onOpenEmbed={openEmbed} onRequestInsertBlock={insertExternalBlock}
        renderEmbed={context => <MapEditorEmbed context={context} revision={revision} onOpen={openEmbed} onOpenNote={open} />}
        availableNotes={availableNotes} availableTags={tags} taskCategories={categories}
        onCreateTaskCategory={async (name, icon, colorHex) => {
          if (!mounted.current || !store.current() || visibility !== mapVisibility() || currentId.current !== id) return null;
          // NoteEditor owns the surrounding write barrier. Return the exact persisted UUID.
          const saved = await request<TaskCategoryReference>('task.category.create', { name, icon, colorHex });
          if (!saved?.id) throw new Error(t('任务分类响应缺少有效 ID。', 'The task category response has no valid ID.'));
          if (!mounted.current || visibility !== mapVisibility() || currentId.current !== id) return null;
          setCategories(current => [...current.filter(item => item.id !== saved.id), saved]);
          useWorkspaceStore.getState().refresh();
          return saved;
        }}
        resolveAttachment={attachmentId => { store.assert(); return resolveMapAttachment(attachmentId); }}
        onCreateAttachment={(file: File) => { store.assert(); return importMapAttachment(id, file); }}
        onCreateNote={async (title: string) => {
          store.assert();
          const existing = notes.find(item => !item.isDeleted && !item.isRedacted && !item.isLocked && item.title.trim().toLocaleLowerCase() === title.trim().toLocaleLowerCase());
          if (existing) return existing.id;
          const created = await mapApi.createNote(title);
          if (visibility !== mapVisibility()) return null;
          savedCallback.current.ordinary(created);
          useWorkspaceStore.getState().refresh();
          return created.id;
        }} />
        : <div className="map-pane-status">{t('无法读取笔记内容', 'Unable to read note content')}</div>}
  </aside>;
}
