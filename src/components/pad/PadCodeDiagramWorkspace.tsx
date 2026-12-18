import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import type { KeyboardEvent, MutableRefObject, PointerEvent } from 'react';
import { createPortal } from 'react-dom';
import {
  AlertCircle, Check, ChevronDown, Code2, Columns2, Copy, Download,
  Eye, Maximize, Minus, Palette, Plus, RefreshCw, WrapText, X,
} from 'lucide-react';
import { registerWorkspaceFlush } from '../../store/transitions';
import { writeClipboardText } from '../common/clipboard';
import {
  downloadTextFile, exportSvgMarkupToPng, handleCodeTextareaKeyDown, useWheelZoom,
} from '../common/studioUtils';
import { CodeDiagramSymbol } from '../sidebar/ui';
import {
  getPadDiagramSpec, PAD_CODE_DIAGRAM_SPECS, PAD_DIAGRAM_CATEGORIES, starterPadDiagramCode,
} from './padDiagramCatalog';
import type { PadCodeDiagramType } from './padDiagramCatalog';
import { isUseCaseDsl, renderUseCaseDiagramSvg } from './useCaseRenderer';
import type { PadDiagram, Translate } from './types';
import './padCodeDiagram.css';

type ViewMode = 'split' | 'code' | 'preview';
type DiagramTheme = 'warm' | 'default' | 'neutral' | 'forest' | 'dark';

export interface PadCodeDiagramWorkspaceProps {
  diagram: PadDiagram;
  dark: boolean;
  t: Translate;
  draftActionsRef?: MutableRefObject<{ getDraft: () => Partial<PadDiagram>; clearDirty: (resetToDiagram?: boolean) => void } | null>;
  onUpdate: (diagramId: string, patch: Partial<PadDiagram>) => Promise<void>;
  onRetry?: () => Promise<void>;
  onSaveConflictCopy?: () => Promise<void>;
  onDiscardAndReload?: () => Promise<void>;
}

let mermaidModulePromise: Promise<typeof import('mermaid')['default']> | null = null;
let initializedMermaidTheme: DiagramTheme | null = null;
let mermaidRenderChain: Promise<void> = Promise.resolve();

function loadMermaid() {
  if (!mermaidModulePromise) {
    mermaidModulePromise = import('mermaid')
      .then(mod => mod.default)
      .catch(err => {
        mermaidModulePromise = null;
        throw err;
      });
  }
  return mermaidModulePromise;
}

function enqueueMermaidTask<T>(task: () => Promise<T>): Promise<T> {
  const next = mermaidRenderChain.catch(() => undefined).then(task);
  mermaidRenderChain = next.then(() => undefined, () => undefined);
  return next;
}

let renderSeq = 0;

export function PadCodeDiagramWorkspace({
  diagram, dark, t, draftActionsRef, onUpdate, onRetry, onSaveConflictCopy, onDiscardAndReload,
}: PadCodeDiagramWorkspaceProps) {
  const isChinese = t('中文', 'EN') === '中文';
  const diagramId = diagram.id;
  const initialType = (diagram.diagramType as PadCodeDiagramType | undefined) ?? 'sequence';
  const [diagramType, setDiagramType] = useState<PadCodeDiagramType>(initialType);
  const [title, setTitle] = useState(diagram.title);
  const [source, setSource] = useState(() => diagram.codeSource ?? starterPadDiagramCode(initialType, isChinese));
  const [debouncedSource, setDebouncedSource] = useState(source);
  const [viewMode, setViewMode] = useState<ViewMode>('split');
  const [wordWrap, setWordWrap] = useState(true);
  const [theme, setTheme] = useState<DiagramTheme>(() => (dark ? 'dark' : 'warm'));
  const [rendered, setRendered] = useState<{ svg: string; key: string; source: string }>({ svg: '', key: '', source: '' });
  const [renderError, setRenderError] = useState<string | null>(null);
  const [saveError, setSaveError] = useState<string | null>(null);
  const [actionError, setActionError] = useState<string | null>(null);
  const [saveState, setSaveState] = useState<'saved' | 'saving' | 'dirty'>('saved');
  const [copied, setCopied] = useState(false);
  const [typeMenuAnchor, setTypeMenuAnchor] = useState<DOMRect | null>(null);
  const [pendingConfirm, setPendingConfirm] = useState<{ kind: 'switch'; nextType: PadCodeDiagramType } | { kind: 'reset' } | null>(null);

  const [cam, setCam] = useState({ x: 0, y: 0, zoom: 1 });
  const userTransformedRef = useRef(false);
  const panRef = useRef<{ x: number; y: number; sx: number; sy: number } | null>(null);
  const viewportRef = useRef<HTMLDivElement>(null);
  const svgWrapRef = useRef<HTMLDivElement>(null);
  const confirmCancelRef = useRef<HTMLButtonElement>(null);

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
  const updateSource = useCallback((nextSource: string) => {
    latestDraftRef.current = { ...latestDraftRef.current, source: nextSource };
    setSource(nextSource);
  }, []);
  const updateDiagramType = useCallback((nextType: PadCodeDiagramType) => {
    latestDraftRef.current = { ...latestDraftRef.current, diagramType: nextType };
    setDiagramType(nextType);
  }, []);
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
        const cur = diagramPropRef.current;
        const nextType = (cur.diagramType as PadCodeDiagramType | undefined) ?? 'sequence';
        const nextCode = cur.codeSource ?? starterPadDiagramCode(nextType, isChinese);
        setDiagramType(nextType);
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
      const nextType = (diagram.diagramType as PadCodeDiagramType | undefined) ?? 'sequence';
      const nextCode = diagram.codeSource ?? starterPadDiagramCode(nextType, isChinese);
      if (nextType !== latestDraftRef.current.diagramType || nextCode !== latestDraftRef.current.source) {
        setDiagramType(nextType);
        setSource(nextCode);
        setDebouncedSource(nextCode);
        setRendered({ svg: '', key: '', source: '' });
      }
    }
  }, [diagram.id, diagram.updatedAt, diagram.title, diagram.codeSource, diagram.diagramType, isChinese]);

  // Follow app light/dark toggle unless user explicitly chose a custom non-default palette
  useEffect(() => {
    setTheme(prev => (dark && prev === 'warm' ? 'dark' : !dark && prev === 'dark' ? 'warm' : prev));
  }, [dark]);

  // Debounce source rendering
  useEffect(() => {
    const timer = window.setTimeout(() => setDebouncedSource(source), 160);
    return () => window.clearTimeout(timer);
  }, [source]);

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
          svgPreview: svgSource === nextSource.trim() ? (nextSvg || null) : null,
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

  // Render diagram (Custom UML Use Case renderer OR Mermaid offline renderer)
  useEffect(() => {
    let active = true;
    const code = debouncedSource.trim();
    const renderKey = `${diagramId}:${diagramType}`;
    if (!code) {
      setRendered({ svg: '', key: renderKey, source: '' });
      setRenderError(null);
      return;
    }

    const doRender = async () => {
      try {
        if (isUseCaseDsl(code)) {
          const svg = renderUseCaseDiagramSvg(code, theme === 'dark');
          if (active) {
            setRendered({ svg, key: renderKey, source: code });
            setRenderError(null);
          }
          return;
        }

        const svgResult = await enqueueMermaidTask(async () => {
          if (!active) return null;
          const mermaid = await loadMermaid();
          if (!active) return null;
          let mmdId: string | null = null;
          try {
            if (initializedMermaidTheme !== theme) {
              const isWarm = theme === 'warm';
              mermaid.initialize({
                startOnLoad: false,
                securityLevel: 'strict',
                theme: isWarm ? 'base' : theme,
                fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif',
                gantt: {
                  barHeight: 28,
                  barGap: 10,
                  fontSize: 13,
                  leftPadding: 96,
                  rightPadding: 32,
                  useMaxWidth: true,
                },
                flowchart: {
                  padding: 16,
                  subGraphTitleMargin: { top: 10, bottom: 14 },
                },
                ...(isWarm
                  ? {
                      themeVariables: {
                        background: '#FAF8F4',
                        primaryColor: '#FFFDF7',
                        primaryTextColor: '#1F1D19',
                        primaryBorderColor: '#C68A12',
                        lineColor: '#6B665E',
                        secondaryColor: '#F3EFE6',
                        tertiaryColor: '#FEF3C7',
                        clusterBkg: '#FFFFFF',
                        clusterBorder: '#D6CEBE',
                        actorBkg: '#FFFDF7',
                        actorBorder: '#C68A12',
                        actorTextColor: '#1F1D19',
                        signalColor: '#57534E',
                        signalTextColor: '#1F1D19',
                        sequenceNumberColor: '#FFFFFF',
                        noteBkgColor: '#FEF3C7',
                        noteBorderColor: '#D97706',
                        sectionBkgColor: '#FAF8F4',
                        altSectionBkgColor: '#F3EFE6',
                        gridColor: '#D6CEBE',
                        taskBkgColor: '#FEF3C7',
                        taskBorderColor: '#C68A12',
                        activeTaskBkgColor: '#FDE68A',
                        activeTaskBorderColor: '#B45309',
                        doneTaskBkgColor: '#E7E2D6',
                        doneTaskBorderColor: '#78716C',
                        critBkgColor: '#FECACA',
                        critBorderColor: '#B91C1C',
                        taskTextColor: '#1F1D19',
                        taskTextDarkColor: '#1F1D19',
                        taskTextOutsideColor: '#1F1D19',
                        taskTextClickableColor: '#1F1D19',
                      },
                    }
                  : theme === 'dark'
                    ? {
                        themeVariables: {
                          sequenceNumberColor: '#171614',
                        },
                      }
                    : {
                        themeVariables: {
                          sequenceNumberColor: '#FFFFFF',
                        },
                      }),
              });
              initializedMermaidTheme = theme;
            }
            mmdId = `aexus-pad-mmd-${++renderSeq}`;
            const result = await mermaid.render(mmdId, code);
            let normalized = result.svg;
            const vbMatch = normalized.match(/viewBox="[\s\d.eE+-]+\s+[\s\d.eE+-]+\s+([\d.eE+-]+)\s+([\d.eE+-]+)"/);
            if (vbMatch) {
              const vbW = Math.ceil(Number(vbMatch[1]));
              const vbH = Math.ceil(Number(vbMatch[2]));
              if (Number.isFinite(vbW) && Number.isFinite(vbH) && vbW > 0 && vbH > 0) {
                normalized = normalized.replace(/<svg\b([^>]*)>/, (_m, attrs: string) => {
                  const cleaned = attrs
                    .replace(/\s+width="[^"]*"/g, '')
                    .replace(/\s+height="[^"]*"/g, '')
                    .replace(/\s+style="[^"]*"/g, '');
                  return `<svg${cleaned} width="${vbW}" height="${vbH}">`;
                });
              }
            }
            return normalized;
          } finally {
            // Mermaid appends temporary #d<id> error containers directly to document.body on parse failure.
            if (mmdId) {
              document.getElementById(`d${mmdId}`)?.remove();
              document.getElementById(mmdId)?.remove();
            }
          }
        });
        if (active && svgResult !== null) {
          setRendered({ svg: svgResult, key: renderKey, source: code });
          setRenderError(null);
        }
      } catch (err) {
        if (active) {
          const msg = err instanceof Error ? err.message : String(err);
          setRenderError(msg);
        }
      }
    };

    void doRender();
    return () => { active = false; };
  }, [debouncedSource, theme, diagramId, diagramType]);

  const fitView = useCallback(() => {
    const vp = viewportRef.current;
    const svg = svgWrapRef.current?.querySelector('svg');
    if (!vp || !svg) {
      setCam({ x: 0, y: 0, zoom: 1 });
      return;
    }
    const vb = svg.viewBox?.baseVal;
    const attrW = Number(svg.getAttribute('width'));
    const attrH = Number(svg.getAttribute('height'));
    let sw = (vb && vb.width > 0) ? vb.width : (Number.isFinite(attrW) && attrW > 0 ? attrW : 0);
    let sh = (vb && vb.height > 0) ? vb.height : (Number.isFinite(attrH) && attrH > 0 ? attrH : 0);
    if (!sw || !sh) {
      try {
        const bbox = svg.getBBox();
        if (bbox.width > 0 && bbox.height > 0) {
          sw = bbox.width + 24;
          sh = bbox.height + 24;
        }
      } catch {
        // fallback below
      }
    }
    sw = sw || 640;
    sh = sh || 420;
    const availW = Math.max(180, vp.clientWidth - 48);
    const availH = Math.max(180, vp.clientHeight - 86);
    const nextZoom = Math.max(0.2, Math.min(1.35, Math.min(availW / sw, availH / sh)));
    userTransformedRef.current = false;
    setCam({ x: 0, y: -14, zoom: Number(nextZoom.toFixed(2)) });
  }, []);

  // Auto-fit strictly AFTER the newly rendered SVG for (diagramId:diagramType) has mounted in DOM
  const lastFittedKeyRef = useRef('');
  useEffect(() => {
    if (!rendered.svg || !rendered.key) return;
    if (lastFittedKeyRef.current !== rendered.key) {
      lastFittedKeyRef.current = rendered.key;
      userTransformedRef.current = false;
      requestAnimationFrame(() => fitView());
    }
  }, [rendered, fitView]);

  // Re-fit when viewport resizes (e.g. toggling Split <-> Preview or resizing window) unless user manually zoomed/panned
  useEffect(() => {
    const vp = viewportRef.current;
    if (!vp || viewMode === 'code' || typeof ResizeObserver === 'undefined') return;
    let raf = 0;
    const observer = new ResizeObserver(() => {
      if (userTransformedRef.current) return;
      if (raf) cancelAnimationFrame(raf);
      raf = requestAnimationFrame(() => fitView());
    });
    observer.observe(vp);
    return () => {
      if (raf) cancelAnimationFrame(raf);
      observer.disconnect();
    };
  }, [viewMode, fitView, rendered.svg]);

  // Native non-passive wheel listener so zoom never triggers browser scroll warnings
  useWheelZoom(
    viewportRef,
    true,
    factor => {
      userTransformedRef.current = true;
      setCam(c => ({ ...c, zoom: Math.max(0.2, Math.min(5, Number((c.zoom * factor).toFixed(3)))) }));
    },
    [viewMode],
  );

  // Close type dropdown on outside click / Escape
  useEffect(() => {
    if (!typeMenuAnchor) return;
    const onDown = (e: MouseEvent) => {
      const target = e.target as HTMLElement | null;
      if (!target?.closest('.pad-code-type-popover') && !target?.closest('.pad-code-type-select')) {
        setTypeMenuAnchor(null);
      }
    };
    const onKey = (e: globalThis.KeyboardEvent) => {
      if (e.isComposing || e.keyCode === 229) return;
      if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); setTypeMenuAnchor(null); }
    };
    const closeMenu = () => setTypeMenuAnchor(null);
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
  }, [typeMenuAnchor]);

  // Keyboard & focus handling for replace-code confirmation dialog
  useEffect(() => {
    if (!pendingConfirm) return;
    const previousFocus = document.activeElement as HTMLElement | null;
    confirmCancelRef.current?.focus();
    const onKey = (e: globalThis.KeyboardEvent) => {
      if (e.isComposing || e.keyCode === 229) return;
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        setPendingConfirm(null);
        return;
      }
      if (e.key === 'Tab') {
        const dialog = document.querySelector<HTMLElement>('.pad-code-confirm-dialog');
        if (!dialog) return;
        const focusables = Array.from(dialog.querySelectorAll<HTMLElement>('button:not(:disabled), [tabindex]:not([tabindex="-1"])'));
        if (!focusables.length) return;
        const first = focusables[0];
        const last = focusables[focusables.length - 1];
        if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus(); }
        else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus(); }
      }
    };
    document.addEventListener('keydown', onKey, true);
    return () => {
      document.removeEventListener('keydown', onKey, true);
      if (previousFocus && document.contains(previousFocus)) previousFocus.focus({ preventScroll: true });
    };
  }, [pendingConfirm]);

  const spec = useMemo(() => getPadDiagramSpec(diagramType), [diagramType]);

  const isSourceStarter = (text: string, type: PadCodeDiagramType) => {
    const trimmed = text.trim();
    return !trimmed
      || trimmed === starterPadDiagramCode(type, true).trim()
      || trimmed === starterPadDiagramCode(type, false).trim();
  };

  const applySwitchDiagramType = (nextType: PadCodeDiagramType) => {
    setPendingConfirm(null);
    updateDiagramType(nextType);
    const nextCode = starterPadDiagramCode(nextType, isChinese);
    setRendered({ svg: '', key: '', source: '' });
    latestDraftRef.current = { ...latestDraftRef.current, diagramType: nextType, source: nextCode, svgMarkup: '', svgSource: '' };
    updateSource(nextCode);
    setDebouncedSource(nextCode);
    scheduleSave();
  };

  const applyResetTemplate = () => {
    setPendingConfirm(null);
    const next = starterPadDiagramCode(diagramType, isChinese);
    setRendered({ svg: '', key: '', source: '' });
    latestDraftRef.current = { ...latestDraftRef.current, source: next, svgMarkup: '', svgSource: '' };
    updateSource(next);
    setDebouncedSource(next);
    scheduleSave();
  };

  const switchDiagramType = (nextType: PadCodeDiagramType) => {
    setTypeMenuAnchor(null);
    if (nextType === diagramType) return;
    if (!isSourceStarter(source, diagramType)) {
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
      await exportSvgMarkupToPng(rendered.svg, title.trim() || spec.defaultTitleEn, theme === 'dark' ? '#171614' : '#FAF8F4');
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

  const onPointerDown = (e: PointerEvent<HTMLDivElement>) => {
    if (e.button !== 0) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    panRef.current = { x: cam.x, y: cam.y, sx: e.clientX, sy: e.clientY };
  };
  const onPointerMove = (e: PointerEvent<HTMLDivElement>) => {
    const pan = panRef.current;
    if (!pan) return;
    userTransformedRef.current = true;
    setCam(c => ({ ...c, x: pan.x + (e.clientX - pan.sx), y: pan.y + (e.clientY - pan.sy) }));
  };
  const onPointerUp = () => { panRef.current = null; };

  const cycleTheme = () => {
    const order: DiagramTheme[] = ['warm', 'default', 'neutral', 'forest', 'dark'];
    const idx = order.indexOf(theme);
    setTheme(order[(idx + 1) % order.length]);
  };

  const themeLabels: Record<DiagramTheme, [string, string]> = {
    warm: ['暖纸', 'Warm'],
    default: ['经典', 'Default'],
    neutral: ['极简', 'Neutral'],
    forest: ['森林', 'Forest'],
    dark: ['暗夜', 'Dark'],
  };

  return (
    <section className="pad-code-studio" aria-label={t('代码绘图工作台', 'Code Diagram Studio')}>
      <header className="pad-code-header">
        <div className="pad-code-title-wrap">
          <button
            type="button"
            className="pad-code-type-select"
            onClick={e => {
              const rect = e.currentTarget.getBoundingClientRect();
              setTypeMenuAnchor(prev => (prev ? null : rect));
            }}
            title={t('切换图表类型并加载模板', 'Switch Diagram Type')}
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

          <button type="button" className="pad-code-btn" onClick={cycleTheme} title={t('切换配色主题', 'Switch Diagram Theme')}>
            <Palette size={13} />
            <span>{t(...themeLabels[theme])}</span>
          </button>

          <button type="button" className="pad-code-btn" onClick={() => void handleCopyCode()} title={t('复制图表代码', 'Copy Code')}>
            {copied ? <Check size={13} /> : <Copy size={13} />}
            <span>{copied ? t('已复制', 'Copied') : t('代码', 'Copy')}</span>
          </button>

          <button type="button" className="pad-code-btn" onClick={() => void handleExportSvg()} title={t('导出 SVG 矢量图', 'Export SVG')}>
            <Download size={13} /><span>SVG</span>
          </button>
          <button type="button" className="pad-code-btn" onClick={() => void handleExportPng()} title={t('导出高清 PNG', 'Export PNG (2x)')}>
            <span>PNG</span>
          </button>
        </div>
      </header>

      {saveError && (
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
          <div className={'pad-code-editor-pane' + (viewMode === 'code' ? ' is-solo' : '')}>
            <div className="pad-code-subbar">
              <span>{spec.engine === 'usecase' ? 'UML Use Case DSL / Mermaid' : 'Mermaid DSL'} · {lineCount} {t('行', 'lines')}</span>
              <div style={{ display: 'inline-flex', alignItems: 'center', gap: 4 }}>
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
            {spec.snippets.length > 0 && (
              <div className="pad-code-snippets">
                {spec.snippets.map((snip, idx) => (
                  <button
                    key={idx}
                    type="button"
                    className="pad-code-snippet-chip"
                    onClick={() => {
                      updateSource(latestDraftRef.current.source + snip.code);
                      scheduleSave();
                    }}
                  >
                    {t(snip.labelZh, snip.labelEn)}
                  </button>
                ))}
              </div>
            )}
            <textarea
              className={'pad-code-textarea' + (wordWrap ? ' is-wrapped' : '')}
              spellCheck={false}
              value={source}
              aria-label={t('图表代码编辑器', 'Diagram Code Editor')}
              onChange={e => {
                updateSource(e.currentTarget.value);
                scheduleSave();
              }}
              onKeyDown={handleKeyDown}
            />
          </div>
        )}

        {viewMode !== 'code' && (
          <div className="pad-code-canvas-pane">
            <div
              ref={viewportRef}
              className="pad-code-viewport"
              onPointerDown={onPointerDown}
              onPointerMove={onPointerMove}
              onPointerUp={onPointerUp}
              onPointerCancel={onPointerUp}
              onLostPointerCapture={onPointerUp}
            >
              <div
                ref={svgWrapRef}
                className="pad-code-svg-wrap"
                style={{ transform: `translate(${cam.x}px, ${cam.y}px) scale(${cam.zoom})` }}
                dangerouslySetInnerHTML={{ __html: rendered.svg }}
              />
            </div>

            {renderError && (
              <div className="pad-code-error-pill" role="alert">
                <AlertCircle size={14} style={{ flexShrink: 0 }} />
                <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{renderError}</span>
              </div>
            )}

            <div className="pad-code-hud">
              <button type="button" onClick={() => { userTransformedRef.current = true; setCam(c => ({ ...c, zoom: Math.max(0.2, Number((c.zoom / 1.15).toFixed(2))) })); }} title={t('缩小', 'Zoom Out')}>
                <Minus size={13} />
              </button>
              <button type="button" onClick={() => { userTransformedRef.current = true; setCam({ x: 0, y: 0, zoom: 1 }); }} title={t('重置为 100%', 'Reset to 100%')}>
                {Math.round(cam.zoom * 100)}%
              </button>
              <button type="button" onClick={() => { userTransformedRef.current = true; setCam(c => ({ ...c, zoom: Math.min(5, Number((c.zoom * 1.15).toFixed(2))) })); }} title={t('放大', 'Zoom In')}>
                <Plus size={13} />
              </button>
              <div className="pad-code-hud-sep" />
              <button type="button" onClick={fitView} title={t('适应画布', 'Fit to Canvas')}>
                <Maximize size={13} />
              </button>
            </div>
          </div>
        )}
      </div>

      {typeMenuAnchor && createPortal(
        <div
          className="pad-code-type-popover"
          style={{
            left: Math.max(8, Math.min(typeMenuAnchor.left, window.innerWidth - 284)),
            top: Math.max(8, Math.min(typeMenuAnchor.bottom + 6, window.innerHeight - Math.min(460, window.innerHeight - 16) - 8)),
          }}
        >
          {PAD_DIAGRAM_CATEGORIES.map(cat => (
            <div key={cat.id}>
              <div className="pad-code-type-group">{t(cat.labelZh, cat.labelEn)}</div>
              {PAD_CODE_DIAGRAM_SPECS.filter(item => item.category === cat.id).map(item => (
                <button
                  key={item.type}
                  type="button"
                  className={'pad-code-type-option' + (item.type === diagramType ? ' is-active' : '')}
                  onClick={() => switchDiagramType(item.type)}
                >
                  <span>{t(item.labelZh, item.labelEn)}</span>
                  {item.type === diagramType && <Check size={13} />}
                </button>
              ))}
            </div>
          ))}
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
              <button ref={confirmCancelRef} type="button" className="pad-code-btn" onClick={() => setPendingConfirm(null)}>{t('取消', 'Cancel')}</button>
              <button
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
