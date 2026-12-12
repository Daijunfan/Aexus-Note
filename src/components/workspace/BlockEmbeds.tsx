import { createContext, useContext, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { withWorkspaceWriteBarrier } from '../../store';
import type { ReactNode } from 'react';
import { ArrowUpRight, Copy, FileText, Globe, Link2, Network, Plus, RefreshCw, Table2, Trash2 } from 'lucide-react';
import katex from 'katex';
import { writeText } from '@tauri-apps/plugin-clipboard-manager';
import { workspaceRequest as request } from './api';
import { workspaceApi } from './api';
import type { BlockPage, PageBlock, WorkspaceDatabase } from './domain';
import { BLOCK_CODE_LANGUAGES, defaultColumns, defaultConfig, makeBlock, newId, object } from './domain';
import type { BlockFocusTarget, BlockTextSelection } from './RichBlockInput';
import { cloneBlock, headingList } from './blockTreeModel';
import { PageDatabaseEmbed } from './PageDatabaseEmbed';
import { EntityIcon, IconButton, MenuRow, Popover, Select, t } from './ui';
import { createBlockJournal, useBlockHistory } from './useBlockHistory';
import type { BlockChange } from './useBlockHistory';
import { createDraftState, useDurableDraft } from './useDurableDraft';
import { retryEntityWrites } from './persistence';
import { assertWorkspaceGeneration, workspaceGeneration } from './lifecycle';
import 'katex/dist/katex.min.css';

export type DeferredHeading = ReturnType<typeof headingList>[number];
export const DeferredHeadingsContext = createContext<DeferredHeading[] | null>(null);

function sharedSource(page: BlockPage) {
  return { page, state: createDraftState(page), journal: createBlockJournal() };
}
type SharedSource = ReturnType<typeof sharedSource>;

export interface BlockContext {
  sources: Map<string, Promise<SharedSource>>;
  pageId: string; pages: BlockPage[]; databases: WorkspaceDatabase[]; allBlocks: PageBlock[]; revealBlockId?: string;
  onOpenPage: (id: string) => void; onOpenNote?: (id: string) => void; onOpenMap: (id: string) => void;
  onError: (error: unknown) => void; onCatalogChange: () => void;
}
export interface BlockEmbedProps {
  block: PageBlock; update: BlockChange<PageBlock>; context: BlockContext; focused?: boolean; unwrap?: (blocks: PageBlock[]) => void;
  onRemove?: () => void; readOnly?: boolean;
}
export function CodeBlock({ block, update, context, focused = false, readOnly = false, focusTarget, onEdit, onFocus, onSelect }: BlockEmbedProps & {
  focusTarget?: BlockFocusTarget;
  onEdit: (text: string, before: BlockTextSelection, group: symbol) => void;
  onFocus: () => void; onSelect: (selection: BlockTextSelection) => void;
}) {
  const wrapRef = useRef<HTMLDivElement>(null);
  const inputRef = useRef<HTMLTextAreaElement>(null);
  const prior = useRef({ from: 0, to: 0 });
  const typing = useRef<{ group: symbol; kind: string; caret: number } | null>(null);
  useLayoutEffect(() => {
    const input = inputRef.current;
    if (!focused || readOnly || !input) return;
    if (!wrapRef.current?.contains(document.activeElement)) input.focus({ preventScroll: true });
    if (focusTarget && 'from' in focusTarget) input.setSelectionRange(focusTarget.from, focusTarget.to);
  }, [focused, readOnly, focusTarget]);
  const lines = block.text.split('\n').length;
  const baseOptions = BLOCK_CODE_LANGUAGES.map(([value, label]) => ({ value, label: value === 'text' ? t('纯文本', label) : label }));
  const known = new Set(BLOCK_CODE_LANGUAGES.map(([value]) => value));
  const options = block.codeLanguage && !known.has(block.codeLanguage)
    ? [...baseOptions, { value: block.codeLanguage, label: block.codeLanguage }]
    : baseOptions;
  return <div ref={wrapRef} className="ax-code-block"><div className="ax-code-toolbar">
    <Select value={block.codeLanguage} options={options} onChange={codeLanguage => update({ ...block, codeLanguage })} label={t('代码语言', 'Code language')} />
    <label className="ax-check-line"><input type="checkbox" checked={block.showLineNumbers} onChange={event => update({ ...block, showLineNumbers: event.target.checked })} />{t('行号', 'Line numbers')}</label>
    <label className="ax-check-line"><input type="checkbox" checked={block.wrapCode} onChange={event => update({ ...block, wrapCode: event.target.checked })} />{t('自动换行', 'Wrap')}</label>
    <IconButton icon={Copy} label={t('复制代码', 'Copy code')} onClick={() => {
      const write = async () => { if ('__TAURI_INTERNALS__' in window) { await writeText(block.text); } else await navigator.clipboard.writeText(block.text); };
      void write().catch(context.onError);
    }} />
  </div><div className="ax-code-input-wrap">
    {block.showLineNumbers && <div className="ax-code-line-numbers" aria-hidden="true">{Array.from({ length: lines }, (_, index) => <span key={index}>{index + 1}</span>)}</div>}
    <textarea ref={inputRef} readOnly={readOnly} value={block.text} rows={Math.max(2, lines)} wrap={block.wrapCode ? 'soft' : 'off'} spellCheck={false} aria-label={t('代码', 'Code')}
      onFocus={onFocus} onBlur={() => { typing.current = null; }}
      onSelect={event => {
        const { selectionStart: from, selectionEnd: to } = event.currentTarget;
        if (from !== to || from !== typing.current?.caret) typing.current = null;
        prior.current = { from, to }; onSelect(prior.current);
      }}
      onChange={event => {
        const { inputType: kind } = event.nativeEvent as InputEvent;
        const { value, selectionStart: caret } = event.currentTarget;
        const previous = typing.current, before = prior.current;
        const group = previous?.kind === kind && previous?.caret === before.from ? previous.group : Symbol();
        typing.current = ['insertText', 'deleteContentBackward', 'deleteContentForward'].includes(kind) ? { group, kind, caret } : null;
        onEdit(value, before, group);
        prior.current = { from: caret, to: caret }; onSelect(prior.current);
      }} onKeyDown={event => {
        if (event.key !== 'Tab' || event.nativeEvent.isComposing) return;
        event.preventDefault(); const target = event.currentTarget, from = target.selectionStart, to = target.selectionEnd;
        const text = block.text.slice(0, from) + '    ' + block.text.slice(to);
        update({ ...block, text, richRuns: [] }); requestAnimationFrame(() => { target.selectionStart = target.selectionEnd = from + 4; });
      }} /></div></div>;
}
export function EquationBlock({ block, update }: BlockEmbedProps) {
  const [editing, setEditing] = useState(!block.text);
  const result = useMemo(() => { try { return katex.renderToString(block.text, { displayMode: true, throwOnError: false, trust: false, strict: 'ignore' }); } catch { return ''; } }, [block.text]);
  return <div className="ax-equation-block"><button className="ax-equation-preview" onClick={() => setEditing(value => !value)} aria-label={t('编辑公式', 'Edit equation')}>
    {block.text ? <span dangerouslySetInnerHTML={{ __html: result }} /> : <span className="ax-muted">{t('添加 LaTeX 公式…', 'Add a LaTeX equation…')}</span>}
  </button>{editing && <textarea value={block.text} rows={2} aria-label="LaTeX" spellCheck={false}
    placeholder="E = mc^2" onChange={event => update({ ...block, text: event.target.value, richRuns: [] })} />}</div>;
}
function tableRows(block: PageBlock): string[][] {
  try { const raw: unknown = JSON.parse(block.metadata.tableRowsJSON ?? '[]');
    if (Array.isArray(raw) && raw.length && raw.every(row => Array.isArray(row))) return raw.map(row => (row as unknown[]).map(cell => String(cell ?? '')));
  } catch { /* Invalid imported table metadata remains untouched until a deliberate edit. */ }
  return [['', '', ''], ['', '', ''], ['', '', '']];
}
export function SimpleTable({ block, update }: BlockEmbedProps) {
  const rows = tableRows(block), count = Math.max(1, ...rows.map(row => row.length));
  const save = (next: string[][]) => update({ ...block, metadata: { ...block.metadata, tableRowsJSON: JSON.stringify(next) } });
  return <div className="ax-simple-table"><div className="ax-simple-table-tools">
    <label className="ax-check-line"><input type="checkbox" checked={block.metadata.tableHasHeaderRow !== '0'}
      onChange={event => update({ ...block, metadata: { ...block.metadata, tableHasHeaderRow: event.target.checked ? '1' : '0' } })} />{t('标题行', 'Header row')}</label>
    <button onClick={() => save([...rows, Array.from({ length: count }, () => '')])}><Plus size={12} />{t('行', 'Row')}</button>
    <button onClick={() => save(rows.map(row => [...row, '']))}><Plus size={12} />{t('列', 'Column')}</button>
  </div><div className="ax-simple-table-scroll"><table><tbody>{rows.map((row, rowIndex) => <tr key={rowIndex} className={rowIndex === 0 && block.metadata.tableHasHeaderRow !== '0' ? 'is-heading' : ''}>
    {Array.from({ length: count }, (_, columnIndex) => <td key={columnIndex}><input value={row[columnIndex] ?? ''} aria-label={t(`第 ${rowIndex + 1} 行，第 ${columnIndex + 1} 列`, `Row ${rowIndex + 1}, column ${columnIndex + 1}`)}
      onChange={event => save(rows.map((candidate, index) => index === rowIndex ? Array.from({ length: count }, (_, column) => column === columnIndex ? event.target.value : candidate[column] ?? '') : candidate))} />
      {rowIndex === 0 && count > 1 && <button className="ax-table-remove-column" title={t('删除列', 'Remove column')}
        onClick={() => save(rows.map(candidate => candidate.filter((_, index) => index !== columnIndex)))}><Trash2 size={10} /></button>}</td>)}
    <td className="ax-simple-table-row-action">{rows.length > 1 && <IconButton icon={Trash2} label={t('删除行', 'Remove row')} onClick={() => save(rows.filter((_, index) => index !== rowIndex))} />}</td>
  </tr>)}</tbody></table></div></div>;
}
export function InlineDatabaseBlock(props: BlockEmbedProps) {
  const { block, context, readOnly, onRemove } = props;
  const owner = useRef(workspaceGeneration());
  const mounted = useRef(false), latest = useRef(props), creating = useRef(false);
  const [busy, setBusy] = useState(false);
  const awaitingCatalog = useRef<string | null>(null);
  const selected = block.inlineDatabaseId?.toUpperCase();
  const database = selected ? context.databases.find(value => value.id.toUpperCase() === selected) : undefined;
  useLayoutEffect(() => {
    mounted.current = true;
    return () => { mounted.current = false; };
  }, []);
  useLayoutEffect(() => {
    latest.current = props;
    if (database) awaitingCatalog.current = null;
  });

  // Creation returns a real ID before the page catalog refresh can include it.
  // Once it has appeared, removing that database restores the original chooser.
  const id = database?.id ?? (selected && selected === awaitingCatalog.current ? block.inlineDatabaseId : undefined);
  if (id) return <PageDatabaseEmbed key={id} {...props} id={id} />;
  if (readOnly) return <div className="ax-embed-placeholder">{t('尚未选择数据库', 'No database selected')}</div>;

  const editable = () => mounted.current && owner.current === workspaceGeneration() && !latest.current.readOnly
    && latest.current.context.pageId === context.pageId && latest.current.block.id === block.id
    && latest.current.block.type === 'inlineDatabase' && latest.current.block.inlineDatabaseId === block.inlineDatabaseId;
  const connect = (target: WorkspaceDatabase) => {
    if (!editable()) return;
    const current = latest.current;
    current.update({ ...current.block, inlineDatabaseId: target.id, text: target.title });
  };
  const create = async () => {
    if (creating.current || !editable()) return;
    creating.current = true; setBusy(true);
    try {
      await withWorkspaceWriteBarrier(async () => {
        if (!editable()) return;
        const current = latest.current;
        const created = await workspaceApi.createDatabase({
          title: current.block.text || t('项目跟踪表', 'Project Tracker'), parentPageId: current.context.pageId,
          icon: 'tablecells', colorHex: '#007AFF', defaultViewType: 'table', columns: defaultColumns(), advancedConfig: defaultConfig(),
        });
        if (!editable()) return;
        awaitingCatalog.current = created.id.toUpperCase();
        connect(created);
        latest.current.context.onCatalogChange();
      });
    } catch (reason) {
      if (mounted.current && owner.current === workspaceGeneration()) latest.current.context.onError(reason);
    } finally {
      creating.current = false;
      if (mounted.current && owner.current === workspaceGeneration()) setBusy(false);
    }
  };
  return <div className="ax-embed-placeholder" aria-busy={busy}><div><Table2 size={16} /><strong>{t('内嵌多视图数据库', 'Inline Multi-View Database')}</strong><span />
    <button type="button" className="ax-text-button" disabled={busy} onClick={() => void create()}><Plus size={13} />{t('新建数据库', 'Create New Database')}</button>
    {onRemove && <IconButton icon={Trash2} disabled={busy} label={t('移除此数据库块', 'Remove this database block')} onClick={onRemove} />}</div>
    <p>{t('在页面内直接使用表格、看板、时间轴、列表、日历与画廊视图。', 'Use Table, Board, Timeline, List, Calendar and Gallery directly in this page.')}</p>
    <div className="ax-embed-choices">{context.databases.map(value => <button type="button" key={value.id} disabled={busy} onClick={() => connect(value)}>
      <EntityIcon icon={value.icon} database size={12} />{value.title}</button>)}</div>
  </div>;
}
export function ReferenceBlock({ block, update, context }: BlockEmbedProps) {
  const deferredHeadings = useContext(DeferredHeadingsContext);
  const [maps, setMaps] = useState<{ id: string; title: string }[]>([]);
  useEffect(() => {
    if (block.type !== 'mindMapEmbed' || block.embeddedEntityId) return;
    let cancelled = false; void request<unknown[]>('mindmap.list').then(values => {
      if (!cancelled) setMaps(values.map(value => { const raw = object(value); return { id: String(raw.id), title: String(raw.title ?? raw.name ?? '') }; }));
    }).catch(context.onError);
    return () => { cancelled = true; };
  }, [block.type, block.embeddedEntityId]);
  if (block.type === 'tableOfContents') {
    const headings = deferredHeadings ?? headingList(context.allBlocks);
    return <nav className="ax-page-toc" aria-label={t('页面目录', 'Table of contents')}><strong>{t('目录', 'Table of Contents')}</strong>
      {headings.length ? headings.map(heading => <button key={heading.id} style={{ paddingInlineStart: (heading.level - 1) * 14 }} onClick={() => document.getElementById('ax-block-' + heading.id)?.scrollIntoView({ block: 'center', behavior: 'smooth' })}>{heading.title || t('无标题', 'Untitled')}</button>)
        : <span className="ax-muted">{t('添加一级、二级或三级标题后将自动生成目录。', 'Add H1, H2 or H3 headings to generate a table of contents.')}</span>}</nav>;
  }
  if (block.type === 'subpageLink') {
    const page = context.pages.find(value => value.id === block.targetPageId);
    const open = async () => {
      if (block.targetPageId) { context.onOpenPage(block.targetPageId); return; }
      const child = await workspaceApi.createPage({ parentPageId: context.pageId, title: block.text || '', blocks: [makeBlock()] });
      update({ ...block, targetPageId: child.id, text: child.title }); context.onCatalogChange(); context.onOpenPage(child.id);
    };
    return <div className="ax-page-reference"><button className="ax-reference-main" onClick={() => void open().catch(context.onError)}><EntityIcon icon={page?.icon} size={16} />
      <strong>{page?.title || block.text || t('无标题子页面', 'Untitled Subpage')}</strong><ArrowUpRight size={12} /></button>
      <Popover label={<Link2 size={12} />} title={t('关联已有页面', 'Link Existing Page')}>{close => context.pages.filter(value => value.id !== context.pageId).map(candidate =>
        <MenuRow key={candidate.id} icon={FileText} onClick={() => { update({ ...block, targetPageId: candidate.id, text: candidate.title }); close(); }}>{candidate.title || t('无标题', 'Untitled')}</MenuRow>)}</Popover></div>;
  }
  if (block.type === 'mindMapEmbed') return <div className="ax-map-reference"><Network size={22} /><div><input value={block.text}
    placeholder={t('思维导图标题…', 'Mind map title…')} aria-label={t('思维导图标题', 'Mind map title')} onChange={event => update({ ...block, text: event.target.value })} />
    <small>{block.metadata.summary || t('结构化思维导图引用', 'Structured Mind Map Reference')}</small></div>
    {block.embeddedEntityId ? <button className="ax-text-button" onClick={() => context.onOpenMap(block.embeddedEntityId!)}>{t('打开导图', 'Open Map')}<ArrowUpRight size={12} /></button>
      : <Select value="" label={t('选择导图', 'Choose Map')} options={[{ value: '', label: t('选择导图…', 'Choose map…') }, ...maps.map(value => ({ value: value.id, label: value.title }))]}
        onChange={id => { const map = maps.find(value => value.id === id); if (map) update({ ...block, embeddedEntityId: map.id, text: map.title }); }} />}</div>;
  const raw = block.bookmarkURL?.trim() ?? '', url = raw.includes('://') ? raw : raw ? 'https://' + raw : '';
  const safeURL = /^https?:\/\//i.test(url) ? url : '';
  return <div className="ax-bookmark-block"><Globe size={20} /><div><input value={block.text} placeholder={t('书签标题', 'Bookmark title')}
    aria-label={t('书签标题', 'Bookmark title')} onChange={event => update({ ...block, text: event.target.value })} />
    <input value={block.bookmarkURL ?? ''} placeholder="https://example.com" aria-label={t('书签网址', 'Bookmark URL')} onChange={event => update({ ...block, bookmarkURL: event.target.value })} /></div>
    {safeURL && <a href={safeURL} target="_blank" rel="noopener noreferrer" aria-label={t('打开网页', 'Open web page')}><ArrowUpRight size={15} /></a>}</div>;
}
// Older conversions left the original rich text on the wrapper.
function syncedChildren(block: PageBlock, children: PageBlock[]) {
  return block.text ? [{ ...makeBlock('paragraph', block.text), richRuns: block.richRuns }, ...children] : children;
}
type SyncedBlockProps = BlockEmbedProps & {
  children: (blocks: PageBlock[], onChange: BlockChange, source?: ReturnType<typeof useBlockHistory>['tree']) => ReactNode;
};
function SyncedContent({ source, block, update, context, children, unwrap, readOnly }: SyncedBlockProps & { source: SharedSource }) {
  // The core propagates a saved hidden source to every mirror in the same transaction.
  const saver = (next: BlockPage) => workspaceApi.savePage(next);
  const { draft, change, flush, status } = useDurableDraft(source.page, saver, context.onError, undefined, source.state);
  const root = useRef<HTMLDivElement>(null);
  const { tree, onKeyDownCapture } = useBlockHistory(draft, change, root, !!readOnly, source.journal);
  const owner = useRef(workspaceGeneration());
  const retry = async () => { assertWorkspaceGeneration(owner.current); await retryEntityWrites(); assertWorkspaceGeneration(owner.current); await flush(); };
  const mirror = async (targetId: string) => {
    await flush(); assertWorkspaceGeneration(owner.current); const target = await workspaceApi.page(targetId);
    const linked = { ...makeBlock('syncedBlock'), syncedSourceId: draft.id, children: structuredClone(draft.blocks) };
    await workspaceApi.savePage({ ...target, blocks: [...target.blocks, linked] }); context.onCatalogChange();
  };
  return <div className="ax-synced-block" ref={root} data-block-history onKeyDownCapture={onKeyDownCapture}><header><RefreshCw size={12} /><strong>{t('同步块', 'Synced Block')}</strong><span />
    {status === 'error' ? <button className="ax-text-button" onClick={() => void retry().catch(context.onError)}>{t('重新载入并重试保存', 'Reload and Retry Save')}</button>
      : status === 'saving' && <small role="status">{t('正在同步…', 'Syncing…')}</small>}
    <Popover align="end" title={t('同步选项', 'Sync Options')} label={t('同步选项', 'Sync Options')}>
      {close => <><div className="ax-menu-heading">{t('同步镜像到页面', 'Sync Mirror to Page')}</div>
        {context.pages.filter(value => value.id !== context.pageId && value.id !== draft.id).map(page => <MenuRow key={page.id}
          onClick={() => { void mirror(page.id).catch(context.onError); close(); }}>{page.title || t('无标题', 'Untitled')}</MenuRow>)}
        <div className="ax-menu-divider" /><MenuRow onClick={() => {
          void flush().then(() => { const children = syncedChildren(block, draft.blocks.map(cloneBlock)); if (unwrap) unwrap(children); else update({ ...block, text: '', richRuns: [], syncedSourceId: null, children }); }).catch(context.onError); close();
        }}>{t('取消此处同步', 'Unsync Here')}</MenuRow></>}
    </Popover></header>
    {children(draft.blocks, tree.onChange, tree)}
  </div>;
}
export function SyncedBlock({ block, update, context, children, unwrap, readOnly }: SyncedBlockProps) {
  const [source, setSource] = useState<SharedSource | null>(null);
  const [failed, setFailed] = useState(false);
  const id = block.syncedSourceId;
  useEffect(() => {
    if (!id) { setSource(null); setFailed(false); return; }
    if (source?.page.id === id || failed) return;
    let cancelled = false;
    const loading = context.sources.get(id) ?? workspaceApi.page(id).then(sharedSource);
    context.sources.set(id, loading);
    void loading.then(value => {
      if (!cancelled) setSource(value);
    }).catch(error => {
      if (context.sources.get(id) === loading) context.sources.delete(id);
      if (!cancelled) { setFailed(true); context.onError(error); }
    });
    return () => { cancelled = true; };
  }, [id, source, failed, context.sources]);
  if (id) return source?.page.id === id
    ? <SyncedContent key={id} source={source} block={block} update={update} context={context} unwrap={unwrap} readOnly={readOnly}>{children}</SyncedContent>
    : <div className="ax-synced-block" role="status">{failed
      ? <button onClick={() => setFailed(false)}>{t('重试载入同步块', 'Retry loading synced block')}</button>
      : t('正在载入同步块…', 'Loading synced block…')}</div>;
  const activate = async () => {
    const blocks = syncedChildren(block, block.children);
    const page = await workspaceApi.createPage({ title: 'Synced Block ' + newId().slice(0, 8), properties: { _syncedSource: 'true' },
      blocks: blocks.length ? blocks : [makeBlock()] });
    const created = sharedSource(page);
    context.sources.set(page.id, Promise.resolve(created));
    update({ ...block, text: '', richRuns: [], syncedSourceId: page.id, children: page.blocks }); setSource(created);
  };
  return <div className="ax-synced-block"><header><RefreshCw size={12} /><strong>{t('同步块', 'Synced Block')}</strong><span />
    <button className="ax-text-button" onClick={() => void withWorkspaceWriteBarrier(activate).catch(context.onError)}>{t('启用跨页面同步', 'Enable Page Sync')}</button></header>
    {children(block.children, (next, selection, id, group) => update({ ...block, children: next }, selection, id, group))}</div>;
}
