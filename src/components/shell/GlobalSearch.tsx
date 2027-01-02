import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import type { AnimationEventHandler, ReactNode } from 'react';
import { CircleX, Search } from 'lucide-react';
import { shortcutLabel } from '../../api';
import { Dialog } from '../common/Dialog';
import { Dropdown } from '../common/Dropdown';
import { ErrorState, LoadingState } from '../common/ResourceState';
import { formatForDisplay } from '../common/formulaDisplay';
import { useLanguage } from '../common/useLanguage';
import { OmniSymbol, resultSymbol } from './OmniSymbol';
import { useOmniResults } from './useOmniResults';
import type { OmniCategory, OmniResult } from './useOmniResults';
import { getStudioPageKind, getStudioPageSpec } from '../workspace/studioPageCatalog';
import './global-search.css';

interface Props {
  onClose: () => void; onOpen: (id: string, kind: string, subId?: string) => void; folderId?: string;
  initialQuery: string;
  onNew: (kind: 'notes' | 'pages' | 'pad' | 'map') => void;
  onShortcuts: () => void; onInspector: () => void;
  closing: boolean; onExit: AnimationEventHandler;
}
interface Command { id: string; title: string; subtitle: string; aliases: string[]; run: () => void; symbol: string; kind: string; }

// Dialog is portaled to body. Position relative to the actual content area,
// including layouts where the window toolbar wraps onto a second line.
function useWorkspaceBounds() {
  const ref = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    const backdrop = ref.current?.closest<HTMLElement>('.ax-dialog-backdrop');
    const workspace = document.querySelector<HTMLElement>('.ax-app > .ax-shell-client');
    if (!backdrop || !workspace) return;
    const align = () => {
      const rect = workspace.getBoundingClientRect();
      const topPad = Math.round(Math.min(140, Math.max(40, rect.height * 0.14)));
      Object.assign(backdrop.style, {
        top: rect.top + 'px', left: rect.left + 'px', width: rect.width + 'px', height: rect.height + 'px',
        padding: `${topPad}px 0 12px`,
      });
      backdrop.style.setProperty('--omni-height', Math.max(200, rect.height - topPad) + 'px');
    };
    const observer = new ResizeObserver(align);
    observer.observe(workspace);
    window.addEventListener('resize', align);
    align();
    return () => { observer.disconnect(); window.removeEventListener('resize', align); };
  }, []);
  return ref;
}

function HighlightText({ value, query }: { value: string; query: string }) {
  const needle = query.trim();
  if (!needle) return <>{value}</>;
  const lower = value.toLowerCase();
  const target = needle.toLowerCase();
  const parts: ReactNode[] = [];
  let start = 0;
  let idx = lower.indexOf(target, start);
  while (idx >= 0) {
    if (idx > start) parts.push(value.slice(start, idx));
    parts.push(<mark key={idx} className="ax-omni-hit">{value.slice(idx, idx + needle.length)}</mark>);
    start = idx + needle.length;
    idx = lower.indexOf(target, start);
  }
  if (start < value.length) parts.push(value.slice(start));
  return <>{parts}</>;
}

export function GlobalSearch({ onClose, onOpen, onNew, onShortcuts, onInspector, folderId, initialQuery, closing, onExit }: Props) {
  const t = useLanguage();
  const [query, setQuery] = useState(initialQuery);
  const [category, setCategory] = useState<OmniCategory>('all');
  const [selected, setSelected] = useState(0);
  // A second invocation can interrupt the exit animation before unmount.
  useLayoutEffect(() => {
    if (!closing) { setQuery(initialQuery); setCategory('all'); setSelected(0); }
  }, [closing, initialQuery]);
  const input = useRef<HTMLInputElement>(null);
  const host = useWorkspaceBounds();
  const commandMode = category === 'commands' || query.trimStart().startsWith('>');
  const scope = commandMode ? 'commands' : category;
  const { key, rows, waiting, stale, error, reload, mode, isCurrent } = useOmniResults(query.trim(), category, commandMode, folderId);
  const commands: Command[] = [
    { id: 'new-note', kind: 'note', symbol: 'square.and.pencil', title: t('新建笔记', 'New Note'), subtitle: shortcutLabel('N'), aliases: ['new note', 'create note', '新建笔记', '笔记'], run: () => onNew('notes') },
    { id: 'new-page', kind: 'page', symbol: 'doc.richtext', title: t('新建 Markdown + Math 页面', 'New Markdown + Math Page'), subtitle: shortcutLabel('N', { alt: true }), aliases: ['new page', 'markdown', 'math', '新建页面', '页面'], run: () => onNew('pages') },
    { id: 'new-pad', kind: 'canvas', symbol: 'rectangle.3.group', title: t('新建 Pad 节点流图', 'New Pad Diagram'), subtitle: 'Pad', aliases: ['new pad', 'diagram', 'drawio', '新建画板', '节点流图', '画板'], run: () => onNew('pad') },
    { id: 'new-map', kind: 'topology', symbol: 'point.3.connected.trianglepath.dotted', title: t('新建 Map 拓扑图谱', 'New Topology Map'), subtitle: 'Map', aliases: ['new map', 'topology', 'mindmap', '新建图谱', '拓扑图谱', '脑图'], run: () => onNew('map') },
    { id: 'shortcuts', kind: 'action', symbol: 'keyboard', title: t('打开快捷键速查表', 'Open Shortcut Cheat Sheet'), subtitle: shortcutLabel('/'), aliases: ['shortcuts', 'keyboard', 'hotkeys', '快捷键'], run: onShortcuts },
    { id: 'inspector', kind: 'action', symbol: 'sidebar.right', title: t('切换右侧检查器', 'Toggle Inspector'), subtitle: shortcutLabel('I', { alt: true }), aliases: ['inspector', 'split', 'outline', '检查器', '大纲', '分屏'], run: onInspector },
  ];
  const term = query.trim().replace(/^>\s*/, '').toLocaleLowerCase();
  const hits: (Command | OmniResult)[] = commandMode
    ? commands.filter((cmd) => !term || [cmd.title, cmd.subtitle, ...cmd.aliases].some((value) => value.toLocaleLowerCase().includes(term))) : rows;
  const count = hits.length;
  useEffect(() => setSelected((n) => Math.max(0, Math.min(count - 1, n))), [count]);
  useEffect(() => {
    if (!waiting && !stale) document.getElementById('ax-search-option-' + selected)?.scrollIntoView({ block: 'nearest' });
  }, [selected, waiting, stale, count]);
  const activate = (index: number) => {
    const hit = hits[index];
    if (waiting || !hit || (!('run' in hit) && !isCurrent())) return;
    onClose();
    if ('run' in hit) hit.run();
    else if (hit.kind === 'attachment') onOpen(hit.noteId, 'notes', hit.segmentId);
    else onOpen(hit.id, hit.kind);
  };
  // Enter during the debounce belongs only to this query and visibility generation.
  const submitted = useRef<{ key: object; index: number } | null>(null);
  useLayoutEffect(() => {
    const pending = submitted.current;
    if (!pending) return;
    if (pending.key !== key || closing) { submitted.current = null; return; }
    if (!isCurrent()) return;
    submitted.current = null;
    if (document.activeElement === input.current) activate(pending.index);
  });
  const categories: [OmniCategory, string][] = [
    ['all', t('全部', 'All')], ['notes', t('Notes 笔记', 'Notes')], ['workspace', t('Pages 页面', 'Pages')],
    ['canvas', t('Pad 与 Map', 'Pad & Map')], ['pad', t('Pad 画板', 'Pad')], ['map', t('Map 图谱', 'Map')],
    ['attachments', t('附件', 'Attachments')], ['commands', t('命令', 'Commands')],
  ];
  const badges: Record<OmniResult['kind'], string> = {
    note: t('笔记', 'Note'), page: t('页面', 'Page'), canvas: 'Pad', topology: 'Map', attachment: t('附件', 'File'),
  };
  const studioShortBadge: Record<string, string> = {
    html: 'HTML', markdown: 'MD', svg: 'SVG', latex: 'LaTeX', slides: 'Slides', data: 'Data',
  };
  const badgeFor = (item: OmniResult): string => {
    if (item.kind === 'page') {
      const studioKind = getStudioPageKind({ icon: item.icon });
      if (studioKind) return studioShortBadge[studioKind] ?? 'Page';
    }
    if (item.kind === 'canvas' && item.padKind === 'code') {
      return t('代码图表', 'Code');
    }
    if (item.kind === 'topology' && item.mapKind === 'mindmap') {
      return t('脑图', 'MindMap');
    }
    return badges[item.kind];
  };
  const subtitle = (item: OmniResult) => {
    switch (item.kind) {
      case 'note': return item.isLocked ? t('已加密', 'Locked') : item.snippet;
      case 'page': {
        if (item.snippet) return item.snippet;
        const studioKind = getStudioPageKind({ icon: item.icon });
        if (studioKind) {
          const spec = getStudioPageSpec(studioKind);
          return t(spec.menuLabelZh, spec.menuLabelEn);
        }
        return badges.page;
      }
      case 'canvas': {
        if (item.snippet) return item.snippet;
        if (item.padKind === 'code') {
          return item.diagramType
            ? t(`代码图表 · ${item.diagramType}`, `Code Diagram · ${item.diagramType}`)
            : t('代码图表', 'Code Diagram');
        }
        return t('Pad 节点流图', 'Pad Diagram');
      }
      case 'topology': {
        if (item.snippet) return item.snippet;
        if (item.mapKind === 'mindmap') {
          return item.nodeCount + t(' 节点 · ', item.nodeCount === 1 ? ' topic · ' : ' topics · ')
            + item.edgeCount + t(' 笔记', item.edgeCount === 1 ? ' note' : ' notes');
        }
        return item.nodeCount + t(' 节点 · ', item.nodeCount === 1 ? ' node · ' : ' nodes · ')
          + item.edgeCount + t(' 连线', item.edgeCount === 1 ? ' edge' : ' edges');
      }
      case 'attachment': return item.snippet;
    }
  };
  const placeholder = folderId ? t('搜索当前文件夹…', 'Search this folder…')
    : t('搜索笔记、页面、Pad、Map，或输入 > 执行命令…', 'Search Notes, Pages, Pad, Map, or type > for commands…');
  const changeQuery = (value: string) => { setSelected(0); setQuery(value); };
  const changeScope = (id: OmniCategory) => {
    if (id !== 'commands' && commandMode) setQuery(query.replace(/^\s*>\s*/, ''));
    setCategory(id);
    setSelected(0);
    input.current?.focus();
  };
  return <Dialog title={t('全局搜索', 'Global Search')} onClose={onClose} className="ax-search-dialog" closing={closing} onExit={onExit}>
    <div ref={host} className="ax-omni-search" data-workspace-focus="search" data-category={scope} data-mode={mode}>
      <div className="ax-omni-input">
        <Dropdown label={t('搜索范围', 'Search Scope')} align="start" width={184} className="ax-search-scope"
          trigger={commandMode ? <OmniSymbol name="terminal" size={17} /> : <Search size={17} strokeWidth={2.6} />}
          items={categories.map(([id, label]) => ({
            id, label, checked: scope === id, onSelect: () => changeScope(id),
          }))} />
        {scope !== 'all' && <button type="button" className="ax-omni-kind" onClick={() => changeScope('all')}>
          {categories.find(([id]) => id === scope)?.[1]} ×
        </button>}
        <input ref={input} data-autofocus value={query} onChange={(event) => changeQuery(event.target.value)}
          placeholder={placeholder} aria-label={t('搜索', 'Search')} role="combobox" aria-expanded="true" aria-controls="ax-search-results"
          aria-activedescendant={hits[selected] ? 'ax-search-option-' + selected : undefined} autoComplete="off"
          onKeyDown={(event) => {
            if (event.nativeEvent.isComposing || event.keyCode === 229) return;
            if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
              event.preventDefault();
              setSelected((n) => Math.max(0, Math.min(count - 1, n + (event.key === 'ArrowDown' ? 1 : -1))));
            }
            if (event.key === 'Enter') {
              event.preventDefault();
              if (waiting || stale) submitted.current = { key, index: selected };
              else activate(selected);
            }
          }} />
        {query && <button type="button" className="ax-omni-clear" aria-label={t('清除搜索', 'Clear Search')} onClick={() => { changeQuery(''); input.current?.focus(); }}><CircleX size={15} /></button>}
        <kbd>ESC</kbd>
      </div>
      <div className="ax-omni-results" id="ax-search-results" role="listbox" aria-busy={waiting || stale} data-stale={stale || undefined} data-empty={!waiting && !error && count === 0} style={stale ? { opacity: 0.55, pointerEvents: 'none' } : undefined}>
        {waiting ? <LoadingState /> : error ? <ErrorState error={error} onRetry={reload} /> : count === 0
          ? <div className="ax-omni-empty"><Search size={24} strokeWidth={1.3} />{t('未找到匹配结果', 'No matching results')}</div>
          : hits.map((entry, index) => {
            const cmd = 'run' in entry;
            const symbol = cmd ? entry.symbol : resultSymbol(entry);
            const rawDetail = cmd ? entry.subtitle : subtitle(entry);
            const detail = cmd ? rawDetail : formatForDisplay(rawDetail);
            const rawTitle = entry.kind === 'note' && (!entry.title || entry.title === 'New Note')
              ? t('无标题笔记', 'New Note')
              : entry.title || (entry.kind === 'page' ? t('无标题页面', 'Untitled Page') : t('无标题', 'Untitled'));
            const title = cmd ? rawTitle : formatForDisplay(rawTitle);
            return <button type="button" className="ax-omni-result" id={'ax-search-option-' + index} key={entry.kind + ':' + entry.id}
              data-kind={entry.kind} role="option" aria-selected={selected === index} disabled={!cmd && stale} aria-disabled={(!cmd && stale) || undefined} onPointerMove={() => { if (cmd || !stale) setSelected(index); }} onClick={() => activate(index)}>
              <span className="ax-omni-result-icon" aria-hidden="true"><OmniSymbol name={symbol} /></span>
              <span className="ax-omni-result-copy">
                <strong><HighlightText value={title} query={commandMode ? query.replace(/^\s*>\s*/, '') : query} /></strong>
                {detail && <small><HighlightText value={detail} query={commandMode ? query.replace(/^\s*>\s*/, '') : query} /></small>}
              </span>
              <span className="ax-omni-kind">{cmd ? t('命令', 'Command') : badgeFor(entry)}</span>
            </button>;
          })}
      </div>
    </div>
  </Dialog>;
}
