import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import type { KeyboardEvent, PointerEvent, ReactElement } from 'react';
import DOMPurify from 'dompurify';
import katex from 'katex';
import {
  Braces, Check, ChevronLeft, ChevronRight, Code2, Columns2, Copy, Download,
  Eye, FileCode, Grid2X2, Laptop, Maximize2, Minimize2, MoreHorizontal,
  PenTool, Presentation, RefreshCw, Sigma, Smartphone, Tablet, Trash2,
} from 'lucide-react';
import { registerWorkspaceFlush } from '../../store/transitions';
import {
  downloadTextFile, exportSvgMarkupToPng, handleCodeTextareaKeyDown, useWheelZoom,
} from '../common/studioUtils';
import { workspaceApi } from './api';
import type { BlockPage } from './domain';
import {
  extractStudioSource, getStudioPageSpec, starterStudioSource, withStudioSource,
} from './studioPageCatalog';
import type { StudioPageKind } from './studioPageCatalog';
import { MenuRow, Popover, errorText, t } from './ui';
import './studioPage.css';

type ViewMode = 'split' | 'code' | 'preview';
type HtmlViewport = 'full' | 'tablet' | 'mobile';
type SvgBg = 'grid' | 'light' | 'dark';

export interface StudioPageEditorProps {
  page: BlockPage;
  kind: StudioPageKind;
  onSaved: (page: BlockPage) => void;
  onDelete: () => Promise<void>;
  onDuplicate: () => void;
  onNotice?: (message: string) => void;
  onError?: (error: unknown) => void;
}

function escapeHtml(text: string): string {
  return text
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function renderKatex(tex: string, displayMode: boolean): string {
  try {
    return katex.renderToString(tex.trim(), {
      displayMode,
      throwOnError: false,
      strict: 'ignore',
    });
  } catch {
    return `<code>${escapeHtml(tex)}</code>`;
  }
}

function renderInlineMarkdown(line: string): string {
  const mathTokens: string[] = [];
  let s = line.replace(/\$([^$\n]+?)\$/g, (_, expr: string) => {
    const idx = mathTokens.length;
    mathTokens.push(renderKatex(expr, false));
    return `\u0000MATH${idx}\u0000`;
  });
  s = escapeHtml(s);
  s = s.replace(/`([^`]+)`/g, '<code>$1</code>');
  s = s.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
  s = s.replace(/__([^_]+)__/g, '<strong>$1</strong>');
  s = s.replace(/\*([^*]+)\*/g, '<em>$1</em>');
  s = s.replace(/~~([^~]+)~~/g, '<del>$1</del>');
  s = s.replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, '<a href="$2" target="_blank" rel="noreferrer">$1</a>');
  s = s.replace(/\u0000MATH(\d+)\u0000/g, (_, idx: string) => mathTokens[Number(idx)] ?? '');
  return s;
}

function renderMarkdownToHtml(source: string): string {
  const lines = source.replace(/\r\n/g, '\n').split('\n');
  const out: string[] = [];
  let i = 0;

  while (i < lines.length) {
    const line = lines[i];
    if (!line.trim()) {
      i += 1;
      continue;
    }
    // Display math block $$ ... $$
    if (line.trim().startsWith('$$')) {
      const rest = line.trim().slice(2);
      if (rest.endsWith('$$') && rest.length > 2) {
        out.push(`<div class="ax-studio-math-block">${renderKatex(rest.slice(0, -2), true)}</div>`);
        i += 1;
        continue;
      }
      const buf: string[] = [];
      if (rest) buf.push(rest);
      i += 1;
      while (i < lines.length && !lines[i].trim().endsWith('$$')) {
        buf.push(lines[i]);
        i += 1;
      }
      if (i < lines.length) {
        const tail = lines[i].trim().slice(0, -2);
        if (tail) buf.push(tail);
        i += 1;
      }
      out.push(`<div class="ax-studio-math-block">${renderKatex(buf.join('\n'), true)}</div>`);
      continue;
    }
    // Fenced code block
    const fenceMatch = line.match(/^```([\w-]*)\s*$/);
    if (fenceMatch) {
      const lang = fenceMatch[1] || '';
      const buf: string[] = [];
      i += 1;
      while (i < lines.length && !lines[i].startsWith('```')) {
        buf.push(lines[i]);
        i += 1;
      }
      if (i < lines.length) i += 1;
      out.push(`<pre><code class="language-${escapeHtml(lang)}">${escapeHtml(buf.join('\n'))}</code></pre>`);
      continue;
    }
    // Headings (h1..h6)
    const headingMatch = line.match(/^(#{1,6})\s+(.+)$/);
    if (headingMatch) {
      const level = headingMatch[1].length;
      out.push(`<h${level}>${renderInlineMarkdown(headingMatch[2])}</h${level}>`);
      i += 1;
      continue;
    }
    // Horizontal rule
    if (/^(\*{3,}|-{3,}|_{3,})\s*$/.test(line.trim())) {
      out.push('<hr />');
      i += 1;
      continue;
    }
    // Blockquote
    if (line.trim().startsWith('>')) {
      const buf: string[] = [];
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        buf.push(lines[i].trim().replace(/^>\s?/, ''));
        i += 1;
      }
      const cleaned = buf.filter(row => !/^\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]$/i.test(row.trim()));
      out.push(`<blockquote>${cleaned.map(renderInlineMarkdown).join('<br />')}</blockquote>`);
      continue;
    }
    // GFM Table
    if (line.includes('|') && i + 1 < lines.length && /^\s*\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)+\|?\s*$/.test(lines[i + 1])) {
      const parseCells = (row: string) => row.trim().replace(/^\|/, '').replace(/\|$/, '').split('|').map(c => c.trim());
      const headers = parseCells(line);
      i += 2;
      const bodyRows: string[][] = [];
      while (i < lines.length && lines[i].includes('|') && lines[i].trim()) {
        bodyRows.push(parseCells(lines[i]));
        i += 1;
      }
      const headHtml = headers.map(c => `<th>${renderInlineMarkdown(c)}</th>`).join('');
      const bodyHtml = bodyRows.map(r => `<tr>${headers.map((_, idx) => `<td>${renderInlineMarkdown(r[idx] ?? '')}</td>`).join('')}</tr>`).join('');
      out.push(`<table><thead><tr>${headHtml}</tr></thead><tbody>${bodyHtml}</tbody></table>`);
      continue;
    }
    // Unordered / task list
    if (/^\s*[-*+]\s+/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^\s*[-*+]\s+/.test(lines[i])) {
        const raw = lines[i].replace(/^\s*[-*+]\s+/, '');
        const task = raw.match(/^\[(x|X| )\]\s+(.*)$/);
        if (task) {
          const checked = task[1].toLowerCase() === 'x';
          items.push(`<li class="ax-studio-task-item">${checked ? '☑' : '☐'} ${renderInlineMarkdown(task[2])}</li>`);
        } else {
          items.push(`<li>${renderInlineMarkdown(raw)}</li>`);
        }
        i += 1;
      }
      out.push(`<ul>${items.join('')}</ul>`);
      continue;
    }
    // Ordered list
    if (/^\s*\d+\.\s+/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^\s*\d+\.\s+/.test(lines[i])) {
        items.push(`<li>${renderInlineMarkdown(lines[i].replace(/^\s*\d+\.\s+/, ''))}</li>`);
        i += 1;
      }
      out.push(`<ol>${items.join('')}</ol>`);
      continue;
    }
    // Paragraph
    const para: string[] = [];
    while (
      i < lines.length
      && lines[i].trim()
      && !lines[i].trim().startsWith('$$')
      && !lines[i].startsWith('```')
      && !/^#{1,6}\s+/.test(lines[i])
      && !lines[i].trim().startsWith('>')
      && !/^\s*[-*+]\s+/.test(lines[i])
      && !/^\s*\d+\.\s+/.test(lines[i])
    ) {
      para.push(lines[i]);
      i += 1;
    }
    out.push(`<p>${para.map(renderInlineMarkdown).join('<br />')}</p>`);
  }

  return DOMPurify.sanitize(out.join('\n'), { ADD_ATTR: ['target', 'rel'] });
}

function renderLatexPaperToHtml(source: string): string {
  const blocks: string[] = [];
  let text = source.replace(/\r\n/g, '\n');

  // Extract theorem/proof/lemma environments into clean cards
  text = text.replace(
    /\\begin\{(theorem|lemma|proposition|corollary|definition|proof)\}([\s\S]*?)\\end\{\1\}/g,
    (_, env: string, body: string) => {
      const label = env.charAt(0).toUpperCase() + env.slice(1);
      const inner = renderLatexFragment(body.trim());
      const token = `\u0000ENV${blocks.length}\u0000`;
      blocks.push(`<div class="ax-studio-latex-theorem"><div class="ax-studio-latex-theorem-title">${escapeHtml(label)}</div>${inner}</div>`);
      return `\n\n${token}\n\n`;
    },
  );

  const html = renderLatexFragment(text).replace(/\u0000ENV(\d+)\u0000/g, (_, idx: string) => blocks[Number(idx)] ?? '');
  return DOMPurify.sanitize(html);
}

function renderLatexFragment(raw: string): string {
  const tokens: string[] = [];
  const stash = (html: string) => {
    const id = tokens.length;
    tokens.push(html);
    return `\u0000TOK${id}\u0000`;
  };

  let s = raw;
  // Display equations: $$...$$, \[...\], \begin{equation|align|gather}...\end{...}
  s = s.replace(/\$\$([\s\S]*?)\$\$/g, (_, tex: string) => stash(`<div class="ax-studio-math-block">${renderKatex(tex, true)}</div>`));
  s = s.replace(/\\\[([\s\S]*?)\\\]/g, (_, tex: string) => stash(`<div class="ax-studio-math-block">${renderKatex(tex, true)}</div>`));
  s = s.replace(/\\begin\{(equation\*?|align\*?|gather\*?)\}([\s\S]*?)\\end\{\1\}/g, (_, env: string, tex: string) => {
    const wrapped = env.startsWith('align') ? `\\begin{aligned}${tex}\\end{aligned}` : tex;
    return stash(`<div class="ax-studio-math-block">${renderKatex(wrapped, true)}</div>`);
  });
  // Inline math: $...$ and \(...\)
  s = s.replace(/\\\(([\s\S]*?)\\\)/g, (_, tex: string) => stash(renderKatex(tex, false)));
  s = s.replace(/\$([^$\n]+?)\$/g, (_, tex: string) => stash(renderKatex(tex, false)));

  // Structural LaTeX macros
  s = s.replace(/\\section\*?\{([^}]+)\}/g, (_, title: string) => `\n\n${stash(`<h1>${escapeHtml(title)}</h1>`)}\n\n`);
  s = s.replace(/\\subsection\*?\{([^}]+)\}/g, (_, title: string) => `\n\n${stash(`<h2>${escapeHtml(title)}</h2>`)}\n\n`);
  s = s.replace(/\\subsubsection\*?\{([^}]+)\}/g, (_, title: string) => `\n\n${stash(`<h3>${escapeHtml(title)}</h3>`)}\n\n`);

  const paragraphs = s.split(/\n{2,}/).map(part => part.trim()).filter(Boolean);
  const rendered = paragraphs.map(part => {
    if (/^\u0000TOK\d+\u0000$/.test(part)) return part;
    let p = escapeHtml(part);
    p = p.replace(/\\textbf\{([^}]+)\}/g, '<strong>$1</strong>');
    p = p.replace(/\\textit\{([^}]+)\}/g, '<em>$1</em>');
    p = p.replace(/\\emph\{([^}]+)\}/g, '<em>$1</em>');
    p = p.replace(/\\texttt\{([^}]+)\}/g, '<code>$1</code>');
    p = p.replace(/\n/g, '<br />');
    return `<p>${p}</p>`;
  });

  return rendered.join('\n').replace(/\u0000TOK(\d+)\u0000/g, (_, idx: string) => tokens[Number(idx)] ?? '');
}

function parseCsv(text: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let cell = '';
  let inQuotes = false;
  for (let i = 0; i < text.length; i += 1) {
    const ch = text[i];
    if (inQuotes) {
      if (ch === '"' && text[i + 1] === '"') {
        cell += '"';
        i += 1;
      } else if (ch === '"') {
        inQuotes = false;
      } else {
        cell += ch;
      }
    } else if (ch === '"') {
      inQuotes = true;
    } else if (ch === ',') {
      row.push(cell);
      cell = '';
    } else if (ch === '\n' || ch === '\r') {
      if (ch === '\r' && text[i + 1] === '\n') i += 1;
      row.push(cell);
      if (row.some(c => c.trim().length > 0)) rows.push(row);
      row = [];
      cell = '';
    } else {
      cell += ch;
    }
  }
  row.push(cell);
  if (row.some(c => c.trim().length > 0)) rows.push(row);
  return rows;
}

function JsonTreeNode({ name, value, depth }: { name?: string; value: unknown; depth: number }) {
  const [open, setOpen] = useState(depth < 2);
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
            <JsonTreeNode key={k} name={isArray ? undefined : k} value={v} depth={depth + 1} />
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
  page, kind, onSaved, onDelete, onDuplicate, onNotice, onError,
}: StudioPageEditorProps) {
  const spec = getStudioPageSpec(kind);
  const isChinese = t('中文', 'EN') === '中文';

  const [title, setTitle] = useState(page.title);
  const [source, setSource] = useState(() => extractStudioSource(page) || starterStudioSource(kind, isChinese));
  const [debouncedSource, setDebouncedSource] = useState(source);
  const [viewMode, setViewMode] = useState<ViewMode>('split');
  const [saveState, setSaveState] = useState<'saved' | 'saving' | 'dirty'>('saved');
  const [copied, setCopied] = useState(false);

  // Kind-specific preview controls
  const [htmlViewport, setHtmlViewport] = useState<HtmlViewport>('full');
  const [iframeNonce, setIframeNonce] = useState(0);
  const [svgBg, setSvgBg] = useState<SvgBg>('grid');
  const [svgCam, setSvgCam] = useState({ x: 0, y: 0, zoom: 1 });
  const svgPanRef = useRef<{ x: number; y: number; sx: number; sy: number } | null>(null);
  const svgStageRef = useRef<HTMLDivElement>(null);
  const [slideIndex, setSlideIndex] = useState(0);
  const [slideGrid, setSlideGrid] = useState(false);
  const [slideFullscreen, setSlideFullscreen] = useState(false);
  const [csvSort, setCsvSort] = useState<{ col: number; asc: boolean } | null>(null);

  const aliveRef = useRef(true);
  const deletingRef = useRef(false);
  const editSeqRef = useRef(0);
  const latestPageRef = useRef(page);
  latestPageRef.current = page;
  const latestDraftRef = useRef({ title, source });
  latestDraftRef.current = { title, source };
  const onSavedRef = useRef(onSaved);
  onSavedRef.current = onSaved;
  const onErrorRef = useRef(onError);
  onErrorRef.current = onError;
  const dirtyRef = useRef(false);
  const saveTimerRef = useRef<number | null>(null);

  // Sync if external page changes when not dirty
  useEffect(() => {
    if (dirtyRef.current) return;
    setTitle(page.title);
    const nextSrc = extractStudioSource(page);
    if (nextSrc !== latestDraftRef.current.source) {
      setSource(nextSrc);
      setDebouncedSource(nextSrc);
    }
  }, [page.id, page.updatedAt]);

  // Debounce preview updates for smooth typing
  useEffect(() => {
    const timer = window.setTimeout(() => setDebouncedSource(source), 180);
    return () => window.clearTimeout(timer);
  }, [source]);

  const persistNow = useCallback(async () => {
    if (saveTimerRef.current !== null) {
      window.clearTimeout(saveTimerRef.current);
      saveTimerRef.current = null;
    }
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
        if (aliveRef.current) setSaveState('saved');
      }
      onSavedRef.current(saved);
    } catch (cause) {
      if (aliveRef.current) setSaveState('dirty');
      onErrorRef.current?.(cause);
    }
  }, [kind]);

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

  useEffect(() => {
    aliveRef.current = true;
    const unregister = registerWorkspaceFlush(() => {
      if (dirtyRef.current && !deletingRef.current) return persistNowRef.current();
    }, { priority: 95 });
    return () => {
      aliveRef.current = false;
      unregister();
      if (saveTimerRef.current !== null) {
        window.clearTimeout(saveTimerRef.current);
        saveTimerRef.current = null;
      }
      if (dirtyRef.current && !deletingRef.current) void persistNowRef.current();
    };
  }, [page.id]);

  // Native non-passive wheel zoom for SVG canvas
  useWheelZoom(
    svgStageRef,
    kind === 'svg',
    factor => setSvgCam(c => ({ ...c, zoom: Math.max(0.2, Math.min(6, c.zoom * factor)) })),
    [kind, viewMode],
  );

  const handleEditorKeyDown = (event: KeyboardEvent<HTMLTextAreaElement>) => {
    handleCodeTextareaKeyDown(event, source, setSource, () => { void persistNowRef.current(); }, scheduleSave);
  };

  const handleCopy = async () => {
    try {
      await navigator.clipboard.writeText(source);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1400);
    } catch (cause) {
      onError?.(cause);
    }
  };

  const handleExport = () => {
    const safeName = (title.trim() || spec.titleEn).replace(/[\\/:*?"<>|]/g, '_');
    downloadTextFile(`${safeName}.${spec.fileExt}`, source, spec.mimeType);
    onNotice?.(t(`已导出 ${safeName}.${spec.fileExt}`, `Exported ${safeName}.${spec.fileExt}`));
  };

  const handleExportSvgPng = () => {
    const clean = DOMPurify.sanitize(source, { USE_PROFILES: { svg: true, svgFilters: true } });
    exportSvgMarkupToPng(clean, title.trim() || 'graphic', svgBg === 'dark' ? '#1c1b18' : '#ffffff');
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
      ? DOMPurify.sanitize(debouncedSource, { USE_PROFILES: { svg: true, svgFilters: true } })
      : ''),
    [kind, debouncedSource],
  );
  const renderedSlides = useMemo(() => {
    if (kind !== 'slides') return [];
    const parts = debouncedSource.replace(/\r\n/g, '\n').split(/\n---\s*\n/).map(s => s.trim()).filter(Boolean);
    const list = parts.length ? parts : [debouncedSource];
    return list.map(slideMd => renderMarkdownToHtml(slideMd));
  }, [kind, debouncedSource]);
  const safeSlideIndex = Math.max(0, Math.min(slideIndex, Math.max(0, renderedSlides.length - 1)));

  const parsedData = useMemo(() => {
    if (kind !== 'data') return null;
    const trimmed = debouncedSource.trim();
    if (!trimmed) return { mode: 'empty' as const };
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        return { mode: 'json' as const, value: JSON.parse(trimmed) as unknown };
      } catch (err) {
        return { mode: 'error' as const, message: errorText(err) };
      }
    }
    const rows = parseCsv(trimmed);
    if (rows.length >= 1) {
      return { mode: 'csv' as const, headers: rows[0], rows: rows.slice(1) };
    }
    return { mode: 'empty' as const };
  }, [kind, debouncedSource]);

  const sortedCsvRows = useMemo(() => {
    if (!parsedData || parsedData.mode !== 'csv') return [];
    if (!csvSort) return parsedData.rows;
    const { col, asc } = csvSort;
    return [...parsedData.rows].sort((a, b) => {
      const av = a[col] ?? '';
      const bv = b[col] ?? '';
      const an = Number(av), bn = Number(bv);
      const cmp = Number.isFinite(an) && Number.isFinite(bn) && av !== '' && bv !== ''
        ? an - bn
        : av.localeCompare(bv);
      return asc ? cmp : -cmp;
    });
  }, [parsedData, csvSort]);

  const formatJson = (pretty: boolean) => {
    try {
      const obj = JSON.parse(source);
      const next = pretty ? JSON.stringify(obj, null, 2) : JSON.stringify(obj);
      setSource(next);
      scheduleSave();
    } catch (cause) {
      onError?.(cause);
    }
  };

  const onSvgPointerDown = (e: PointerEvent<HTMLDivElement>) => {
    if (e.button !== 0) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    svgPanRef.current = { x: svgCam.x, y: svgCam.y, sx: e.clientX, sy: e.clientY };
  };
  const onSvgPointerMove = (e: PointerEvent<HTMLDivElement>) => {
    const pan = svgPanRef.current;
    if (!pan) return;
    setSvgCam(c => ({ ...c, x: pan.x + (e.clientX - pan.sx), y: pan.y + (e.clientY - pan.sy) }));
  };
  const onSvgPointerUp = () => { svgPanRef.current = null; };

  const iframeMaxWidth = htmlViewport === 'mobile' ? '390px' : htmlViewport === 'tablet' ? '768px' : '100%';

  return (
    <section className="ax-studio-page" aria-label={t(spec.titleZh, spec.titleEn)}>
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
              setTitle(e.currentTarget.value);
              scheduleSave();
            }}
            onBlur={() => { if (dirtyRef.current) void persistNow(); }}
            onKeyDown={e => { if (e.key === 'Enter') { e.currentTarget.blur(); } }}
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
            <span>{`.${spec.fileExt}`}</span>
          </button>

          <Popover align="end" title={t('更多操作', 'More Actions')} label={<MoreHorizontal size={15} />} width={210}>
            {close => <>
              {kind === 'svg' && (
                <MenuRow icon={Download} onClick={() => { handleExportSvgPng(); close(); }}>
                  {t('导出高清 PNG (2x)', 'Export PNG (2x)')}
                </MenuRow>
              )}
              <MenuRow icon={Copy} onClick={() => { onDuplicate(); close(); }}>
                {t('创建副本', 'Duplicate Page')}
              </MenuRow>
              <MenuRow icon={RefreshCw} onClick={() => { setSource(starterStudioSource(kind, isChinese)); scheduleSave(); close(); }}>
                {t('恢复示例模板', 'Reset to Starter Template')}
              </MenuRow>
              <MenuRow icon={Trash2} danger onClick={() => {
                deletingRef.current = true;
                if (saveTimerRef.current !== null) {
                  window.clearTimeout(saveTimerRef.current);
                  saveTimerRef.current = null;
                }
                dirtyRef.current = false;
                void onDelete();
                close();
              }}>
                {t('移到最近删除', 'Move to Recently Deleted')}
              </MenuRow>
            </>}
          </Popover>
        </div>
      </header>

      <div className="ax-studio-body">
        {viewMode !== 'preview' && !slideFullscreen && (
          <div className={'ax-studio-code-pane' + (viewMode === 'code' ? ' is-solo' : '')}>
            <div className="ax-studio-subbar">
              <span>{t('源代码', 'Source')} · {spec.codeLanguage.toUpperCase()}</span>
              <div className="ax-studio-subbar-actions">
                {kind === 'data' && <>
                  <button type="button" className="ax-studio-mini-btn" onClick={() => formatJson(true)}>{t('格式化', 'Format')}</button>
                  <button type="button" className="ax-studio-mini-btn" onClick={() => formatJson(false)}>{t('压缩', 'Minify')}</button>
                </>}
                <span>{source.split('\n').length} {t('行', 'lines')}</span>
              </div>
            </div>
            <div className="ax-studio-editor-wrap">
              <textarea
                className="ax-studio-textarea"
                spellCheck={false}
                value={source}
                aria-label={t('源码编辑器', 'Source Code Editor')}
                onChange={e => {
                  setSource(e.currentTarget.value);
                  scheduleSave();
                }}
                onKeyDown={handleEditorKeyDown}
              />
            </div>
          </div>
        )}

        {viewMode !== 'code' && (
          <div className={'ax-studio-preview-pane' + (viewMode === 'preview' || slideFullscreen ? ' is-solo' : '')}>
            <div className="ax-studio-subbar">
              <span>{t('实时渲染预览', 'Live Preview')}</span>
              <div className="ax-studio-subbar-actions">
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
                  <button type="button" className="ax-studio-mini-btn" onClick={() => setSvgCam({ x: 0, y: 0, zoom: 1 })}>{Math.round(svgCam.zoom * 100)}%</button>
                </>}
                {kind === 'slides' && <>
                  <button type="button" className={'ax-studio-mini-btn' + (slideGrid ? ' is-active' : '')} onClick={() => setSlideGrid(g => !g)}><Grid2X2 size={12} /><span>{t('总览', 'Grid')}</span></button>
                  <button type="button" className={'ax-studio-mini-btn' + (slideFullscreen ? ' is-active' : '')} onClick={() => setSlideFullscreen(f => !f)}>
                    {slideFullscreen ? <Minimize2 size={12} /> : <Maximize2 size={12} />}
                    <span>{slideFullscreen ? t('退出放映', 'Exit') : t('放映', 'Present')}</span>
                  </button>
                </>}
              </div>
            </div>

            {kind === 'html' && (
              <div className={'ax-studio-html-stage' + (htmlViewport !== 'full' ? ' is-framed' : '')}>
                <iframe
                  key={iframeNonce}
                  className="ax-studio-html-iframe"
                  style={{ maxWidth: iframeMaxWidth }}
                  title={title || 'HTML Live Preview'}
                  sandbox="allow-scripts allow-forms allow-popups"
                  srcDoc={debouncedSource}
                />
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
              >
                <div
                  className="ax-studio-svg-surface"
                  style={{ transform: `translate(${svgCam.x}px, ${svgCam.y}px) scale(${svgCam.zoom})` }}
                  dangerouslySetInnerHTML={{ __html: sanitizedSvg }}
                />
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
                    <div className="ax-studio-slide-card">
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
              <div className="ax-studio-data-stage">
                {parsedData?.mode === 'json' && <JsonTreeNode value={parsedData.value} depth={0} />}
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
              </div>
            )}
          </div>
        )}
      </div>
    </section>
  );
}
