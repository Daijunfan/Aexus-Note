import { createContext, useContext, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { registerWorkspaceFlush, withWorkspaceWriteBarrier } from '../../store';
import type { ReactNode } from 'react';
import { ArrowUpRight, Copy, FileText, Globe, Link2, Network, Plus, RefreshCw, Table2, Trash2 } from 'lucide-react';
import katex from 'katex';
import { writeClipboardText } from '../common/clipboard';
import { formatForDisplay } from '../common/formulaDisplay';
import { isImeEvent, isModKey } from '../common/keyboard';
import { RichTableEditor } from '../editor/RichTableEditor';
import { reconcilePageDraft, workspaceApi, workspaceRequest } from './api';
import { createStudioPageInit, STUDIO_PAGE_SPECS, type StudioPageKind } from './studioPageCatalog';
import type { BlockPage, PageBlock, WorkspaceDatabase } from './domain';
import { BLOCK_CODE_LANGUAGES, defaultColumns, defaultConfig, makeBlock, newId } from './domain';
import type { BlockFocusTarget, BlockTextSelection } from './RichBlockInput';
import { cloneBlock, headingList } from './blockTreeModel';
import { PageDatabaseEmbed } from './PageDatabaseEmbed';
import { EntityIcon, IconButton, MenuRow, Popover, Select, t } from './ui';
import { createBlockJournal, useBlockHistory } from './useBlockHistory';
import type { BlockChange } from './useBlockHistory';
import { createDraftState, useDurableDraft } from './useDurableDraft';
import { acknowledged, discardEntityWrite, hasPendingOrFailedWrite, retryEntityWrites } from './persistence';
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
  beforeFlush?: Set<() => void>;
  insideSynced?: boolean;
  insideNote?: boolean;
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
  const pendingSelectionRef = useRef<{ from: number; to: number } | null>(null);
  const typing = useRef<{ group: symbol; kind: string; caret: number } | null>(null);
  const [composingText, setComposingText] = useState<string | null>(null);
  const composingRef = useRef(false);
  const composingValueRef = useRef<string | null>(null);
  const composeStartSel = useRef<BlockTextSelection>({ from: 0, to: 0 });
  const mountedRef = useRef(true);
  useEffect(() => { mountedRef.current = true; return () => { mountedRef.current = false; }; }, []);
  const latestCodeRef = useRef({ readOnly, text: block.text, onEdit });
  latestCodeRef.current = { readOnly, text: block.text, onEdit };
  const flushComposing = () => {
    if (!composingRef.current) return;
    composingRef.current = false;
    const finalValue = composingValueRef.current;
    composingValueRef.current = null;
    if (mountedRef.current) setComposingText(null);
    if (finalValue !== null && !latestCodeRef.current.readOnly && finalValue !== latestCodeRef.current.text) {
      latestCodeRef.current.onEdit(finalValue, composeStartSel.current, Symbol());
    }
  };
  useEffect(() => registerWorkspaceFlush(() => {
    flushComposing();
  }, { priority: -5 }), []);
  useEffect(() => {
    const registry = context.beforeFlush;
    if (!registry) return;
    const handler = () => { flushComposing(); };
    registry.add(handler);
    return () => { registry.delete(handler); };
  }, [context.beforeFlush]);
  useEffect(() => () => { flushComposing(); }, []);
  useLayoutEffect(() => {
    const pending = pendingSelectionRef.current;
    const input = inputRef.current;
    if (!pending || !input) return;
    pendingSelectionRef.current = null;
    input.setSelectionRange(pending.from, pending.to);
    prior.current = pending;
    onSelect(pending);
  }, [block.text, onSelect]);
  useLayoutEffect(() => {
    const input = inputRef.current;
    if (!focused || readOnly || !input) return;
    if (!wrapRef.current?.contains(document.activeElement)) input.focus({ preventScroll: true });
    if (focusTarget && 'from' in focusTarget) input.setSelectionRange(focusTarget.from, focusTarget.to);
  }, [focused, readOnly, focusTarget]);
  const displayText = composingText ?? block.text;
  const lines = displayText.split('\n').length;
  const baseOptions = BLOCK_CODE_LANGUAGES.map(([value, label]) => ({ value, label: value === 'text' ? t('纯文本', label) : label }));
  const known = new Set(BLOCK_CODE_LANGUAGES.map(([value]) => value));
  const options = block.codeLanguage && !known.has(block.codeLanguage)
    ? [...baseOptions, { value: block.codeLanguage, label: block.codeLanguage }]
    : baseOptions;
  return <div ref={wrapRef} className="ax-code-block"><div className="ax-code-toolbar">
    <Select disabled={readOnly} value={block.codeLanguage} options={options} onChange={codeLanguage => update({ ...block, codeLanguage })} label={t('代码语言', 'Code language')} />
    <label className="ax-check-line"><input type="checkbox" disabled={readOnly} checked={block.showLineNumbers} onChange={event => update({ ...block, showLineNumbers: event.target.checked })} />{t('行号', 'Line numbers')}</label>
    <label className="ax-check-line"><input type="checkbox" disabled={readOnly} checked={block.wrapCode} onChange={event => update({ ...block, wrapCode: event.target.checked })} />{t('自动换行', 'Wrap')}</label>
    <IconButton icon={Copy} label={t('复制代码', 'Copy code')} onClick={() => {
      void writeClipboardText(displayText).catch(context.onError);
    }} />
  </div><div className="ax-code-input-wrap">
    {block.showLineNumbers && !block.wrapCode && <div className="ax-code-line-numbers" aria-hidden="true">{Array.from({ length: lines }, (_, index) => <span key={index}>{index + 1}</span>)}</div>}
    <textarea ref={inputRef} readOnly={readOnly} value={displayText} rows={Math.max(2, lines)} wrap={block.wrapCode ? 'soft' : 'off'} spellCheck={false} aria-label={t('代码', 'Code')}
      onFocus={onFocus}
      onBlur={event => {
        typing.current = null;
        if (composingRef.current) {
          composingRef.current = false;
          composingValueRef.current = null;
          const finalValue = event.currentTarget.value;
          setComposingText(null);
          if (!readOnly && finalValue !== block.text) onEdit(finalValue, composeStartSel.current, Symbol());
        }
      }}
      onCompositionStart={event => {
        composingRef.current = true;
        composingValueRef.current = event.currentTarget.value;
        typing.current = null;
        composeStartSel.current = { from: event.currentTarget.selectionStart, to: event.currentTarget.selectionEnd };
        setComposingText(event.currentTarget.value);
      }}
      onCompositionEnd={event => {
        composingRef.current = false;
        composingValueRef.current = null;
        typing.current = null;
        const { value, selectionStart: caret } = event.currentTarget;
        setComposingText(null);
        if (!readOnly && value !== block.text) onEdit(value, composeStartSel.current, Symbol());
        prior.current = { from: caret, to: caret }; onSelect(prior.current);
      }}
      onSelect={event => {
        if (composingRef.current) return;
        const { selectionStart: from, selectionEnd: to } = event.currentTarget;
        if (from !== to || from !== typing.current?.caret) typing.current = null;
        prior.current = { from, to }; onSelect(prior.current);
      }}
      onChange={event => {
        if (composingRef.current || (event.nativeEvent as InputEvent).isComposing) {
          composingRef.current = true;
          composingValueRef.current = event.currentTarget.value;
          setComposingText(event.currentTarget.value);
          return;
        }
        const { inputType: kind } = event.nativeEvent as InputEvent;
        const { value, selectionStart: caret } = event.currentTarget;
        const previous = typing.current, before = prior.current;
        const group = previous?.kind === kind && previous?.caret === before.from ? previous.group : Symbol();
        typing.current = ['insertText', 'deleteContentBackward', 'deleteContentForward'].includes(kind) ? { group, kind, caret } : null;
        onEdit(value, before, group);
        prior.current = { from: caret, to: caret }; onSelect(prior.current);
      }} onKeyDown={event => {
        if (readOnly || event.key !== 'Tab' || event.metaKey || event.ctrlKey || event.altKey || isImeEvent(event)) return;
        event.preventDefault();
        const target = event.currentTarget, from = target.selectionStart, to = target.selectionEnd;
        const src = block.text;
        typing.current = null;
        if (!event.shiftKey && from === to) {
          const text = src.slice(0, from) + '    ' + src.slice(to);
          pendingSelectionRef.current = { from: from + 4, to: from + 4 };
          onEdit(text, { from, to }, Symbol());
          return;
        }
        const lineStart = from === 0 ? 0 : src.lastIndexOf('\n', from - 1) + 1;
        const endAnchor = to > from && src[to - 1] === '\n' ? to - 1 : to;
        const lineEndRaw = src.indexOf('\n', endAnchor);
        const lineEnd = lineEndRaw < 0 ? src.length : lineEndRaw;
        const selectedLines = src.slice(lineStart, lineEnd).split('\n');
        let firstDelta = 0, totalDelta = 0;
        const updated = selectedLines.map((line, idx) => {
          if (event.shiftKey) {
            const match = line.match(/^(?:\t| {1,4})/);
            const removed = match ? match[0].length : 0;
            if (idx === 0) firstDelta = -removed;
            totalDelta -= removed;
            return line.slice(removed);
          }
          if (idx === 0) firstDelta = 4;
          totalDelta += 4;
          return '    ' + line;
        }).join('\n');
        const nextText = src.slice(0, lineStart) + updated + src.slice(lineEnd);
        if (nextText === src) return;
        const nextFrom = Math.max(lineStart, from + firstDelta);
        const nextTo = Math.max(nextFrom, to + totalDelta);
        pendingSelectionRef.current = { from: nextFrom, to: nextTo };
        onEdit(nextText, { from, to }, Symbol());
      }} /></div></div>;
}
export function EquationBlock({ block, update, readOnly }: BlockEmbedProps) {
  const [editing, setEditing] = useState(!block.text && !readOnly);
  const result = useMemo(() => { try { return katex.renderToString(block.text, { displayMode: true, throwOnError: false, trust: false, strict: 'ignore' }); } catch { return ''; } }, [block.text]);
  const showEditor = editing && !readOnly;
  const preview = block.text ? <span dangerouslySetInnerHTML={{ __html: result }} /> : <span className="ax-muted">{t('添加 LaTeX 公式…', 'Add a LaTeX equation…')}</span>;
  return <div className="ax-equation-block">{readOnly
    ? <div className="ax-equation-preview">{preview}</div>
    : <button type="button" className="ax-equation-preview" onClick={() => setEditing(value => !value)} aria-label={t('编辑公式', 'Edit equation')}>{preview}</button>}
    {showEditor && <textarea value={block.text} rows={2} aria-label="LaTeX" spellCheck={false}
    placeholder="E = mc^2" onChange={event => update({ ...block, text: event.target.value, richRuns: [] })}
    onKeyDown={event => {
      if (isImeEvent(event)) return;
      if (event.key === 'Escape' || (event.key === 'Enter' && isModKey(event))) {
        event.preventDefault();
        event.stopPropagation();
        setEditing(false);
      }
    }} />}</div>;
}
function tableRows(block: PageBlock): string[][] {
  try { const raw: unknown = JSON.parse(block.metadata.tableRowsJSON ?? '[]');
    if (Array.isArray(raw) && raw.length && raw.every(row => Array.isArray(row))) return raw.map(row => (row as unknown[]).map(cell => String(cell ?? '')));
  } catch { /* Invalid imported table metadata remains untouched until a deliberate edit. */ }
  return [['', '', ''], ['', '', ''], ['', '', '']];
}
function tableRichRows(block: PageBlock): unknown {
  if (!block.metadata.tableRichRowsJSON) return undefined;
  try {
    const raw: unknown = JSON.parse(block.metadata.tableRichRowsJSON);
    if (Array.isArray(raw)) return raw;
  } catch { /* Fall back to hydrating plain rows cleanly. */ }
  return undefined;
}
function tableNumberArray(raw?: string): number[] | undefined {
  if (!raw) return undefined;
  try {
    const parsed: unknown = JSON.parse(raw);
    if (Array.isArray(parsed)) return parsed.map(v => (typeof v === 'number' && Number.isFinite(v) ? v : 0));
  } catch { /* ignore invalid persisted sizes */ }
  return undefined;
}
function tableJsonObject(raw?: string): unknown {
  if (!raw) return undefined;
  try {
    return JSON.parse(raw);
  } catch { /* ignore invalid persisted object */ }
  return undefined;
}
export function SimpleTable({ block, update, context, readOnly }: BlockEmbedProps) {
  const rows = useMemo(() => tableRows(block), [block.metadata.tableRowsJSON]);
  const richRows = useMemo(() => tableRichRows(block), [block.metadata.tableRichRowsJSON]);
  const columnWidths = useMemo(() => tableNumberArray(block.metadata.tableColumnWidthsJSON), [block.metadata.tableColumnWidthsJSON]);
  const rowHeights = useMemo(() => tableNumberArray(block.metadata.tableRowHeightsJSON), [block.metadata.tableRowHeightsJSON]);
  const cellColors = useMemo(() => tableJsonObject(block.metadata.tableCellColorsJSON), [block.metadata.tableCellColorsJSON]);
  const cellSpans = useMemo(() => tableJsonObject(block.metadata.tableCellSpansJSON), [block.metadata.tableCellSpansJSON]);
  const hasHeaderRow = block.metadata.tableHasHeaderRow !== '0';
  const typingGroupRef = useRef<{ key: string; token: symbol } | null>(null);
  return (
    <RichTableEditor
      variant="page"
      rows={rows}
      richRows={richRows}
      hasHeaderRow={hasHeaderRow}
      columnWidths={columnWidths}
      rowHeights={rowHeights}
      cellColors={cellColors}
      cellSpans={cellSpans}
      readOnly={!!readOnly}
      beforeFlush={context.beforeFlush}
      onOpenNote={context.onOpenNote}
      onChange={(next, streaming, cellKey) => {
        if (readOnly) return;
        let group: symbol;
        if (streaming) {
          const groupKey = cellKey ?? "table";
          if (!typingGroupRef.current || typingGroupRef.current.key !== groupKey) {
            typingGroupRef.current = { key: groupKey, token: Symbol() };
          }
          group = typingGroupRef.current.token;
        } else {
          typingGroupRef.current = null;
          group = Symbol();
        }
        update({
          ...block,
          metadata: {
            ...block.metadata,
            tableRowsJSON: JSON.stringify(next.rows),
            tableRichRowsJSON: JSON.stringify(next.richRows),
            ...(next.hasHeaderRow !== undefined ? { tableHasHeaderRow: next.hasHeaderRow ? '1' : '0' } : {}),
            ...(next.columnWidths !== undefined ? { tableColumnWidthsJSON: JSON.stringify(next.columnWidths) } : {}),
            ...(next.rowHeights !== undefined ? { tableRowHeightsJSON: JSON.stringify(next.rowHeights) } : {}),
            ...(next.cellColors !== undefined ? { tableCellColorsJSON: JSON.stringify(next.cellColors) } : {}),
            ...(next.cellSpans !== undefined ? { tableCellSpansJSON: JSON.stringify(next.cellSpans) } : {}),
          },
        }, undefined, block.id, group);
      }}
    />
  );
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
  const id = database?.id ?? (selected && (context.insideNote || selected === awaitingCatalog.current) ? block.inlineDatabaseId : undefined);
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
          title: current.block.text || t('项目跟踪表', 'Project Tracker'),
          ...(current.context.insideNote ? { parentNoteId: current.context.pageId } : { parentPageId: current.context.pageId }),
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
export function ReferenceBlock({ block, update, context, readOnly }: BlockEmbedProps) {
  const deferredHeadings = useContext(DeferredHeadingsContext);
  if (block.type === 'tableOfContents') {
    const headings = deferredHeadings ?? headingList(context.allBlocks);
    return <nav className="ax-page-toc" aria-label={t('页面目录', 'Table of contents')}><strong>{t('目录', 'Table of Contents')}</strong>
      {headings.length ? headings.map(heading => <button key={heading.id} style={{ paddingInlineStart: (heading.level - 1) * 14 }} onClick={event => (event.currentTarget.closest('.ax-note-editor')?.querySelector('[data-paragraph-id="' + CSS.escape(heading.id) + '"]') ?? document.getElementById('ax-block-' + heading.id))?.scrollIntoView({ block: 'center', behavior: 'smooth' })}>{formatForDisplay(heading.title) || t('无标题', 'Untitled')}</button>)
        : <span className="ax-muted">{t('添加一级、二级或三级标题后将自动生成目录。', 'Add H1, H2 or H3 headings to generate a table of contents.')}</span>}</nav>;
  }
  if (block.type === 'subpageLink') {
    const page = context.pages.find(value => value.id === block.targetPageId);
    const create = async (kind: StudioPageKind) => {
      const init = createStudioPageInit(kind, t('中文', 'EN') === '中文');
      const child = await workspaceRequest<{ id: string }>('tree.create', {
        ...init, title: block.text || init.title, kind: 'notion',
        parent: { kind: context.insideNote ? 'notes' : 'notion', id: context.pageId },
      });
      update({ ...block, targetPageId: child.id, text: block.text || init.title });
      context.onCatalogChange();
      context.onOpenPage(child.id);
    };
    const title = page?.title || block.text || t('无标题子页面', 'Untitled Subpage');
    return <div className="ax-page-reference">
      {block.targetPageId || readOnly
        ? <button className="ax-reference-main" disabled={!block.targetPageId} onClick={() => context.onOpenPage(block.targetPageId!)}>
          <EntityIcon icon={page?.icon} size={16} /><strong>{title}</strong><ArrowUpRight size={12} /></button>
        : <Popover label={block.text || t('新建子页面', 'New Subpage')} title={t('新建子页面', 'New Subpage')}>
          {close => STUDIO_PAGE_SPECS.map(spec => <MenuRow key={spec.kind}
            onClick={() => { close(); void create(spec.kind).catch(context.onError); }}>{t(spec.menuLabelZh, spec.menuLabelEn)}</MenuRow>)}
        </Popover>}
      {!readOnly && context.pages.some(item => item.id !== context.pageId) && <Popover label={<Link2 size={12} />} title={t('关联已有页面', 'Link Existing Page')}>{close => context.pages.filter(value => value.id !== context.pageId).map(candidate =>
        <MenuRow key={candidate.id} icon={FileText} onClick={() => { update({ ...block, targetPageId: candidate.id, text: candidate.title }); close(); }}>{candidate.title || t('无标题', 'Untitled')}</MenuRow>)}</Popover>}</div>;
  }
  if (block.type === 'mindMapEmbed') return <div className="ax-map-reference"><Network size={22} /><div>
    <strong>{block.text || t('思维导图（已移除）', 'Mind Map (Removed)')}</strong>
    <small>{t('旧版思维导图功能已移除，此引用块仅作只读保留。', 'The legacy Mind Map feature has been removed. This reference is read-only.')}</small></div></div>;
  const raw = block.bookmarkURL?.trim() ?? '', url = raw.includes('://') ? raw : raw ? 'https://' + raw : '';
  const safeURL = /^https?:\/\//i.test(url) ? url : '';
  return <div className="ax-bookmark-block"><Globe size={20} /><div><input value={block.text} readOnly={readOnly} placeholder={t('书签标题', 'Bookmark title')}
    aria-label={t('书签标题', 'Bookmark title')} onChange={event => { if (!readOnly) update({ ...block, text: event.target.value }); }} />
    <input value={block.bookmarkURL ?? ''} readOnly={readOnly} placeholder="https://example.com" aria-label={t('书签网址', 'Bookmark URL')} onChange={event => { if (!readOnly) update({ ...block, bookmarkURL: event.target.value }); }} /></div>
    {safeURL && <a href={safeURL} target="_blank" rel="noopener noreferrer" aria-label={t('打开网页', 'Open web page')}><ArrowUpRight size={15} /></a>}</div>;
}
// Older conversions left the original rich text on the wrapper.
function syncedChildren(block: PageBlock, children: PageBlock[]) {
  return block.text ? [{ ...makeBlock('paragraph', block.text), richRuns: block.richRuns }, ...children] : children;
}
type SyncedBlockProps = BlockEmbedProps & {
  children: (blocks: PageBlock[], onChange: BlockChange, source?: ReturnType<typeof useBlockHistory>['tree'], beforeFlush?: Set<() => void>) => ReactNode;
};
function SyncedContent({ source, block, update, context, children, unwrap, readOnly }: SyncedBlockProps & { source: SharedSource }) {
  // Scope IME beforeFlush strictly to inputs inside this synced source (never draining unrelated host inputs).
  const syncedBeforeFlushRef = useRef(new Set<() => void>());
  const runBeforeFlush = () => {
    for (const callback of syncedBeforeFlushRef.current) callback();
  };
  const saver = (next: BlockPage) => workspaceApi.savePage(next);
  const { draft, change, flush, cancelTimer, setSuppressUnmountFlush, discard, reset, reconcileRetried, status } = useDurableDraft(source.page, saver, context.onError, undefined, source.state, 'page', runBeforeFlush, reconcilePageDraft);
  const root = useRef<HTMLDivElement>(null);
  const { tree, onKeyDownCapture, clearHistory } = useBlockHistory(draft, change, root, !!readOnly, source.journal, syncedBeforeFlushRef.current);
  const owner = useRef(workspaceGeneration());
  const clearHistoryRef = useRef(clearHistory); clearHistoryRef.current = clearHistory;
  const resetRef = useRef(reset); resetRef.current = reset;
  const draftBlocksKey = useMemo(() => JSON.stringify(draft.blocks), [draft.blocks]);
  const hostChildrenKey = useMemo(() => JSON.stringify(block.children), [block.children]);
  const lastHostChildrenKeyRef = useRef(hostChildrenKey);
  useEffect(() => {
    if (hostChildrenKey === lastHostChildrenKeyRef.current) return;
    lastHostChildrenKeyRef.current = hostChildrenKey;
    if (status !== 'saved' || hasPendingOrFailedWrite('page', draft.id)) return;
    if (hostChildrenKey === draftBlocksKey) return;
    let cancelled = false;
    void workspaceApi.page(draft.id).then(fresh => {
      if (cancelled || owner.current !== workspaceGeneration()) return;
      if (fresh.updatedAt <= draft.updatedAt || hasPendingOrFailedWrite('page', draft.id)) return;
      source.page = fresh;
      clearHistoryRef.current();
      resetRef.current(fresh);
    }).catch(() => undefined);
    return () => { cancelled = true; };
  }, [hostChildrenKey, draftBlocksKey, status, draft.id, draft.updatedAt, source]);
  const retry = async () => {
    cancelTimer();
    assertWorkspaceGeneration(owner.current);
    await retryEntityWrites(['page:' + draft.id]);
    assertWorkspaceGeneration(owner.current);
    const ack = acknowledged<BlockPage>('page', draft.id);
    if (ack) {
      const outcome = reconcileRetried(ack);
      if (outcome === 'clean' || outcome === 'merged') {
        clearHistoryRef.current();
      }
      if (outcome === 'clean') source.page = ack;
    }
    await flush();
  };
  const discardChanges = async () => {
    cancelTimer();
    assertWorkspaceGeneration(owner.current);
    const discarded = await discardEntityWrite('page', draft.id);
    assertWorkspaceGeneration(owner.current);
    if (discarded === 'missing') {
      setSuppressUnmountFlush(true);
      context.sources.delete(draft.id);
      clearHistory();
      discard();
      context.onCatalogChange();
      return;
    }
    const fresh = (discarded as BlockPage | undefined) ?? await workspaceApi.page(draft.id);
    assertWorkspaceGeneration(owner.current);
    clearHistory();
    reset(fresh);
  };
  const mirror = async (targetId: string) => {
    await flush(); assertWorkspaceGeneration(owner.current); const target = await workspaceApi.page(targetId);
    if (target.isDeleted || target.isTemplate || target.properties.isLocked === '1') {
      throw new Error(t('目标页面已锁定，无法同步镜像。', 'Cannot sync mirror to a locked page.'));
    }
    const linked = { ...makeBlock('syncedBlock'), syncedSourceId: draft.id, children: structuredClone(draft.blocks) };
    await workspaceApi.savePage({ ...target, blocks: [...target.blocks, linked] }); context.onCatalogChange();
  };
  return <div className="ax-synced-block" ref={root} data-block-history onKeyDownCapture={onKeyDownCapture}><header><RefreshCw size={12} /><strong>{t('同步块', 'Synced Block')}</strong><span />
    {status === 'error' ? <>
        <button className="ax-text-button" onClick={() => void retry().catch(context.onError)}>{t('重新载入并重试保存', 'Reload and Retry Save')}</button>
        <button className="ax-text-button is-danger" onClick={() => void discardChanges().catch(context.onError)}>{t('放弃更改', 'Discard Changes')}</button>
      </>
      : status === 'saving' && <small role="status">{t('正在同步…', 'Syncing…')}</small>}
    {!readOnly && <Popover align="end" title={t('同步选项', 'Sync Options')} label={t('同步选项', 'Sync Options')}>
      {close => <><div className="ax-menu-heading">{t('同步镜像到页面', 'Sync Mirror to Page')}</div>
        {context.pages.filter(value => value.id !== context.pageId && value.id !== draft.id && value.properties.isLocked !== '1').map(page => <MenuRow key={page.id}
          onClick={() => { void mirror(page.id).catch(context.onError); close(); }}>{page.title || t('无标题', 'Untitled')}</MenuRow>)}
        <div className="ax-menu-divider" /><MenuRow onClick={() => {
          void flush().then(() => { const children = syncedChildren(block, draft.blocks.map(cloneBlock)); if (unwrap) unwrap(children); else update({ ...block, text: '', richRuns: [], syncedSourceId: null, children }); }).catch(context.onError); close();
        }}>{t('取消此处同步', 'Unsync Here')}</MenuRow></>}
    </Popover>}</header>
    {children(draft.blocks, tree.onChange, tree, syncedBeforeFlushRef.current)}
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
  const containsNestedSynced = (list: PageBlock[]): boolean => list.some(child =>
    child.type === 'syncedBlock' || containsNestedSynced(child.children) || child.columns.some(col => containsNestedSynced(col.blocks)));
  const hasNestedSynced = containsNestedSynced(block.children);
  const activate = async () => {
    const blocks = syncedChildren(block, block.children);
    if (context.insideSynced || containsNestedSynced(blocks)) {
      throw new Error(t('同步块内不能嵌套其他同步块。', 'Cannot nest a synced block inside another synced block.'));
    }
    const page = await workspaceApi.createPage({ title: 'Synced Block ' + newId().slice(0, 8), properties: { _syncedSource: 'true' },
      blocks: blocks.length ? blocks : [makeBlock()] });
    const created = sharedSource(page);
    context.sources.set(page.id, Promise.resolve(created));
    update({ ...block, text: '', richRuns: [], syncedSourceId: page.id, children: page.blocks }); setSource(created);
  };
  return <div className="ax-synced-block"><header><RefreshCw size={12} /><strong>{t('同步块', 'Synced Block')}</strong><span />
    {!readOnly && !context.insideSynced && !hasNestedSynced && <button className="ax-text-button" onClick={() => void withWorkspaceWriteBarrier(activate).catch(context.onError)}>{t('启用跨页面同步', 'Enable Page Sync')}</button>}</header>
    {children(block.children, (next, selection, id, group) => update({ ...block, children: next }, selection, id, group))}</div>;
}
