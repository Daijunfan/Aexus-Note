import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { invoke, isTauri } from '@tauri-apps/api/core';
import { emitTo } from '@tauri-apps/api/event';
import { getCurrentWindow } from '@tauri-apps/api/window';
import { ArrowUpLeft, Copy, Ellipsis, FileDown, Link, ListChecks, LockKeyhole, PenTool, Pin, Printer, Table2, Trash2, UnlockKeyhole, X } from 'lucide-react';
import { request, unlockNoteWithNativeAuth } from '../../api';
import { useNotePassword } from '../notes/useNotePassword';
import { openNoteWindow, printNote } from '../../api/note-output';
import { flushWorkspaceChanges, registerWorkspaceFlush, useWorkspaceStore, withWorkspaceWriteBarrier } from '../../store';
import { NotePane } from '../notes/NotePane';
import { PasswordDialog } from '../notes/PasswordDialog';
import { useNoteSession } from '../notes/useNoteSession';
import { ConfirmDialog } from '../common/Dialog';
import { Dropdown } from '../common/Dropdown';
import type { MenuItem } from '../common/Dropdown';
import { IconButton } from '../common/IconButton';
import { documentCounts } from '../common/documentMetrics';
import { exportNote, saveNotePdf } from '../common/files';
import type { NoteExportFormat } from '../common/files';
import { formatForDisplay } from '../common/formulaDisplay';
import { dateLabel, isTextInput, message, modifierLabel, primaryKey, record, text } from '../common/models';
import { useLanguage } from '../common/useLanguage';
import { TEXT_COLORS } from '../editor/model';
import type { EditorCommandName } from '../editor/types';
import { useIdleLock } from './useIdleLock';
import { useNativeAuthentication } from './useNativeAuthentication';
import { usePreferences } from './usePreferences';
import { useShellCommands } from './useShellCommands';
import type { ShellCommand } from './useShellCommands';
import '../common/common.css';
import '../notes/notes.css';
import './detached-note.css';

export interface DetachedNoteWindowProps { noteId: string }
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
  'file.newNote', 'file.newPage', 'file.newQuickNote', 'file.newFolder', 'file.newSmartFolder', 'file.fromTemplate', 'file.quickOpen',
  'file.import', 'file.importFolder', 'file.exportAll', 'file.backup', 'file.restore', 'app.settings', 'edit.searchNotes', 'edit.searchEverything',
  'view.notes', 'view.pages', 'view.pad', 'view.map', 'view.tags', 'view.attachments', 'view.trash', 'view.sidebar', 'view.inspector', 'view.focus',
  'view.list', 'view.gallery', 'window.quickNote', 'help.shortcuts', 'help.welcome', 'help.loadShowcase',
] as const;

/** An independent native scene: the route ID never follows the main workspace selection. */
export function DetachedNoteWindow({ noteId }: DetachedNoteWindowProps) {
  const t = useLanguage(), modifier = modifierLabel();
  const revision = useWorkspaceStore(state => state.revision), refresh = useWorkspaceStore(state => state.refresh);
  const preferences = usePreferences(), authentication = useNativeAuthentication();
  const session = useNoteSession(noteId, revision, refresh);
  const [notice, setNotice] = useState<{ text: string; error: boolean } | null>(null);

  const [discardDraft, setDiscardDraft] = useState(false), [deleting, setDeleting] = useState(false);
  const [showCreated, setShowCreated] = useState(false), [floating, setFloating] = useState(false);
  const [busy, setBusy] = useState(false), [nativeUnlockBusy, setNativeUnlockBusy] = useState(false);
  const actionPending = useRef(false), authPending = useRef(false), mounted = useRef(true);
  const note = session.note, readable = !!note && (!note.isLocked || note.isUnlocked);
  const canEdit = readable && !note?.isDeleted;
  const counts = useMemo(() => documentCounts(note?.document), [note?.document]);
  const onError = useCallback((value: string) => setNotice({ text: value, error: true }), []);
  const { password, setPassword, submitPassword, master } = useNotePassword({
    recoverAccess: session.recoverAccess,
    auth: authentication.status, useBiometrics: preferences.value.useBiometricsForLockedNotes, refresh, onError,
  });
  const notify = (value: string) => setNotice({ text: value, error: false });
  const beforeMutation = useCallback(async () => { await flushWorkspaceChanges(); }, []);
  const flush = session.flush;
  useEffect(() => registerWorkspaceFlush(async () => {
    if (!await flush()) throw new Error(document.documentElement.lang.startsWith('en')
      ? 'The note has unsaved changes. Resolve the save error before closing or continuing.'
      : '笔记尚未保存。请先处理保存错误，再关闭窗口或继续操作。');
  }), [flush]);
  useIdleLock(preferences.value.autoLockMinutes, onError);
  useEffect(() => { mounted.current = true; return () => { mounted.current = false; }; }, []);
  useEffect(() => {
    if (!notice || notice.error) return;
    const timer = window.setTimeout(() => setNotice(null), 4500);
    return () => window.clearTimeout(timer);
  }, [notice]);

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
    if (!note || !readable || (note.isDeleted && name !== 'find')) return false;
    window.dispatchEvent(new CustomEvent('aexus:editor-command', { detail: { noteId, command: name, value } }));
    return true;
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
    const syncFloat = () => { void getCurrentWindow().isAlwaysOnTop().then(value => { if (live) setFloating(value); }).catch((failure: unknown) => { if (live) onError(message(failure)); }); };
    syncFloat(); window.addEventListener('focus', syncFloat);
    // The native Window menu changes the level directly while this scene keeps focus.
    const timer = window.setInterval(() => { if (document.visibilityState === 'visible' && document.hasFocus()) syncFloat(); }, 2000);
    return () => { live = false; window.removeEventListener('focus', syncFloat); window.clearInterval(timer); };
  }, [onError]);
  const visibleNote = session.revalidatingMask ? null : note;
  const windowTitle = visibleNote ? (readable ? formatForDisplay(visibleNote.title) || t('无标题笔记', 'Untitled Note') : t('已锁定笔记', 'Locked Note')) : t('笔记', 'Note');
  useEffect(() => {
    document.title = windowTitle;
    if (isTauri()) void getCurrentWindow().setTitle(windowTitle).catch((failure: unknown) => onError(message(failure)));
  }, [windowTitle, onError]);
  useEffect(() => {
    const keydown = (event: KeyboardEvent) => {
      if (event.defaultPrevented || event.isComposing || event.repeat || !primaryKey(event) || event.altKey || event.shiftKey
        || document.querySelector('[role="dialog"][aria-modal="true"]')) return;
      if (event.key.toLowerCase() === 's') {
        event.preventDefault(); void withWorkspaceWriteBarrier(() => undefined).catch((failure: unknown) => onError(message(failure)));
      }
    };
    window.addEventListener('keydown', keydown);
    return () => window.removeEventListener('keydown', keydown);
  }, [onError]);


  const unlockWithNativeAuth = async () => {
    if (authPending.current || !authentication.status?.available || !authentication.status.enabled) return;
    authPending.current = true; setNativeUnlockBusy(true);
    try {
      const reason = t('在 Aexus-Note 中解锁此笔记', 'Unlock this note in Aexus-Note');
      await (session.recoverAccess(noteId, { kind: 'native', reason })
        ?? withWorkspaceWriteBarrier(async () => { await unlockNoteWithNativeAuth(noteId, reason); refresh(); }));
    } finally { authPending.current = false; if (mounted.current) setNativeUnlockBusy(false); }
  };
  const closeLockedNotes = async () => {
    await withWorkspaceWriteBarrier(async () => { await request('note.close'); refresh(); });
  };
  const exportCurrent = async (format: NoteExportFormat) => {
    if (!note || !canEdit) return false;
    await withWorkspaceWriteBarrier(async () => { if (await exportNote(noteId, note.title, format)) notify(t('笔记已导出', 'Note exported')); });
    return true;
  };
  const exportPdf = async () => {
    if (!note || !canEdit) return false;
    await withWorkspaceWriteBarrier(async () => { if (await saveNotePdf(noteId, note.title)) notify(t('PDF 已导出', 'PDF exported')); });
    return true;
  };
  const printCurrent = async () => {
    if (!canEdit) return false;
    await withWorkspaceWriteBarrier(async () => { await printNote(noteId); });
    return true;
  };
  const duplicate = async () => {
    if (!note || !canEdit || note.isLocked) return false;
    await withWorkspaceWriteBarrier(async () => {
      const copy = record(await request('tree.duplicate', { id: noteId, kind: 'notes' })), id = text(copy.id);
      if (!id) throw new Error(t('复制响应缺少有效 ID。', 'The duplicate response has no valid note ID.'));
      refresh(); await openNoteWindow(id);
    });
    return true;
  };
  const recoverAsNew = async () => {
    const id = await session.saveDraftAsNew();
    await withWorkspaceWriteBarrier(async () => { await openNoteWindow(id); });
    session.reload();
  };
  const handlers: Record<string, ShellCommand> = {
    'file.save': beforeMutation, 'file.close': closeWindow, 'window.floatOnTop': toggleFloat,
    'file.openInWindow': () => withWorkspaceWriteBarrier(async () => { await openNoteWindow(noteId); }),
    'file.print': printCurrent, 'file.exportPdf': exportPdf, 'file.export': () => exportCurrent('markdown'),
    'file.exportText': () => exportCurrent('text'), 'file.exportHtml': () => exportCurrent('html'), 'file.exportRtf': () => exportCurrent('rtf'),
    'file.duplicate': duplicate, 'file.closeLocked': closeLockedNotes,
    'file.delete': () => { if (!canEdit || isTextInput(document.activeElement)) return false; setDeleting(true); return true; },
    'edit.link': () => { if (isTextInput(document.activeElement) && window.getSelection()?.isCollapsed === false && command('link')) return true; return sendToMain({ command: 'edit.link' }); },
    'view.back': () => { if (document.activeElement instanceof HTMLElement && document.activeElement.closest('.ProseMirror') && command('outdent')) return true; return sendToMain({ command: 'view.back' }); },
    'view.forward': () => { if (document.activeElement instanceof HTMLElement && document.activeElement.closest('.ProseMirror') && command('indent')) return true; return sendToMain({ command: 'view.forward' }); },
    'view.zoomIn': () => preferences.zoom(1), 'view.zoomOut': () => preferences.zoom(-1), 'view.actualSize': () => preferences.zoom(0),
    'view.language.system': () => preferences.update({ language: 'system' }), 'view.language.zhHans': () => preferences.update({ language: 'zhHans' }),
    'view.language.en': () => preferences.update({ language: 'en' }),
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

  const menuItems: MenuItem[] = [
    { id: 'main', label: t('在主工作区打开', 'Open in Main Workspace'), icon: <ArrowUpLeft size={15} />, onSelect: () => openEntity(noteId) },
    { id: 'd1', separator: true },
    { id: 'pin', label: note?.isPinned ? t('取消笔记置顶', 'Unpin Note') : t('置顶笔记', 'Pin Note'), icon: <Pin size={14} />, disabled: !canEdit || busy, onSelect: () => run(() => mutate('note.pin')) },
    { id: 'lock', label: note?.isLocked ? t('移除笔记锁', 'Remove Note Lock') : t('锁定笔记', 'Lock Note'), icon: note?.isLocked ? <UnlockKeyhole size={15} /> : <LockKeyhole size={15} />, disabled: !note || note.isDeleted || busy, onSelect: () => setPassword({ id: noteId, mode: note?.isLocked ? 'remove' : 'lock' }) },
    { id: 'duplicate', label: t('复制笔记副本', 'Duplicate Note'), icon: <Copy size={15} />, disabled: !canEdit || note?.isLocked || busy, onSelect: () => run(duplicate) },
    { id: 'delete', label: t('移到最近删除', 'Move to Recently Deleted'), icon: <Trash2 size={15} />, danger: true, disabled: !canEdit || busy, onSelect: () => setDeleting(true) },
    { id: 'd2', separator: true },
    { id: 'print', label: t('打印 / 存储为 PDF…', 'Print / Save as PDF…'), icon: <Printer size={15} />, shortcut: modifier + 'P', disabled: !canEdit || !isTauri() || busy, onSelect: () => run(printCurrent) },
    { id: 'pdf', label: t('导出 PDF…', 'Export PDF…'), icon: <FileDown size={15} />, disabled: !canEdit || !isTauri() || busy, onSelect: () => run(exportPdf) },
    { id: 'markdown', label: t('导出 Markdown…', 'Export Markdown…'), icon: <FileDown size={15} />, disabled: !canEdit || busy, onSelect: () => run(() => exportCurrent('markdown')) },
    { id: 'rtf', label: t('导出富文本（RTF）…', 'Export Rich Text (RTF)…'), icon: <FileDown size={15} />, disabled: !canEdit || !isTauri() || busy, onSelect: () => run(() => exportCurrent('rtf')) },
    { id: 'd3', separator: true },
    { id: 'close', label: t('关闭窗口', 'Close Window'), icon: <X size={15} />, shortcut: modifier + 'W', disabled: busy || !isTauri(), onSelect: () => run(closeWindow) },
  ];
  const saveLabel = session.saveState === 'saving' ? t('正在保存…', 'Saving…') : session.saveState === 'pending' ? t('待保存', 'Unsaved') : session.saveState === 'error' ? t('保存失败', 'Save failed') : '';
  return <div className="ax-detached-note">
    <header className="ax-detached-toolbar" data-tauri-drag-region>
      <div className="ax-detached-formatting" role="toolbar" aria-label={t('文本格式', 'Text Formatting')}>
        <IconButton label={t('文本格式', 'Format Text')} disabled={!canEdit || busy} preserveSelection onClick={() => command('format')}><span className="ax-detached-aa">Aa</span></IconButton>
        <IconButton label={t('待办清单', 'Checklist') + ' (⇧' + modifier + 'L)'} disabled={!canEdit || busy} preserveSelection onClick={() => command('checklist')}><ListChecks size={15} /></IconButton>
        <IconButton label={t('插入表格', 'Insert Table')} disabled={!canEdit || busy} preserveSelection onClick={() => command('table')}><Table2 size={15} /></IconButton>
        <IconButton label={t('插入手绘草图', 'Insert Inline Sketch')} disabled={!canEdit || busy} preserveSelection onClick={() => command('sketch')}><PenTool size={15} /></IconButton>
        <IconButton label={t('添加链接', 'Add Link')} disabled={!canEdit || busy} preserveSelection onClick={() => command('link')}><Link size={15} /></IconButton>
      </div>
      <div className="ax-detached-timestamp" data-tauri-drag-region>{visibleNote && <button type="button" title={t('点击切换显示编辑时间或创建时间', 'Click to toggle between Edited and Created timestamp')} onClick={() => setShowCreated(value => !value)}>{showCreated ? t('创建于 ', 'Created ') : t('编辑于 ', 'Edited ')}{dateLabel(showCreated ? visibleNote.createdAt : visibleNote.updatedAt, true)}</button>}</div>
      <button type="button" className={'ax-detached-float' + (floating ? ' is-floating' : '')} aria-pressed={floating} disabled={busy || !isTauri()} title={floating ? t('取消窗口置顶', 'Disable Float on Top') : t('保持窗口置顶', 'Keep Window Floating on Top')} onClick={() => run(toggleFloat)}><Pin size={12} />{floating ? t('已置顶', 'Pinned') : t('置顶', 'Float')}</button>
      <Dropdown label={t('笔记操作', 'Note Actions')} trigger={<Ellipsis size={17} />} items={menuItems} align="end" width={260} />
    </header>
    <main className="ax-detached-body" data-workspace-focus="editor">
      <NotePane note={note} selectedId={noteId} loading={session.loading} revalidatingMask={session.revalidatingMask} error={session.error} saveState={session.saveState} saveError={session.saveError} saveConflict={session.saveConflict} revision={revision} preferences={{ ...preferences.value, showWordCountBar: false }}
        onChange={session.updateDocument} onRetry={session.reload} onRetrySave={() => run(session.retrySave)} onDiscardDraft={() => setDiscardDraft(true)} onSaveDraftAsNew={() => run(recoverAsNew)}
        onNew={() => run(() => sendToMain({ command: 'file.newNote' }))} onSelectTag={tag => run(() => sendToMain({ id: noteId, kind: 'notes', tag }))}
        onUnlock={() => setPassword({ id: noteId, mode: 'unlock' })} nativeAuthLabel={authentication.status?.method === 'touchId' ? 'Touch ID' : 'Windows Hello'} nativeUnlockBusy={nativeUnlockBusy}
        onNativeUnlock={authentication.status?.available && authentication.status.enabled && preferences.value.useBiometricsForLockedNotes ? () => run(unlockWithNativeAuth) : undefined}
        onRestore={() => run(() => mutate('note.restore'))} onOpen={openEntity} onError={onError} onChanged={refresh} />
    </main>
    {preferences.value.showWordCountBar && visibleNote && readable && <footer className="ax-detached-footer"><span>{counts.wordCount} {t('词', counts.wordCount === 1 ? 'word' : 'words')}</span><span aria-hidden="true">·</span><span>{counts.characterCount} {t('字符', counts.characterCount === 1 ? 'character' : 'characters')}</span>
      {visibleNote.tags.length > 0 && <><span aria-hidden="true">·</span><span className="ax-detached-tags">{visibleNote.tags.slice(0, 4).map(tag => <span key={tag}>#{tag}</span>)}</span></>}<span className="ax-detached-save" role="status">{saveLabel}</span></footer>}
    {password && <PasswordDialog mode={password.mode} passwordHint={master.hint} onClose={() => setPassword(null)} onSubmit={submitPassword} />}
    {discardDraft && <ConfirmDialog title={t('重新载入已保存版本？', 'Reload the Saved Version?')} description={t('当前未保存的草稿会被后端最新版本替换。若要保留内容，请先保存为新笔记。', 'The unsaved draft will be replaced with the latest saved version. Save it as a new note first to keep your changes.')} confirmLabel={t('重新载入', 'Reload')} destructive onClose={() => setDiscardDraft(false)} onConfirm={session.discardDraft} />}
    {deleting && <ConfirmDialog title={t('移到最近删除？', 'Move to Recently Deleted?')} description={t('这篇笔记及其子页面将移到最近删除。', 'This note and its subpages will move to Recently Deleted.')} confirmLabel={t('移到最近删除', 'Move to Recently Deleted')} destructive onClose={() => setDeleting(false)} onConfirm={() => mutate('note.delete')} />}
    {(notice || preferences.error) && <div className={'ax-detached-notice' + (notice?.error || preferences.error ? ' is-error' : '')} role={notice?.error || preferences.error ? 'alert' : 'status'}><span>{notice?.text ?? preferences.error}</span>{!notice && preferences.error ? <button type="button" onClick={() => { void preferences.reload(); }}>{t('重试', 'Retry')}</button> : <button type="button" aria-label={t('关闭', 'Dismiss')} onClick={() => setNotice(null)}><X size={14} /></button>}</div>}
  </div>;
}
export default DetachedNoteWindow;
