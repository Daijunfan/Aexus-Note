import { ArrowUpRight, BookOpen, Copy, FileDown, FileText, Focus, Globe, Grid2X2, KeyRound, Keyboard, Link, LockKeyhole, Printer, Search, Sparkles, Trash2, UnlockKeyhole } from 'lucide-react';
import { getPlatform, shortcutLabel } from '../../api';
import type { MenuItem } from '../common/Dropdown';
import { modifierLabel } from '../common/models';
import { dispatchWorkspaceCommand } from '../../store';
import { useLanguage } from '../common/useLanguage';
import type { useAppController } from './useAppController';

export function useMoreActions(app: ReturnType<typeof useAppController>): MenuItem[] {
  const t = useLanguage();
  const modifier = modifierLabel();
  const note = app.sceneActionNote;
  const gallery = app.notesActive && app.viewMode === 'gallery' && !app.state.focusMode;
  const items: MenuItem[] = [
    { id: 'workspace', section: t('工作区', 'Workspace') },
    { id: 'templates', label: t('从模板新建笔记…', 'New Note from Template…'), icon: <BookOpen size={15} />, onSelect: app.openTemplates },
    { id: 'view', label: gallery ? t('切换到编辑器视图', 'Switch to Editor View') : t('切换到画廊视图', 'Switch to Gallery View'), icon: gallery ? <FileText size={15} /> : <Grid2X2 size={15} />, shortcut: modifier + (gallery ? '1' : '2'), onSelect: () => app.changeView(gallery ? 'list' : 'gallery') },
    { id: 'focus', label: app.state.focusMode ? t('退出专注模式', 'Exit Focus Mode') : t('进入专注模式', 'Enter Focus Mode'), icon: <Focus size={15} />, checked: app.state.focusMode, shortcut: shortcutLabel('D', { alt: true }), onSelect: app.toggleFocus },
    { id: 'guide-divider', separator: true },
    { id: 'guide', section: t('搜索与指南', 'Search & Guide') },
    { id: 'search', label: t('全局搜索…', 'Global Search…'), icon: <Search size={15} />, shortcut: modifier + 'K', onSelect: () => app.openSearch() },
    { id: 'shortcuts', label: t('快捷键指南…', 'Keyboard Shortcuts…'), icon: <Keyboard size={15} />, shortcut: modifier + '/', onSelect: () => app.setShortcutsOpen(true) },
    { id: 'welcome', label: t('欢迎与功能导览…', 'Welcome & Tour…'), icon: <Sparkles size={15} />, onSelect: () => app.setWelcomeOpen(true) },
  ];
  if (!note) return items;
  items.push({ id: 'security-divider', separator: true }, { id: 'security', section: t('安全与锁定', 'Security & Lock') });
  if (note.isLocked) {
    if (note.isUnlocked) items.push({ id: 'close-locked', label: t('锁定全部加密笔记', 'Lock All Notes'), icon: <LockKeyhole size={15} />, shortcut: modifier + 'L', onSelect: () => app.run(app.noteActions.closeLockedNotes) });
    items.push({ id: 'remove-lock', label: t('移除锁定…', 'Remove Lock…'), icon: <UnlockKeyhole size={15} />, onSelect: () => app.setPassword({ id: note.id, mode: 'remove' }) });
  } else items.push({ id: 'lock', label: t('锁定笔记', 'Lock Note'), icon: <LockKeyhole size={15} />, disabled: note.isDeleted, onSelect: () => app.setPassword({ id: note.id, mode: 'lock' }) });
  items.push({
    id: 'master-password', icon: <KeyRound size={15} />,
    label: app.master.configured === null ? t('主密码…', 'Master Password…')
      : app.master.configured ? t('更改主密码…', 'Change Password…') : t('设置主密码…', 'Set Password…'),
    onSelect: app.openMasterPassword,
  });
  const readable = !note.isDeleted && !note.isRedacted && (!note.isLocked || note.isUnlocked);
  items.push({ id: 'share-divider', separator: true }, { id: 'share', section: t('分享与操作', 'Share & Actions') });
  if (readable) items.push({ id: 'copy-markdown', label: t('复制为 Markdown', 'Copy as Markdown'), icon: <Copy size={15} />, onSelect: () => app.run(app.noteActions.copyMarkdown) });
  items.push(
    { id: 'copy-link', label: t('复制深层链接', 'Copy Deep Link'), icon: <Link size={15} />, onSelect: () => app.run(app.noteActions.copyDeepLink) },
    { id: 'open-window', label: t('在新窗口中打开', 'Open in New Window'), icon: <ArrowUpRight size={15} />, onSelect: () => app.run(() => app.openWindow(note.id)) },
  );
  if (readable) items.push(
    { id: 'print', label: t('打印 / 存储为 PDF…', 'Print / Save as PDF…'), icon: <Printer size={15} />, shortcut: modifier + 'P', onSelect: () => app.run(app.noteActions.printCurrent) },
    { id: 'export-divider', separator: true }, { id: 'export', section: t('导出笔记', 'Export Note') },
    { id: 'markdown', label: 'Markdown (.md)', icon: <FileText size={15} />, shortcut: '.md', onSelect: () => app.run(() => app.exportActive('markdown')) },
    { id: 'html', label: 'HTML (.html)', icon: <Globe size={15} />, shortcut: '.html', onSelect: () => app.run(() => app.exportActive('html')) },
    { id: 'pdf', label: 'PDF (.pdf)', icon: <FileDown size={15} />, shortcut: '.pdf', onSelect: () => app.run(app.noteActions.exportPdf) },
    { id: 'rtf', label: t('富文本 (.rtf)', 'Rich Text (.rtf)'), icon: <FileText size={15} />, shortcut: '.rtf', onSelect: () => app.run(() => app.exportActive('rtf')) },
    { id: 'text', label: t('纯文本 (.txt)', 'Plain Text (.txt)'), icon: <FileText size={15} />, shortcut: '.txt', onSelect: () => app.run(() => app.exportActive('text')) },
  );
  items.push({ id: 'delete-divider', separator: true }, { id: 'delete', label: note.isDeleted ? t('永久删除', 'Delete Permanently') : t('删除笔记', 'Move to Trash'), icon: <Trash2 size={15} />, shortcut: getPlatform() === 'macos' ? '⌘⌫' : 'Delete', danger: true, onSelect: () => {
    if (gallery) { app.run(() => dispatchWorkspaceCommand('gallery.deleteSelection')); return; }
    const title = note.title || (note.isLocked ? t('已锁定笔记', 'Locked Note') : t('无标题笔记', 'Untitled Note'));
    app.setDeleting({ id: note.id, title, permanent: note.isDeleted, updatedAt: 'updatedAt' in note && typeof note.updatedAt === 'number' ? note.updatedAt : undefined });
  } });
  return items;
}
