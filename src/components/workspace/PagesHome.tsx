import { useEffect, useMemo, useState } from 'react';
import { ChevronDown, ChevronRight, CircleEllipsis, FilePlus2, LayoutTemplate, ListChecks, Square, SquareCheck, Sun, Table2 } from 'lucide-react';
import { formatForDisplay } from '../common/formulaDisplay';
import { useWorkspaceStore } from '../../store';
import { workspaceApi } from './api';
import type { PageTodoSummary } from './api';
import type { BlockPage } from './domain';
import { PageBadge } from './PageNavigation';
import { getStudioPageKind, getStudioPageSpec } from './studioPageCatalog';
import { MenuRow, Popover, t } from './ui';

interface RecentNote { id: string; title: string; updatedAt: number }
interface Props {
  pages: BlockPage[];
  notes: RecentNote[];
  onCreatePage: () => void;
  onCreateDatabase: () => void;
  busy: boolean;
  onOpenPage: (id: string) => void;
  onOpenNote: (id: string) => void;
  onDailyBrief: () => void;
  onTemplates: () => void;
  onToggleTodo: (pageId: string, blockId: string) => Promise<void>;
  onError: (error: unknown) => void;
}
const compareUpdated = (a: { updatedAt: number }, b: { updatedAt: number }) => b.updatedAt - a.updatedAt;
const twoDigits = (number: number) => String(number).padStart(2, '0');

export function localDayKey(date: Date) {
  return [date.getFullYear(), twoDigits(date.getMonth() + 1), twoDigits(date.getDate())].join('-');
}

function relativeEdited(seconds: number, now: Date) {
  const date = new Date(seconds * 1000), age = Math.max(0, now.getTime() / 1000 - seconds);
  if (age < 60) return t('刚刚', 'Just now');
  const minutes = Math.floor(age / 60);
  if (minutes < 60) return t(`${minutes} 分钟前`, `${minutes}m ago`);
  const time = twoDigits(date.getHours()) + ':' + twoDigits(date.getMinutes());
  if (localDayKey(date) === localDayKey(now)) return t('今天 ' + time, 'Today ' + time);
  const yesterday = new Date(now);
  yesterday.setDate(now.getDate() - 1);
  if (localDayKey(date) === localDayKey(yesterday)) return t('昨天 ' + time, 'Yesterday ' + time);
  return new Intl.DateTimeFormat(t('zh-CN', 'en-US'), { month: t('numeric', 'short') as 'numeric' | 'short', day: 'numeric' }).format(date);
}

export function PageLibraryRow({ icon, title, detail, onOpen }: {
  icon?: string; title: string; detail?: string; onOpen: () => void;
}) {
  return <button className="ax-pages-recent-row" type="button" onClick={onOpen}>
    <span className="ax-pages-recent-icon"><PageBadge icon={icon} size={13} /></span>
    <strong>{formatForDisplay(title.trim() || t('无标题页面', 'Untitled Page'))}</strong>
    {detail && <small>{detail}</small>}
    <ChevronRight size={10} strokeWidth={2.5} />
  </button>;
}

export function PagesHome({ pages, notes, onCreatePage, onCreateDatabase, busy, onOpenPage, onOpenNote, onDailyBrief, onTemplates, onToggleTodo, onError }: Props) {
  const history = useWorkspaceStore(state => state.navigationHistory);
  const [showsTasks, setShowsTasks] = useState(false);
  const [todos, setTodos] = useState<PageTodoSummary[] | null>(null);
  const [saving, setSaving] = useState(false);
  useEffect(() => {
    if (!showsTasks) return;
    let current = true;
    void workspaceApi.pageTodos(12).then(rows => {
      if (current) setTodos(rows);
    }).catch(error => {
      if (current) { setTodos(prev => prev ?? []); onError(error); }
    });
    return () => { current = false; };
  }, [pages, showsTasks, onError]);

  const recent = useMemo(() => {
    const pageById = new Map(pages.map(page => [page.id, page]));
    const ids = new Set(history.slice().reverse().flatMap(entry => entry.section === 'pages' && entry.id && pageById.has(entry.id) ? [entry.id] : []));
    if (ids.size < 8) pages.slice().sort(compareUpdated).forEach(page => ids.add(page.id));
    const recentPages = Array.from(ids).slice(0, 8).map(id => ({ ...pageById.get(id)!, kind: 'page' as const }));
    return [...recentPages, ...notes.map(note => ({ ...note, kind: 'note' as const, icon: 'note.text' }))]
      .sort(compareUpdated).slice(0, 8);
  }, [pages, notes, history]);
  const now = new Date();

  return <main className="ax-pages-home ax-pages-overview">
    <div className="ax-pages-overview-body">
      <header>
        <h1>{t('页面', 'Pages')}</h1>
        <div className="ax-pages-overview-actions">
          <Popover title={t('页面工具', 'Page Tools')} label={<><CircleEllipsis size={13} /><span>{t('页面工具', 'Page Tools')}</span><ChevronDown size={9} /></>}
            className="ax-page-tools-trigger" align="end" width={198}>
            {close => <>
              <MenuRow icon={Sun} onClick={() => { close(); onDailyBrief(); }}>{t('今日手记', 'Daily Brief')}</MenuRow>
              <MenuRow icon={LayoutTemplate} onClick={() => { close(); onTemplates(); }}>{t('页面模板', 'Templates')}</MenuRow>
              <div className="ax-menu-divider" />
              <MenuRow icon={ListChecks} selected={showsTasks} onClick={() => { close(); setShowsTasks(!showsTasks); }}>{t('显示页面待办', 'Show Page To-dos')}</MenuRow>
              <div className="ax-menu-divider" />
              <MenuRow icon={FilePlus2} disabled={busy} onClick={() => { close(); onCreatePage(); }}>{t('新建页面', 'New Page')}</MenuRow>
              <MenuRow icon={Table2} disabled={busy} onClick={() => { close(); onCreateDatabase(); }}>{t('新建数据库', 'New Database')}</MenuRow>
            </>}
          </Popover>
        </div>
      </header>
      <section aria-label={t('最近编辑', 'Recently Edited')}>
        <h2>{t('最近编辑', 'Recently Edited')}</h2>
        {recent.length ? recent.map(entry => {
          const studioKind = entry.kind === 'page' ? getStudioPageKind(entry) : null;
          const kindLabel = entry.kind === 'note'
            ? t('笔记', 'Notes')
            : studioKind ? t(getStudioPageSpec(studioKind).menuLabelZh, getStudioPageSpec(studioKind).menuLabelEn) : t('块页面', 'Page');
          const rawTitle = entry.title.trim();
          const entryTitle = entry.kind === 'note' && (!rawTitle || rawTitle === 'New Note')
            ? t('无标题笔记', 'New Note')
            : entry.title;
          return <PageLibraryRow key={entry.kind + ':' + entry.id} icon={entry.icon} title={entryTitle}
            detail={kindLabel + ' · ' + relativeEdited(entry.updatedAt, now)}
            onOpen={() => entry.kind === 'note' ? onOpenNote(entry.id) : onOpenPage(entry.id)} />;
        }) : <p>{t('新建笔记或块页面后会显示在这里。', 'New notes or block pages will appear here.')}</p>}
      </section>
      {showsTasks && <section aria-label={t('页面待办', 'Page To-dos')}>
        <h2>{t('页面待办', 'Page To-dos')}</h2>
        {todos === null ? <p role="status">{t('正在载入待办…', 'Loading to-dos…')}</p>
          : !todos.length ? <p>{t('暂无页面待办。', 'No page to-dos yet.')}</p>
          : todos.slice(0, 12).map(todo => <div className={'ax-pages-todo-row' + (todo.checked ? ' is-checked' : '')} key={todo.targetPageId + ':' + todo.id}>
            <button type="button" disabled={saving || todo.locked}
              title={todo.locked ? t('页面已锁定，无法更改待办', 'Page is locked') : undefined}
              aria-label={todo.locked ? t('页面已锁定', 'Page is locked') : todo.checked ? t('标为未完成', 'Mark as Incomplete') : t('标为已完成', 'Mark as Completed')}
              onClick={() => {
                if (todo.locked) return;
                setSaving(true);
                void onToggleTodo(todo.targetPageId, todo.id).catch(onError).finally(() => setSaving(false));
              }}>{todo.checked ? <SquareCheck size={15} /> : <Square size={15} />}</button>
            <button type="button" onClick={() => onOpenPage(todo.pageId)}>{todo.text}</button>
          </div>)}
      </section>}
    </div>
  </main>;
}
