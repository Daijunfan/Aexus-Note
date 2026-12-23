import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import type { KeyboardEvent, PointerEvent, ReactElement } from 'react';
import 'katex/dist/katex.min.css';
import { renderMarkdownToHtml, renderLatexPaperToHtml, splitSlides } from './studioRender';
import { filterJson, formatCsv, parseStudioData } from './studioData';
import { cleanSvg, HtmlPreview, SvgSurface } from './StudioPreview';
import {
  Braces, Check, ChevronLeft, ChevronRight, Code2, Columns2, Copy, Download,
  Eye, FileCode, Grid2X2, Laptop, Maximize2, Minimize2, Minus, MoreHorizontal,
  PenTool, Plus, Presentation, RefreshCw, Sigma, Smartphone, Tablet, Trash2, WrapText,
} from 'lucide-react';
import { isTextEditingTarget, isWorkspaceInert, registerWorkspaceCommand, registerWorkspaceFlush, useWorkspaceStore } from '../../store';
import { writeClipboardText } from '../common/clipboard';
import {
  downloadTextFile, exportSvgMarkupToPng, handleCodeTextareaKeyDown, parseSvgIntrinsicSize, useWheelZoom,
} from '../common/studioUtils';
import { workspaceApi } from './api';
import type { BlockPage } from './domain';
import { PageBreadcrumbs, SubpageIndex, usePageRelations } from './PageNavigation';
import type { PageNavigationProps } from './PageNavigation';
import { beginDirtyDraft, discardEntityWrite, endDirtyDraft, retryEntityWrites } from './persistence';
import {
  extractStudioSource, getStudioPageSpec, starterStudioSource, withStudioSource,
} from './studioPageCatalog';
import type { StudioPageKind } from './studioPageCatalog';
import { MenuRow, Modal, Popover, errorText, t } from './ui';
import './studioPage.css';

type SourceEdit = { source: string; start: number; end: number };
type ViewMode = 'split' | 'code' | 'preview';
type HtmlViewport = 'full' | 'tablet' | 'mobile';
type SvgBg = 'grid' | 'light' | 'dark';

export interface StudioPageEditorProps {
  page: BlockPage;
  kind: StudioPageKind;
  navigation?: PageNavigationProps;
  onSaved: (page: BlockPage) => void;
  onDelete: (discardCurrentDraft?: boolean) => Promise<void>;
  onDuplicate: () => void;
  onNotice?: (message: string) => void;
  onError?: (error: unknown) => void;
}

function JsonTreeNode({ name, value, depth, expand }: { name?: string; value: unknown; depth: number; expand: boolean | null }) {
  const [open, setOpen] = useState(expand ?? depth < 2);
  const isArray = Array.isArray(value);
  const isObj = value !== null && typeof value === 'object' && !isArray;

  if (!isArray && !isObj) {
    let rendered: ReactElement;
    if (typeof value === 'string') rendered = <span className="ax-json-string">"{value}"</span>;
    else if (typeof value === 'number') rendered = <span className="ax-json-number">{String(value)}</span>;
    else if (typeof value === 'boolean') rendered = <span className="ax-json-boolean">{String(value)}</span>;
    else rendered = <span className="ax-json-null">null</span>;
    return (
      <div className={depth === 0 ? 'ax-json-root' : 'ax-json-node'}>
        {name !== undefined && <><span className="ax-json-key">"{name}"</span>: </>}
        {rendered}
      </div>
    );
  }

  const entries = isArray
    ? (value as unknown[]).map((v, i) => [String(i), v] as const)
    : Object.entries(value as Record<string, unknown>);
  const openBracket = isArray ? '[' : '{';
  const closeBracket = isArray ? ']' : '}';

  return (
    <div className={depth === 0 ? 'ax-json-root' : 'ax-json-node'}>
      <button type="button" className="ax-json-toggle" onClick={() => setOpen(v => !v)}>
        {open ? '▾' : '▸'}
      </button>
      {name !== undefined && <><span className="ax-json-key">"{name}"</span>: </>}
      <span>{openBracket}</span>
      {!open && <span className="ax-json-null"> {entries.length} {isArray ? 'items' : 'keys'} </span>}
      {!open && <span>{closeBracket}</span>}
      {open && (
        <>
          {entries.map(([k, v]) => (
            <JsonTreeNode expand={expand} key={k} name={isArray ? undefined : k} value={v} depth={depth + 1} />
          ))}
          <div>{closeBracket}</div>
        </>
      )}
    </div>
  );
}

function StudioKindIcon({ kind, size = 14 }: { kind: StudioPageKind; size?: number }) {
  switch (kind) {
    case 'html': return <Code2 size={size} />;
    case 'markdown': return <FileCode size={size} />;
    case 'svg': return <PenTool size={size} />;
    case 'latex': return <Sigma size={size} />;
    case 'slides': return <Presentation size={size} />;
    case 'data': return <Braces size={size} />;
  }
}

export function StudioPageEditor({
  page, kind, navigation, onSaved, onDelete, onDuplicate, onNotice, onError,
}: StudioPageEditorProps) {
  const spec = getStudioPageSpec(kind);
  const isChinese = t('中文', 'EN') === '中文';
  const relations = usePageRelations(page, navigation?.catalog ?? { tree: [], folders: [] });

  const [title, setTitle] = useState(page.title);
  const [source, setSource] = useState(() => extractStudioSource(page));
  const [debouncedSource, setDebouncedSource] = useState(() => extractStudioSource(page));
  const [viewMode, setViewMode] = useState<ViewMode>('split');
  const [wordWrap, setWordWrap] = useState(true);
  const [saveState, setSaveState] = useState<'saved' | 'saving' | 'dirty'>('saved');
  const [saveFailed, setSaveFailed] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const draftOwnerRef = useRef<symbol>(Symbol('studio-draft'));

  // Kind-specific preview controls
  const [htmlViewport, setHtmlViewport] = useState<HtmlViewport>('full');
  const [iframeNonce, setIframeNonce] = useState(0);
  const [svgBg, setSvgBg] = useState<SvgBg>('grid');
  const [svgCam, setSvgCam] = useState({ x: 0, y: 0, zoom: 1 });
  const svgUserZoomedRef = useRef(false);
  const svgPanRef = useRef<{ x: number; y: number; sx: number; sy: number } | null>(null);
  const svgStageRef = useRef<HTMLDivElement>(null);
  const [slideIndex, setSlideIndex] = useState(0);
  const [slideGrid, setSlideGrid] = useState(false);
  const [slideFullscreen, setSlideFullscreen] = useState(false);
  const [csvSort, setCsvSort] = useState<{ col: number; asc: boolean } | null>(null);

  const [filter, setFilter] = useState('');
  const [expand, setExpand] = useState<boolean | null>(null);
  const [treeVersion, resetTree] = useState(0);
  const aliveRef = useRef(true);
  const deletingRef = useRef(false);
  const editSeqRef = useRef(0);
  const latestPageRef = useRef(page);
  latestPageRef.current = page;
  const latestDraftRef = useRef({ title, source });
  const onSavedRef = useRef(onSaved);
  onSavedRef.current = onSaved;
  const onErrorRef = useRef(onError);
  onErrorRef.current = onError;
  const dirtyRef = useRef(false);
  const saveTimerRef = useRef<number | null>(null);
  const saveChainRef = useRef<Promise<void>>(Promise.resolve());
  const studioSectionRef = useRef<HTMLElement>(null);

  const updateTitle = useCallback((nextTitle: string) => {
    latestDraftRef.current = { ...latestDraftRef.current, title: nextTitle };
    setTitle(nextTitle);
  }, []);

  // A controlled textarea's native history does not include Tab, formatting or template changes.
  const sourceField = useRef<HTMLTextAreaElement>(null);
  const undo = useRef<SourceEdit[]>([]);
  const redo = useRef<SourceEdit[]>([]);
  const selection = useRef({ start: 0, end: 0 });
  const typing = useRef({ kind: '', time: 0, caret: 0 });
  const resetSourceHistory = () => {
    undo.current = [];
    redo.current = [];
    typing.current.kind = '';
    selection.current = { start: 0, end: 0 };
  };
  const rememberSelection = useCallback((field: HTMLTextAreaElement) => {
    selection.current = { start: field.selectionStart, end: field.selectionEnd };
  }, []);
  const writeSource = useCallback((nextSource: string) => {
    latestDraftRef.current = { ...latestDraftRef.current, source: nextSource };
    setSource(nextSource);
  }, []);
  const updateSource = (nextSource: string, inputType = '') => {
    const previous = latestDraftRef.current.source;
    if (previous === nextSource) return;
    const { start, end } = selection.current;
    const now = performance.now();
    const group = /^(insertText|insertCompositionText|deleteContentBackward|deleteContentForward)$/.test(inputType) ? inputType : '';
    if (!group || group !== typing.current.kind || now - typing.current.time > 700 || start !== end || start !== typing.current.caret) {
      undo.current.push({ source: previous, start, end });
      if (undo.current.length > 80) undo.current.shift();
    }
    redo.current = [];
    if (sourceField.current) rememberSelection(sourceField.current);
    typing.current = { kind: group, time: now, caret: selection.current.end };
    writeSource(nextSource);
  };

  // Sync if external page changes when not dirty
  useEffect(() => {
    if (dirtyRef.current) return;
    const nextSrc = extractStudioSource(page);
    if (latestDraftRef.current.source !== nextSrc) resetSourceHistory();
    latestDraftRef.current = { title: page.title, source: nextSrc };
    setTitle(page.title);
    setSource(nextSrc);
    setDebouncedSource(nextSrc);
  }, [page.id, page.updatedAt]);

  // Debounce preview updates for smooth typing
  useEffect(() => {
    const timer = window.setTimeout(() => setDebouncedSource(source), 180);
    return () => window.clearTimeout(timer);
  }, [source]);

  const persistNow = useCallback((rethrow = false): Promise<void> => {
    if (saveTimerRef.current !== null) {
      window.clearTimeout(saveTimerRef.current);
      saveTimerRef.current = null;
    }
    const task = saveChainRef.current.catch(() => undefined).then(async () => {
      if (!dirtyRef.current || deletingRef.current) return;
      const saveSeq = editSeqRef.current;
      const { title: nextTitle, source: nextSource } = latestDraftRef.current;
      const base = latestPageRef.current;
      const updated = withStudioSource({ ...base, title: nextTitle }, kind, nextSource);
      if (aliveRef.current) setSaveState('saving');
      try {
        const saved = await workspaceApi.savePage(updated);
        latestPageRef.current = saved;
        if (editSeqRef.current === saveSeq) {
          dirtyRef.current = false;
          endDirtyDraft('page', base.id, draftOwnerRef.current);
          if (aliveRef.current) {
            setSaveState('saved');
            setSaveFailed(null);
          }
        }
        onSavedRef.current(saved);
      } catch (cause) {
        if (aliveRef.current) {
          setSaveState('dirty');
          setSaveFailed(errorText(cause));
        }
        onErrorRef.current?.(cause);
        if (rethrow) throw cause;
      }
    });
    saveChainRef.current = task.catch(() => undefined);
    return task;
  }, [kind]);

  const persistNowRef = useRef(persistNow);
  persistNowRef.current = persistNow;

  const scheduleSave = useCallback(() => {
    editSeqRef.current += 1;
    dirtyRef.current = true;
    beginDirtyDraft('page', latestPageRef.current.id, draftOwnerRef.current);
    setSaveState('dirty');
    if (saveTimerRef.current !== null) window.clearTimeout(saveTimerRef.current);
    saveTimerRef.current = window.setTimeout(() => {
      void persistNowRef.current(false);
    }, 550);
  }, []);

  const travelSource = useCallback((direction: 'undo' | 'redo') => {
    const edit = (direction === 'undo' ? undo : redo).current.pop();
    if (!edit) return;
    (direction === 'undo' ? redo : undo).current.push({ source: latestDraftRef.current.source, ...selection.current });
    typing.current.kind = '';
    selection.current = { start: edit.start, end: edit.end };
    writeSource(edit.source);
    setDebouncedSource(edit.source);
    scheduleSave();
    requestAnimationFrame(() => {
      if (latestDraftRef.current.source === edit.source) sourceField.current?.setSelectionRange(edit.start, edit.end);
    });
  }, [writeSource, scheduleSave]);

  useEffect(() => {
    const field = sourceField.current;
    if (!field) return;
    const beforeInput = (event: InputEvent) => {
      if (event.inputType === 'historyUndo' || event.inputType === 'historyRedo') {
        event.preventDefault();
        travelSource(event.inputType === 'historyUndo' ? 'undo' : 'redo');
      } else {
        rememberSelection(field);
      }
    };
    field.addEventListener('beforeinput', beforeInput);
    return () => field.removeEventListener('beforeinput', beforeInput);
  }, [viewMode, slideFullscreen, travelSource, rememberSelection]);

  useEffect(() => {
    const when = () => {
      const state = useWorkspaceStore.getState(), focused = document.activeElement;
      return state.section === 'pages' && state.selectedId === page.id && !state.isComposing
        && !isWorkspaceInert() && !document.querySelector('[aria-modal="true"]')
        && (focused === sourceField.current || !isTextEditingTarget(focused));
    };
    const offUndo = registerWorkspaceCommand('edit.undo', () => travelSource('undo'), { when, priority: 40 });
    const offRedo = registerWorkspaceCommand('edit.redo', () => travelSource('redo'), { when, priority: 40 });
    return () => { offUndo(); offRedo(); };
  }, [page.id, travelSource]);

  const retryFailedSave = async () => {
    try {
      setSaveState('saving');
      await retryEntityWrites(['page:' + latestPageRef.current.id]);
      if (dirtyRef.current) await persistNowRef.current(true);
      if (aliveRef.current) {
        setSaveFailed(null);
        setSaveState(dirtyRef.current ? 'dirty' : 'saved');
      }
    } catch (cause) {
      if (aliveRef.current) {
        setSaveState('dirty');
        setSaveFailed(errorText(cause));
      }
      onError?.(cause);
    }
  };

  const discardFailedSave = async () => {
    if (saveTimerRef.current !== null) {
      window.clearTimeout(saveTimerRef.current);
      saveTimerRef.current = null;
    }
    try {
      const restored = await discardEntityWrite('page', latestPageRef.current.id);
      dirtyRef.current = false;
      endDirtyDraft('page', latestPageRef.current.id, draftOwnerRef.current);
      if (restored === 'missing') {
        const missingMsg = t('此页面已不存在或已被删除。', 'This page no longer exists or was deleted.');
        if (aliveRef.current) {
          setSaveFailed(missingMsg);
          setSaveState('dirty');
        }
        onError?.(new Error(missingMsg));
        return;
      }
      const nextPage = restored ? restored as BlockPage : latestPageRef.current;
      latestPageRef.current = nextPage;
      const nextSrc = extractStudioSource(nextPage);
      resetSourceHistory();
      latestDraftRef.current = { title: nextPage.title, source: nextSrc };
      if (aliveRef.current) {
        setTitle(nextPage.title);
        setSource(nextSrc);
        setDebouncedSource(nextSrc);
        setSaveFailed(null);
        setSaveState('saved');
      }
      onSavedRef.current(nextPage);
    } catch (cause) {
      onError?.(cause);
    }
  };

  useEffect(() => {
    aliveRef.current = true;
    const owner = draftOwnerRef.current;
    const targetId = page.id;
    const unregister = registerWorkspaceFlush(() => {
      if (dirtyRef.current && !deletingRef.current) return persistNowRef.current(true);
    }, { priority: 95 });
    return () => {
      aliveRef.current = false;
      unregister();
      if (saveTimerRef.current !== null) {
        window.clearTimeout(saveTimerRef.current);
        saveTimerRef.current = null;
      }
      if (dirtyRef.current && !deletingRef.current) {
        void persistNowRef.current(false).finally(() => endDirtyDraft('page', targetId, owner));
      } else {
        endDirtyDraft('page', targetId, owner);
      }
    };
  }, [page.id]);

  // Native non-passive wheel zoom for SVG canvas
  useWheelZoom(
    svgStageRef,
    kind === 'svg',
    factor => {
      svgUserZoomedRef.current = true;
      setSvgCam(c => ({ ...c, zoom: Math.max(0.01, Math.min(6, c.zoom * factor)) }));
    },
    [kind, viewMode],
  );

  const handleEditorKeyDown = (event: KeyboardEvent<HTMLTextAreaElement>) => {
    if (event.nativeEvent.isComposing || event.keyCode === 229) return;
    rememberSelection(event.currentTarget);
    const key = event.key.toLowerCase();
    if ((event.metaKey || event.ctrlKey) && !event.altKey && (key === 'z' || (event.ctrlKey && key === 'y'))) {
      event.preventDefault();
      travelSource(event.shiftKey || key === 'y' ? 'redo' : 'undo');
      return;
    }
    handleCodeTextareaKeyDown(event, latestDraftRef.current.source, updateSource, () => { void persistNowRef.current(false); }, scheduleSave);
  };
  const lineCount = useMemo(() => {
    let count = 1;
    for (let i = 0; i < source.length; i += 1) {
      if (source.charCodeAt(i) === 10) count += 1;
    }
    return count;
  }, [source]);

  const handleCopy = async () => {
    try {
      await writeClipboardText(source);
      setCopied(true);
      window.setTimeout(() => { if (aliveRef.current) setCopied(false); }, 1400);
    } catch (cause) {
      onError?.(cause);
    }
  };

  const handleExport = () => {
    const safeName = (title.trim() || spec.titleEn).replace(/[\\/:*?"<>|]/g, '_');
    const mime = isCsv ? 'text/csv;charset=utf-8' : spec.mimeType;
    void downloadTextFile(`${safeName}.${exportExt}`, source, mime)
      .then(exported => {
        if (exported) onNotice?.(t(`已导出 ${safeName}.${exportExt}`, `Exported ${safeName}.${exportExt}`));
      })
      .catch(cause => onError?.(cause));
  };

  const handleExportSvgPng = () => {
    const clean = cleanSvg(source);
    void exportSvgMarkupToPng(clean, title.trim() || 'graphic', svgBg === 'dark' ? '#1c1b18' : '#ffffff')
      .then(outcome => {
        if (outcome === 'png') onNotice?.(t('已导出高清 PNG', 'Exported PNG (2x)'));
        else if (outcome === 'svg') onNotice?.(t('画布受限，已回退导出 SVG', 'Exported SVG fallback'));
      })
      .catch(cause => onError?.(cause));
  };

  // Precomputed previews
  const markdownHtml = useMemo(
    () => (kind === 'markdown' ? renderMarkdownToHtml(debouncedSource) : ''),
    [kind, debouncedSource],
  );
  const latexHtml = useMemo(
    () => (kind === 'latex' ? renderLatexPaperToHtml(debouncedSource) : ''),
    [kind, debouncedSource],
  );
  const sanitizedSvg = useMemo(
    () => (kind === 'svg'
      ? cleanSvg(debouncedSource)
      : ''),
    [kind, debouncedSource],
  );
  const svgIntrinsicSize = useMemo(
    () => (kind === 'svg' ? (parseSvgIntrinsicSize(sanitizedSvg) ?? { width: 640, height: 360 }) : { width: 640, height: 360 }),
    [kind, sanitizedSvg],
  );
  const renderedSlides = useMemo(() => kind === 'slides' ? splitSlides(debouncedSource).map(renderMarkdownToHtml) : [], [kind, debouncedSource]);
  const safeSlideIndex = Math.max(0, Math.min(slideIndex, Math.max(0, renderedSlides.length - 1)));

  const slideCard = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    if (slideCard.current) {
      slideCard.current.scrollTop = 0;
      slideCard.current.scrollLeft = 0;
    }
  }, [safeSlideIndex, slideGrid, page.id]);

  // Slides keyboard navigation (ArrowLeft / ArrowRight / Escape to exit Present mode)
  useEffect(() => {
    if (kind !== 'slides' || viewMode === 'code') return;
    const onKey = (event: globalThis.KeyboardEvent) => {
      if (event.defaultPrevented || event.isComposing || event.keyCode === 229 || studioSectionRef.current?.closest('[hidden],[inert]')) return;
      if (document.querySelector('[aria-modal="true"], [role="menu"]')) return;
      const target = event.target as HTMLElement | null;
      if (target && (target.tagName === 'TEXTAREA' || target.tagName === 'INPUT' || target.isContentEditable)) return;
      if (!slideFullscreen && (!target || !studioSectionRef.current?.contains(target))) return;
      if (event.key === 'ArrowRight' || event.key === 'PageDown' || (event.key === ' ' && (slideFullscreen || !target?.closest('button')))) {
        event.preventDefault();
        setSlideIndex(i => Math.min(Math.max(0, renderedSlides.length - 1), i + 1));
      } else if (event.key === 'ArrowLeft' || event.key === 'PageUp') {
        event.preventDefault();
        setSlideIndex(i => Math.max(0, i - 1));
      } else if (event.key === 'Escape' && slideFullscreen) {
        event.preventDefault();
        setSlideFullscreen(false);
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [kind, viewMode, slideFullscreen, renderedSlides.length]);

  const parsedData = useMemo(() => kind === 'data' ? parseStudioData(debouncedSource) : null, [kind, debouncedSource]);
  useEffect(() => { setCsvSort(null); }, [page.id, debouncedSource]);
  const term = filter.trim().toLowerCase();
  const visibleJson = useMemo(() => parsedData?.mode === 'json' ? filterJson(parsedData.value, term) : undefined, [parsedData, term]);
  const sortedCsvRows = useMemo(() => {
    if (parsedData?.mode !== 'csv') return [];
    const rows = term ? parsedData.rows.filter(row => row.some(cell => cell.toLowerCase().includes(term))) : parsedData.rows;
    if (!csvSort || csvSort.col >= parsedData.headers.length) return rows;
    const { col, asc } = csvSort;
    const compare = new Intl.Collator(undefined, { numeric: true });
    return [...rows].sort((a, b) => (asc ? 1 : -1) * compare.compare(a[col], b[col]));
  }, [parsedData, csvSort, term]);

  const formatData = (pretty: boolean) => {
    const data = parseStudioData(source);
    if (data.mode !== 'json' && data.mode !== 'csv') return;
    updateSource(data.mode === 'csv' ? formatCsv([data.headers, ...data.rows]) : JSON.stringify(data.value, null, pretty ? 2 : 0));
    scheduleSave();
  };

  const fitSvgToStage = useCallback((force = false) => {
    if (kind !== 'svg') return;
    if (!force && svgUserZoomedRef.current) return;
    const stage = svgStageRef.current;
    if (!stage) return;
    const sw = stage.clientWidth;
    const sh = stage.clientHeight;
    if (sw <= 0 || sh <= 0) return;
    const iw = svgIntrinsicSize.width;
    const ih = svgIntrinsicSize.height;
    if (iw <= 0 || ih <= 0) return;
    const pad = 28;
    const fitZoom = Number(Math.max(0.01, Math.min(1, (sw - pad * 2) / iw, (sh - pad * 2) / ih)).toFixed(3));
    setSvgCam(prev => (prev.x === 0 && prev.y === 0 && prev.zoom === fitZoom ? prev : { x: 0, y: 0, zoom: fitZoom }));
  }, [kind, svgIntrinsicSize.width, svgIntrinsicSize.height]);

  useEffect(() => {
    if (kind !== 'svg' || viewMode === 'code') return;
    const stage = svgStageRef.current;
    if (!stage) return;
    const runFit = () => fitSvgToStage(false);
    const raf = requestAnimationFrame(runFit);
    const ro = new ResizeObserver(runFit);
    ro.observe(stage);
    return () => { cancelAnimationFrame(raf); ro.disconnect(); };
  }, [kind, viewMode, fitSvgToStage]);

  const onSvgPointerDown = (e: PointerEvent<HTMLDivElement>) => {
    if (e.button !== 0) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    svgUserZoomedRef.current = true;
    svgPanRef.current = { x: svgCam.x, y: svgCam.y, sx: e.clientX, sy: e.clientY };
  };
  const onSvgPointerMove = (e: PointerEvent<HTMLDivElement>) => {
    const pan = svgPanRef.current;
    if (!pan) return;
    setSvgCam(c => ({ ...c, x: pan.x + (e.clientX - pan.sx), y: pan.y + (e.clientY - pan.sy) }));
  };
  const onSvgPointerUp = () => { svgPanRef.current = null; };

  const confirmDeletePage = async () => {
    if (deletingRef.current) return;
    const wasDirty = dirtyRef.current;
    deletingRef.current = true;
    setDeleting(true);
    if (saveTimerRef.current !== null) {
      window.clearTimeout(saveTimerRef.current);
      saveTimerRef.current = null;
    }
    dirtyRef.current = false;
    endDirtyDraft('page', latestPageRef.current.id, draftOwnerRef.current);
    try {
      await onDelete(Boolean(saveFailed) || wasDirty);
      if (aliveRef.current) setConfirmDelete(false);
    } catch (cause) {
      deletingRef.current = false;
      dirtyRef.current = wasDirty;
      if (wasDirty) beginDirtyDraft('page', latestPageRef.current.id, draftOwnerRef.current);
      if (aliveRef.current) {
        setDeleting(false);
        setConfirmDelete(false);
      }
      onError?.(cause);
    }
  };

  const iframeMaxWidth = htmlViewport === 'mobile' ? '390px' : htmlViewport === 'tablet' ? '768px' : '100%';
  const isCsv = parsedData?.mode === 'csv';
  const exportExt = isCsv ? 'csv' : spec.fileExt;

  return (
    <section ref={studioSectionRef} className={'ax-studio-page' + (slideFullscreen ? ' is-presenting' : '')} aria-label={t(spec.titleZh, spec.titleEn)}>
      {navigation && (
        <div className="ax-studio-breadcrumb-bar">
          <PageBreadcrumbs
            page={page}
            ancestors={relations.ancestors}
            onNavigate={navigation.onNavigate}
            onOpenNote={navigation.onOpenNote}
          />
        </div>
      )}
      {saveFailed && (
        <div className="ax-studio-error-bar ax-studio-save-banner" role="alert">
          <span>{t('保存失败：', 'Save failed: ')}{saveFailed}</span>
          <div className="ax-studio-subbar-actions">
            <button type="button" className="ax-studio-btn" onClick={() => void retryFailedSave()}>{t('重试保存', 'Retry Save')}</button>
            <button type="button" className="ax-studio-btn" onClick={() => void discardFailedSave()}>{t('放弃更改', 'Discard Changes')}</button>
          </div>
        </div>
      )}
      <header className="ax-studio-header">
        <div className="ax-studio-title-group">
          <span className="ax-studio-kind-badge">
            <StudioKindIcon kind={kind} size={12} />
            <span>{t(spec.menuLabelZh, spec.menuLabelEn)}</span>
          </span>
          <input
            className="ax-studio-title-input"
            value={title}
            aria-label={t('页面标题', 'Page Title')}
            placeholder={t(spec.titleZh, spec.titleEn)}
            onChange={e => {
              updateTitle(e.currentTarget.value);
              scheduleSave();
            }}
            onBlur={() => { if (dirtyRef.current) void persistNow(false); }}
            onKeyDown={e => {
              if (e.nativeEvent.isComposing || e.keyCode === 229) return;
              if (e.key === 'Enter') { e.currentTarget.blur(); }
            }}
          />
          <span className="ax-studio-save-pill">
            {saveState === 'saving' ? t('保存中…', 'Saving…') : saveState === 'dirty' ? t('未保存', 'Unsaved') : t('已保存', 'Saved')}
          </span>
        </div>

        <div className="ax-studio-toolbar">
          <div className="ax-studio-segmented" role="group" aria-label={t('视图模式', 'View Mode')}>
            <button type="button" className={viewMode === 'code' ? 'is-active' : ''} onClick={() => setViewMode('code')}>
              <Code2 size={13} /><span>{t('代码', 'Code')}</span>
            </button>
            <button type="button" className={viewMode === 'split' ? 'is-active' : ''} onClick={() => setViewMode('split')}>
              <Columns2 size={13} /><span>{t('分屏', 'Split')}</span>
            </button>
            <button type="button" className={viewMode === 'preview' ? 'is-active' : ''} onClick={() => setViewMode('preview')}>
              <Eye size={13} /><span>{t('预览', 'Preview')}</span>
            </button>
          </div>

          <button type="button" className="ax-studio-btn" onClick={() => void handleCopy()} title={t('复制源码', 'Copy Source')}>
            {copied ? <Check size={13} /> : <Copy size={13} />}
            <span>{copied ? t('已复制', 'Copied') : t('复制', 'Copy')}</span>
          </button>

          <button type="button" className="ax-studio-btn" onClick={handleExport} title={t('导出文件', 'Export File')}>
            <Download size={13} />
            <span>{`.${exportExt}`}</span>
          </button>

          <Popover align="end" className="ax-studio-btn is-icon ax-studio-more-btn" title={t('更多操作', 'More Actions')} label={<MoreHorizontal size={15} />} width={210}>
            {close => <>
              {kind === 'svg' && (
                <MenuRow icon={Download} onClick={() => { handleExportSvgPng(); close(); }}>
                  {t('导出高清 PNG (2x)', 'Export PNG (2x)')}
                </MenuRow>
              )}
              <MenuRow icon={Copy} onClick={() => { onDuplicate(); close(); }}>
                {t('创建副本', 'Duplicate Page')}
              </MenuRow>
              <MenuRow icon={RefreshCw} onClick={() => { updateSource(starterStudioSource(kind, isChinese)); scheduleSave(); close(); }}>
                {t('恢复示例模板', 'Reset to Starter Template')}
              </MenuRow>
              <MenuRow icon={Trash2} danger onClick={() => {
                setConfirmDelete(true);
                close();
              }}>
                {t('移到最近删除', 'Move to Recently Deleted')}
              </MenuRow>
            </>}
          </Popover>
        </div>
      </header>

      {navigation && relations.children.length > 0 && (
        <div className="ax-studio-subpages-bar">
          <SubpageIndex
            entries={relations.children}
            readOnly={false}
            onCreateChild={navigation.onCreateChild}
            creating={navigation.creating}
            onNavigate={navigation.onNavigate}
            onOpenNote={navigation.onOpenNote}
          />
        </div>
      )}

      <div className="ax-studio-body"><div className="ax-studio-split">
        {viewMode !== 'preview' && !slideFullscreen && (
          <div className={'ax-studio-pane ax-studio-code-pane' + (viewMode === 'code' ? ' is-solo' : '')}>
            <div className="ax-studio-subbar">
              <span>{t(isCsv ? '源码' : '源代码', 'Source')} · {isCsv ? 'CSV' : spec.codeLanguage.toUpperCase()}</span>
              <div className="ax-studio-subbar-actions">
                {kind === 'data' && <>
                  <button type="button" className="ax-studio-mini-btn" onClick={() => formatData(true)}>{t('格式化', 'Format')}</button>
                  {parsedData?.mode === 'json' && <button type="button" className="ax-studio-mini-btn" onClick={() => formatData(false)}>{t('压缩', 'Minify')}</button>}
                </>}
                <button
                  type="button"
                  className={'ax-studio-mini-btn' + (wordWrap ? ' is-active' : '')}
                  onClick={() => setWordWrap(w => !w)}
                  title={t('自动换行', 'Toggle Word Wrap')}
                >
                  <WrapText size={12} /><span>{t('换行', 'Wrap')}</span>
                </button>
                <span className="ax-studio-line-count">{lineCount} {t('行', 'lines')}</span>
              </div>
            </div>
            <div className="ax-studio-editor-wrap">
              <textarea ref={sourceField}
                onSelect={event => rememberSelection(event.currentTarget)}
                className={'ax-studio-textarea' + (wordWrap ? ' is-wrapped' : '')}
                spellCheck={false}
                value={source}
                aria-label={t('源码编辑器', 'Source Code Editor')}
                onChange={e => {
                  updateSource(e.currentTarget.value, (e.nativeEvent as InputEvent).inputType);
                  scheduleSave();
                }}
                onKeyDown={handleEditorKeyDown}
              />
            </div>
          </div>
        )}

        {viewMode !== 'code' && (
          <div className={'ax-studio-pane ax-studio-preview-pane' + (viewMode === 'preview' || slideFullscreen ? ' is-solo' : '')}>
            <div className="ax-studio-subbar">
              <span>{t('实时渲染预览', 'Live Preview')}</span>
              <div className="ax-studio-subbar-actions">
                {kind === 'data' && parsedData?.mode === 'json' && <>
                  {[true, false].map(open => <button key={String(open)} type="button" className="ax-studio-mini-btn"
                    onClick={() => { setExpand(open); resetTree(v => v + 1); }}>{open ? t('全部展开', 'Expand all') : t('全部折叠', 'Collapse all')}</button>)}
                </>}
                {kind === 'html' && <>
                  <button type="button" className={'ax-studio-mini-btn' + (htmlViewport === 'full' ? ' is-active' : '')} onClick={() => setHtmlViewport('full')} title={t('桌面视口', 'Desktop')}><Laptop size={12} /></button>
                  <button type="button" className={'ax-studio-mini-btn' + (htmlViewport === 'tablet' ? ' is-active' : '')} onClick={() => setHtmlViewport('tablet')} title={t('平板视口', 'Tablet')}><Tablet size={12} /></button>
                  <button type="button" className={'ax-studio-mini-btn' + (htmlViewport === 'mobile' ? ' is-active' : '')} onClick={() => setHtmlViewport('mobile')} title={t('手机视口', 'Mobile')}><Smartphone size={12} /></button>
                  <button type="button" className="ax-studio-mini-btn" onClick={() => setIframeNonce(n => n + 1)} title={t('重新运行', 'Reload')}><RefreshCw size={12} /></button>
                </>}
                {kind === 'svg' && <>
                  <button type="button" className={'ax-studio-mini-btn' + (svgBg === 'grid' ? ' is-active' : '')} onClick={() => setSvgBg('grid')}>{t('点阵', 'Grid')}</button>
                  <button type="button" className={'ax-studio-mini-btn' + (svgBg === 'light' ? ' is-active' : '')} onClick={() => setSvgBg('light')}>{t('白底', 'Light')}</button>
                  <button type="button" className={'ax-studio-mini-btn' + (svgBg === 'dark' ? ' is-active' : '')} onClick={() => setSvgBg('dark')}>{t('深色', 'Dark')}</button>
                  <button
                    type="button"
                    className="ax-studio-mini-btn"
                    onClick={() => { svgUserZoomedRef.current = true; setSvgCam(c => ({ ...c, zoom: Math.max(0.01, Number((c.zoom / 1.2).toFixed(3))) })); }}
                    title={t('缩小', 'Zoom Out')}
                    aria-label={t('缩小', 'Zoom Out')}
                  ><Minus size={12} /></button>
                  <button type="button" className="ax-studio-mini-btn" onClick={() => { svgUserZoomedRef.current = false; fitSvgToStage(true); }} title={t('适应画布', 'Fit to Canvas')}>{Math.round(svgCam.zoom * 100)}%</button>
                  <button
                    type="button"
                    className="ax-studio-mini-btn"
                    onClick={() => { svgUserZoomedRef.current = true; setSvgCam(c => ({ ...c, zoom: Math.min(6, Number((c.zoom * 1.2).toFixed(3))) })); }}
                    title={t('放大', 'Zoom In')}
                    aria-label={t('放大', 'Zoom In')}
                  ><Plus size={12} /></button>
                </>}
                {kind === 'slides' && <>
                  <button type="button" className={'ax-studio-mini-btn' + (slideGrid ? ' is-active' : '')} onClick={() => setSlideGrid(g => !g)}><Grid2X2 size={12} /><span>{t('总览', 'Grid')}</span></button>
                  <button type="button" className={'ax-studio-mini-btn' + (slideFullscreen ? ' is-active' : '')} onClick={() => { setSlideGrid(false); setSlideFullscreen(f => !f); }}>
                    {slideFullscreen ? <Minimize2 size={12} /> : <Maximize2 size={12} />}
                    <span>{slideFullscreen ? t('退出放映', 'Exit') : t('放映', 'Present')}</span>
                  </button>
                </>}
              </div>
            </div>

            {kind === 'html' && (
              <div className={'ax-studio-html-stage' + (htmlViewport !== 'full' ? ' is-framed' : '')}>
                {debouncedSource.trim() ? (
                  <HtmlPreview key={iframeNonce} source={debouncedSource} maxWidth={iframeMaxWidth} title={title || 'HTML Live Preview'} />
                ) : (
                  <div className="ax-studio-empty-preview">
                    <p>{t('源代码为空，输入 HTML 后将在此实时渲染。', 'Source is empty. Type or paste HTML to render a live preview.')}</p>
                    <button
                      type="button"
                      className="ax-studio-btn"
                      onClick={() => {
                        updateSource(starterStudioSource('html', isChinese));
                        scheduleSave();
                      }}
                    >
                      <RefreshCw size={12} />
                      <span>{t('插入示例模板', 'Insert Starter Template')}</span>
                    </button>
                  </div>
                )}
              </div>
            )}

            {kind === 'markdown' && (
              <div className="ax-studio-doc-preview">
                <article className="ax-studio-doc-inner" dangerouslySetInnerHTML={{ __html: markdownHtml }} />
              </div>
            )}

            {kind === 'latex' && (
              <div className="ax-studio-doc-preview">
                <article className="ax-studio-doc-inner" dangerouslySetInnerHTML={{ __html: latexHtml }} />
              </div>
            )}

            {kind === 'svg' && (
              <div
                ref={svgStageRef}
                className={`ax-studio-svg-stage bg-${svgBg}`}
                onPointerDown={onSvgPointerDown}
                onPointerMove={onSvgPointerMove}
                onPointerUp={onSvgPointerUp}
                onPointerCancel={onSvgPointerUp}
                onLostPointerCapture={onSvgPointerUp}
              >
                {sanitizedSvg ? (
                  <SvgSurface svg={sanitizedSvg} {...svgCam} />
                ) : (
                  <div className="ax-studio-empty-preview">
                    <p>{t('源代码为空，输入 SVG 代码后将在此实时渲染。', 'Source is empty. Paste SVG markup to render a live preview.')}</p>
                  </div>
                )}
              </div>
            )}

            {kind === 'slides' && (
              <div className="ax-studio-slides-stage">
                {slideGrid ? (
                  <div className="ax-studio-slides-grid">
                    {renderedSlides.map((slideHtml, idx) => (
                      <button
                        key={idx}
                        type="button"
                        className={'ax-studio-slide-thumb' + (idx === safeSlideIndex ? ' is-active' : '')}
                        onClick={() => { setSlideIndex(idx); setSlideGrid(false); }}
                      >
                        <div className="ax-studio-doc-inner" style={{ fontSize: 11 }} dangerouslySetInnerHTML={{ __html: slideHtml }} />
                      </button>
                    ))}
                  </div>
                ) : (
                  <>
                    <div ref={slideCard} className="ax-studio-slide-card" tabIndex={0}>
                      <article className="ax-studio-doc-inner" dangerouslySetInnerHTML={{ __html: renderedSlides[safeSlideIndex] ?? '' }} />
                    </div>
                    <div className="ax-studio-slides-nav">
                      <button type="button" className="ax-studio-mini-btn" disabled={safeSlideIndex <= 0} onClick={() => setSlideIndex(i => Math.max(0, i - 1))}>
                        <ChevronLeft size={14} />
                      </button>
                      <span>{safeSlideIndex + 1} / {renderedSlides.length}</span>
                      <button type="button" className="ax-studio-mini-btn" disabled={safeSlideIndex >= renderedSlides.length - 1} onClick={() => setSlideIndex(i => Math.min(renderedSlides.length - 1, i + 1))}>
                        <ChevronRight size={14} />
                      </button>
                    </div>
                  </>
                )}
              </div>
            )}

            {kind === 'data' && (
              <>
              <input className="ax-studio-filter" type="search" value={filter}
                placeholder={isCsv ? t('筛选行与列…', 'Filter rows and columns…') : t('筛选键或值…', 'Filter keys and values…')}
                onChange={event => { setFilter(event.target.value); setExpand(event.target.value ? true : null); }} />
              <div className="ax-studio-data-stage">
                {parsedData?.mode === 'json' && (visibleJson === undefined ? t('无匹配结果', 'No matches')
                  : <JsonTreeNode key={treeVersion + ':' + term} value={visibleJson} depth={0} expand={expand} />)}
                {parsedData?.mode === 'csv' && (
                  <table className="ax-csv-table">
                    <thead>
                      <tr>
                        {parsedData.headers.map((header, colIdx) => (
                          <th key={colIdx} onClick={() => setCsvSort(s => (s?.col === colIdx ? { col: colIdx, asc: !s.asc } : { col: colIdx, asc: true }))}>
                            {header} {csvSort?.col === colIdx ? (csvSort.asc ? '↑' : '↓') : ''}
                          </th>
                        ))}
                      </tr>
                    </thead>
                    <tbody>
                      {sortedCsvRows.map((row, rowIdx) => (
                        <tr key={rowIdx}>
                          {parsedData.headers.map((_, colIdx) => <td key={colIdx}>{row[colIdx] ?? ''}</td>)}
                        </tr>
                      ))}
                    </tbody>
                  </table>
                )}
                {parsedData?.mode === 'error' && (
                  <div className="ax-studio-error-bar">{parsedData.message}</div>
                )}
              </div></>
            )}
          </div>
        )}
      </div></div>
      {confirmDelete && (
        <Modal
          title={t('移到最近删除', 'Move to Recently Deleted')}
          onClose={() => { if (!deleting) setConfirmDelete(false); }}
          footer={<>
            <button type="button" className="ax-secondary-button" disabled={deleting} onClick={() => setConfirmDelete(false)}>
              {t('取消', 'Cancel')}
            </button>
            <button type="button" className="ax-danger-button" disabled={deleting} onClick={() => void confirmDeletePage()}>
              {deleting ? t('正在删除…', 'Moving…') : t('移到最近删除', 'Move to Recently Deleted')}
            </button>
          </>}
        >
          <p>{t(`确定将“${title.trim() || spec.titleZh}”移到最近删除吗？`, `Move “${title.trim() || spec.titleEn}” to Recently Deleted?`)}</p>
        </Modal>
      )}
    </section>
  );
}
