import { useCallback, useEffect, useRef, useState } from 'react';
import type { CSSProperties } from 'react';
import { X } from 'lucide-react';
import { resolveSidebarMetrics } from './styles/theme';
import { dispatchWorkspaceCommand, nodeFlowDisplayLabel, nodeFlowReturnIndex, resolveInspectorMode, WORKSPACE_LAYOUT } from './store';
import Sidebar, { ActivityRail } from './components/sidebar';
import PadWorkspace from './components/pad';
import MapWorkspace from './components/map';
import PagesWorkspace from './components/workspace';
import NoteInspector from './components/inspector';
import GalleryView from './components/notes/GalleryView';
import { NotePane } from './components/notes/NotePane';
import { AttachmentView } from './components/notes/AttachmentView';
import { TrashView } from './components/notes/TrashView';
import { TemplatesDialog } from './components/notes/TemplatesDialog';
import { PasswordDialog } from './components/notes/PasswordDialog';
import { ConfirmDialog } from './components/common/Dialog';
import { useLanguage } from './components/common/useLanguage';
import { message } from './components/common/models';
import { GlobalSearch } from './components/shell/GlobalSearch';
import { SettingsPanel } from './components/shell/SettingsPanel';
import { ShortcutDialog } from './components/shell/ShortcutDialog';
import { Toolbar } from './components/shell/Toolbar';
import { WelcomeDialog } from './components/shell/WelcomeDialog';
import { useAppController } from './components/shell/useAppController';
import { usePanelPresence } from './components/shell/usePanelPresence';
import { useMoreActions } from './components/shell/useMoreActions';
import { NoteDeleteDialog } from './components/notes/NoteDeleteDialog';
import { getNoteWindowId, getQuickNoteWindowId } from './api/note-output';
import { NoteWindowScene } from './components/shell/NoteWindowScene';
import './components/common/common.css';
import './components/shell/shell.css';
import './components/notes/notes.css';

export default function App() {
  const quickId = getQuickNoteWindowId();
  const sceneId = quickId || getNoteWindowId();
  return sceneId ? <NoteWindowScene key={sceneId} sceneId={sceneId} quick={!!quickId} /> : <WorkspaceApp />;
}

function WorkspaceApp() {
  const app = useAppController();
  const t = useLanguage();
  const { state, preferences, section, selectedId, session } = app;
  const nodeFlowOrigin = state.navigationHistory[nodeFlowReturnIndex(state)]?.nodeFlowOrigin;
  const host = useRef<HTMLDivElement>(null);
  const [width, setWidth] = useState(window.innerWidth);
  const [liveSidebar, setLiveSidebar] = useState<number | undefined>(undefined);
  const [discardDraft, setDiscardDraft] = useState(false);
  const drag = useRef<{ pointerId: number; startX: number; startWidth: number; live?: number } | null>(null);
  const [padMounted, setPadMounted] = useState(section === 'pad');
  const [padSplitVisible, setPadSplitVisible] = useState(false);
  useEffect(() => { if (section === 'pad') setPadMounted(true); }, [section]);
  useEffect(() => {
    const node = host.current;
    if (!node) return;
    const observer = new ResizeObserver((entries) => { const size = entries[0]?.contentRect.width; if (size) setWidth(size); });
    observer.observe(node); return () => observer.disconnect();
  }, []);
  const metrics = resolveSidebarMetrics({ zoomScale: preferences.value.zoomScale, availableWidth: width, isCanvas: section === 'pad' || section === 'map', persistedWidth: state.sidebarWidth, liveWidth: liveSidebar });
  const sidebarVisible = state.sidebarVisible && !state.focusMode;
  const cancelResize = useCallback(() => {
    drag.current = null;
    setLiveSidebar(undefined);
  }, []);
  useEffect(() => {
    if (!sidebarVisible) cancelResize();
    window.addEventListener('aexus:store-replaced', cancelResize);
    return () => window.removeEventListener('aexus:store-replaced', cancelResize);
  }, [cancelResize, sidebarVisible]);
  const persistSidebarWidth = (value: number) => {
    const sidebarWidth = Math.min(WORKSPACE_LAYOUT.sidebarMaximum, Math.max(WORKSPACE_LAYOUT.sidebarMinimum, Math.round(value)));
    if (sidebarWidth === state.sidebarWidth) return;
    state.setSidebarWidth(sidebarWidth);
    app.run(() => preferences.update({ sidebarWidth }));
  };
  const showEditor = app.notesActive && app.viewMode === 'list';
  const canEdit = showEditor && !!session.note && !session.note.isDeleted && (!session.note.isLocked || session.note.isUnlocked);
  const inspectorApplicable = app.notesActive && !!session.note && !session.note.isDeleted && (!session.note.isLocked || session.note.isUnlocked);
  const inspectorVisible = state.inspectorVisible && inspectorApplicable;
  const dockInspector = resolveInspectorMode(width, state, preferences.value.zoomScale) === 'inline';
  const drawer = usePanelPresence(inspectorVisible && !dockInspector, inspectorApplicable && !dockInspector);
  const search = usePanelPresence(state.isGlobalSearchOpen);
  const shortcuts = usePanelPresence(app.shortcutsOpen);
  const toggleInspector = () => app.run(() => dispatchWorkspaceCommand('view.inspector'));
  const remaining = width - (state.focusMode ? 0 : metrics.railWidth) - (sidebarVisible ? metrics.width : 0);
  const inspectorWidth = dockInspector ? Math.min(320, Math.max(250, remaining - 540)) : Math.min(295, Math.max(265, width - 80));
  const closeInspector = state.setInspectorVisible;
  useEffect(() => {
    if (!inspectorVisible || dockInspector) return;
    const dismiss = (event: KeyboardEvent) => {
      if (event.key !== 'Escape' || event.defaultPrevented || event.isComposing) return;
      if (document.querySelector('[role="dialog"], [role="alertdialog"], [role="menu"], [aria-expanded="true"][role="combobox"]')) return;
      event.preventDefault();
      closeInspector(false);
    };
    window.addEventListener('keydown', dismiss);
    return () => window.removeEventListener('keydown', dismiss);
  }, [inspectorVisible, dockInspector, closeInspector]);
  const more = useMoreActions(app);
  const showDrawer = drawer.present;
  const inspector = (inspectorVisible || showDrawer) && session.note ? <NoteInspector noteId={session.note.id} note={session.note} document={session.note.document} revision={state.revision} onOpenNote={app.openNote} onOpenEntity={app.openEntity} onNotice={app.notify} onChanged={state.refresh} onError={app.onError} onBeforeMutation={app.beforeMutation} /> : null;
  return <div ref={host} className={`ax-app${state.focusMode ? ' ax-focus-mode' : ''}`} data-section={section}>
    <Toolbar sidebarVisible={sidebarVisible} inspectorVisible={section === 'pad' ? padSplitVisible : inspectorVisible} canEdit={canEdit} showEditorTools={showEditor && (section !== 'tags' || !!session.note)} showInspectorToggle={section === 'pad' || inspectorApplicable} showNewNote={section !== 'pages' || !sidebarVisible} zoomScale={preferences.value.zoomScale} searchOpen={state.isGlobalSearchOpen} canGoBack={state.canNavigateBack} nodeFlowLabel={nodeFlowOrigin ? nodeFlowDisplayLabel(nodeFlowOrigin) || t('节点流图', 'Node Flow') : undefined} onSidebar={app.toggleSidebar} onInspector={toggleInspector} onBack={app.goBack} onNew={() => app.run(() => app.create('notes'))} onSearch={() => app.openSearch()} onEditorCommand={app.command} onConvertToPage={() => app.run(app.noteActions.convertToPage)} onCompileToPad={() => app.run(app.noteActions.compileToPad)} canConvertToPage={canEdit && !session.note?.isLocked} moreItems={more} />
    <div className="ax-workspace ax-shell-client">
      {!state.focusMode && <div className="ax-rail-host" style={{ width: metrics.railWidth }} data-workspace-focus="sidebar"><ActivityRail language={preferences.value.language} onLanguageChange={language => preferences.update({ language })} section={section} sidebarExpanded={sidebarVisible} onSectionChange={app.selectRail} onToggleSidebar={app.toggleSidebar} onSearch={() => app.openSearch()} onSettings={app.openSettings} onError={app.onError} /></div>}
      <aside className="ax-sidebar-host" hidden={!sidebarVisible} inert={!sidebarVisible} aria-hidden={!sidebarVisible} style={{ '--ax-sidebar-width': `${metrics.width}px` } as CSSProperties} data-workspace-focus="tree"><Sidebar section={section} attachmentKind={app.filter.attachmentKind ?? null} selectedId={selectedId} revision={state.revision} onSelect={app.onOpen} onSectionChange={app.changeSection} onChanged={state.refresh} onError={app.onError} onFilterChange={app.setFilter} onBeforeMutation={app.beforeMutation} onCreationDestinationChange={app.setCreationDestination} onVisibleNotesChange={app.setVisibleNoteIds} defaultSort={preferences.value.defaultSort} sortDirection={preferences.value.sortDirection} newNoteStartsWith={preferences.value.newNoteStartsWith} /></aside>
      {sidebarVisible && <div className="ax-sidebar-resizer" role="separator" aria-label={t('调整侧边栏宽度', 'Resize Sidebar')} aria-orientation="vertical" aria-valuemin={metrics.minWidth} aria-valuemax={metrics.maxWidth} aria-valuenow={Math.round(metrics.width)} tabIndex={0}
        onPointerDown={(event) => {
          if (event.button !== 0 || !event.isPrimary || drag.current) return;
          event.currentTarget.setPointerCapture(event.pointerId);
          drag.current = { pointerId: event.pointerId, startX: event.clientX, startWidth: metrics.width };
        }}
        onPointerMove={(event) => {
          const active = drag.current;
          if (!active || active.pointerId !== event.pointerId) return;
          const movement = event.clientX - active.startX;
          if (active.live === undefined && Math.abs(movement) < 1) return;
          active.live = Math.round(Math.max(metrics.minWidth, Math.min(metrics.maxWidth, active.startWidth + movement)));
          setLiveSidebar(active.live);
        }}
        onPointerUp={(event) => {
          const active = drag.current;
          if (!active || active.pointerId !== event.pointerId) return;
          cancelResize();
          if (event.currentTarget.hasPointerCapture(event.pointerId)) event.currentTarget.releasePointerCapture(event.pointerId);
          if (active.live !== undefined) persistSidebarWidth(active.live / Math.max(1, metrics.widthFactor));
        }}
        onLostPointerCapture={(event) => { if (drag.current?.pointerId === event.pointerId) cancelResize(); }}
        onPointerCancel={(event) => { if (drag.current?.pointerId === event.pointerId) cancelResize(); }}
        onKeyDown={(event) => {
          if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
          event.preventDefault();
          persistSidebarWidth(state.sidebarWidth + (event.key === 'ArrowLeft' ? -10 : 10));
        }} />}
      <main className="ax-detail" data-workspace-focus={showEditor ? 'editor' : section === 'pad' || section === 'map' ? 'canvas' : 'sidebar'}>
        {(padMounted || section === 'pad') && <div className="ax-studio-pane" hidden={section !== 'pad'} aria-hidden={section !== 'pad'} inert={section !== 'pad'}><PadWorkspace getTemplateFolderId={app.getTemplateFolderId} isActive={section === 'pad'} selectedId={state.selectedBySection.pad} onSelect={(id) => { if (section === 'pad') state.select(id); }} onOpenNote={app.openNoteFromNodeFlow} onSplitVisibilityChange={setPadSplitVisible} onActionNoteChange={app.setPadActionNote} /></div>}
        {section === 'map' && <MapWorkspace selectedId={selectedId} onSelect={state.select} onOpenNote={app.openNote} onActionNoteChange={app.setMapActionNote} />}
        {section === 'pages' && <PagesWorkspace selectedId={selectedId} onSelect={state.select} onOpenNote={app.openNote} />}
        {section === 'attachments' && <AttachmentView revision={state.revision} selectedId={selectedId} kind={app.filter.attachmentKind} showsCategoryTabs={!sidebarVisible}
          query={app.attachmentQuery} onQueryChange={app.setAttachmentQuery} onKindChange={attachmentKind => app.setFilter({ attachmentKind })}
          onSelect={state.select} onOpenNote={app.openAttachmentNote} onChanged={state.refresh} />}
        {section === 'trash' && <TrashView revision={state.revision} kind={app.filter.trashKind} onOpen={app.onOpen} onChanged={state.refresh} onBeforeMutation={app.beforeMutation} />}
        {app.notesActive && app.viewMode === 'gallery' && <GalleryView revision={state.revision} selectedId={selectedId} noteIds={app.visibleNoteIds} groupByDate={preferences.value.groupByDate} sort={preferences.value.defaultSort} direction={preferences.value.sortDirection} onSelect={(id) => app.run(() => app.navigate(section, id))} onOpen={app.openNote} onChanged={state.refresh} onBeforeMutation={app.beforeMutation} onError={app.onError} onLock={(id, mode = 'lock') => app.setPassword({ id, mode })} onOpenInNewWindow={(id) => app.run(() => app.openWindow(id))} />}
        {showEditor && <NotePane mainScene key={selectedId ?? 'empty'} note={session.note} selectedId={selectedId} scrollTargetId={state.activeTarget.id === selectedId ? state.activeTarget.subId ?? undefined : undefined} loading={session.loading} error={session.error} saveState={session.saveState} saveError={session.saveError} saveConflict={session.saveConflict} revision={state.revision} preferences={preferences.value} onChange={session.updateDocument} onRetry={session.reload} onRetrySave={() => app.run(session.retrySave)} onDiscardDraft={() => setDiscardDraft(true)} onSaveDraftAsNew={() => app.run(async () => { const id = await session.saveDraftAsNew(); app.openNote(id); })} onNew={() => app.run(() => app.create('notes'))} onSelectTag={app.selectTag} nativeAuthLabel={app.authentication.status?.method === 'touchId' ? 'Touch ID' : 'Windows Hello'} nativeUnlockBusy={app.nativeUnlockBusy} onNativeUnlock={app.authentication.status?.available && app.authentication.status.enabled && preferences.value.useBiometricsForLockedNotes ? () => app.run(app.unlockWithNativeAuth) : undefined} onUnlock={() => { if (selectedId) app.setPassword({ id: selectedId, mode: 'unlock' }); }} onRestore={() => app.run(() => app.mutateNote('note.restore'))} onOpen={app.onOpen} onError={app.onError} onChanged={state.refresh} />}
      </main>
      {showDrawer && <button type="button" className="ax-inspector-scrim" aria-label={t('关闭检查器', 'Close Inspector')} onClick={() => state.setInspectorVisible(false)} data-closing={drawer.closing || undefined} inert={drawer.closing} />}
      {(inspectorVisible || showDrawer) && <aside className={`ax-inspector-host${dockInspector ? '' : ' ax-inspector-drawer'}`} style={{ width: inspectorWidth }}
        data-closing={showDrawer && drawer.closing || undefined} inert={showDrawer && drawer.closing} onAnimationEnd={drawer.finishExit}>{inspector}</aside>}
    </div>
    {search.present && <GlobalSearch folderId={app.searchFolderId} onClose={() => state.setGlobalSearchOpen(false)} onOpen={app.onOpen} onNew={(kind) => app.run(() => app.create(kind))} onShortcuts={() => app.setShortcutsOpen(true)} onInspector={toggleInspector} closing={search.closing} onExit={search.finishExit} />}
    {app.settingsOpen && <SettingsPanel onImportFiles={app.importFiles} onImportFolder={app.importFolder} authentication={app.authentication} value={preferences.value} error={preferences.error} onChange={preferences.update} onClose={app.closeSettings} onChanged={state.refresh} onNotice={app.notify} onBeforeMutation={app.beforeMutation} onReload={preferences.reload} />}
    {app.templatesOpen && <TemplatesDialog revision={state.revision} getFolderId={app.getTemplateFolderId} sourceNoteId={canEdit ? session.note?.id : undefined} onClose={app.closeTemplates} onCreated={app.openNote} onChanged={state.refresh} onBeforeMutation={app.beforeMutation} />}
    {app.welcomeOpen && <WelcomeDialog onClose={app.welcome.close} busy={app.welcome.busy} error={app.welcome.error} />}
    {shortcuts.present && <ShortcutDialog onClose={() => app.setShortcutsOpen(false)} closing={shortcuts.closing} onExit={shortcuts.finishExit} />}
    {discardDraft && <ConfirmDialog title={t('重新载入已保存版本？', 'Reload the Saved Version?')} description={t('当前未保存的草稿会被后端最新版本替换。若要保留内容，请先保存为新笔记。', 'The unsaved draft will be replaced with the latest saved version. Save it as a new note first to keep your changes.')} confirmLabel={t('重新载入', 'Reload')} destructive onClose={() => setDiscardDraft(false)} onConfirm={async () => { await session.discardDraft(); }} />}
    {app.restoreOpen && <ConfirmDialog title={t('恢复工作区备份', 'Restore Workspace Backup')} description={t('恢复会替换当前工作区的笔记、页面、画板和设置。', 'Restoring replaces the notes, pages, pads and settings in this workspace.')} confirmLabel={t('选择备份…', 'Choose Backup…')} destructive onClose={() => app.setRestoreOpen(false)} onConfirm={app.restoreBackup} />}
    {app.password && <PasswordDialog mode={app.password.mode} passwordHint={app.master.hint} onClose={() => app.setPassword(null)} onSubmit={app.submitPassword} />}
    {app.deleting && <NoteDeleteDialog note={app.deleting} onClose={() => app.setDeleting(null)} onDeleted={(id) => { state.forgetEntity(id); state.refresh(); }} />}
    {app.notice && <div className={`ax-toast${app.notice.error ? ' ax-toast-error' : ''}`} role={app.notice.error ? 'alert' : 'status'}><span>{app.notice.text}</span><button type="button" className="ax-icon-button" aria-label={t('关闭', 'Dismiss')} onClick={() => app.setNotice(null)}><X size={14} /></button></div>}
    {preferences.error && !app.settingsOpen && <button type="button" className="ax-settings-error" onClick={app.openSettings} title={message(preferences.error)}>{t('设置加载失败 · 点击重试', 'Settings unavailable · Open to retry')}</button>}
  </div>;
}
