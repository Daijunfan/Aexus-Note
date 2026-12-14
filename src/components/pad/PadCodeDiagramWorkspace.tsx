import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import type { KeyboardEvent, PointerEvent } from 'react';
import { createPortal } from 'react-dom';
import {
  AlertCircle, Check, ChevronDown, Code2, Columns2, Copy, Download,
  Eye, Maximize, Minus, Palette, Plus, RefreshCw,
} from 'lucide-react';
import { registerWorkspaceFlush } from '../../store/transitions';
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
  onUpdate: (diagramId: string, patch: Partial<PadDiagram>) => Promise<void>;
}

let mermaidModulePromise: Promise<typeof import('mermaid')['default']> | null = null;
let initializedMermaidTheme: DiagramTheme | null = null;

function loadMermaid() {
  if (!mermaidModulePromise) {
    mermaidModulePromise = import('mermaid').then(mod => mod.default);
  }
  return mermaidModulePromise;
}

let renderSeq = 0;

export function PadCodeDiagramWorkspace({ diagram, dark, t, onUpdate }: PadCodeDiagramWorkspaceProps) {
  const isChinese = t('中文', 'EN') === '中文';
  const diagramId = diagram.id;
  const initialType = (diagram.diagramType as PadCodeDiagramType | undefined) ?? 'sequence';
  const [diagramType, setDiagramType] = useState<PadCodeDiagramType>(initialType);
  const [title, setTitle] = useState(diagram.title);
  const [source, setSource] = useState(() => diagram.codeSource ?? starterPadDiagramCode(initialType, isChinese));
  const [debouncedSource, setDebouncedSource] = useState(source);
  const [viewMode, setViewMode] = useState<ViewMode>('split');
  const [theme, setTheme] = useState<DiagramTheme>(() => (dark ? 'dark' : 'warm'));
  const [rendered, setRendered] = useState<{ svg: string; key: string }>({ svg: '', key: '' });
  const [renderError, setRenderError] = useState<string | null>(null);
  const [saveError, setSaveError] = useState<string | null>(null);
  const [saveState, setSaveState] = useState<'saved' | 'saving' | 'dirty'>('saved');
  const [copied, setCopied] = useState(false);
  const [typeMenuAnchor, setTypeMenuAnchor] = useState<DOMRect | null>(null);

  const [cam, setCam] = useState({ x: 0, y: 0, zoom: 1 });
  const panRef = useRef<{ x: number; y: number; sx: number; sy: number } | null>(null);
  const viewportRef = useRef<HTMLDivElement>(null);
  const svgWrapRef = useRef<HTMLDivElement>(null);

  const aliveRef = useRef(true);
  const editSeqRef = useRef(0);
  const dirtyRef = useRef(false);
  const saveTimerRef = useRef<number | null>(null);
  const latestDraftRef = useRef({ title, source, diagramType, svgMarkup: rendered.svg });
  latestDraftRef.current = { title, source, diagramType, svgMarkup: rendered.svg };
  const onUpdateRef = useRef(onUpdate);
  onUpdateRef.current = onUpdate;
  const diagramTitleRef = useRef(diagram.title);
  diagramTitleRef.current = diagram.title;

  // Sync external title changes (e.g., sidebar rename) when the user is not mid-edit
  useEffect(() => {
    if (!dirtyRef.current && diagram.title !== latestDraftRef.current.title) {
      setTitle(diagram.title);
    }
  }, [diagram.title]);

  // Follow app light/dark toggle unless user explicitly chose a custom non-default palette
  useEffect(() => {
    setTheme(prev => (dark && prev === 'warm' ? 'dark' : !dark && prev === 'dark' ? 'warm' : prev));
  }, [dark]);

  // Debounce source rendering
  useEffect(() => {
    const timer = window.setTimeout(() => setDebouncedSource(source), 160);
    return () => window.clearTimeout(timer);
  }, [source]);

  const persistNow = useCallback(async () => {
    if (saveTimerRef.current !== null) {
      window.clearTimeout(saveTimerRef.current);
      saveTimerRef.current = null;
    }
    if (!dirtyRef.current) return;
    const saveSeq = editSeqRef.current;
    const { title: nextTitle, source: nextSource, diagramType: nextType, svgMarkup: nextSvg } = latestDraftRef.current;
    if (aliveRef.current) {
      setSaveState('saving');
      setSaveError(null);
    }
    try {
      await onUpdateRef.current(diagramId, {
        title: nextTitle.trim() || diagramTitleRef.current,
        padKind: 'code',
        diagramType: nextType,
        codeSource: nextSource,
        svgPreview: nextSvg || null,
      });
      if (editSeqRef.current === saveSeq) {
        dirtyRef.current = false;
        if (aliveRef.current) setSaveState('saved');
      }
    } catch (cause) {
      if (aliveRef.current) {
        setSaveState('dirty');
        setSaveError(cause instanceof Error ? cause.message : String(cause));
      }
    }
  }, [diagramId]);

  const persistNowRef = useRef(persistNow);
  persistNowRef.current = persistNow;

  const scheduleSave = useCallback(() => {
    editSeqRef.current += 1;
    dirtyRef.current = true;
    setSaveState('dirty');
    if (saveTimerRef.current !== null) window.clearTimeout(saveTimerRef.current);
    saveTimerRef.current = window.setTimeout(() => {
      void persistNowRef.current();
    }, 550);
  }, []);

  // Register with global workspace flush so switching Pads flushes THIS diagram BEFORE opening the next one.
  useEffect(() => {
    aliveRef.current = true;
    const unregister = registerWorkspaceFlush(() => {
      if (dirtyRef.current) return persistNowRef.current();
    }, { priority: 95 });
    return () => {
      aliveRef.current = false;
      unregister();
      if (saveTimerRef.current !== null) {
        window.clearTimeout(saveTimerRef.current);
        saveTimerRef.current = null;
      }
      if (dirtyRef.current) void persistNowRef.current();
    };
  }, [diagramId]);

  // Render diagram (Custom UML Use Case renderer OR Mermaid offline renderer)
  useEffect(() => {
    let active = true;
    const code = debouncedSource.trim();
    const renderKey = `${diagramId}:${diagramType}`;
    if (!code) {
      setRendered({ svg: '', key: renderKey });
      setRenderError(null);
      return;
    }

    const doRender = async () => {
      let mmdId: string | null = null;
      try {
        if (isUseCaseDsl(code)) {
          const svg = renderUseCaseDiagramSvg(code, theme === 'dark');
          if (active) {
            setRendered({ svg, key: renderKey });
            setRenderError(null);
          }
          return;
        }

        const mermaid = await loadMermaid();
        if (initializedMermaidTheme !== theme) {
          const isWarm = theme === 'warm';
          mermaid.initialize({
            startOnLoad: false,
            securityLevel: 'strict',
            theme: isWarm ? 'base' : theme,
            fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif',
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
                    noteBkgColor: '#FEF3C7',
                    noteBorderColor: '#D97706',
                  },
                }
              : {}),
          });
          initializedMermaidTheme = theme;
        }
        mmdId = `aexus-pad-mmd-${++renderSeq}`;
        const result = await mermaid.render(mmdId, code);
        if (active) {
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
          setRendered({ svg: normalized, key: renderKey });
          setRenderError(null);
        }
      } catch (err) {
        if (active) {
          const msg = err instanceof Error ? err.message : String(err);
          setRenderError(msg);
        }
      } finally {
        // Mermaid appends temporary #d<id> error containers directly to document.body on parse failure.
        if (mmdId) {
          document.getElementById(`d${mmdId}`)?.remove();
          document.getElementById(mmdId)?.remove();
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
    setCam({ x: 0, y: -14, zoom: Number(nextZoom.toFixed(2)) });
  }, []);

  // Auto-fit strictly AFTER the newly rendered SVG for (diagramId:diagramType) has mounted in DOM
  const lastFittedKeyRef = useRef('');
  useEffect(() => {
    if (!rendered.svg || !rendered.key) return;
    if (lastFittedKeyRef.current !== rendered.key) {
      lastFittedKeyRef.current = rendered.key;
      requestAnimationFrame(() => fitView());
    }
  }, [rendered, fitView]);

  // Native non-passive wheel listener so zoom never triggers browser scroll warnings
  useWheelZoom(
    viewportRef,
    true,
    factor => setCam(c => ({ ...c, zoom: Math.max(0.2, Math.min(5, Number((c.zoom * factor).toFixed(3)))) })),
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
      if (e.key === 'Escape') setTypeMenuAnchor(null);
    };
    document.addEventListener('pointerdown', onDown);
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('pointerdown', onDown);
      document.removeEventListener('keydown', onKey);
    };
  }, [typeMenuAnchor]);

  const spec = useMemo(() => getPadDiagramSpec(diagramType), [diagramType]);

  const switchDiagramType = (nextType: PadCodeDiagramType) => {
    setTypeMenuAnchor(null);
    setDiagramType(nextType);
    const nextCode = starterPadDiagramCode(nextType, isChinese);
    setSource(nextCode);
    setDebouncedSource(nextCode);
    scheduleSave();
  };

  const handleKeyDown = (event: KeyboardEvent<HTMLTextAreaElement>) => {
    handleCodeTextareaKeyDown(event, source, setSource, () => { void persistNowRef.current(); }, scheduleSave);
  };

  const handleCopyCode = async () => {
    await navigator.clipboard.writeText(source).catch(() => undefined);
    setCopied(true);
    window.setTimeout(() => setCopied(false), 1400);
  };

  const handleExportSvg = () => {
    if (!rendered.svg) return;
    downloadTextFile(`${title.trim() || spec.defaultTitleEn}.svg`, rendered.svg, 'image/svg+xml;charset=utf-8');
  };

  const handleExportPng = () => {
    if (!rendered.svg) return;
    exportSvgMarkupToPng(rendered.svg, title.trim() || spec.defaultTitleEn, theme === 'dark' ? '#171614' : '#FAF8F4');
  };

  const onPointerDown = (e: PointerEvent<HTMLDivElement>) => {
    if (e.button !== 0) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    panRef.current = { x: cam.x, y: cam.y, sx: e.clientX, sy: e.clientY };
  };
  const onPointerMove = (e: PointerEvent<HTMLDivElement>) => {
    const pan = panRef.current;
    if (!pan) return;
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
              setTitle(e.currentTarget.value);
              scheduleSave();
            }}
            onBlur={() => { if (dirtyRef.current) void persistNow(); }}
            onKeyDown={e => { if (e.key === 'Enter') e.currentTarget.blur(); }}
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

          <button type="button" className="pad-code-btn" onClick={handleExportSvg} title={t('导出 SVG 矢量图', 'Export SVG')}>
            <Download size={13} /><span>SVG</span>
          </button>
          <button type="button" className="pad-code-btn" onClick={handleExportPng} title={t('导出高清 PNG', 'Export PNG (2x)')}>
            <span>PNG</span>
          </button>
        </div>
      </header>

      {saveError && (
        <div className="pad-code-error-bar" role="alert">
          <AlertCircle size={13} />
          <span>{t('保存失败：', 'Save failed: ')}{saveError}</span>
          <button type="button" className="pad-code-mini-btn" onClick={() => { void persistNowRef.current(); }}>
            {t('重试', 'Retry')}
          </button>
        </div>
      )}

      <div className="pad-code-body">
        {viewMode !== 'preview' && (
          <div className={'pad-code-editor-pane' + (viewMode === 'code' ? ' is-solo' : '')}>
            <div className="pad-code-subbar">
              <span>{spec.engine === 'usecase' ? 'UML Use Case DSL / Mermaid' : 'Mermaid DSL'} · {source.split('\n').length} {t('行', 'lines')}</span>
              <button
                type="button"
                className="pad-code-mini-btn"
                onClick={() => {
                  const next = starterPadDiagramCode(diagramType, isChinese);
                  setSource(next);
                  setDebouncedSource(next);
                  scheduleSave();
                }}
                title={t('重置为示例模板', 'Reset to Starter Template')}
              >
                <RefreshCw size={11} /><span>{t('示例模板', 'Template')}</span>
              </button>
            </div>
            {spec.snippets.length > 0 && (
              <div className="pad-code-snippets">
                {spec.snippets.map((snip, idx) => (
                  <button
                    key={idx}
                    type="button"
                    className="pad-code-snippet-chip"
                    onClick={() => {
                      setSource(prev => prev + snip.code);
                      scheduleSave();
                    }}
                  >
                    {t(snip.labelZh, snip.labelEn)}
                  </button>
                ))}
              </div>
            )}
            <textarea
              className="pad-code-textarea"
              spellCheck={false}
              value={source}
              aria-label={t('图表代码编辑器', 'Diagram Code Editor')}
              onChange={e => {
                setSource(e.currentTarget.value);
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
              <button type="button" onClick={() => setCam(c => ({ ...c, zoom: Math.max(0.2, Number((c.zoom / 1.15).toFixed(2))) }))} title={t('缩小', 'Zoom Out')}>
                <Minus size={13} />
              </button>
              <button type="button" onClick={() => setCam({ x: 0, y: 0, zoom: 1 })} title={t('重置为 100%', 'Reset to 100%')}>
                {Math.round(cam.zoom * 100)}%
              </button>
              <button type="button" onClick={() => setCam(c => ({ ...c, zoom: Math.min(5, Number((c.zoom * 1.15).toFixed(2))) }))} title={t('放大', 'Zoom In')}>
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
            top: Math.min(typeMenuAnchor.bottom + 6, window.innerHeight - 468),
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
    </section>
  );
}
