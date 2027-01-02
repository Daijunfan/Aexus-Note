import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import type { KeyboardEvent, MutableRefObject } from 'react';
import { createPortal } from 'react-dom';
import {
  AlertCircle, BookOpen, Check, ChevronDown, ClipboardPaste, Code2, Columns2, Copy, Download,
  Eye, Layers3, Maximize, Minus, Plus, RefreshCw, WrapText, X,
} from 'lucide-react';
import { isTextEditingTarget, isWorkspaceInert, registerWorkspaceCommand, registerWorkspaceFlush, useWorkspaceStore } from '../../store';
import { readClipboardText, writeClipboardText } from '../common/clipboard';
import { DiagramViewport, type DiagramViewportHandle } from '../common/DiagramViewport';
import { installModalKeyTrap } from '../common/keyboard';
import {
  downloadTextFile, exportSvgMarkupToPng, handleCodeTextareaKeyDown,
} from '../common/studioUtils';
import { CodeDiagramSymbol } from '../sidebar/ui';
import {
  appendPadDiagramSnippet, getPadDiagramSpec, isAnyStarterPadDiagramCode, PAD_CODE_DIAGRAM_SPECS,
  PAD_DIAGRAM_CATEGORIES, PAD_SUPPORTED_LANGUAGES, starterPadDiagramCode,
} from './padDiagramCatalog';
import type { PadCodeDiagramType } from './padDiagramCatalog';
import {
  detectDiagramType, DIAGRAM_THEME_OPTIONS, diagramBackground, normalizeDiagramTheme, renderDiagram, stripMermaidFences,
  type DiagramTheme,
} from './diagramRenderer';
import type { PadDiagram, Translate } from './types';
import './padCodeDiagram.css';

type CodeEdit = { source: string; diagramType: PadCodeDiagramType; start: number; end: number };
type ViewMode = 'split' | 'code' | 'preview';

export interface PadCodeDiagramWorkspaceProps {
  diagram: PadDiagram;
  dark: boolean;
  t: Translate;
  draftActionsRef?: MutableRefObject<{ getDraft: () => Partial<PadDiagram>; clearDirty: (resetToDiagram?: boolean) => void } | null>;
  onUpdate: (diagramId: string, patch: Partial<PadDiagram>) => Promise<void>;
  onRetry?: () => Promise<void>;
  onSaveConflictCopy?: () => Promise<void>;
  onDiscardAndReload?: () => Promise<void>;
  suppressSaveErrorBanner?: boolean;
}

function ThemeSwatches({ colors }: { colors: readonly string[] }) {
  return (
    <span className="pad-theme-swatches" aria-hidden="true">
      {colors.map((color, i) => <i key={i} style={{ backgroundColor: color }} />)}
    </span>
  );
}

function savedTheme(svg?: string | null): DiagramTheme | null {
  if (!svg || !/<svg\b[^>]*\bdata-diagram-theme-locked=["']1["']/i.test(svg)) return null;
  const name = svg.match(/<svg\b[^>]*\bdata-diagram-theme=["']([^"']+)["']/i)?.[1];
  return name ? normalizeDiagramTheme(name) : null;
}

function stampThemeLock(svg: string, locked: boolean): string {
  if (!svg) return svg;
  if (locked) {
    if (/\bdata-diagram-theme-locked=/i.test(svg)) return svg;
    return svg.replace(/<svg\b/i, '<svg data-diagram-theme-locked="1"');
  }
  return svg.replace(/\s+data-diagram-theme-locked=["'][^"']*["']/gi, '');
}

export function PadCodeDiagramWorkspace({
  diagram, dark, t, draftActionsRef, onUpdate, onRetry, onSaveConflictCopy, onDiscardAndReload, suppressSaveErrorBanner = false,
}: PadCodeDiagramWorkspaceProps) {
  const isChinese = t('中文', 'EN') === '中文';
  const diagramId = diagram.id;
  const initialType = (diagram.diagramType as PadCodeDiagramType | undefined) ?? 'sequence';
  const [diagramType, setDiagramType] = useState<PadCodeDiagramType>(initialType);
  const [title, setTitle] = useState(diagram.title);
  const [source, setSource] = useState(() => diagram.codeSource ?? starterPadDiagramCode(initialType, isChinese));
  const [debouncedSource, setDebouncedSource] = useState(source);
  const [viewMode, setViewMode] = useState<ViewMode>('split');
  const [split, setSplit] = useState(40);
  const editorRef = useRef<HTMLTextAreaElement>(null);
  const [wordWrap, setWordWrap] = useState(true);
  // Restore selectedTheme ONLY when the user explicitly locked a palette (`data-diagram-theme-locked="1"`);
  // otherwise keep `null` so the diagram dynamically follows global dark/light mode.
  const [selectedTheme, setSelectedTheme] = useState<DiagramTheme | null>(() => savedTheme(diagram.svgPreview));
  const selectedThemeRef = useRef<DiagramTheme | null>(selectedTheme);
  selectedThemeRef.current = selectedTheme;
  const theme = selectedTheme ?? (dark ? 'dark' : 'warm');
  const activeTheme = DIAGRAM_THEME_OPTIONS.find(option => option.id === theme)!;
  const themeTrigger = useRef<HTMLButtonElement>(null);
  const [themeAnchor, setThemeAnchor] = useState<DOMRect | null>(null);
  const pendingTheme = useRef<DiagramTheme | 'auto' | null>(null);
  const [rendered, setRendered] = useState<{ svg: string; key: string; source: string }>({ svg: '', key: '', source: '' });
  const [renderError, setRenderError] = useState<string | null>(null);
  const [saveError, setSaveError] = useState<string | null>(null);
  const [actionError, setActionError] = useState<string | null>(null);
  const [saveState, setSaveState] = useState<'saved' | 'saving' | 'dirty'>('saved');
  const [copied, setCopied] = useState(false);
  const [typeMenuAnchor, setTypeMenuAnchor] = useState<DOMRect | null>(null);
  const [syntaxGuideAnchor, setSyntaxGuideAnchor] = useState<DOMRect | null>(null);
  const syntaxGuideTrigger = useRef<HTMLButtonElement>(null);
  const [pendingConfirm, setPendingConfirm] = useState<{ kind: 'switch'; nextType: PadCodeDiagramType } | { kind: 'reset' } | null>(null);

  const [zoomPct, setZoomPct] = useState(100);
  const viewportRef = useRef<DiagramViewportHandle>(null);
  const confirmActionRef = useRef<HTMLButtonElement>(null);

  const aliveRef = useRef(true);
  const editSeqRef = useRef(0);
  const dirtyRef = useRef(false);
  const titleDirtyRef = useRef(false);
  const saveTimerRef = useRef<number | null>(null);
  const saveChainRef = useRef<Promise<void>>(Promise.resolve());
  const latestDraftRef = useRef({ title, source, diagramType, svgMarkup: rendered.svg, svgSource: rendered.source });
  latestDraftRef.current = { title, source, diagramType, svgMarkup: rendered.svg, svgSource: rendered.source };
  const updateTitle = useCallback((nextTitle: string) => {
    latestDraftRef.current = { ...latestDraftRef.current, title: nextTitle };
    setTitle(nextTitle);
  }, []);
  // One journal for the textarea, Tab, snippets and template replacements.
  // Browser textarea history misses programmatic changes and disappears in Preview.
  const undo = useRef<CodeEdit[]>([]);
  const redo = useRef<CodeEdit[]>([]);
  const selection = useRef({ start: 0, end: 0 });
  const typing = useRef({ kind: '', time: 0, caret: 0 });
  const clearHistory = () => {
    undo.current = [];
    redo.current = [];
    typing.current.kind = '';
    selection.current = { start: 0, end: 0 };
  };
  const snapshot = () => {
    const { source, diagramType } = latestDraftRef.current;
    return { source, diagramType, ...selection.current };
  };
  const updateSource = (nextSource: string, nextType = latestDraftRef.current.diagramType, inputKind = '') => {
    const prev = snapshot();
    if (prev.source === nextSource && prev.diagramType === nextType) return;
    const last = typing.current;
    const time = performance.now();
    const merge = inputKind && last.kind === inputKind && (inputKind === 'insertCompositionText'
      || (time - last.time < 600 && last.caret === prev.start && prev.start === prev.end
        && ['insertText', 'deleteContentBackward', 'deleteContentForward'].includes(inputKind)));
    if (!merge) {
      undo.current.push(prev);
      if (undo.current.length > 80) undo.current.shift();
    }
    redo.current = [];
    typing.current = { kind: inputKind, time, caret: editorRef.current?.selectionEnd ?? 0 };
    latestDraftRef.current = { ...latestDraftRef.current, source: nextSource, diagramType: nextType };
    setDiagramType(nextType);
    setSource(nextSource);
  };
  const lineCount = useMemo(() => {
    let lines = 1;
    for (let i = 0; i < source.length; i += 1) if (source.charCodeAt(i) === 10) lines += 1;
    return lines;
  }, [source]);
  const onUpdateRef = useRef(onUpdate);
  onUpdateRef.current = onUpdate;
  const onRetryRef = useRef(onRetry);
  onRetryRef.current = onRetry;
  const diagramTitleRef = useRef(diagram.title);
  diagramTitleRef.current = diagram.title;

  const diagramPropRef = useRef(diagram);
  diagramPropRef.current = diagram;

  const clearDirtyDraft = useCallback((resetToDiagram = false) => {
    if (saveTimerRef.current !== null) {
      window.clearTimeout(saveTimerRef.current);
      saveTimerRef.current = null;
    }
    editSeqRef.current += 1;
    dirtyRef.current = false;
    titleDirtyRef.current = false;
    if (aliveRef.current) {
      if (resetToDiagram) {
        clearHistory();
        const cur = diagramPropRef.current;
        const nextType = (cur.diagramType as PadCodeDiagramType | undefined) ?? 'sequence';
        const nextCode = cur.codeSource ?? starterPadDiagramCode(nextType, isChinese);
        setDiagramType(nextType);
        pendingTheme.current = null;
        setSelectedTheme(savedTheme(cur.svgPreview));
        setTitle(cur.title);
        setSource(nextCode);
        setDebouncedSource(nextCode);
        if (nextType !== latestDraftRef.current.diagramType || nextCode.trim() !== latestDraftRef.current.svgSource) {
          setRendered({ svg: '', key: '', source: '' });
        }
      }
      setSaveError(null);
      setSaveState('saved');
    }
  }, [isChinese]);

  useEffect(() => {
    if (!draftActionsRef) return;
    draftActionsRef.current = {
      getDraft: () => {
        const { title: nextTitle, source: nextSource, diagramType: nextType, svgMarkup, svgSource } = latestDraftRef.current;
        return {
          padKind: 'code',
          title: nextTitle.trim() || diagramTitleRef.current,
          diagramType: nextType,
          codeSource: nextSource,
          svgPreview: svgSource === nextSource.trim() ? (svgMarkup || null) : null,
        };
      },
      clearDirty: clearDirtyDraft,
    };
    return () => { draftActionsRef.current = null; };
  }, [draftActionsRef, clearDirtyDraft]);

  // Sync external reloads (e.g., Discard & Reload, sidebar rename, or external CLI updates) when not mid-edit
  useEffect(() => {
    if (!titleDirtyRef.current && diagram.title !== latestDraftRef.current.title) {
      setTitle(diagram.title);
    }
    if (!dirtyRef.current) {
      const restoredTheme = savedTheme(diagram.svgPreview);
      if (!pendingTheme.current) setSelectedTheme(restoredTheme);
      const nextType = (diagram.diagramType as PadCodeDiagramType | undefined) ?? 'sequence';
      const nextCode = diagram.codeSource ?? starterPadDiagramCode(nextType, isChinese);
      if (nextType !== latestDraftRef.current.diagramType || nextCode !== latestDraftRef.current.source) {
        clearHistory();
        setDiagramType(nextType);
        setSource(nextCode);
        setDebouncedSource(nextCode);
        setRendered({ svg: '', key: '', source: '' });
      }
    }
  }, [diagram.id, diagram.updatedAt, diagram.title, diagram.codeSource, diagram.diagramType, diagram.svgPreview, isChinese]);

  // Debounce source rendering (280ms avoids mid-keystroke white flashes)
  useEffect(() => {
    const timer = window.setTimeout(() => setDebouncedSource(source), 280);
    return () => window.clearTimeout(timer);
  }, [source]);

  // Auto-focus editor ONLY when explicitly created via "Paste / Write Mermaid Code"
  // (never stealing sidebar tree focus when a blank diagram is selected after deleting a neighbor).
  useEffect(() => {
    const win = window as unknown as Record<string, unknown>;
    if (win.__aexusFocusCodeDiagramId === diagramId && viewMode !== 'preview') {
      delete win.__aexusFocusCodeDiagramId;
      requestAnimationFrame(() => editorRef.current?.focus({ preventScroll: true }));
    }
  }, [diagramId]);

  const persistNow = useCallback((rethrow = false): Promise<void> => {
    if (saveTimerRef.current !== null) {
      window.clearTimeout(saveTimerRef.current);
      saveTimerRef.current = null;
    }
    const task = saveChainRef.current.catch(() => undefined).then(async () => {
      if (!dirtyRef.current) return;
      const saveSeq = editSeqRef.current;
      const includeTitle = titleDirtyRef.current;
      const { title: nextTitle, source: nextSource, diagramType: nextType, svgMarkup: nextSvg, svgSource } = latestDraftRef.current;
      if (aliveRef.current) {
        setSaveState('saving');
        setSaveError(null);
      }
      try {
        const patch: Partial<PadDiagram> = {
          padKind: 'code',
          diagramType: nextType,
          codeSource: nextSource,
          svgPreview: svgSource === nextSource.trim()
            ? (nextSvg ? stampThemeLock(nextSvg, selectedThemeRef.current !== null) : null)
            : null,
        };
        if (includeTitle) {
          patch.title = nextTitle.trim() || diagramTitleRef.current;
        }
        await onUpdateRef.current(diagramId, patch);
        if (editSeqRef.current === saveSeq) {
          dirtyRef.current = false;
          titleDirtyRef.current = false;
          if (aliveRef.current) setSaveState('saved');
        }
      } catch (cause) {
        if (aliveRef.current && editSeqRef.current === saveSeq) {
          setSaveState('dirty');
          setSaveError(cause instanceof Error ? cause.message : String(cause));
        }
        if (rethrow) throw cause;
      }
    });
    saveChainRef.current = task.catch(() => undefined);
    return task;
  }, [diagramId]);

  const persistNowRef = useRef(persistNow);
  persistNowRef.current = persistNow;

  const scheduleSave = useCallback(() => {
    editSeqRef.current += 1;
    dirtyRef.current = true;
    setSaveState('dirty');
    if (saveTimerRef.current !== null) window.clearTimeout(saveTimerRef.current);
    saveTimerRef.current = window.setTimeout(() => {
      void persistNowRef.current(false);
    }, 550);
  }, []);

  const travel = useCallback((direction: 'undo' | 'redo') => {
    const entry = (direction === 'undo' ? undo : redo).current.pop();
    if (!entry) return;
    (direction === 'undo' ? redo : undo).current.push(snapshot());
    typing.current.kind = '';
    const { source, diagramType, start, end } = entry;
    selection.current = { start, end };
    latestDraftRef.current = { ...latestDraftRef.current, source, diagramType };
    setSource(source);
    setDiagramType(diagramType);
    setDebouncedSource(source);
    scheduleSave();
    requestAnimationFrame(() => {
      if (latestDraftRef.current.source === source) editorRef.current?.setSelectionRange(start, end);
    });
  }, [scheduleSave]);

  useEffect(() => {
    const when = () => {
      const state = useWorkspaceStore.getState();
      const focus = document.activeElement;
      return state.section === 'pad' && state.selectedId === diagramId && !state.isComposing
        && !isWorkspaceInert() && !document.querySelector('[aria-modal="true"]')
        && (focus === editorRef.current || !isTextEditingTarget(focus));
    };
    const offUndo = registerWorkspaceCommand('edit.undo', () => travel('undo'), { priority: 80, when });
    const offRedo = registerWorkspaceCommand('edit.redo', () => travel('redo'), { priority: 80, when });
    return () => { offUndo(); offRedo(); };
  }, [diagramId, travel]);

  useEffect(() => {
    const editor = editorRef.current;
    if (!editor) return;
    const beforeInput = (event: InputEvent) => {
      if (event.inputType === 'historyUndo' || event.inputType === 'historyRedo') {
        event.preventDefault();
        travel(event.inputType === 'historyUndo' ? 'undo' : 'redo');
      } else {
        selection.current = { start: editor.selectionStart, end: editor.selectionEnd };
      }
    };
    editor.addEventListener('beforeinput', beforeInput);
    return () => editor.removeEventListener('beforeinput', beforeInput);
  }, [viewMode, travel]);

  // Register with global workspace flush so switching Pads flushes THIS diagram BEFORE opening the next one.
  useEffect(() => {
    aliveRef.current = true;
    const unregister = registerWorkspaceFlush(() => {
      if (dirtyRef.current) return persistNowRef.current(true);
    }, { priority: 95 });
    return () => {
      aliveRef.current = false;
      unregister();
      if (saveTimerRef.current !== null) {
        window.clearTimeout(saveTimerRef.current);
        saveTimerRef.current = null;
      }
      if (dirtyRef.current) void persistNowRef.current(false);
    };
  }, [diagramId]);

  const renderKey = `${diagramId}:${diagramType}:${theme}`;
  useEffect(() => {
    let active = true;
    const code = debouncedSource.trim();
    if (!code) {
      setRendered({ svg: '', key: renderKey, source: '' });
      setRenderError(null);
      return;
    }

    void renderDiagram(code, theme, () => active).then(svg => {
      if (!active || !svg) return;
      setRendered({ svg, key: renderKey, source: code });
      // Persist a deliberate choice with its matching SVG, or backfill svgPreview if a slow render finished after save.
      if (pendingTheme.current === theme || pendingTheme.current === 'auto') {
        pendingTheme.current = null;
        scheduleSave();
      } else if (!dirtyRef.current && !diagramPropRef.current.svgPreview && code === latestDraftRef.current.source.trim()) {
        scheduleSave();
      }
      setRenderError(null);
    }).catch(err => {
      if (!active) return;
      // Preserve last valid rendered SVG (dimmed + error pill) to avoid white-screen flashes while typing.
      const message = err instanceof Error ? err.message : String(err);
      const line = Number(message.match(/\bline\s*:?\s*(\d+)/i)?.[1] ?? err?.hash?.loc?.first_line);
      const offset = debouncedSource.slice(0, debouncedSource.indexOf(code)).split('\n').length - 1;
      setRenderError(line ? t('第 ' + (line + offset) + ' 行', 'Line ' + (line + offset)) + ' · ' + message : message);
    });
    return () => { active = false; };
  }, [debouncedSource, theme, renderKey, scheduleSave]);

  // Toolbar & syntax guide popovers render outside clipped panes via Portal.
  useEffect(() => {
    if (!typeMenuAnchor && !themeAnchor && !syntaxGuideAnchor) return;
    const closeMenu = () => {
      setTypeMenuAnchor(null);
      setThemeAnchor(null);
      setSyntaxGuideAnchor(null);
    };
    const onDown = (e: MouseEvent) => {
      const target = e.target instanceof Element ? e.target : null;
      if (!target?.closest('.pad-code-type-popover, .pad-code-type-select')) setTypeMenuAnchor(null);
      if (!target?.closest('.pad-theme-popover, .pad-theme-trigger')) setThemeAnchor(null);
      if (!target?.closest('.pad-syntax-guide-popover, .pad-syntax-guide-trigger, .pad-lang-pill')) setSyntaxGuideAnchor(null);
    };
    const onKey = (e: globalThis.KeyboardEvent) => {
      if (e.isComposing || e.keyCode === 229) return;
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        closeMenu();
        if (themeAnchor) themeTrigger.current?.focus();
        else if (syntaxGuideAnchor) syntaxGuideTrigger.current?.focus();
      }
    };
    document.addEventListener('pointerdown', onDown);
    document.addEventListener('keydown', onKey);
    window.addEventListener('resize', closeMenu);
    window.addEventListener('blur', closeMenu);
    return () => {
      document.removeEventListener('pointerdown', onDown);
      document.removeEventListener('keydown', onKey);
      window.removeEventListener('resize', closeMenu);
      window.removeEventListener('blur', closeMenu);
    };
  }, [typeMenuAnchor, themeAnchor, syntaxGuideAnchor]);

  // Keyboard & focus handling for replace-code confirmation dialog
  useEffect(() => {
    if (!pendingConfirm) return;
    const previousFocus = document.activeElement as HTMLElement | null;
    confirmActionRef.current?.focus();
    const disposeTrap = installModalKeyTrap({
      container: () => document.querySelector<HTMLElement>('.pad-code-confirm-dialog'),
      onEscape: () => setPendingConfirm(null),
      enableButtonArrows: true,
    });
    return () => {
      disposeTrap();
      if (previousFocus && document.contains(previousFocus)) previousFocus.focus({ preventScroll: true });
    };
  }, [pendingConfirm]);

  const spec = useMemo(() => getPadDiagramSpec(diagramType), [diagramType]);

  const isSourceStarter = (text: string, _type?: PadCodeDiagramType) => isAnyStarterPadDiagramCode(text);

  const applySwitchDiagramType = (nextType: PadCodeDiagramType) => {
    setPendingConfirm(null);
    const nextCode = starterPadDiagramCode(nextType, isChinese);
    updateSource(nextCode, nextType);
    setDebouncedSource(nextCode);
    scheduleSave();
  };

  const applyResetTemplate = () => {
    setPendingConfirm(null);
    const next = starterPadDiagramCode(diagramType, isChinese);
    updateSource(next);
    setDebouncedSource(next);
    scheduleSave();
  };

  const switchDiagramType = (nextType: PadCodeDiagramType) => {
    setTypeMenuAnchor(null);
    setSyntaxGuideAnchor(null);
    if (nextType === diagramType && !isSourceStarter(source, diagramType)) return;
    if (nextType === diagramType && source.trim()) return;
    if (!isSourceStarter(source, diagramType)) {
      setPendingConfirm({ kind: 'switch', nextType });
      return;
    }
    applySwitchDiagramType(nextType);
  };

  const loadExampleDiagramType = (nextType: PadCodeDiagramType) => {
    setTypeMenuAnchor(null);
    setSyntaxGuideAnchor(null);
    if (nextType === diagramType) {
      const starter = starterPadDiagramCode(nextType, isChinese).trim();
      if (source.trim() === starter) return;
      if (!isSourceStarter(source, diagramType) && source.trim()) {
        setPendingConfirm({ kind: 'reset' });
        return;
      }
      applyResetTemplate();
      return;
    }
    if (!isSourceStarter(source, diagramType) && source.trim()) {
      setPendingConfirm({ kind: 'switch', nextType });
      return;
    }
    applySwitchDiagramType(nextType);
  };

  const requestResetTemplate = () => {
    if (!isSourceStarter(source, diagramType)) {
      setPendingConfirm({ kind: 'reset' });
      return;
    }
    applyResetTemplate();
  };

  const handleKeyDown = (event: KeyboardEvent<HTMLTextAreaElement>) => {
    const key = event.key.toLowerCase();
    if (!event.nativeEvent.isComposing && event.keyCode !== 229 && (event.metaKey || event.ctrlKey)
      && !event.altKey && (key === 'z' || key === 'y')) {
      event.preventDefault();
      event.stopPropagation();
      travel(event.shiftKey || key === 'y' ? 'redo' : 'undo');
      return;
    }
    handleCodeTextareaKeyDown(event, latestDraftRef.current.source, updateSource, () => { void persistNowRef.current(false); }, scheduleSave);
  };

  const handleCopyCode = async () => {
    try {
      setActionError(null);
      await writeClipboardText(source);
      setCopied(true);
      window.setTimeout(() => { if (aliveRef.current) setCopied(false); }, 1400);
    } catch (cause) {
      setActionError(cause instanceof Error ? cause.message : String(cause));
    }
  };

  const handleExportSvg = async () => {
    if (!rendered.svg) return;
    try {
      setActionError(null);
      await downloadTextFile(`${title.trim() || spec.defaultTitleEn}.svg`, rendered.svg, 'image/svg+xml;charset=utf-8');
    } catch (cause) {
      setActionError(cause instanceof Error ? cause.message : String(cause));
    }
  };

  const handleExportPng = async () => {
    if (!rendered.svg) return;
    try {
      setActionError(null);
      const outcome = await exportSvgMarkupToPng(rendered.svg, title.trim() || spec.defaultTitleEn, diagramBackground(theme));
      if (outcome === 'svg') setActionError(t('PNG 转换失败，已改为导出 SVG。', 'PNG conversion failed. Exported SVG instead.'));
    } catch (cause) {
      setActionError(cause instanceof Error ? cause.message : String(cause));
    }
  };

  const handleRetrySave = async () => {
    setSaveError(null);
    try {
      if (onRetryRef.current) {
        await onRetryRef.current();
      }
      if (dirtyRef.current) {
        await persistNowRef.current(true);
      }
      if (aliveRef.current) {
        setSaveError(null);
        setSaveState(dirtyRef.current ? 'dirty' : 'saved');
      }
    } catch (cause) {
      if (aliveRef.current) {
        setSaveState('dirty');
        setSaveError(cause instanceof Error ? cause.message : String(cause));
      }
    }
  };

  const handlePasteMermaidCode = async () => {
    try {
      setActionError(null);
      const text = await readClipboardText();
      if (!text || !text.trim()) {
        if (viewMode === 'preview') setViewMode('split');
        requestAnimationFrame(() => {
          editorRef.current?.focus();
          editorRef.current?.select();
        });
        return;
      }
      const detectedRaw = detectDiagramType(text);
      const cleaned = stripMermaidFences(text);
      const detected = detectedRaw ?? detectDiagramType(cleaned);
      const hasCustomExisting = !isSourceStarter(latestDraftRef.current.source, latestDraftRef.current.diagramType);
      if (!detected && hasCustomExisting) {
        setActionError(t(
          '剪贴板内容未识别为有效的图表或文档代码（支持 Mermaid / DFD / Markdown / Graphviz DOT / PlantUML / D2 / UML / SVG），已保留当前内容。',
          'Clipboard text was not recognized as valid syntax (Mermaid, DFD, Markdown, Graphviz DOT, PlantUML, D2, UML, or SVG). Existing content preserved.',
        ));
        return;
      }
      const nextType = detected ?? latestDraftRef.current.diagramType;
      if (hasCustomExisting) {
        // Dry-run validation render before mutating or saving an existing custom diagram so
        // malformed clipboard syntax can never overwrite saved work.
        try {
          const validatedSvg = await renderDiagram(cleaned, theme, () => aliveRef.current);
          if (!aliveRef.current || !validatedSvg) return;
          const nextRenderKey = `${diagramId}:${nextType}:${theme}`;
          setRendered({ svg: validatedSvg, key: nextRenderKey, source: cleaned });
          setRenderError(null);
        } catch (parseCause) {
          if (!aliveRef.current) return;
          const detail = parseCause instanceof Error ? parseCause.message : String(parseCause);
          setActionError(t(
            '剪贴板中的图表代码存在语法错误，已保留当前图表：',
            'Clipboard diagram code has a syntax error; existing diagram preserved: ',
          ) + detail);
          return;
        }
      }
      updateSource(cleaned, nextType);
      setDebouncedSource(cleaned);
      scheduleSave();
    } catch (cause) {
      setActionError(cause instanceof Error ? cause.message : String(cause));
    }
  };

  const canExport = Boolean(rendered.svg && rendered.key === renderKey && rendered.source === source.trim() && !renderError);
  return (
    <section className="pad-code-studio" aria-label={t('代码绘图工作台', 'Code Diagram Studio')}>
      <header className="pad-code-header">
        <div className="pad-code-title-wrap">
          <button
            type="button"
            className="pad-code-type-select"
            onClick={e => {
              const rect = e.currentTarget.getBoundingClientRect();
              setSyntaxGuideAnchor(null);
              setThemeAnchor(null);
              setTypeMenuAnchor(prev => (prev ? null : rect));
            }}
            title={t('查看示例并一键切换（直接改代码可自动识别 Mermaid / DFD / Markdown / DOT / PlantUML / D2 / UML / SVG）', 'Browse Examples (Auto-Detects Mermaid, DFD, Markdown, DOT, PlantUML, D2, UML & SVG)')}
          >
            <CodeDiagramSymbol size={13} />
            <span>{t(spec.labelZh, spec.labelEn)}</span>
            <ChevronDown size={11} />
          </button>

          <input
            className="pad-code-title-input"
            value={title}
            aria-label={t('图表标题', 'Diagram Title')}
            onChange={e => {
              titleDirtyRef.current = true;
              updateTitle(e.currentTarget.value);
              scheduleSave();
            }}
            onBlur={() => { if (dirtyRef.current) void persistNow(false); }}
            onKeyDown={e => {
              if (e.nativeEvent.isComposing || e.keyCode === 229) return;
              if (e.key === 'Enter') e.currentTarget.blur();
            }}
          />
          <span className="pad-code-save-state" title={saveError ?? undefined}>
            {saveError
              ? t('保存失败', 'Save failed')
              : saveState === 'saving' ? t('保存中…', 'Saving…') : saveState === 'dirty' ? t('未保存', 'Unsaved') : t('已保存', 'Saved')}
          </span>
        </div>

        <div className="pad-code-actions">
          <div className="pad-code-segmented" role="group" aria-label={t('视图模式', 'View Mode')}>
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

          <button
            ref={themeTrigger} type="button" className="pad-code-btn pad-theme-trigger"
            title={t('切换配色主题', 'Switch Diagram Theme')} aria-haspopup="menu" aria-expanded={!!themeAnchor}
            onClick={e => {
              setTypeMenuAnchor(null);
              setThemeAnchor(themeAnchor ? null : e.currentTarget.getBoundingClientRect());
            }}
          >
            <ThemeSwatches colors={activeTheme.swatches} />
            {t(activeTheme.labelZh, activeTheme.labelEn)}
            <ChevronDown size={12} />
          </button>

          <button type="button" className="pad-code-btn" onClick={() => void handlePasteMermaidCode()} title={t('从剪贴板直接粘贴并渲染图表代码（Mermaid / DOT / PlantUML / D2 / UML / SVG）', 'Paste & Render Diagram Code (Mermaid, DOT, PlantUML, D2, UML, SVG)')}>
            <ClipboardPaste size={13} />
            <span>{t('粘贴代码', 'Paste')}</span>
          </button>

          <button type="button" className="pad-code-btn" onClick={() => void handleCopyCode()} title={t('复制图表代码', 'Copy Code')}>
            {copied ? <Check size={13} /> : <Copy size={13} />}
            <span>{copied ? t('已复制', 'Copied') : t('代码', 'Copy')}</span>
          </button>

          <button type="button" className="pad-code-btn" disabled={!canExport} onClick={() => void handleExportSvg()} title={t('导出 SVG 矢量图', 'Export SVG')}>
            <Download size={13} /><span>SVG</span>
          </button>
          <button type="button" className="pad-code-btn" disabled={!canExport} onClick={() => void handleExportPng()} title={t('导出高清 PNG', 'Export PNG (2x)')}>
            <span>PNG</span>
          </button>
        </div>
      </header>

      {saveError && !suppressSaveErrorBanner && (
        <div className="pad-code-error-bar" role="alert">
          <AlertCircle size={13} />
          <span>{t('保存失败：', 'Save failed: ')}{saveError}</span>
          <button type="button" className="pad-code-mini-btn" onClick={() => { void handleRetrySave(); }}>
            {t('重试', 'Retry')}
          </button>
          {onSaveConflictCopy && (
            <button type="button" className="pad-code-mini-btn" onClick={() => {
              void onSaveConflictCopy().catch((cause: unknown) => {
                if (aliveRef.current) setActionError(cause instanceof Error ? cause.message : String(cause));
              });
            }}>
              {t('另存为副本', 'Save Copy')}
            </button>
          )}
          {onDiscardAndReload && (
            <button type="button" className="pad-code-mini-btn" onClick={() => {
              clearDirtyDraft(true);
              void onDiscardAndReload().catch((cause: unknown) => {
                if (aliveRef.current) setActionError(cause instanceof Error ? cause.message : String(cause));
              });
            }}>
              {t('放弃并重载', 'Discard')}
            </button>
          )}
        </div>
      )}

      {actionError && (
        <div className="pad-code-error-bar" role="alert">
          <AlertCircle size={13} />
          <span>{actionError}</span>
          <button type="button" className="pad-code-mini-btn" aria-label={t('关闭提示', 'Dismiss')} onClick={() => setActionError(null)}>
            <X size={12} />
          </button>
        </div>
      )}

      <div className="pad-code-body">
        {viewMode !== 'preview' && (
          <div style={viewMode === 'split' ? { flexBasis: split + '%' } : undefined} className={'pad-code-editor-pane' + (viewMode === 'code' ? ' is-solo' : '')}>
            <div className="pad-code-subbar">
              <span>
                {spec.engine === 'graphviz' ? 'Graphviz DOT'
                  : spec.engine === 'plantuml' ? 'PlantUML'
                    : spec.engine === 'd2' ? 'D2'
                      : spec.engine === 'dfd' ? 'DFD'
                        : spec.engine === 'markdown' ? 'Markdown + KaTeX'
                          : spec.engine === 'svg' ? 'SVG Vector'
                            : spec.engine === 'usecase' ? 'UML Use Case'
                              : 'Mermaid'} · {t('自动识别', 'Auto')} · {lineCount} {t('行', 'lines')}
              </span>
              <div style={{ display: 'inline-flex', alignItems: 'center', gap: 4 }}>
                <button
                  ref={syntaxGuideTrigger}
                  type="button"
                  className={'pad-code-mini-btn pad-syntax-guide-trigger' + (syntaxGuideAnchor ? ' is-active' : '')}
                  aria-haspopup="dialog"
                  aria-expanded={Boolean(syntaxGuideAnchor)}
                  onClick={e => {
                    const rect = e.currentTarget.getBoundingClientRect();
                    setTypeMenuAnchor(null);
                    setThemeAnchor(null);
                    setSyntaxGuideAnchor(prev => (prev ? null : rect));
                  }}
                  title={t('查看所有支持的代码渲染语法与示例', 'View All Supported Code Languages & Examples')}
                >
                  <BookOpen size={11} /><span>{t('支持语法', 'Supported Syntax')}</span>
                </button>
                <button
                  type="button"
                  className={'pad-code-mini-btn' + (wordWrap ? ' is-active' : '')}
                  onClick={() => setWordWrap(w => !w)}
                  title={t('自动换行', 'Toggle Word Wrap')}
                >
                  <WrapText size={11} /><span>{t('换行', 'Wrap')}</span>
                </button>
                <button
                  type="button"
                  className="pad-code-mini-btn"
                  onClick={requestResetTemplate}
                  title={t('重置为示例模板', 'Reset to Starter Template')}
                >
                  <RefreshCw size={11} /><span>{t('示例模板', 'Template')}</span>
                </button>
              </div>
            </div>
            <div className="pad-code-lang-strip" aria-label={t('支持的渲染引擎', 'Supported Rendering Engines')}>
              {PAD_SUPPORTED_LANGUAGES.map(lang => (
                <button
                  key={lang.engine}
                  type="button"
                  className={'pad-lang-pill' + (spec.engine === lang.engine ? ' is-active' : '')}
                  title={`${t(lang.labelZh, lang.labelEn)} — ${t(lang.triggersZh, lang.triggersEn)}`}
                  onClick={e => {
                    const rect = e.currentTarget.getBoundingClientRect();
                    setTypeMenuAnchor(null);
                    setThemeAnchor(null);
                    setSyntaxGuideAnchor(rect);
                  }}
                >
                  <i style={{ backgroundColor: lang.accentHex }} aria-hidden="true" />
                  <span>{lang.shortLabel}</span>
                </button>
              ))}
            </div>
            {spec.snippets.length > 0 && (
              <div className="pad-code-snippets">
                {spec.snippets.map((snip, idx) => (
                  <button
                    key={idx}
                    type="button"
                    className="pad-code-snippet-chip"
                    onClick={() => {
                      updateSource(appendPadDiagramSnippet(latestDraftRef.current.source, snip.code));
                      scheduleSave();
                    }}
                  >
                    {t(snip.labelZh, snip.labelEn)}
                  </button>
                ))}
              </div>
            )}
            <textarea ref={editorRef}
              className={'pad-code-textarea' + (wordWrap ? ' is-wrapped' : '')}
              spellCheck={false}
              value={source}
              placeholder={t('在此粘贴或编写任意代码（支持 Mermaid / DFD / Markdown+LaTeX / Graphviz DOT / PlantUML / D2 / UML / SVG，自动识别并渲染）…', 'Paste or write code here (Mermaid, DFD, Markdown+KaTeX, Graphviz DOT, PlantUML, D2, UML, or SVG — auto-detected)…')}
              aria-label={t('图表代码编辑器', 'Diagram Code Editor')}
              onPaste={e => {
                const pasted = e.clipboardData.getData('text/plain');
                if (!pasted) return;
                // Detect diagram type on raw fenced text BEFORE stripping fences (preserves ```markdown / ```dfd hints).
                const detected = detectDiagramType(pasted);
                const cleaned = stripMermaidFences(pasted);
                const el = e.currentTarget;
                const replacesAll = el.selectionStart === 0 && el.selectionEnd === el.value.length;
                const replaceStarterWithFullDiagram = Boolean(detected && isSourceStarter(el.value, diagramType));
                if (cleaned !== pasted.trim() || replacesAll || replaceStarterWithFullDiagram) {
                  e.preventDefault();
                  const next = (replacesAll || replaceStarterWithFullDiagram)
                    ? cleaned
                    : el.value.slice(0, el.selectionStart) + cleaned + el.value.slice(el.selectionEnd);
                  const nextType = detected ?? detectDiagramType(next) ?? diagramType;
                  updateSource(next, nextType, 'insertFromPaste');
                  setDebouncedSource(next);
                  scheduleSave();
                }
              }}
              onChange={e => {
                const next = e.currentTarget.value;
                const detected = detectDiagramType(next) ?? diagramType;
                updateSource(next, detected, (e.nativeEvent as InputEvent).inputType);
                scheduleSave();
              }}
              onSelect={({ currentTarget }) => { selection.current = { start: currentTarget.selectionStart, end: currentTarget.selectionEnd }; }}
              onCompositionEnd={() => { typing.current.kind = ''; }}
              onKeyDown={handleKeyDown}
            />
          </div>
        )}

        {viewMode === 'split' && <div role="separator" aria-orientation="vertical" tabIndex={0}
          aria-label={t('调整代码区宽度', 'Resize code pane')} aria-valuemin={20} aria-valuemax={80} aria-valuenow={Math.round(split)}
          className="pad-code-divider" onDoubleClick={() => setSplit(40)}
          onKeyDown={e => {
            if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') setSplit(v => Math.min(80, Math.max(20, v + (e.key === 'ArrowLeft' ? -2 : 2))));
          }}
          onPointerDown={e => e.currentTarget.setPointerCapture(e.pointerId)}
          onPointerMove={e => {
            if (!e.currentTarget.hasPointerCapture(e.pointerId)) return;
            const rect = e.currentTarget.parentElement!.getBoundingClientRect();
            setSplit(Math.min(80, Math.max(20, (e.clientX - rect.left) / rect.width * 100)));
          }} />}
        {viewMode !== 'code' && (
          <div className="pad-code-canvas-pane" data-palette={theme}>
            <DiagramViewport
              ref={viewportRef}
              svg={rendered.svg}
              fitKey={`${diagramId}:${diagramType}`}
              paperBackground={diagramBackground(theme)}
              isolateShadow
              bottomHudInset={72}
              className={renderError && rendered.svg ? 'is-stale-preview' : undefined}
              ariaLabel={t('图表预览画布', 'Diagram Preview Canvas')}
              onZoomChange={setZoomPct}
            >
              {!renderError && (
                <div className="pad-code-empty-canvas">
                  <p>{t('在左侧粘贴或编写任意代码，自动识别渲染出版级高清矢量图与文档卡片：', 'Paste or write any supported syntax on the left to auto-detect and render publication-grade vector diagrams:')}</p>
                  <div className="pad-empty-lang-badges">
                    {PAD_SUPPORTED_LANGUAGES.map(lang => (
                      <button
                        key={lang.engine}
                        type="button"
                        className="pad-empty-lang-chip"
                        onClick={() => switchDiagramType(lang.sampleType)}
                        title={t(lang.coverageZh, lang.coverageEn)}
                      >
                        <i style={{ backgroundColor: lang.accentHex }} aria-hidden="true" />
                        <span>{lang.shortLabel}</span>
                      </button>
                    ))}
                  </div>
                  <button type="button" className="pad-code-btn is-primary" onClick={() => void handlePasteMermaidCode()}>
                    <ClipboardPaste size={13} />
                    <span>{t('粘贴图表代码', 'Paste Diagram Code')}</span>
                  </button>
                </div>
              )}
            </DiagramViewport>

            {renderError && (
              <div className="pad-code-error-pill" role="alert">
                <AlertCircle size={14} style={{ flexShrink: 0 }} />
                <button type="button" title={renderError} onClick={() => {
                  const line = Number(renderError.match(/^(?:第 |Line )(\d+)/)?.[1]);
                  if (!line) return;
                  if (viewMode === 'preview') setViewMode('split');
                  requestAnimationFrame(() => {
                    const lines = source.split('\n');
                    const start = lines.slice(0, line - 1).reduce((n, l) => n + l.length + 1, 0);
                    editorRef.current?.focus();
                    editorRef.current?.setSelectionRange(start, start + (lines[line - 1]?.length ?? 0));
                  });
                }}>{renderError}</button>
              </div>
            )}

            {rendered.svg && (
              <div className="pad-code-hud">
                <button type="button" onClick={() => viewportRef.current?.zoomBy(1 / 1.18)} title={t('缩小', 'Zoom Out')}>
                  <Minus size={13} />
                </button>
                <button type="button" onClick={() => viewportRef.current?.reset100()} title={t('重置为 100%', 'Reset to 100%')}>
                  {zoomPct}%
                </button>
                <button type="button" onClick={() => viewportRef.current?.zoomBy(1.18)} title={t('放大', 'Zoom In')}>
                  <Plus size={13} />
                </button>
                <div className="pad-code-hud-sep" />
                <button type="button" onClick={() => viewportRef.current?.fit()} title={t('适应画布（双击画布也可适应）', 'Fit to Canvas (Double-click canvas)')}>
                  <Maximize size={13} />
                </button>
              </div>
            )}
          </div>
        )}
      </div>

      {themeAnchor && createPortal(
        <div
          className="pad-theme-popover" role="menu" aria-label={t('配色主题', 'Diagram Theme')} data-dark={dark}
          style={{
            left: Math.max(8, Math.min(themeAnchor.right - 312, window.innerWidth - 320)),
            top: Math.max(8, Math.min(themeAnchor.bottom + 6, window.innerHeight - 376)),
          }}
          onBlur={e => {
            // In WebKit a mouse click on a button can blur without focusing
            // the next button. Let the outside-pointer handler own that case.
            const next = e.relatedTarget;
            if (next instanceof Node && !e.currentTarget.contains(next) && next !== themeTrigger.current) setThemeAnchor(null);
          }}
          onKeyDown={e => {
            if (!['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(e.key)) return;
            e.preventDefault();
            const buttons = Array.from(e.currentTarget.querySelectorAll('button'));
            const i = buttons.indexOf(document.activeElement as HTMLButtonElement);
            const next = e.key === 'Home' ? 0 : e.key === 'End' ? buttons.length - 1
              : (i + (e.key === 'ArrowDown' ? 1 : -1) + buttons.length) % buttons.length;
            buttons[next].focus();
          }}
        >
          <button type="button" role="menuitemradio" aria-checked={selectedTheme === null}
            autoFocus={selectedTheme === null}
            onClick={() => {
              if (selectedTheme !== null) {
                pendingTheme.current = 'auto';
                setSelectedTheme(null);
                scheduleSave();
              }
              setThemeAnchor(null);
              themeTrigger.current?.focus();
            }}
          >
            <ThemeSwatches colors={dark ? DIAGRAM_THEME_OPTIONS.find(o => o.id === 'dark')!.swatches : DIAGRAM_THEME_OPTIONS.find(o => o.id === 'warm')!.swatches} />
            <span>
              <strong>{t('跟随系统', 'Auto Theme')}</strong>
              <span className="pad-theme-alt">{t('Auto Theme', '跟随系统')}</span>
              <small>{t('随应用深浅模式自动切换暖纸与暗夜纸配色', 'Automatically follows app light/dark appearance')}</small>
            </span>
            {selectedTheme === null && <Check size={15} />}
          </button>
          {DIAGRAM_THEME_OPTIONS.map(option => (
            <button key={option.id} type="button" role="menuitemradio" aria-checked={selectedTheme === option.id}
              autoFocus={selectedTheme === option.id}
              onClick={() => {
                if (selectedTheme !== option.id) {
                  pendingTheme.current = option.id;
                  setSelectedTheme(option.id);
                  if (option.id === theme) scheduleSave();
                }
                setThemeAnchor(null);
                themeTrigger.current?.focus();
              }}
            >
              <ThemeSwatches colors={option.swatches} />
              <span>
                <strong>{t(option.labelZh, option.labelEn)}</strong>
                <span className="pad-theme-alt">{t(option.labelEn, option.labelZh)}</span>
                <small>{t(option.descZh, option.descEn)}</small>
              </span>
              {selectedTheme === option.id && <Check size={15} />}
            </button>
          ))}
        </div>, document.body,
      )}

      {typeMenuAnchor && createPortal(
        <div
          className="pad-code-type-popover"
          style={{
            left: Math.max(8, Math.min(typeMenuAnchor.left, window.innerWidth - 492)),
            top: Math.max(8, Math.min(typeMenuAnchor.bottom + 6, window.innerHeight - Math.min(540, window.innerHeight - 16) - 8)),
          }}
        >
          <div className="pad-code-type-hint">
            {t(
              '全引擎通用画布：直接编写或粘贴 Mermaid / DFD / Markdown+LaTeX / Graphviz DOT / PlantUML / D2 / UML / SVG 均可自动识别渲染，点下方示例一键载入。',
              'Universal canvas: write or paste Mermaid, DFD, Markdown+KaTeX, Graphviz DOT, PlantUML, D2, UML, or SVG — auto-detected & rendered. Click any example below.',
            )}
          </div>
          {PAD_DIAGRAM_CATEGORIES.map(cat => (
            <div key={cat.id} className="pad-code-type-section">
              <div className="pad-code-type-group">
                <span>{t(cat.labelZh, cat.labelEn)}</span>
                <small>{t(cat.tagZh, cat.tagEn)}</small>
              </div>
              <div className="pad-code-type-grid">
                {PAD_CODE_DIAGRAM_SPECS.filter(item => item.category === cat.id).map(item => (
                  <button
                    key={item.type}
                    type="button"
                    className={'pad-code-type-option' + (item.type === diagramType ? ' is-active' : '')}
                    onClick={() => switchDiagramType(item.type)}
                    title={t(item.descZh, item.descEn)}
                  >
                    <span className="pad-code-type-option-label">
                      <i className="pad-code-type-dot" style={{ backgroundColor: item.accentHex }} aria-hidden="true" />
                      <span>{t(item.labelZh, item.labelEn)}</span>
                    </span>
                    {item.type === diagramType && <Check size={13} />}
                  </button>
                ))}
              </div>
            </div>
          ))}
        </div>,
        document.body,
      )}

      {syntaxGuideAnchor && createPortal(
        <div
          className="pad-syntax-guide-popover"
          role="dialog"
          aria-label={t('支持的代码渲染语法指南', 'Supported Code Languages Reference')}
          data-dark={dark}
          style={{
            left: Math.max(8, Math.min(syntaxGuideAnchor.left - 80, window.innerWidth - 536)),
            top: Math.max(8, Math.min(syntaxGuideAnchor.bottom + 8, window.innerHeight - Math.min(580, window.innerHeight - 16) - 8)),
          }}
        >
          <div className="pad-syntax-guide-head">
            <div className="pad-syntax-guide-title">
              <Layers3 size={14} />
              <strong>{t('支持的代码渲染语法（8 大引擎 · 26 类图表/文档）', 'Supported Code Languages (8 Engines · 26 Types)')}</strong>
            </div>
            <button type="button" className="pad-code-mini-btn" aria-label={t('关闭', 'Close')} onClick={() => setSyntaxGuideAnchor(null)}>
              <X size={13} />
            </button>
          </div>
          <p className="pad-syntax-guide-sub">
            {t(
              '在左侧直接编写或粘贴任意下列语法（支持带 ``` 代码围栏），无需手动切引擎，自动识别并输出出版级 SVG / 2x PNG。',
              'Write or paste any syntax below (with or without ``` fences) — auto-detected with zero engine switching, exporting crisp SVG & 2x PNG.',
            )}
          </p>
          <div className="pad-syntax-guide-list">
            {PAD_SUPPORTED_LANGUAGES.map(lang => (
              <div key={lang.engine} className={'pad-syntax-guide-row' + (spec.engine === lang.engine ? ' is-current' : '')}>
                <div className="pad-syntax-guide-info">
                  <div className="pad-syntax-guide-row-top">
                    <i className="pad-code-type-dot" style={{ backgroundColor: lang.accentHex }} aria-hidden="true" />
                    <strong>{t(lang.labelZh, lang.labelEn)}</strong>
                    <code>{lang.fenceHint}</code>
                    {spec.engine === lang.engine && <span className="pad-syntax-active-tag">{t('当前', 'Active')}</span>}
                  </div>
                  <div className="pad-syntax-guide-desc">{t(lang.coverageZh, lang.coverageEn)}</div>
                  <div className="pad-syntax-guide-triggers">{t(lang.triggersZh, lang.triggersEn)}</div>
                </div>
                <button
                  type="button"
                  className="pad-syntax-load-btn"
                  onClick={() => loadExampleDiagramType(lang.sampleType)}
                >
                  {t('载入示例', 'Load Example')}
                </button>
              </div>
            ))}
          </div>
        </div>,
        document.body,
      )}

      {pendingConfirm && createPortal(
        <div className="pad-code-confirm-backdrop" role="presentation" onClick={() => setPendingConfirm(null)}>
          <div
            className="pad-code-confirm-dialog"
            role="dialog"
            aria-modal="true"
            aria-label={pendingConfirm.kind === 'switch' ? t('切换图表类型', 'Switch Diagram Type') : t('重置示例模板', 'Reset Starter Template')}
            onClick={e => e.stopPropagation()}
          >
            <h3>{t('替换当前图表代码？', 'Replace current diagram code?')}</h3>
            <p>
              {pendingConfirm.kind === 'switch'
                ? t('切换图表类型将用新模板覆盖当前编辑的代码，是否继续？', 'Switching diagram type will replace your edited source with the new template. Continue?')
                : t('重置示例模板将覆盖当前编辑的代码，是否继续？', 'Resetting to the starter template will overwrite your edited source. Continue?')}
            </p>
            <div className="pad-code-confirm-actions">
              <button type="button" className="pad-code-btn" onClick={() => setPendingConfirm(null)}>{t('取消', 'Cancel')}</button>
              <button
                ref={confirmActionRef}
                type="button"
                className="pad-code-btn is-primary"
                onClick={() => {
                  if (pendingConfirm.kind === 'switch') applySwitchDiagramType(pendingConfirm.nextType);
                  else applyResetTemplate();
                }}
              >
                {pendingConfirm.kind === 'switch' ? t('切换并替换', 'Switch & Replace') : t('重置并替换', 'Reset & Replace')}
              </button>
            </div>
          </div>
        </div>,
        document.body,
      )}
    </section>
  );
}
