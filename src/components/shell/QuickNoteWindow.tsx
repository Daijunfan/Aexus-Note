import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { invoke, isTauri } from '@tauri-apps/api/core';
import { emitTo } from '@tauri-apps/api/event';
import { getCurrentWindow } from '@tauri-apps/api/window';
import { MoveDiagonal, Link, ListChecks, Pin, SquarePen, Table2, X, Zap } from 'lucide-react';
import { enableNativeAuth, request, unlockNoteWithNativeAuth } from '../../api';
import { completeQuickNoteOpen, currentQuickNoteOwner, openNoteWindow, openQuickNoteWindow, printNote } from '../../api/note-output';
import { flushWorkspaceChanges, registerWorkspaceFlush, useWorkspaceStore, withWorkspaceWriteBarrier } from '../../store';
import { NotePane } from '../notes/NotePane';
import { PasswordDialog } from '../notes/PasswordDialog';
import { useNoteSession } from '../notes/useNoteSession';
import { ConfirmDialog } from '../common/Dialog';
import { IconButton } from '../common/IconButton';
import { documentCounts } from '../common/documentMetrics';
import { exportNote, saveNotePdf } from '../common/files';
import type { NoteExportFormat } from '../common/files';
import { dateLabel, isTextInput, items, message, modifierLabel, primaryKey, record, text } from '../common/models';
import { useLanguage } from '../common/useLanguage';
import { makeRichText, TEXT_COLORS } from '../editor/model';
import type { EditorCommandName } from '../editor/types';
import { useIdleLock } from './useIdleLock';
import { useNativeAuthentication } from './useNativeAuthentication';
import { usePreferences } from './usePreferences';
import { useQuickNoteOpening } from './useQuickNoteOpening';
import type { QuickNoteTransition } from './useQuickNoteOpening';
import { useShellCommands } from './useShellCommands';
import type { ShellCommand } from './useShellCommands';
import '../common/common.css';
import '../notes/notes.css';
import './quick-note.css';

export interface QuickNoteWindowProps { noteId: string }
interface MainWindowRequest { id?: string; kind?: string; subId?: string; tag?: string; command?: string }
const editorCommands: Record<string, EditorCommandName> = {
  'edit.undo': 'undo', 'edit.redo': 'redo', 'edit.find': 'find', 'file.attach': 'attachment',
  'format.title': 'title', 'format.heading': 'heading', 'format.subheading': 'subheading', 'format.body': 'body', 'format.monostyled': 'monostyled', 'format.quote': 'quote',
  'format.checklist': 'checklist', 'format.bulletList': 'bullet', 'format.dashedList': 'dashed', 'format.numberedList': 'numbered',
  'format.bold': 'bold', 'format.italic': 'italic', 'format.underline': 'underline', 'format.strikethrough': 'strike', 'format.inlineCode': 'inlineCode',
  'format.increaseFontSize': 'fontIncrease', 'format.decreaseFontSize': 'fontDecrease', 'format.resetFontSize': 'fontReset', 'format.clearFormatting': 'clearFormatting',
  'format.insertLink': 'link', 'format.table': 'table', 'format.sketch': 'sketch', 'format.audio': 'audio', 'format.latex': 'latex', 'format.divider': 'divider',
  'format.checkAll': 'checkAll', 'format.uncheckAll': 'uncheckAll', 'format.deleteChecked': 'deleteChecked', 'format.indent': 'indent', 'format.outdent': 'outdent',
  'format.moveLineUp': 'moveLineUp', 'format.moveLineDown': 'moveLineDown', 'format.collapseAll': 'collapseAll', 'format.expandAll': 'expandAll',
};
const mainCommands = [
  'file.newNote', 'file.newPage', 'file.newFolder', 'file.newSmartFolder', 'file.fromTemplate', 'file.quickOpen',
  'file.import', 'file.importFolder', 'file.exportAll', 'file.backup', 'file.restore', 'app.settings', 'edit.searchNotes', 'edit.searchEverything',
  'view.notes', 'view.pages', 'view.pad', 'view.map', 'view.tags', 'view.attachments', 'view.trash', 'view.sidebar', 'view.inspector', 'view.focus',
  'view.list', 'view.gallery', 'help.shortcuts', 'help.welcome', 'help.loadShowcase',
] as const;

/** A single reusable native scene; its owner never follows the main workspace selection. */
export function QuickNoteWindow({ noteId: initialId }: QuickNoteWindowProps) {
  const t = useLanguage(), modifier = modifierLabel();
  const revision = useWorkspaceStore(state => state.revision), refresh = useWorkspaceStore(state => state.refresh);
  const [notice, setNotice] = useState<{ text: string; error: boolean } | null>(null);
  const onError = useCallback((value: string) => setNotice({ text: value, error: true }), []);
  const opening = useQuickNoteOpening(initialId, onError), noteId = opening.noteId;
  const preferences = usePreferences(), authentication = useNativeAuthentication();
  const session = useNoteSession(noteId, revision, refresh);
  const [password, setPassword] = useState<'unlock' | null>(null), [discardDraft, setDiscardDraft] = useState(false), [deleting, setDeleting] = useState(false);
  const [floating, setFloating] = useState<boolean | null>(null), [busy, setBusy] = useState(false), [nativeUnlockBusy, setNativeUnlockBusy] = useState(false);
  const actionPending = useRef(false), authPending = useRef(false), mounted = useRef(true), focusOwner = useRef<string | null>(null);
  const floatBootstrap = useRef<Promise<void> | null>(null);
  const note = session.note, readable = !!note && (!note.isLocked || note.isUnlocked), canEdit = readable && !note?.isDeleted;
  const counts = useMemo(() => documentCounts(note?.document), [note?.document]);
  const disabled = busy || opening.switching;
  const beforeMutation = useCallback(async () => { await flushWorkspaceChanges(); }, []);
  const flush = session.flush;
  useEffect(() => registerWorkspaceFlush(async () => {
    if (!await flush()) throw new Error(document.documentElement.lang.startsWith('en')
      ? 'The Quick Note has unsaved changes. Resolve its save error before switching or closing.'
      : '快速笔记尚未保存。请先处理保存错误，再切换或关闭窗口。');
  }, { priority: 50 }), [flush]);
  useIdleLock(preferences.value.autoLockMinutes, onError);
  useEffect(() => { mounted.current = true; return () => { mounted.current = false; }; }, []);
  useEffect(() => { setPassword(null); setDiscardDraft(false); setDeleting(false); }, [noteId]);
  useEffect(() => {
    if (!notice || notice.error) return;
    const timer = window.setTimeout(() => setNotice(null), 4500);
    return () => window.clearTimeout(timer);
  }, [notice]);
  useEffect(() => {
    if (!note || !canEdit || opening.switching || focusOwner.current === note.id) return;
    const frame = requestAnimationFrame(() => {
      if (!mounted.current) return;
      focusOwner.current = note.id;
      window.dispatchEvent(new CustomEvent('aexus:editor-command', { detail: { noteId: note.id, command: 'focus' } }));
    });
    return () => cancelAnimationFrame(frame);
  }, [note?.id, canEdit, opening.switching]);

  const run = (operation: () => Promise<unknown>) => {
    if (actionPending.current) return;
    actionPending.current = true; setBusy(true);
    void operation().catch((failure: unknown) => { if (mounted.current) onError(message(failure)); })
      .finally(() => { actionPending.current = false; if (mounted.current) setBusy(false); });
  };
  const sendToMain = async (payload: MainWindowRequest) => {
    if (!isTauri()) throw new Error(t('请在桌面应用中打开主工作区。', 'Open the main workspace from the desktop application.'));
    await withWorkspaceWriteBarrier(async () => { await emitTo('main', 'aexus://open-in-main', payload); });
  };
  const openEntity = (id: string, kind = 'notes', subId?: string) => run(() => sendToMain({ id, kind, ...(subId ? { subId } : {}) }));
  const command = (name: EditorCommandName, value?: unknown): boolean => {
    if (!note || !readable || opening.switching || (note.isDeleted && name !== 'find')) return false;
    window.dispatchEvent(new CustomEvent('aexus:editor-command', { detail: { noteId, command: name, value } }));
    return true;
  };
  const createQuickNote = async (scope: QuickNoteTransition): Promise<string> => {
    const catalog = record(await request('catalog.snapshot'));
    scope.assertCurrent();
    const created = record(await request('note.create', {
      folderId: text(catalog.defaultFolderId) || undefined, isQuickNote: true,
      document: { schemaVersion: 1, segments: [makeRichText('', preferences.value.newNoteStartsWith)] },
    }));
    scope.assertCurrent();
    const id = text(created.id);
    if (!id) throw new Error(t('创建响应缺少有效笔记 ID。', 'The response has no valid note ID.'));
    refresh();
    return id;
  };
  const showQuickNote = async (createNew: boolean) => {
    if (!isTauri()) throw new Error(t('快速笔记窗口需要桌面应用。', 'Quick Note windows require the desktop application.'));
    await opening.transition(async scope => {
      let target = '';
      if (!createNew) {
        const confirmed = await currentQuickNoteOwner();
        scope.assertCurrent();
        const catalog = record(await request('catalog.snapshot'));
        scope.assertCurrent();
        const candidates = items(catalog.notes).map(record).filter(item => item.isQuickNote === true && item.isDeleted === false && item.isLocked === false);
        target = text(candidates.find(item => text(item.id).toLowerCase() === confirmed)?.id) || text(candidates[0]?.id);
      }
      if (!target) target = await createQuickNote(scope);
      scope.assertCurrent();
      // Native calls from quick-note return directly. Waiting for our own event would deadlock this barrier.
      const opened = await openQuickNoteWindow(target);
      try {
        scope.assertCurrent();
        await scope.adopt(opened.id);
      } catch (failure: unknown) {
        if (opened.ownerRequestId) {
          await completeQuickNoteOpen(opened.ownerRequestId, message(failure)).catch((ackFailure: unknown) => {
            if (mounted.current) onError(message(ackFailure));
          });
        }
        throw failure;
      }
      if (opened.ownerRequestId) await completeQuickNoteOpen(opened.ownerRequestId);
    });
  };
  const mutate = async (operation: string, payload: Record<string, unknown> = {}) => {
    await withWorkspaceWriteBarrier(async () => { await request(operation, { id: noteId, ...payload }); refresh(); });
  };
  const closeWindow = async () => {
    if (!isTauri()) throw new Error(t('请使用浏览器的关闭标签页操作。', 'Use the browser tab close action.'));
    await withWorkspaceWriteBarrier(() => undefined);
    await getCurrentWindow().close();
  };
  const toggleFloat = async () => {
    if (!isTauri()) throw new Error(t('窗口置顶需要桌面应用。', 'Floating windows require the desktop application.'));
    const next = await invoke<boolean>('set_window_floating');
    if (mounted.current) setFloating(next);
  };
  useEffect(() => {
    if (!isTauri()) return;
    let live = true;
    // Swift's QuickWindowFloatingBridge applies its initial true value once. Replays share this work.
    floatBootstrap.current ??= invoke('set_window_floating', { floating: true }).then(() => undefined)
      .catch((failure: unknown) => { if (mounted.current) onError(message(failure)); });
    const sync = () => { void floatBootstrap.current?.then(() => getCurrentWindow().isAlwaysOnTop()).then(value => { if (live) setFloating(value); }).catch((failure: unknown) => { if (live) onError(message(failure)); }); };
    sync(); window.addEventListener('focus', sync);
    const timer = window.setInterval(() => { if (document.visibilityState === 'visible' && document.hasFocus()) sync(); }, 2000);
    return () => { live = false; window.removeEventListener('focus', sync); window.clearInterval(timer); };
  }, [onError]);
  const title = note && readable && note.title ? t('快速笔记 — ', 'Quick Note — ') + note.title : t('快速笔记', 'Quick Note');
  useEffect(() => {
    document.title = title;
    if (!opening.switching && isTauri()) void getCurrentWindow().setTitle(title).catch((failure: unknown) => onError(message(failure)));
  }, [title, opening.switching, onError]);
  useEffect(() => {
    const keydown = (event: KeyboardEvent) => {
      if (event.defaultPrevented || event.isComposing || event.keyCode === 229 || event.repeat || !primaryKey(event) || event.altKey || event.shiftKey
        || document.querySelector('[role="dialog"][aria-modal="true"]')) return;
      if (event.key.toLowerCase() === 's') {
        event.preventDefault(); void withWorkspaceWriteBarrier(() => undefined).catch((failure: unknown) => onError(message(failure)));
      }
    };
    window.addEventListener('keydown', keydown);
    return () => window.removeEventListener('keydown', keydown);
  }, [onError]);

  const unlock = async (value: string) => {
    const recovery = session.recoverAccess(noteId, { kind: 'password', password: value });
    if (recovery) return recovery;
    await withWorkspaceWriteBarrier(async () => { await request('note.unlock', { id: noteId, password: value }); refresh(); });
    if (preferences.value.useBiometricsForLockedNotes && authentication.status?.available && !authentication.status.enabled) {
      try { await enableNativeAuth(value); window.dispatchEvent(new Event('aexus:auth-changed')); window.dispatchEvent(new Event('aexus:settings-changed')); }
      catch (failure) { onError(t('笔记已解锁，但系统认证未启用：', 'The note was unlocked, but system authentication was not enabled: ') + message(failure)); }
    }
  };
  const unlockWithNativeAuth = async () => {
    if (authPending.current || !authentication.status?.available || !authentication.status.enabled) return;
    authPending.current = true; setNativeUnlockBusy(true);
    try {
      const reason = t('在 Aexus-Note 中解锁此笔记', 'Unlock this note in Aexus-Note');
      await (session.recoverAccess(noteId, { kind: 'native', reason })
        ?? withWorkspaceWriteBarrier(async () => { await unlockNoteWithNativeAuth(noteId, reason); refresh(); }));
    } finally { authPending.current = false; if (mounted.current) setNativeUnlockBusy(false); }
  };
  const exportCurrent = async (format: NoteExportFormat) => {
    if (!note || !canEdit) return false;
    await withWorkspaceWriteBarrier(async () => { if (await exportNote(noteId, note.title, format)) setNotice({ text: t('笔记已导出', 'Note exported'), error: false }); });
    return true;
  };
  const exportPdf = async () => {
    if (!note || !canEdit) return false;
    await withWorkspaceWriteBarrier(async () => { if (await saveNotePdf(noteId, note.title)) setNotice({ text: t('PDF 已导出', 'PDF exported'), error: false }); });
    return true;
  };
  const printCurrent = async () => {
    if (!canEdit) return false;
    await withWorkspaceWriteBarrier(async () => { await printNote(noteId); });
    return true;
  };
  const recoverAsNew = async () => { const id = await session.saveDraftAsNew(); await sendToMain({ id, kind: 'notes' }); session.reload(); };
  const duplicate = async () => {
    if (!canEdit || note?.isLocked) return false;
    await withWorkspaceWriteBarrier(async () => {
      const copy = record(await request('tree.duplicate', { id: noteId, kind: 'notes' })), id = text(copy.id);
      if (!id) throw new Error(t('复制响应缺少有效 ID。', 'The duplicate response has no valid note ID.'));
      refresh(); await openNoteWindow(id);
    });
    return true;
  };
  const handlers: Record<string, ShellCommand> = {
    'file.save': beforeMutation, 'file.close': closeWindow, 'window.floatOnTop': toggleFloat,
    'file.newQuickNote': () => showQuickNote(false), 'window.quickNote': () => showQuickNote(false),
    'file.openInWindow': () => withWorkspaceWriteBarrier(async () => { await openNoteWindow(noteId); }),
    'file.print': printCurrent, 'file.exportPdf': exportPdf, 'file.export': () => exportCurrent('markdown'),
    'file.exportText': () => exportCurrent('text'), 'file.exportHtml': () => exportCurrent('html'), 'file.duplicate': duplicate,
    'file.closeLocked': () => withWorkspaceWriteBarrier(async () => { await request('note.close'); refresh(); }),
    'file.delete': () => { if (!canEdit || isTextInput(document.activeElement)) return false; setDeleting(true); return true; },
    'edit.link': () => { if (isTextInput(document.activeElement) && window.getSelection()?.isCollapsed === false && command('link')) return true; return sendToMain({ command: 'edit.link' }); },
    'view.back': () => { if (document.activeElement instanceof HTMLElement && document.activeElement.closest('.ProseMirror') && command('outdent')) return true; return sendToMain({ command: 'view.back' }); },
    'view.forward': () => { if (document.activeElement instanceof HTMLElement && document.activeElement.closest('.ProseMirror') && command('indent')) return true; return sendToMain({ command: 'view.forward' }); },
    'view.zoomIn': () => preferences.zoom(1), 'view.zoomOut': () => preferences.zoom(-1), 'view.actualSize': () => preferences.zoom(0),
    'view.language.system': () => preferences.update({ language: 'system' }), 'view.language.zhHans': () => preferences.update({ language: 'zhHans' }), 'view.language.en': () => preferences.update({ language: 'en' }),
  };
  for (const id of mainCommands) handlers[id] = () => sendToMain({ command: id });
  for (const [id, name] of Object.entries(editorCommands)) handlers[id] = () => {
    const active = document.activeElement;
    if ((name === 'undo' || name === 'redo') && active instanceof HTMLElement && /^(INPUT|TEXTAREA)$/.test(active.tagName)) return document.execCommand(name);
    return command(name);
  };
  for (const color of ['purple', 'pink', 'orange', 'mint', 'blue', 'none']) handlers['format.highlight.' + color] = () => command('highlight', color === 'none' ? null : color);
  for (const view of ['Table', 'Board', 'List']) handlers['format.database' + view] = () => command('database', view.toLowerCase());
  const aliases: Record<string, string> = { red: 'crimson', orange: 'coral', green: 'emerald', blue: 'cobalt', pink: 'rose' };
  for (const color of ['graphite', 'red', 'orange', 'amber', 'green', 'teal', 'blue', 'indigo', 'purple', 'pink']) handlers['format.color.' + color] = () => command('textColor', TEXT_COLORS.find(item => item[0] === (aliases[color] ?? color))?.[2]);
  handlers['format.color.default'] = () => command('textColor', null);
  handlers['format.color.custom'] = () => command('format');
  useShellCommands(handlers, onError);

  return <div className="ax-quick-note" ref={opening.container} aria-busy={opening.switching}>
    <header className="ax-quick-toolbar" data-tauri-drag-region>
      <div className="ax-quick-heading" data-tauri-drag-region><span><Zap size={11} aria-hidden="true" /></span><strong>{t('快速笔记', 'Quick Note')}</strong></div>
      <span className="ax-quick-toolbar-spacer" data-tauri-drag-region />
      {canEdit && <><div className="ax-quick-formatting" role="toolbar" aria-label={t('文本格式', 'Text Formatting')}>
        <IconButton label={t('文本格式', 'Format Text')} disabled={disabled} preserveSelection onClick={() => command('format')}><span className="ax-quick-aa">Aa</span></IconButton>
        <IconButton label={t('待办清单', 'Checklist') + ' (⇧' + modifier + 'L)'} disabled={disabled} preserveSelection onClick={() => command('checklist')}><ListChecks size={13} /></IconButton>
        <IconButton label={t('插入表格', 'Insert Table')} disabled={disabled} preserveSelection onClick={() => command('table')}><Table2 size={13} /></IconButton>
        <IconButton label={t('添加链接', 'Add Link')} disabled={disabled} preserveSelection onClick={() => command('link')}><Link size={13} /></IconButton>
      </div><span className="ax-quick-divider" aria-hidden="true" /></>}
      <div className="ax-quick-window-actions">
        <IconButton label={floating ? t('已窗口置顶（点击取消）', 'Pinned Above Windows (Click to Unpin)') : t('保持窗口置顶', 'Keep Floating on Top')}
          active={floating === true} disabled={disabled || floating === null || !isTauri()} onClick={() => run(toggleFloat)}><Pin size={13} /></IconButton>
        <IconButton label={t('新建快速笔记', 'New Quick Note')} disabled={disabled || !isTauri()} onClick={() => run(() => showQuickNote(true))}><SquarePen size={13} /></IconButton>
        {note && <IconButton label={t('在主工作区打开', 'Open in Main Workspace')} disabled={disabled || !isTauri()} onClick={() => openEntity(noteId)}><MoveDiagonal size={13} /></IconButton>}
      </div>
    </header>
    <main className="ax-quick-body" data-workspace-focus="editor">
      {note && readable && !session.revalidatingMask && <div className="ax-quick-timestamp">{t('编辑于 ', 'Edited ')}{dateLabel(note.updatedAt, true)}</div>}
      <NotePane note={note} selectedId={noteId} loading={session.loading} revalidatingMask={session.revalidatingMask} error={session.error} saveState={session.saveState} saveError={session.saveError} saveConflict={session.saveConflict} revision={revision} preferences={{ ...preferences.value, showWordCountBar: false }}
        onChange={session.updateDocument} onRetry={session.reload} onRetrySave={() => run(session.retrySave)} onDiscardDraft={() => setDiscardDraft(true)} onSaveDraftAsNew={() => run(recoverAsNew)}
        onNew={() => run(() => showQuickNote(true))} onSelectTag={tag => run(() => sendToMain({ id: noteId, kind: 'notes', tag }))}
        onUnlock={() => setPassword('unlock')} nativeAuthLabel={authentication.status?.method === 'touchId' ? 'Touch ID' : 'Windows Hello'} nativeUnlockBusy={nativeUnlockBusy}
        onNativeUnlock={authentication.status?.available && authentication.status.enabled && preferences.value.useBiometricsForLockedNotes ? () => run(unlockWithNativeAuth) : undefined}
        onRestore={() => run(() => mutate('note.restore'))} onOpen={openEntity} onError={onError} onChanged={refresh} />
    </main>
    {preferences.value.showWordCountBar && note && readable && !session.revalidatingMask && <footer className="ax-quick-footer">
      <span>{counts.wordCount} {t('词', counts.wordCount === 1 ? 'word' : 'words')}</span><span aria-hidden="true">·</span><span>{counts.characterCount} {t('字', 'chars')}</span>
      {counts.wordCount >= 30 && <><span aria-hidden="true">·</span><span className="ax-quick-reading-time">{t('约 ', '~')}{Math.max(1, Math.ceil(counts.wordCount / 200))}{t(' 分钟阅读', ' min read')}</span></>}
      <span className="ax-quick-footer-spacer" />{floating && <span className="ax-quick-floating"><Pin size={9.5} />{t('已置顶', 'Floating')}</span>}
    </footer>}
    <span className="ax-visually-hidden" role="status">{session.saveState === 'saving' ? t('正在保存…', 'Saving…') : session.saveState === 'pending' ? t('待保存', 'Unsaved') : session.saveState === 'error' ? t('保存失败', 'Save failed') : ''}</span>
    {password && <PasswordDialog mode="unlock" onClose={() => setPassword(null)} onSubmit={unlock} />}
    {discardDraft && <ConfirmDialog title={t('重新载入已保存版本？', 'Reload the Saved Version?')} description={t('当前未保存的草稿会被后端最新版本替换。若要保留内容，请先保存为新笔记。', 'The unsaved draft will be replaced with the latest saved version. Save it as a new note first to keep your changes.')} confirmLabel={t('重新载入', 'Reload')} destructive onClose={() => setDiscardDraft(false)} onConfirm={session.discardDraft} />}
    {deleting && <ConfirmDialog title={t('移到最近删除？', 'Move to Recently Deleted?')} description={t('这篇笔记及其子页面将移到最近删除。', 'This note and its subpages will move to Recently Deleted.')} confirmLabel={t('移到最近删除', 'Move to Recently Deleted')} destructive onClose={() => setDeleting(false)} onConfirm={() => mutate('note.delete')} />}
    {(notice || preferences.error) && <div className={'ax-quick-notice' + (notice?.error || preferences.error ? ' is-error' : '')} role={notice?.error || preferences.error ? 'alert' : 'status'}><span>{notice?.text ?? preferences.error}</span>{!notice && preferences.error ? <button type="button" onClick={() => { void preferences.reload(); }}>{t('重试', 'Retry')}</button> : <button type="button" aria-label={t('关闭', 'Dismiss')} onClick={() => setNotice(null)}><X size={14} /></button>}</div>}
  </div>;
}
export default QuickNoteWindow;
