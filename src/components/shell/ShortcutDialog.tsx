import { useState } from 'react';
import type { AnimationEventHandler } from 'react';
import { Keyboard, Search, X } from 'lucide-react';
import { shortcutLabel } from '../../api/platform';
import { Dialog } from '../common/Dialog';
import { useLanguage } from '../common/useLanguage';
import { isMac } from '../common/models';
import './shortcuts.css';

export function ShortcutDialog({ onClose, closing, onExit }: { onClose: () => void; closing: boolean; onExit: AnimationEventHandler }) {
  const t = useLanguage();
  const [query, setQuery] = useState('');
  const sections = [
    { id: 'navigation', title: t('导航与工作区', 'Navigation'), items: [
      [shortcutLabel('K'), t('全局快速搜索 / 命令面板', 'Global Omni-Search & Commands')],
      [isMac() ? '⌃1' : 'Ctrl+Alt+1', t('切换到 Notes 笔记', 'Switch to Notes')],
      [isMac() ? '⌃2' : 'Ctrl+Alt+2', t('切换到 Pad 节点流图', 'Switch to Pad')],
      [isMac() ? '⌃3' : 'Ctrl+Alt+3', t('切换到 Map 拓扑图谱', 'Switch to Map')],
      [isMac() ? '⌃4' : 'Ctrl+Alt+4', t('切换到附件库', 'Switch to Attachments')],
      [isMac() ? '⌃5' : 'Ctrl+Alt+5', t('切换到标签与智能文件夹', 'Switch to Tags & Smart Folders')],
      [isMac() ? '⌃6' : 'Ctrl+Alt+6', t('切换到最近删除', 'Switch to Trash')],
      [shortcutLabel('I', { alt: true }), t('显示/隐藏检查器（Pad 下为笔记分屏）', 'Toggle Inspector (Split Note Pane in Pad)')],
      [shortcutLabel('J'), t('打开/收起 AI 右侧边栏', 'Toggle AI Right Sidebar')],
      [shortcutLabel('/'), t('快捷键速查表', 'Shortcut Cheat Sheet')],
      [shortcutLabel(','), t('偏好设置', 'Settings')],
    ] },
    { id: 'editing', title: t('笔记与编辑', 'Notes & Editing'), items: [
      [shortcutLabel('N'), t('在当前视图新建（笔记 / 画板 / 图谱）', 'New in Current View (Note / Pad / Map)')],
      [isMac() ? '⌃⌥⌘N' : shortcutLabel('N', { alt: true, shift: true }), t('打开快速笔记浮窗', 'Open Quick Note')],
      [['B', 'I', 'U'].map((key) => shortcutLabel(key)).join(' / '), t('粗体 / 斜体 / 下划线', 'Bold / Italic / Underline')],
      [shortcutLabel('F'), t('页内查找与替换', 'Find & Replace')],
      [['+', '-', '0'].map((key) => shortcutLabel(key)).join(' / '), t('缩放界面或选中字号', 'Zoom UI or Selection Size')],
      ['/', t('呼出斜杠块菜单', 'Slash Command Menu')],
      ['[[', t('插入双链笔记引用', 'Insert WikiLink')],
    ] },
    { id: 'canvas', title: t('Pad 与 Map 画布', 'Pad & Map Canvas'), items: [
      [t('双击', 'Double Click'), t('编辑节点/连线标签，或打开绑定笔记', 'Edit Node/Edge or Open Bound Note')],
      [t('拖拽手柄', 'Drag Handle'), t('拖拽单手柄直连节点或新建节点', 'Drag Connector Handle to Link / Spawn')],
      ['Delete', t('删除选中节点或连线', 'Delete Selected Node or Edge')],
    ] },
  ];
  const term = query.trim().toLocaleLowerCase();
  const visible = sections.map((section) => ({ ...section, items: section.items.filter(([keys, label]) => !term || keys.toLocaleLowerCase().includes(term) || label.toLocaleLowerCase().includes(term)) })).filter((section) => section.items.length > 0);
  return <Dialog title={t('快捷键速查表', 'Keyboard Shortcuts')} onClose={onClose} className="ax-shortcut-dialog" closing={closing} onExit={onExit}>
    <header className="ax-shortcut-header"><Keyboard size={15} /><h2>{t('快捷键速查表', 'Keyboard Shortcuts')}</h2><label className="ax-search-field"><Search size={12} /><input data-autofocus value={query} onChange={(event) => setQuery(event.target.value)} placeholder={t('筛选快捷键…', 'Filter shortcuts…')} aria-label={t('筛选快捷键', 'Filter Shortcuts')} /></label><button type="button" className="ax-icon-button" aria-label={t('关闭', 'Close')} onClick={onClose}><X size={12} /></button></header>
    <div className="ax-shortcut-sections">{visible.length > 0 ? visible.map((section) => <section key={section.id}><h3>{section.title}</h3><dl>{section.items.map(([keys, label]) => <div key={keys}><dt>{label}</dt><dd><kbd>{keys}</kbd></dd></div>)}</dl></section>)
      : <p className="ax-shortcut-empty" role="status">{t('没有匹配的快捷键', 'No matching shortcuts')}</p>}</div>
  </Dialog>;
}
