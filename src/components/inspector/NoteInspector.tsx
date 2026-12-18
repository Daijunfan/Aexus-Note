import { flushSync } from 'react-dom';
import { useEffect, useMemo, useRef, useState } from 'react';
import { ArrowDownLeft, ArrowUpRight, BarChart3, History, FileText, Tag, GitBranch, Layers, Link, ListTodo, ListTree, Lock, Network, RectangleVertical, Table2, Workflow, X } from 'lucide-react';
import { DocRichtextSymbol } from '../sidebar/ui';
import { formatForDisplay } from '../common/formulaDisplay';
import type { LucideIcon } from 'lucide-react';
import { request } from '../../api';
import { useWorkspaceStore, withWorkspaceWriteBarrier } from '../../store';
import { loadFolders, loadPadBindings, relatedNotes, loadStudios } from './data';
import { inspectDocument } from './document';
import { HistorySection } from './HistorySection';
import { GraphCluster, InspectorLoadState, InspectorSection, PadFlow } from './InspectorSection';
import { LocalGraph } from './LocalGraph';
import { errorMessage, folderColor, object, redacted, string, tagsFor } from './models';
import type { FolderInfo, NoteInspectorProps, PadBinding, RelatedNote, StudioLink } from './models';
import { TagsSection } from './TagsSection';
import { useInspectorLanguage, useInspectorResource } from './useInspectorResource';
import './inspector.css';

interface NavigationOptions { eventName?: string; detail?: unknown; subId?: string; }

const NO_FOLDERS: FolderInfo[] = [];
const NO_STUDIOS: StudioLink[] = [];
const NO_BINDINGS: PadBinding[] = [];
const NOTE_KINDS = new Set(['note', 'notes']);
const PAGE_KINDS = new Set(['blockPage', 'page', 'notion', 'workspaceDatabase', 'database', 'workspaceItem', 'item']);
const PAD_KINDS = new Set(['drawioDiagram', 'drawio', 'canvas']);
const MAP_KINDS = new Set(['topologyMap', 'topology', 'map', 'mindMap', 'mindmap', 'mindMapNode']);
const REMOVED_STUDIOS = new Set<string>();
const STUDIO_ICONS: Record<string, LucideIcon> = {
  note: FileText, notes: FileText, blockPage: FileText, page: FileText, notion: FileText,
  workspaceDatabase: Table2, database: Table2, workspaceItem: ListTodo, item: ListTodo,
  mindMap: GitBranch, mindMapNode: RectangleVertical,
  drawioDiagram: Workflow, drawio: Workflow, canvas: Workflow, topologyMap: Network, topology: Network, map: Network,
};

export function NoteInspector({ noteId, note: noteValue, document: liveDocument, revision, onOpenNote, onOpenEntity, onChanged, onError, onNotice, onClose }: NoteInspectorProps) {
  const note = object(noteValue);
  const noteMatches = !string(note.id) || string(note.id) === noteId;
  const readable = noteMatches && !redacted(note);
  const title = noteMatches ? string(note.title) : '';
  const sourceDocument = readable ? liveDocument ?? note.document : undefined;
  const { currentText, headings, metrics } = useMemo(() => inspectDocument(sourceDocument), [sourceDocument]);
  const { language, t } = useInspectorLanguage();
  const [converting, setConverting] = useState(false), [compiling, setCompiling] = useState(false);
  const [actionError, setActionError] = useState<string | null>(null);
  const [studioRetryVisible, setStudioRetryVisible] = useState(false);
  const mounted = useRef(true), currentId = useRef(noteId); currentId.current = noteId;
  useEffect(() => { mounted.current = true; return () => { mounted.current = false; }; }, []);
  useEffect(() => { setActionError(null); setConverting(false); setCompiling(false); setStudioRetryVisible(false); }, [noteId]);
  const key = `${noteId}:${revision}`;
  const folders = useInspectorResource(String(revision), Boolean(noteId), NO_FOLDERS, loadFolders, 'folders');
  const relations = useMemo(() => relatedNotes(note.outgoingLinks, note.backlinks, folders.value),
    [note.outgoingLinks, note.backlinks, folders.value]);
  const linked = relations.outgoing.length + relations.backlinks.length > 0;
  const studios = useInspectorResource(key, readable, NO_STUDIOS, () => loadStudios(noteId), noteId);
  useEffect(() => {
    if (studios.error) setStudioRetryVisible(true);
    else if (!studios.loading && studios.value.length === 0) setStudioRetryVisible(false);
  }, [studios.error, studios.loading, studios.value.length]);
  const rawTitle = formatForDisplay(title);
  const displayTitle = !rawTitle || rawTitle === 'New Note' ? t('无标题笔记', 'New Note') : rawTitle;
  const bindings = useInspectorResource(key, readable, NO_BINDINGS, () => loadPadBindings(noteId), noteId);
  const folder = folders.value.find((item) => item.id === string(note.folderId));
  const color = folderColor(string(note.folderId), folder?.colorHex);
  const tags = useMemo(() => [...new Set(tagsFor(noteValue))], [noteValue]);
  const report = (failure: unknown) => {
    const detail = errorMessage(failure);
    if (mounted.current) setActionError(detail);
    onError?.(detail);
  };
  const navigate = async (id: string | null, kind: string, { eventName, detail, subId }: NavigationOptions = {}) => {
    onClose?.();
    if (onOpenEntity && id) await onOpenEntity(id, kind, subId);
    else {
      const itemKind = kind === 'workspaceItem' || kind === 'item';
      const databaseKind = kind === 'workspaceDatabase' || kind === 'database';
      let targetId = id;
      if (itemKind && id) {
        targetId = string(object(await request('workspace.item.get', { id })).databaseId);
        if (!targetId) throw new Error(t('数据库条目缺少所属数据库。', 'The database item has no parent database.'));
      }
      await withWorkspaceWriteBarrier(() => {
        const target = NOTE_KINDS.has(kind) ? 'notes' : PAGE_KINDS.has(kind) ? 'pages' : PAD_KINDS.has(kind) ? 'pad' : 'map';
        useWorkspaceStore.getState().navigateTo(target, targetId);
      });
      if (itemKind || databaseKind) requestAnimationFrame(() => window.dispatchEvent(new CustomEvent('aexus:open-database', {
        detail: { databaseId: targetId, ...(itemKind ? { itemId: id } : {}) },
      })));
    }
    if (eventName) requestAnimationFrame(() => window.dispatchEvent(new CustomEvent(eventName, { detail })));
  };
  const openNote = (id: string) => {
    if (onOpenNote) { onClose?.(); onOpenNote(id); }
    else void navigate(id, 'note').catch(report);
  };
  const openMap = () => {
    void navigate(useWorkspaceStore.getState().selectedBySection.map, 'map', {
      eventName: 'aexus:focus-map-note', detail: { noteId },
    }).catch(report);
  };
  const openPad = (binding: PadBinding) => {
    void navigate(binding.diagramId, 'canvas', {
      eventName: 'aexus:locate-pad', detail: { diagramId: binding.diagramId, pageId: binding.pageId, cellId: binding.cellId, noteId },
    }).catch(report);
  };
  const canOpenStudio = (item: StudioLink) => NOTE_KINDS.has(item.kind) || PAGE_KINDS.has(item.kind)
    || PAD_KINDS.has(item.kind) || MAP_KINDS.has(item.kind) || REMOVED_STUDIOS.has(item.kind);
  const openStudio = (item: StudioLink) => {
    if (REMOVED_STUDIOS.has(item.kind)) { report(new Error(t('思维导图功能已移除', 'Mind Map is no longer available'))); return; }
    if (!canOpenStudio(item)) return;
    if (!onOpenEntity && PAD_KINDS.has(item.kind) && item.subId) {
      const colon = item.subId.indexOf(':');
      const pageId = colon >= 0 ? item.subId.slice(0, colon) : undefined;
      const cellId = (colon >= 0 ? item.subId.slice(colon + 1) : item.subId) || undefined;
      void navigate(item.entityId, item.kind, {
        eventName: 'aexus:locate-pad', detail: { diagramId: item.entityId, pageId, cellId },
      }).catch(report);
    } else void navigate(item.entityId, item.kind, { subId: item.subId }).catch(report);
  };
  const convertToPage = async () => {
    if (converting || compiling || !readable || note.isLocked === true) return;
    const sourceId = noteId;
    setConverting(true); setActionError(null);
    try {
      const id = await withWorkspaceWriteBarrier(async () => {
        const latest = object(await request('note.get', { id: sourceId }));
        if (latest.isLocked === true || latest.isDeleted === true) throw new Error(t('请先移除笔记锁后再转换为块页面。', 'Remove the note lock before converting to a block page.'));
        const page = object(await request('pages.fromNote', { noteId: sourceId })), nextId = string(page.id);
        if (!nextId) throw new Error(t('块页面响应缺少有效 ID。', 'The block page response has no valid ID.'));
        onChanged?.();
        return nextId;
      });
      if (mounted.current && currentId.current === sourceId) await navigate(id, 'notion');
    } catch (failure: unknown) { report(failure); }
    finally { if (mounted.current && currentId.current === sourceId) setConverting(false); }
  };
  const compileToPad = async () => {
    if (compiling || converting || !readable) return;
    const sourceId = noteId;
    setCompiling(true); setActionError(null);
    try {
      const diagramId = await withWorkspaceWriteBarrier(async () => {
        const latest = object(await request('note.get', { id: sourceId }));
        if (redacted(latest)) throw new Error(t('请先解锁笔记再生成节点流图。', 'Unlock the note before compiling it into a Node Flow.'));
        if (typeof latest.updatedAt !== 'number' || !Number.isFinite(latest.updatedAt)) {
          throw new Error(t('笔记响应缺少有效版本标记。', 'The note response has no valid revision token.'));
        }
        const diagram = object(await request('note.compileToCanvas', {
          id: sourceId, expectedUpdatedAt: latest.updatedAt, direction: 'leftToRight', splitHeadingsIntoSubNotes: true,
        }));
        const nextId = string(diagram.id);
        if (!nextId) throw new Error(t('节点流图响应缺少有效 ID。', 'The Node Flow response has no valid ID.'));
        onChanged?.();
        return nextId;
      });
      if (mounted.current && currentId.current === sourceId) await navigate(diagramId, 'canvas', {
        eventName: 'aexus:locate-pad', detail: { diagramId, noteId: sourceId },
      });
      onNotice?.(t('已将笔记结构生成节点流图', 'Compiled note structure into Node Flow'));
    } catch (failure: unknown) { report(failure); }
    finally { if (mounted.current && currentId.current === sourceId) setCompiling(false); }
  };
  const scrollToHeading = (paragraphId: string) => {
    // The narrow drawer makes the underlying editor inert until this commit.
    if (onClose) flushSync(onClose);
    const handled = !window.dispatchEvent(new CustomEvent('aexus:editor-scroll', { cancelable: true, detail: { noteId, paragraphId } }));
    // Gallery has no visible editor. Open the note at this heading through normal navigation.
    if (!handled) void navigate(noteId, 'notes', { subId: paragraphId }).catch(report);
  };
  const noteRow = (item: RelatedNote, incoming: boolean) => <button className="ax-inspector-link-row"
    key={item.id} type="button" onClick={() => openNote(item.id)} title={item.contextSnippet || item.title}>
    <span className="ax-inspector-color-dot" style={{ backgroundColor: item.colorHex }} />
    <span className="ax-inspector-row-title">{formatForDisplay(item.title) || t('无标题笔记', 'Untitled')}</span>
    {incoming ? <ArrowDownLeft size={11} aria-hidden="true" /> : <ArrowUpRight size={11} aria-hidden="true" />}
  </button>;

  return <aside className="ax-note-inspector" aria-label={t('笔记检查器', 'Note Inspector')}>
    <div className="ax-inspector-header">
      <div className="ax-inspector-folder-line">
        <span className="ax-inspector-color-dot" style={{ backgroundColor: color }} />
        <span>{folder?.name || t('所有笔记', 'All Notes')}</span>
        {readable && <button className="ax-inspector-mini-button ax-inspector-convert" type="button" disabled={converting || compiling || note.isLocked === true}
          title={note.isLocked === true ? t('先移除笔记锁后再转换', 'Remove the note lock before converting') : undefined}
          onClick={() => void convertToPage()}><DocRichtextSymbol size={10} />{converting ? t('转换中…', 'Converting…') : t('转为块页面', 'Block Page')}</button>}
        {onClose && <button className="ax-inspector-close" type="button" onClick={onClose}
          aria-label={t('关闭检查器', 'Close Inspector')}><X size={13} aria-hidden="true" /></button>}
      </div>
      <h2>{displayTitle}</h2>
    </div>
    {actionError && <p className="ax-inspector-action-error" role="alert">{actionError}</p>}
    {!readable ? <div className="ax-inspector-locked">
      <Lock size={22} aria-hidden="true" />
      <p>{note.isDeleted === true ? t('已删除的笔记不能查看关联信息', 'Deleted notes cannot be inspected.')
        : t('解锁后查看大纲、标签与关联信息', 'Unlock note to inspect outline, tags, and links')}</p>
    </div> : <>
      <InspectorSection title={t('大纲', 'Outline')} icon={ListTree}>
        {headings.length === 0 ? <p className="ax-inspector-empty">{t('暂无标题大纲', 'No headings yet')}</p>
          : <div className="ax-inspector-outline">{headings.map((heading) => <button type="button" key={heading.id}
            className={`ax-inspector-heading-row${heading.level === 0 ? ' is-title' : ''}`} title={heading.text}
            style={{ paddingLeft: `${Math.min(heading.level, 3) * 10}px` }} onClick={() => scrollToHeading(heading.id)}>
            <span className="ax-inspector-heading-dot" /><span>{heading.text}</span>
          </button>)}</div>}
      </InspectorSection>
      <InspectorSection title={t('统计', 'Stats')} icon={BarChart3}>
        {metrics && <div className="ax-inspector-statistics">
          <div className="ax-inspector-stat-grid">
            <div><strong>{metrics.wordCount}</strong><span>{t('字数', 'Words')}</span></div>
            <div><strong>{metrics.characterCount}</strong><span>{t('字符', 'Chars')}</span></div>
            <div><strong>{metrics.readingMinutes}{t(' 分钟', 'm')}</strong><span>{t('阅读', 'Read')}</span></div>
          </div>
          {metrics.checklistTotal > 0 && <div className="ax-inspector-checklist">
            <div><span>{t('待办进度', 'Checklist')}</span><strong>{metrics.checklistCompleted}/{metrics.checklistTotal}</strong></div>
            <progress value={metrics.checklistCompleted} max={metrics.checklistTotal}
              className={metrics.checklistCompleted === metrics.checklistTotal ? 'is-complete' : ''}
              aria-label={t('待办进度', 'Checklist progress')} />
          </div>}
        </div>}
      </InspectorSection>
      <InspectorSection title={t('标签', 'Tags')} icon={Tag}>
        <TagsSection key={noteId} noteId={noteId} initialTags={tags} onChanged={onChanged} onError={onError} t={t} />
      </InspectorSection>
      <InspectorSection title={t('双向链接', 'Links')} icon={Link}>
        {!linked ? <p className="ax-inspector-empty">{t('输入 [[笔记名]] 创建双链', 'Type [[Note]] to create links')}</p>
          : <div className="ax-inspector-links">
            {relations.outgoing.length > 0 && <><h3>{t('出链', 'Outgoing')} ({relations.outgoing.length})</h3>{relations.outgoing.map((item) => noteRow(item, false))}</>}
            {relations.backlinks.length > 0 && <><h3>{t('反链', 'Backlinks')} ({relations.backlinks.length})</h3>{relations.backlinks.map((item) => noteRow(item, true))}</>}
          </div>}
      </InspectorSection>
      {(studios.error || studios.value.length > 0 || (studioRetryVisible && studios.loading)) && <InspectorSection title={t('关联工作区', 'Connected Studios')} icon={Layers}>
        <InspectorLoadState loading={studios.loading} error={studios.error} onRetry={studios.reload} t={t}>
          <div className="ax-inspector-links">{studios.value.map((item) => {
            const Icon = STUDIO_ICONS[item.kind] ?? Layers;
            return <button key={item.id} className="ax-inspector-link-row" type="button" disabled={!canOpenStudio(item)}
              onClick={() => openStudio(item)} title={item.title}>
              <Icon size={11} className="ax-inspector-accent" aria-hidden="true" /><span className="ax-inspector-row-title">{item.title}</span><ArrowUpRight size={11} aria-hidden="true" />
            </button>;
          })}</div>
        </InspectorLoadState>
      </InspectorSection>}
      <InspectorSection title={t('Pad 节点流图', 'Pad Diagrams')} icon="pad">
        <InspectorLoadState loading={bindings.loading} error={bindings.error} onRetry={bindings.reload} t={t}>
          <div className="ax-inspector-links">{bindings.value.map((binding) => <button className="ax-inspector-link-row"
            key={binding.id} type="button" onClick={() => openPad(binding)} title={`${binding.diagramTitle} · ${binding.cellLabel}`}>
            <span className="ax-inspector-color-dot" style={{ backgroundColor: binding.accentHex }} />
            <span className="ax-inspector-row-title">{binding.diagramTitle}</span><small>{binding.cellLabel}</small>
          </button>)}</div>
        </InspectorLoadState>
        <button className={`ax-inspector-full-button ax-inspector-compile-button${bindings.loading || bindings.error || bindings.value.length ? ' has-bindings' : ''}`}
          type="button" disabled={compiling || converting} onClick={() => void compileToPad()}>
          <PadFlow />{compiling ? t('生成中…', 'Compiling…') : t('生成 Pad 节点流图', 'Compile to Pad Diagram')}
        </button>
      </InspectorSection>
      <InspectorSection title={t('局部图谱', 'Local Graph')} icon="cluster">
        {linked ? <LocalGraph noteId={noteId} title={displayTitle} color={color}
          relations={relations} onOpenNote={openNote} label={t('局部图谱', 'Local Graph')} />
          : <p className="ax-inspector-graph-empty">{t('暂无直接关联节点', 'No directly linked notes')}</p>}
        <button className="ax-inspector-full-button" type="button" onClick={openMap}>
          <GraphCluster filled />{t('在 Map 中打开', 'Open in Map')}
        </button>
      </InspectorSection>
      <InspectorSection title={t('版本历史', 'History')} icon={History}>
        <HistorySection key={noteId} noteId={noteId} revision={revision} currentText={currentText} language={language}
          t={t} onChanged={onChanged} onError={onError} />
      </InspectorSection>
    </>}
  </aside>;
}

export default NoteInspector;
