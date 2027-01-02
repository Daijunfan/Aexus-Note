import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import type { CSSProperties } from 'react';
import { CircleEllipsis, Paperclip, Settings, Tag, Trash2 } from 'lucide-react';
import { request } from '../../api';
import type { WorkspaceSection } from '../../types';
import { anchorAt, isMacPlatform, primaryKey, SidebarMenu, useSidebarLabels } from './ui';
import type { MenuAnchor, SidebarMenuItem } from './ui';
import './sidebar.css';

// ActivityRailView uses a 20 pt frame, with the filled paper symbol reserved
// for an expanded Notes selection. All contours follow the rail's ink colour.
function RailSymbol({ entry, active }: { entry: 'notes' | 'pad' | 'map'; active: boolean }) {
  return <svg viewBox="0 0 20 20" aria-hidden="true" focusable="false" fill="none" stroke="currentColor"
    strokeWidth={active ? 1.75 : 1.5} strokeLinejoin="round" strokeLinecap="round">
    {entry === 'notes' && (active
      ? <g fill="currentColor" stroke="none">
        <path d="M5.4 2.5v-.6Q5.4-.6 8-.6h4.4v4.7q0 1.8 1.8 1.8h4.6v8q0 2.5-2.6 2.5h-.5v-5.1q0-1.3-1-2.3L9.3 3.5q-.95-1-2.4-1Z" />
        <path d="M13.55-.35l5 5.1h-4.1q-.9 0-.9-.9Z" />
        <path d="M1.25 6.2q0-2.55 2.6-2.55h3.3v5.9q0 1.8 1.8 1.8h5.6v6.7q0 2.55-2.6 2.55h-8.1q-2.6 0-2.6-2.55Z" />
        <path d="M8.3 3.9l6 6.3H9.2q-.9 0-.9-.9Z" />
      </g>
      : <g>
        <path d="M6.1 1.9Q6.1.25 8 .25h5l5 5v8.5q0 1.9-1.65 1.9M13 .45v3.6q0 1.2 1.2 1.2h3.6" />
        <path d="M2 6.4q0-2 2-2h3.8l6 6v7.4q0 2-2 2H4q-2 0-2-2ZM7.8 4.65v4.55q0 1.2 1.2 1.2h4.55" />
      </g>)}
    {entry === 'pad' && <g>
      <rect x="1.7" y="1.1" width="16.6" height="5.45" rx="1.1" />
      <rect x="1.7" y="9.1" width="16.6" height="5.45" rx="1.1" />
      <path d="M10 6.55V9.1M10 14.55v2.5" />
      <path fill="currentColor" strokeWidth=".95" d="M7.85 16.7h4.3L10 19.55Z" />
    </g>}
    {entry === 'map' && <g>
      <circle cx="3.75" cy="5.4" r="2.1" />
      <circle cx="16.25" cy="5.4" r="2.1" />
      <circle cx="10" cy="14.6" r="2.1" />
      <g fill="currentColor" stroke="none">
        {[7.9, 10, 12.1].map(x => <circle key={x} cx={x} cy="5.4" r={active ? .77 : .68} />)}
        {[1, -1].map(side => <g key={side} transform={`translate(10 0) scale(${side} 1)`}>
          <circle cx="4.25" cy="8.3" r={active ? .77 : .68} />
          <circle cx="3.125" cy="10" r={active ? .77 : .68} />
          <circle cx="2" cy="11.7" r={active ? .77 : .68} />
        </g>)}
      </g>
    </g>}
  </svg>;
}

type RailLanguage = 'system' | 'zhHans' | 'en';

function GlobeIcon() {
  return <svg viewBox="0 0 16 16" stroke="currentColor" fill="none" strokeWidth="1.1" aria-hidden="true">
    <circle cx="8" cy="8" r="7.3" /><ellipse cx="8" cy="8" rx="3.65" ry="7.3" />
    <path d="M8 .7v14.6M.7 8h14.6M2 3.8q6 1.8 12 0M2 12.2q6-1.8 12 0" />
  </svg>;
}

function TemplateIcon() {
  return <svg viewBox="0 0 16 16" fill="none" stroke="currentColor" strokeWidth="1.2" strokeLinejoin="round" strokeLinecap="round" aria-hidden="true">
    <path d="M3.3 7.6V2.1q0-1.4 1.4-1.4h4.7l5 5v7q0 1.4-1.4 1.4H8M9.4.7v4q0 1 1 1h4" />
    <circle cx="3.8" cy="12.1" r="3.1" /><path d="M2.15 12.1h3.3M3.8 10.45v3.3" />
  </svg>;
}

export interface ActivityRailProps {
  section: WorkspaceSection;
  onSectionChange: (section: WorkspaceSection) => void;
  onSettings?: () => void;
  sidebarExpanded?: boolean;
  language?: string;
  onLanguageChange?: (language: RailLanguage) => Promise<void>;
  onError?: (message: string) => void;
  updateVersion?: string | null;
}
export function ActivityRail({ section, onSectionChange, onSettings, sidebarExpanded = true, language, onLanguageChange, onError, updateVersion }: ActivityRailProps) {
  const l = useSidebarLabels();
  const utilityKey = isMacPlatform() ? '⌃' : 'Ctrl+Alt+';
  const [menuAnchor, setMenuAnchor] = useState<MenuAnchor | null>(null);
  const [trashCount, setTrashCount] = useState(0);
  const [languageBusy, setLanguageBusy] = useState(false);
  const [languageError, setLanguageError] = useState<string | null>(null);
  const closeMenu = useCallback(() => setMenuAnchor(null), []);
  const generation = useRef(0);
  useLayoutEffect(() => {
    const replace = () => {
      generation.current += 1;
      setMenuAnchor(null); setLanguageBusy(false); setLanguageError(null); setTrashCount(0);
    };
    window.addEventListener('aexus:store-replaced', replace);
    return () => {
      generation.current += 1;
      window.removeEventListener('aexus:store-replaced', replace);
    };
  }, []);
  useEffect(() => {
    if (!menuAnchor) return;
    const owner = generation.current;
    let active = true;
    // The badge replaces the shortcut only when a positive count is available.
    void request<unknown[]>('trash.list').then(rows => {
      if (active && generation.current === owner) setTrashCount(rows.length);
    }).catch(() => { /* Keep the keyboard shortcut if this optional read fails. */ });
    return () => { active = false; };
  }, [menuAnchor]);
  const active = section === 'pages' ? 'notes' : section === 'smart-folders' ? 'tags' : section;
  const secondary = sidebarExpanded && ['tags', 'attachments', 'trash'].includes(active);
  const choose = (next: WorkspaceSection) => {
    onSectionChange(next);
  };
  const showUtility = (next: WorkspaceSection) => {
    if (active !== next || !sidebarExpanded) onSectionChange(next);
  };
  const selectedLanguage = language === 'en' ? 'en' : language === 'zhHans' || language === 'zh' ? 'zhHans' : 'system';
  const setLanguage = async (next: RailLanguage) => {
    if (!onLanguageChange || languageBusy || (next === selectedLanguage && !languageError)) return;
    const owner = generation.current;
    setLanguageBusy(true); setLanguageError(null);
    try {
      await onLanguageChange(next);
    } catch (error) {
      if (generation.current !== owner) return;
      const message = error instanceof Error ? error.message : String(error);
      setLanguageError(message); onError?.(message);
    } finally { if (generation.current === owner) setLanguageBusy(false); }
  };
  const languageRow = (value: RailLanguage, label: string): SidebarMenuItem => ({
    label, icon: <GlobeIcon />, selected: selectedLanguage === value, disabled: languageBusy || !onLanguageChange,
    onSelect: () => { void setLanguage(value); },
  });
  const items: SidebarMenuItem[] = [
    { label: l('标签与智能文件夹', 'Tags & Smart Folders'), icon: <Tag />, shortcut: utilityKey + '5', selected: sidebarExpanded && active === 'tags', onSelect: () => showUtility('tags') },
    { label: l('附件中心', 'Attachments'), icon: <Paperclip />, shortcut: utilityKey + '4', selected: sidebarExpanded && active === 'attachments', onSelect: () => showUtility('attachments') },
    { label: l('最近删除', 'Recently Deleted'), icon: <Trash2 />, shortcut: trashCount > 0 ? String(trashCount) : utilityKey + '6', selected: sidebarExpanded && active === 'trash', onSelect: () => showUtility('trash') },
    { type: 'separator' },
    { label: l('从模板新建笔记…', 'New Note from Template…'), icon: <TemplateIcon />, onSelect: () => onSectionChange('templates') },
    { type: 'separator' }, { type: 'label', label: l('语言 / Language', 'Language / 语言') },
    languageRow('system', l('跟随系统', 'System')), languageRow('zhHans', '简体中文'), languageRow('en', 'English'),
  ];
  const primaryEntries = [
    { section: 'notes', label: 'Notes', help: l('Notes · 主笔记与知识中枢', 'Notes · Knowledge Hub') + ' (' + utilityKey + '1)' },
    { section: 'pad', label: 'Pad', help: 'Pad · ' + l('笔记内部元素图解画台', 'Internal Note Diagram Pad') + ' (' + utilityKey + '2)' },
    { section: 'map', label: 'Map', help: 'Map · ' + l('跨笔记拓扑图谱与脑图', 'Cross-Note Topology & Mind Map') + ' (' + utilityKey + '3)' },
  ] as const;
  const activeEntry = primaryEntries.findIndex(entry => entry.section === active);
  return <nav className="ax-activity-rail" aria-label={l('工作区', 'Workspace')}>
    <div className="ax-rail-primary" data-selected={activeEntry >= 0} data-expanded={sidebarExpanded}
      style={{ '--ax-rail-active-index': Math.max(0, activeEntry) } as CSSProperties}>
      <span className="ax-rail-indicator" aria-hidden="true" />
      <span className="ax-rail-backdrop" aria-hidden="true" />
      {primaryEntries.map(entry => {
        const selected = active === entry.section;
        return <button type="button" key={entry.section} className={'ax-rail-entry' + (selected ? sidebarExpanded ? ' is-active' : ' is-collapsed-selection' : '')}
          title={entry.help} aria-label={entry.help} aria-current={selected ? 'page' : undefined} onClick={() => choose(entry.section)}>
          <span className="ax-rail-entry-pill"><RailSymbol entry={entry.section} active={selected && sidebarExpanded} /><span>{entry.label}</span></span>
        </button>;
      })}
    </div>
    <div className="ax-rail-utilities">
      <button type="button" className={'ax-rail-utility' + (secondary || menuAnchor ? ' is-active' : '')} title={l('更多视图、模板与语言切换', 'More Views, Templates & Language')}
        aria-label={l('更多视图', 'More Views')} aria-haspopup="menu" aria-expanded={menuAnchor !== null}
        onKeyDown={event => {
          if (event.nativeEvent.isComposing || (event.key !== 'ArrowDown' && event.key !== 'ArrowUp')) return;
          event.preventDefault(); event.stopPropagation();
          setTrashCount(0);
          setMenuAnchor({ ...anchorAt(event.currentTarget, true), trigger: event.currentTarget, initialFocus: event.key === 'ArrowUp' ? 'last' : 'first' });
        }}
        onClick={event => {
          const anchor: MenuAnchor = { ...anchorAt(event.currentTarget, true), trigger: event.currentTarget, initialFocus: event.detail === 0 ? 'first' : 'pointer' };
          setTrashCount(0);
          setMenuAnchor(current => current ? null : anchor);
        }}><span><CircleEllipsis strokeWidth={secondary || menuAnchor ? 2.1 : 1.7} aria-hidden="true" /></span></button>
      <button type="button" className={'ax-rail-utility' + (updateVersion ? ' has-update-badge' : '')}
        title={(updateVersion ? l(`有新版本 v${updateVersion} 可用 · `, `Update v${updateVersion} available · `) : '') + l('偏好设置', 'Settings') + ' (' + primaryKey() + ',)'}
        aria-label={updateVersion ? l(`偏好设置（有新版本 v${updateVersion}）`, `Settings (Update v${updateVersion} available)`) : l('偏好设置', 'Settings')}
        onClick={() => onSettings ? onSettings() : onSectionChange('settings')}><span><Settings strokeWidth={1.7} aria-hidden="true" /></span></button>
    </div>
    {languageError && <div className="ax-sidebar-rail-error" role="alert" title={languageError}>{l('语言切换失败', 'Language change failed')}</div>}
    {menuAnchor && <SidebarMenu anchor={menuAnchor} items={items} onClose={closeMenu} width={280} railLabel={l('更多视图', 'More Views')} />}
  </nav>;
}
export default ActivityRail;
