import type { PadCodeDiagramType } from './padDiagramCatalog';
import { isUseCaseDsl, renderUseCaseDiagramSvg } from './useCaseRenderer';

export const DIAGRAM_THEME_OPTIONS = [
  { id: 'paper', labelZh: '论文黑白', labelEn: 'Paper B&W', descZh: '纯灰阶，适合论文与黑白打印', descEn: 'Grayscale for papers and print', swatches: ['#FFFFFF', '#F3F4F6', '#111111'] },
  { id: 'warm', labelZh: '暖纸原色', labelEn: 'Warm Paper', descZh: '象牙纸底与暖灰线条', descEn: 'Ivory paper and warm graphite', swatches: ['#FAF8F4', '#FFFDF9', '#786E5F'] },
  { id: 'academic', labelZh: '顶刊蓝灰', labelEn: 'Academic IEEE', descZh: '钢蓝与青绿，适合工程图', descEn: 'Steel blue and teal for systems', swatches: ['#FFFFFF', '#EFF4FA', '#1E3A5F'] },
  { id: 'nature', labelZh: '自然科研', labelEn: 'Nature Sage', descZh: '鼠尾草绿与赭石色', descEn: 'Botanical greens and ochre', swatches: ['#FFFFFF', '#F1F6F3', '#2D5A43'] },
  { id: 'neutral', labelZh: '瑞士中性', labelEn: 'Neutral', descZh: '冷灰纸面与石墨线条', descEn: 'Cool gray and graphite', swatches: ['#FFFFFF', '#F5F5F7', '#27272A'] },
  { id: 'dark', labelZh: '暗夜曜石', labelEn: 'Obsidian Dark', descZh: '曜石底色与金蓝高光', descEn: 'Gold and sky blue on obsidian', swatches: ['#16181D', '#22262F', '#E5A93B'] },
] as const;

export type DiagramTheme = typeof DIAGRAM_THEME_OPTIONS[number]['id'];

export function normalizeDiagramTheme(raw?: string): DiagramTheme {
  if (raw === 'default') return 'academic';
  if (raw === 'forest') return 'nature';
  return DIAGRAM_THEME_OPTIONS.find(option => option.id === raw)?.id ?? 'warm';
}

/**
 * Strip accidental Markdown code fences (e.g. ```mermaid ... ```) copied from AI chats or docs,
 * and normalize CRLF line endings cleanly.
 */
export function stripMermaidFences(raw: string): string {
  const normalized = raw.replace(/\r\n?/g, '\n');
  const trimmed = normalized.trim();
  const fenced = trimmed.match(/^`{3,}\s*(?:mermaid|mmd|usecase|uml)?[ \t]*\n([\s\S]*?)\n[ \t]*`{3,}\s*$/i);
  return fenced ? fenced[1].trim() : trimmed;
}

/**
 * Detect the diagram type from raw Mermaid or UML Use Case DSL (ignoring YAML frontmatter,
 * single-line `%%` comments, and multi-line `%%{init: ...}%%` directive blocks).
 */
export function detectDiagramType(raw: string): PadCodeDiagramType | null {
  const cleaned = stripMermaidFences(raw);
  if (!cleaned) return null;
  if (isUseCaseDsl(cleaned)) return 'usecase';
  const lines = cleaned.split('\n');
  let i = 0;
  // Skip optional YAML frontmatter (`--- ... ---`).
  if (lines[0]?.trim() === '---') {
    i = 1;
    while (i < lines.length && lines[i].trim() !== '---') i += 1;
    i += 1;
  }
  let inDirective = false;
  let header = '';
  for (; i < lines.length; i += 1) {
    const line = lines[i].trim();
    if (!line) continue;
    if (inDirective) {
      if (line.includes('}%%')) inDirective = false;
      continue;
    }
    if (line.startsWith('%%{')) {
      if (!line.includes('}%%')) inDirective = true;
      continue;
    }
    if (line.startsWith('%%')) continue;
    header = line;
    break;
  }
  if (!header) return null;
  if (/^(?:flowchart|graph)(?:\s+(?:TB|TD|BT|RL|LR))?(?:\s*;.*|\s*)$/i.test(header)) return 'flowchart';
  if (/^sequenceDiagram\b/i.test(header)) return 'sequence';
  if (/^architecture(?:-beta)?\b/i.test(header)) return 'architecture';
  if (/^classDiagram(?:-v2)?\b/i.test(header)) return 'class';
  if (/^erDiagram\b/i.test(header)) return 'er';
  if (/^stateDiagram(?:-v2)?\b/i.test(header)) return 'state';
  if (/^C4(?:Context|Container|Component|Dynamic|Deployment)\b/i.test(header)) return 'c4';
  if (/^requirementDiagram\b/i.test(header)) return 'requirement';
  if (/^gitGraph\b/i.test(header)) return 'git';
  if (/^gantt\b/i.test(header)) return 'gantt';
  if (/^timeline\b/i.test(header)) return 'timeline';
  if (/^packet(?:-beta)?\b/i.test(header)) return 'packet';
  if (/^mindmap\b/i.test(header)) return 'mindmap';
  if (/^block(?:-beta)?\b/i.test(header)) return 'block';
  if (/^journey\b/i.test(header)) return 'journey';
  if (/^quadrantChart\b/i.test(header)) return 'quadrant';
  if (/^xychart(?:-beta)?\b/i.test(header)) return 'xychart';
  if (/^sankey(?:-beta)?\b/i.test(header)) return 'sankey';
  if (/^pie\b/i.test(header)) return 'pie';
  return null;
}

const fontFamily = '-apple-system, BlinkMacSystemFont, "PingFang SC", "Helvetica Neue", Arial, "Microsoft YaHei", sans-serif';
let sequence = 0;
let pending = Promise.resolve();

function swatches(theme: DiagramTheme) {
  return DIAGRAM_THEME_OPTIONS.find(option => option.id === theme)!.swatches;
}

export function diagramBackground(theme: DiagramTheme) {
  return swatches(theme)[0];
}

// Separate light/dark label surfaces from higher-contrast series inks.
const palettes = {
  paper:    { ink: '#111111', line: '#111111', border: '#111111', surfaces: ['#ECECEC', '#EAEAEA', '#DFDFDF', '#F4F4F4', '#E4E4E4', '#F6F6F6'], series: ['#141414', '#727272', '#404040', '#A3A3A3'] },
  warm:     { ink: '#1C1917', line: '#57534E', border: '#8C7A63', surfaces: ['#F3EDE2', '#E2E8DD', '#EBDFD5', '#DBE5E6', '#E6DFE7', '#DDD6C8'], series: ['#786E5F', '#526C5B', '#995A3D', '#3D6075'] },
  academic: { ink: '#14263C', line: '#1E3A5F', border: '#1E3A5F', surfaces: ['#DBEAF6', '#D3EFE7', '#F9E8CB', '#E4E2F2', '#D9EDF5', '#F3DBE8'], series: ['#0072B2', '#0F766E', '#D55E00', '#805381'] },
  nature:   { ink: '#172D24', line: '#284B3B', border: '#2D5A43', surfaces: ['#D9EADB', '#F5E6CC', '#DFE9E9', '#E7EBD5', '#F1DCDA', '#E2E0ED'], series: ['#2D5A43', '#B45309', '#366A74', '#745773'] },
  neutral:  { ink: '#18181B', line: '#3F3F46', border: '#27272A', surfaces: ['#E4E4E7', '#D1D5DB', '#F4F4F5', '#BCC2CA', '#EAECEF', '#CBD1D6'], series: ['#27272A', '#71717A', '#475569', '#59636E'] },
  dark:     { ink: '#F8FAFC', line: '#D3DCE9', border: '#E5A93B', surfaces: ['#364457', '#514129', '#244744', '#493D52', '#493938', '#394535'], series: ['#E5A93B', '#60A5FA', '#5AC5B1', '#DCA4C8'] },
};

function configuration(theme: DiagramTheme, code: string) {
  const dark = theme === 'dark';
  const { ink, border, line, series, surfaces } = palettes[theme];
  const [background, fill] = swatches(theme);
  const bars = { paper: '#A3A3A3', warm: '#C4AD8F', academic: '#84B6D9', nature: '#91B69F', neutral: '#A1A1AA', dark: '#416994' };
  const scales: Record<string, string> = {};
  const wedges = theme === 'paper' ? ['#F5F5F5', '#DCDCDC', '#BEBEBE', '#969696', '#636363', '#333333'] : surfaces;
  for (let i = 0; i < 12; i++) {
    const surface = surfaces[i % surfaces.length];
    scales['pie' + (i + 1)] = wedges[i % wedges.length];
    scales['cScale' + i] = surface;
    scales['cScaleInv' + i] = series[i % series.length];
    scales['cScaleLabel' + i] = ink;
  }
  const connector = dark && /^\s*(?:flowchart|graph)\s+/m.test(code) ? '#E4E9F0' : line;
  return {
    startOnLoad: false,
    suppressErrorRendering: true,
    securityLevel: 'strict' as const,
    maxTextSize: 200000,
    maxEdges: 1500,
    secure: ['secure', 'securityLevel', 'startOnLoad', 'maxTextSize', 'suppressErrorRendering', 'maxEdges', 'htmlLabels'],
    look: 'classic' as const,
    htmlLabels: false,
    fontFamily,
    fontSize: 14,
    theme: 'base' as const,
    themeCSS: '.commit-label-bkg { opacity: 1; }',
    themeVariables: {
      ...scales,
      darkMode: dark,
      background,
      fontFamily,
      fontSize: '14px',
      textColor: ink,
      titleColor: ink,
      primaryColor: fill,
      primaryTextColor: ink,
      primaryBorderColor: border,
      secondaryColor: surfaces[0],
      secondaryTextColor: ink,
      tertiaryColor: background,
      tertiaryTextColor: ink,
      lineColor: connector,
      defaultLinkColor: connector,
      edgeLabelBackground: background,
      clusterBkg: background,
      clusterBorder: border,
      nodeTextColor: ink,
      labelTextColor: ink,
      actorBkg: fill,
      actorBorder: border,
      actorTextColor: ink,
      actorLineColor: line,
      signalColor: line,
      signalTextColor: ink,
      sequenceNumberColor: background,
      noteBkgColor: surfaces[0],
      noteBorderColor: border,
      noteTextColor: ink,
      sectionBkgColor: background,
      sectionBkgColor2: background,
      altSectionBkgColor: fill,
      gridColor: border,
      critBkgColor: surfaces[1],
      critBorderColor: series[1],
      taskBkgColor: fill,
      taskBorderColor: border,
      taskTextColor: ink,
      taskTextOutsideColor: ink,
      taskTextDarkColor: ink,
      taskTextLightColor: ink,
      doneTaskBkgColor: surfaces[0],
      doneTaskBorderColor: border,
      activeTaskBkgColor: surfaces[2],
      activeTaskBorderColor: series[2],
      pieTitleTextColor: ink,
      pieLegendTextColor: ink,
      pieSectionTextColor: ink,
      pieStrokeColor: line,
      pieOuterStrokeColor: line,
      quadrantPointFill: border,
      quadrant1Fill: fill,
      quadrant2Fill: surfaces[0],
      quadrant3Fill: fill,
      quadrant4Fill: surfaces[1],
      git0: series[0],
      git1: series[1],
      git2: series[2],
      git3: series[3],
      gitBranchLabel0: background,
      gitBranchLabel1: background,
      gitBranchLabel2: background,
      gitBranchLabel3: background,
      commitLabelColor: ink,
      commitLabelBackground: background,
      commitLabelFontSize: '12px',
      tagLabelColor: ink,
      tagLabelBackground: fill,
      tagLabelBorder: border,
      tagLabelFontSize: '12px',
      xyChart: {
        backgroundColor: background,
        plotColorPalette: [bars[theme], dark ? series[0] : line, ...series].join(','),
        xAxisLineColor: border,
        xAxisTickColor: border,
        yAxisLineColor: border,
        yAxisTickColor: border,
        titleColor: ink,
        xAxisLabelColor: ink,
        xAxisTitleColor: ink,
        yAxisLabelColor: ink,
        yAxisTitleColor: ink,
      },
    },
    // Generous wrappingWidth (480px vs Mermaid's cramped 200px default) prevents mid-word
    // chopping of paths/identifiers like `modules/patches/` or `client-web/src/plugins/loaders/bof.ts`.
    flowchart: {
      htmlLabels: false,
      useMaxWidth: false,
      wrappingWidth: 480,
      padding: 18,
      nodeSpacing: 46,
      rankSpacing: 56,
      diagramPadding: 20,
      subGraphTitleMargin: { top: 12, bottom: 16 },
    },
    sankey: { useMaxWidth: false, width: 780, height: 420, nodePadding: 28, nodeWidth: 15, showValues: false },
    quadrantChart: { useMaxWidth: false, chartWidth: 640, chartHeight: 540, pointTextPadding: 10, pointLabelFontSize: 13 },
    sequence: { useMaxWidth: false, diagramMarginX: 24, actorMargin: 44, width: 150, height: 48, messageMargin: 24, boxMargin: 16 },
    packet: { useMaxWidth: false, bitWidth: 22, paddingY: 16 },
    journey: {
      useMaxWidth: false,
      textPlacement: 'tspan',
      taskFontFamily: fontFamily,
      taskFontSize: 14,
      actorColours: series,
      width: 110,
      leftMargin: 96,
      taskMargin: 12,
      diagramMarginX: 18,
    },
    timeline: { useMaxWidth: false, textPlacement: 'tspan', leftMargin: 44 },
    c4: {
      useMaxWidth: false,
      diagramMarginX: 24,
      diagramMarginY: 18,
      c4ShapeMargin: 50,
      c4ShapePadding: 14,
      width: 200,
      height: 78,
      textPlacement: 'tspan',
      person_bg_color: surfaces[0],
      person_border_color: border,
      system_bg_color: fill,
      system_border_color: border,
      container_bg_color: fill,
      container_border_color: border,
      external_system_bg_color: surfaces[1],
      external_system_border_color: border,
    },
    er: { useMaxWidth: false, nodeSpacing: 38, rankSpacing: 156 },
    class: { useMaxWidth: false, nodeSpacing: 84, rankSpacing: 46 },
    state: { useMaxWidth: false },
    gitGraph: { useMaxWidth: false },
    pie: { useMaxWidth: false },
    gantt: { useMaxWidth: false, useWidth: 880, barHeight: 28, barGap: 11, fontSize: 13, leftPadding: 116, rightPadding: 116 },
  };
}

type Colors = ReturnType<typeof configuration>['themeVariables'];

const paint = ['fill', 'stroke', 'stroke-width', 'stroke-dasharray', 'stroke-dashoffset', 'stroke-linecap',
  'stroke-linejoin', 'fill-rule', 'fill-opacity', 'stroke-opacity', 'paint-order'];
const lettering = ['font-family', 'font-size', 'font-weight', 'font-style', 'text-anchor', 'dominant-baseline'];
const presentation = new Set([...paint, ...lettering, 'color', 'opacity', 'rx', 'ry', 'stop-color', 'stop-opacity']);
const edgeSelector = '.flowchart-link,.relationshipLine,.edgePaths path,path.path,path.transition,path.edge,path.relation,path.arrow,.links path,line,polyline';

// Never turn a computed absolute resource URL into an external dependency.
function localPaint(value: string) {
  if (!/url\(/i.test(value)) return value;
  const ref = value.trim().match(/^url\(\s*(["']?)([^\s"')]+)\1\s*\)$/i)?.[2];
  if (!ref) return '';
  try {
    const resolved = new URL(ref, location.href);
    if (!resolved.hash || resolved.origin !== location.origin ||
        resolved.pathname !== location.pathname || resolved.search !== location.search) return '';
    if (resolved.origin === 'null' && (resolved.protocol !== location.protocol || resolved.host !== location.host)) return '';
    return 'url(' + resolved.hash + ')';
  } catch {
    return '';
  }
}

function isBlack(value: string | null) {
  return /^(?:black|#000(?:000)?|rgb\(\s*0\s*,\s*0\s*,\s*0\s*\))$/i.test(value ?? '');
}

function recoverPaint(svg: SVGSVGElement) {
  function apply(el: Element, style: CSSStyleDeclaration) {
    for (const key of Array.from(style)) {
      if (!presentation.has(key)) continue;
      const value = localPaint(style.getPropertyValue(key).trim());
      if (value) el.setAttribute(key, value);
    }
  }
  for (const style of svg.querySelectorAll('style')) {
    if (style.sheet && !style.sheet.disabled) continue;
    if (typeof CSSStyleSheet.prototype.replaceSync !== 'function') continue;
    const sheet = new CSSStyleSheet();
    try {
      sheet.replaceSync(style.textContent ?? '');
    } catch {
      continue;
    }
    for (const rule of Array.from(sheet.cssRules)) {
      if (!(rule instanceof CSSStyleRule)) continue;
      try {
        if (svg.matches(rule.selectorText)) apply(svg, rule.style);
        for (const el of svg.querySelectorAll(rule.selectorText)) apply(el, rule.style);
      } catch {
        continue;
      }
    }
  }
  const parser = document.createElement('span').style;
  svg.querySelectorAll<SVGElement>('[style]').forEach(el => {
    if (el.style.length) return apply(el, el.style);
    parser.cssText = el.getAttribute('style') ?? '';
    apply(el, parser);
  });
}

function bakePresentation(svg: SVGSVGElement, colors: Colors) {
  const shapes = 'path,rect,circle,ellipse,line,polygon,polyline,use';
  const text = 'text,tspan,textPath';
  const snapshots = Array.from(svg.querySelectorAll<SVGElement>(
    shapes + ',' + text + ',g,marker,stop,svg'
  ), el => {
    const css = getComputedStyle(el);
    const attrs = new Map<string, string>();
    const label = el.matches(text);
    const keys = label ? [...paint, ...lettering] : el.matches(shapes) ? paint
      : el.localName === 'stop' ? ['stop-color', 'stop-opacity'] : ['fill', 'stroke', 'color'];
    for (const key of [...keys, 'opacity']) {
      const value = localPaint(css.getPropertyValue(key)) || localPaint(el.getAttribute(key) || '');
      if (!value && /url\(/i.test(el.getAttribute(key) || '')) attrs.set(key, 'none');
      if (value && !(value === '1' && key.endsWith('opacity'))) attrs.set(key, value);
    }
    const size = attrs.get('font-size');
    if (size && /^\d*\.?\d+em$/.test(size)) {
      attrs.set('font-size', parseFloat(size) * 14 + 'px');
    }
    if (css.display === 'none') attrs.set('display', 'none');
    if (el.localName === 'rect') {
      for (const key of ['rx', 'ry']) {
        const radius = el.style.getPropertyValue(key);
        if (radius) attrs.set(key, radius);
      }
    }
    return { el, attrs, label };
  });

  svg.querySelectorAll('style').forEach(style => style.remove());
  svg.querySelectorAll<SVGElement>('[style]').forEach(el => el.removeAttribute('style'));
  svg.removeAttribute('style');
  svg.setAttribute('font-family', fontFamily);
  svg.setAttribute('fill', colors.textColor);
  const clear = (value: string | null) => !value || /^(none|transparent|rgba\([^)]*,\s*0\))$/.test(value);
  for (const { el, attrs, label } of snapshots) {
    for (const [key, value] of attrs) el.setAttribute(key, value);
    if (label) {
      for (const [key, fallback] of Object.entries({
        fill: colors.textColor, 'font-family': fontFamily, 'font-size': '14px', 'font-weight': '400', 'text-anchor': 'start',
      })) {
        if (!el.getAttribute(key)) el.setAttribute(key, el.parentElement?.closest('[' + key + ']')?.getAttribute(key) || fallback);
      }
      if (el.matches('tspan.text-inner-tspan') && /^\s/.test(el.textContent ?? '')) {
        el.setAttributeNS('http://www.w3.org/XML/1998/namespace', 'xml:space', 'preserve');
      }
    } else if (el.closest('marker') && el.matches(shapes)) {
      const marker = el.closest('marker')!;
      const hollow = marker.matches('.aggregation,.extension') || (marker.matches('.er') && el.matches('circle'));
      const open = marker.matches('.er,.dependency,.cross,[id$="requirement_arrowEnd"]')
        || el.matches('line,polyline') || el.getAttribute('fill') === 'none';
      if (hollow) el.setAttribute('fill', colors.background);
      else if (open) el.setAttribute('fill', 'none');
      else if (clear(el.getAttribute('fill')) || (colors.darkMode && isBlack(el.getAttribute('fill')))) {
        el.setAttribute('fill', colors.lineColor);
      }
      if (clear(el.getAttribute('stroke')) || (colors.darkMode && isBlack(el.getAttribute('stroke')))) {
        el.setAttribute('stroke', colors.lineColor);
      }
    } else if (el.matches(edgeSelector)) {
      el.setAttribute('fill', 'none');
      if (clear(el.getAttribute('stroke'))) el.setAttribute('stroke', colors.lineColor);
      if (!el.hasAttribute('stroke-width')) el.setAttribute('stroke-width', '1.5');
      if (!el.hasAttribute('stroke-dasharray')) el.setAttribute('stroke-dasharray', 'none');
    } else if (el.matches(shapes)) {
      for (const key of ['fill', 'stroke']) {
        if (!el.getAttribute(key)) el.setAttribute(key, el.parentElement?.closest('[' + key + ']')?.getAttribute(key) || 'none');
      }
    }
  }
}

function addLabelBackdrops(svg: SVGSVGElement, background: string, type: 'sequence' | 'sankey' | 'c4') {
  const lifelines = type === 'sequence'
    ? Array.from(svg.querySelectorAll('line.actor-line'), line => Number(line.getAttribute('x1'))) : null;
  const labels = svg.querySelectorAll<SVGTextElement>(type === 'c4' ? 'text[dx]'
    : type === 'sankey' ? '.node-labels text' : 'text.loopText, text.sectionTitle, text.messageText');
  const padX = type === 'c4' ? 3 : 4;
  const padY = type === 'c4' ? 1 : 2;
  const measured = Array.from(labels, text => ({ text, box: text.getBBox() }));
  for (const { text, box } of measured) {
    if (!box.width || (lifelines && !lifelines.some(x => x >= box.x - padX && x <= box.x + box.width + padX))) continue;
    const plate = document.createElementNS(svg.namespaceURI, 'rect');
    plate.setAttribute('x', String(box.x - padX));
    plate.setAttribute('y', String(box.y - padY));
    plate.setAttribute('width', String(box.width + padX * 2));
    plate.setAttribute('height', String(box.height + padY * 2));
    plate.setAttribute('fill', background);
    plate.setAttribute('stroke', 'none');
    if (type === 'c4') {
      plate.setAttribute('rx', '2');
      plate.setAttribute('fill-opacity', '1');
      text.parentNode?.appendChild(text);
    } else if (type === 'sankey') {
      plate.setAttribute('rx', '3');
      plate.setAttribute('fill-opacity', '0.90');
    }
    text.before(plate);
  }
}

/**
 * Guarantee every edge label in flowcharts / state diagrams has a clean, properly sized opaque
 * pill backdrop directly behind its `<text>` AND sits above `.edgePaths` so arrows never cut through text.
 */
function coverEdgeLabels(svg: SVGSVGElement, background: string) {
  const surfaces = Array.from(svg.querySelectorAll('.cluster > rect, .statediagram-cluster rect.inner'),
    el => ({ box: el.getBoundingClientRect(), fill: el.getAttribute('fill') }))
    .sort((a, b) => a.box.width * a.box.height - b.box.width * b.box.height);

  const pickFill = (el: Element) => {
    const box = el.getBoundingClientRect();
    const cx = box.x + box.width / 2;
    const cy = box.y + box.height / 2;
    const surface = surfaces.find(s => cx >= s.box.left && cx <= s.box.right && cy >= s.box.top && cy <= s.box.bottom);
    return surface?.fill && surface.fill !== 'none' ? surface.fill : background;
  };

  svg.querySelectorAll<SVGGElement>('.edgeLabel').forEach(labelGroup => {
    const textEl = labelGroup.querySelector<SVGTextElement>('text');
    if (!textEl || !(textEl.textContent ?? '').trim()) return;
    const fill = pickFill(textEl);
    let box: DOMRect;
    try {
      box = textEl.getBBox();
    } catch {
      return;
    }
    if (!box.width || !box.height) return;
    const padX = 6;
    const padY = 3;
    // Remove Mermaid's undersized or semi-transparent default backdrop rect so we draw one crisp pill.
    labelGroup.querySelectorAll('rect.background').forEach(r => r.remove());
    const plate = document.createElementNS(svg.namespaceURI, 'rect');
    plate.setAttribute('class', 'background');
    plate.setAttribute('x', String(box.x - padX));
    plate.setAttribute('y', String(box.y - padY));
    plate.setAttribute('width', String(box.width + padX * 2));
    plate.setAttribute('height', String(box.height + padY * 2));
    plate.setAttribute('rx', '4');
    plate.setAttribute('ry', '4');
    plate.setAttribute('fill', fill);
    plate.setAttribute('fill-opacity', '1');
    plate.setAttribute('opacity', '1');
    plate.setAttribute('stroke', 'none');
    textEl.before(plate);
  });

  svg.querySelectorAll('.edgeLabels').forEach(group => {
    const edges = group.parentElement?.querySelector(':scope > .edgePaths');
    if (edges && edges.nextElementSibling !== group) edges.after(group);
  });
}

function alignChartBaseline(svg: SVGSVGElement) {
  const lastLabel = svg.querySelector('.left-axis .label text:last-child');
  const tick = svg.querySelector('.left-axis .ticks path:last-child');
  const horizontal = svg.querySelector<SVGPathElement>('.bottom-axis .axis-line path');
  const vertical = svg.querySelector<SVGPathElement>('.left-axis .axisl-line path');
  const bars = Array.from(svg.querySelectorAll('[class^="bar-plot-"] rect'));
  if (lastLabel?.textContent !== '0' || !tick || !horizontal || !vertical || !bars.length) return;
  const zero = Number(tick.getAttribute('d')?.match(/,([\d.-]+)/)?.[1]);
  const xAxis = horizontal.getBBox(), yAxis = vertical.getBBox();
  if (!Number.isFinite(zero) || zero >= xAxis.y) return;
  const heights = bars.map(bar => zero - Number(bar.getAttribute('y')));
  if (heights.some(height => height < 0)) return;
  bars.forEach((bar, i) => {
    bar.setAttribute('height', String(heights[i]));
    bar.setAttribute('y', String(zero - heights[i]));
  });
  horizontal.setAttribute('d', `M ${yAxis.x},${zero} L ${xAxis.x + xAxis.width},${zero}`);
  vertical.setAttribute('d', `M ${yAxis.x},${yAxis.y} L ${yAxis.x},${zero}`);
  svg.querySelectorAll<SVGPathElement>('.bottom-axis .ticks path').forEach(path => {
    const { x, height } = path.getBBox();
    path.setAttribute('d', `M ${x},${zero} L ${x},${zero + height}`);
  });
  svg.querySelectorAll('.bottom-axis > :is(.label, .title)').forEach(group => {
    group.setAttribute('transform', `translate(0, ${zero - xAxis.y})`);
  });
}

function enforceMonochromePaper(svg: SVGSVGElement) {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 1;
  const ctx = canvas.getContext('2d', { willReadFrequently: true })!;
  const ramp = [20, 64, 114, 163, 229, 244, 255];
  const cache = new Map<string, string>();
  function gray(value: string) {
    const cached = cache.get(value);
    if (cached) return cached;
    ctx.clearRect(0, 0, 1, 1);
    ctx.fillStyle = '#111111';
    ctx.fillStyle = value;
    ctx.fillRect(0, 0, 1, 1);
    const [r, g, b, alpha] = ctx.getImageData(0, 0, 1, 1).data;
    const luma = .299 * r + .587 * g + .114 * b;
    const level = r === g && g === b ? r
      : ramp.reduce((a, b) => Math.abs(b - luma) < Math.abs(a - luma) ? b : a);
    const result = alpha === 255 ? '#' + level.toString(16).padStart(2, '0').repeat(3)
      : `rgba(${level},${level},${level},${alpha / 255})`;
    cache.set(value, result);
    return result;
  }
  for (const el of [svg, ...svg.querySelectorAll('*')]) {
    for (const attr of ['color', 'fill', 'stroke', 'stop-color', 'flood-color']) {
      const value = el.getAttribute(attr);
      if (value && !/^(?:none$|transparent$|inherit$|url\(#)/i.test(value)) {
        el.setAttribute(attr, gray(value));
      }
    }
  }
  svg.querySelectorAll('text, tspan, textPath').forEach(el => {
    el.setAttribute('fill', '#111111');
    el.setAttribute('stroke', 'none');
    el.removeAttribute('stroke-width');
    el.removeAttribute('paint-order');
    el.removeAttribute('stroke-linejoin');
  });
  const wedges = svg.querySelectorAll('path.pieCircle');
  svg.querySelectorAll('text.slice').forEach((text, i) => {
    const fill = wedges[i]?.getAttribute('fill');
    if (fill && parseInt(fill.slice(1, 3), 16) < 135) text.setAttribute('fill', '#FFFFFF');
  });
}

function finishArtwork(svg: SVGSVGElement, type: string | null, theme: DiagramTheme) {
  const { ink, line, border, surfaces, series } = palettes[theme];
  const [background, fill] = swatches(theme);
  const set = (selector: string, attrs: Record<string, string>) => {
    svg.querySelectorAll(selector).forEach(el => {
      for (const [key, value] of Object.entries(attrs)) el.setAttribute(key, value);
    });
  };
  const weight = { 'stroke-width': '1.25' };
  if (theme === 'warm') {
    set('.node :is(rect, polygon, path, circle, ellipse)[stroke-width="1px"], .cluster > rect', weight);
  }
  if (type === 'stateDiagram' || type === 'state' || type === 'flowchart' || type === 'flowchart-v2') {
    set('.edgeLabel text, .edgeLabel tspan', { stroke: 'none' });
    svg.querySelectorAll('.statediagram-cluster rect.inner').forEach(rect => {
      rect.setAttribute('stroke', 'none');
      rect.setAttribute('x', String(Number(rect.getAttribute('x')) + .5));
      rect.setAttribute('width', String(Number(rect.getAttribute('width')) - 1));
    });
    coverEdgeLabels(svg, background);
  } else if (type === 'er') {
    svg.querySelectorAll<SVGMarkerElement>('marker.er').forEach(marker => {
      const w = Number(marker.getAttribute('markerWidth')), h = Number(marker.getAttribute('markerHeight'));
      marker.setAttribute('markerUnits', 'userSpaceOnUse');
      marker.setAttribute('viewBox', `0 0 ${w} ${h}`);
      marker.setAttribute('markerWidth', String(w * .72));
      marker.setAttribute('markerHeight', String(h * .72));
      marker.setAttribute('stroke-width', '1.5');
    });
    set('.outer-path path[stroke="none"]', { fill: surfaces[0] });
    set('.row-rect-odd path[stroke="none"]', { fill: background });
    set('.row-rect-even path[stroke="none"]', { fill });
    set('.outer-path path[fill="none"], .relationshipLine', { stroke: border, ...weight });
    set('.row-rect-odd path[fill="none"], .row-rect-even path[fill="none"], .divider path[fill="none"]', { stroke: border, 'stroke-width': '0.85' });
  } else if (type === 'architecture') {
    set('svg rect[width="80"][height="80"]', { fill: theme === 'dark' ? '#315680' : border });
    set('path.edge', { stroke: line, 'stroke-width': '2' });
    set('polygon.arrow', { fill: line });
    set('.node-bkg', { stroke: border, ...weight });
  } else if (type === 'c4') {
    set('text[dx], text[dx] tspan', { fill: ink, stroke: 'none' });
    addLabelBackdrops(svg, background, 'c4');
    set('.c4-shape .label-container rect, .c4-shape .label-container circle', { stroke: border, ...weight });
    set('.c4-shape text, .c4-shape tspan', { fill: ink, 'font-family': fontFamily, 'text-anchor': 'middle' });
    set('.c4-type text, .c4-type tspan, .c4-descr text, .c4-descr tspan', { 'font-size': '12px' });
    svg.querySelectorAll('.c4-shape > .label, .c4-shape > .label > g').forEach(group => {
      const transform = group.getAttribute('transform');
      if (transform) group.setAttribute('transform', transform.replace(/^translate\([^,]+,/, 'translate(0,'));
    });
  } else if (type === 'timeline' && theme === 'paper') {
    set('.timeline-node .node-bkg', { stroke: border, 'stroke-width': '1' });
  } else if (type === 'mindmap') {
    set('.section-root circle', { fill: surfaces[0], stroke: border, ...weight });
    if (theme === 'paper') set('.mindmap-node path.node-bkg', { fill: '#F4F4F4', stroke: border, ...weight });
    set('.mindmap-node text, .mindmap-node tspan', { fill: ink });
    svg.querySelectorAll('path.edge').forEach(path => {
      const section = Number(path.getAttribute('class')?.match(/section-edge-(\d+)/)?.[1] ?? 0);
      path.setAttribute('stroke', series[section % series.length]);
      path.setAttribute('stroke-width', path.classList.contains('edge-depth-1') ? '3' : '1.5');
    });
  } else if (type === 'journey') {
    const actors = theme === 'warm' ? ['#3D5A73', '#9B5639', ...series.slice(2)] : series;
    svg.querySelectorAll('circle[class*="actor-"]').forEach(dot => {
      const actor = Number(dot.getAttribute('class')?.match(/actor-(\d+)/)?.[1] ?? 0);
      dot.setAttribute('fill', actors[actor % actors.length]);
      dot.setAttribute('stroke', line);
    });
    set('circle.face', { fill: '#FFFFFF', stroke: border });
    set('.mouth', { fill: 'none', stroke: '#333333' });
    set('rect.task, rect.journey-section', { stroke: border });
  } else if (type === 'packet' || type === 'packet-beta') {
    set('.packetBlock', { fill, stroke: border, ...weight });
    set('text, tspan', { fill: ink });
  } else if (type === 'pie') {
    set('path.pieCircle', { opacity: '1', stroke: line, ...weight });
    set('.legend rect', { stroke: line, 'stroke-width': '0.75' });
  } else if (type === 'sankey' || type === 'sankey-beta') {
    const byColor = new Map<string, string>();
    svg.querySelectorAll('.nodes rect').forEach((rect, i) => {
      const color = series[i % series.length];
      byColor.set(rect.getAttribute('fill')!, color);
      rect.setAttribute('fill', color);
    });
    svg.querySelectorAll('stop').forEach(stop => {
      const color = byColor.get(stop.getAttribute('stop-color')!);
      if (color) stop.setAttribute('stop-color', color);
    });
    set('text, tspan', { fill: ink, stroke: 'none', 'font-weight': '600' });
    set('.links, .links .link, .links path', { 'stroke-opacity': theme === 'dark' ? '0.84' : '0.62' });
    const labels = svg.querySelector('.node-labels');
    if (labels) labels.parentNode?.appendChild(labels);
    addLabelBackdrops(svg, background, 'sankey');
  } else if (type === 'gantt') {
    set('.tick line', { stroke: line, 'stroke-dasharray': '3 4', 'stroke-width': '0.7', 'stroke-opacity': '0.45' });
    set('rect.task', weight);
    if (theme === 'paper') set('rect.task', { stroke: border });
    svg.querySelectorAll<SVGRectElement>('rect.milestone').forEach(rect => {
      const { x, y, width, height } = rect.getBBox();
      const cx = x + width / 2, cy = y + height / 2;
      rect.removeAttribute('transform-origin');
      rect.setAttribute('transform', `rotate(45 ${cx} ${cy})`);
      rect.setAttribute('fill', border);
      const text = svg.querySelector('#' + CSS.escape(rect.id + '-text'));
      if (text) {
        const left = text.getAttribute('text-anchor') === 'end';
        text.setAttribute('x', String(cx + (left ? -1 : 1) * (Math.hypot(width, height) / 2 + 9)));
      }
    });
    if (theme !== 'paper') set('text[class*="taskTextOutside"]', { stroke: background, 'stroke-width': '3', 'paint-order': 'stroke' });
  } else if (type === 'gitGraph') {
    if (theme === 'paper') set('.branchLabelBkg', { fill: '#F4F4F4', stroke: '#111111' });
    svg.querySelectorAll('g[transform*="rotate"] > .commit-label-bkg').forEach(rect => {
      const text = rect.nextElementSibling;
      if (!text?.matches('text.commit-label')) return;
      const x = Number(rect.getAttribute('x')) + Number(rect.getAttribute('width')) / 2 - 10;
      rect.setAttribute('fill', 'none');
      text.setAttribute('x', String(x));
      text.setAttribute('text-anchor', 'end');
      rect.parentElement?.setAttribute('transform', `rotate(-45 ${x} ${text.getAttribute('y')})`);
    });
  } else if (type === 'sequence' && theme === 'paper') {
    set('marker[id$="sequencenumber"] circle', { fill: '#FFFFFF', stroke: '#111111' });
  }
  if (type === 'c4' || type === 'timeline') {
    svg.querySelectorAll(':scope > g:empty').forEach(group => group.remove());
    const title = svg.querySelector<SVGTextElement>(':scope > text');
    if (title) {
      title.remove();
      const box = svg.getBBox();
      title.setAttribute('text-anchor', 'middle');
      title.setAttribute('x', String(box.x + box.width / 2));
      title.setAttribute('font-weight', '700');
      if (type === 'c4') title.setAttribute('y', String(box.y - 26));
      svg.append(title);
    }
  }
}

/**
 * Compute the exact union bounding box in SVG root user coordinates across EVERY visible
 * geometric element (nodes, subgraphs, paths, labels, markers). This guarantees the paper
 * background rect and serialized viewBox NEVER clip or truncate tall/wide diagrams.
 */
function computeTrueSvgBounds(svg: SVGSVGElement, type: string | null) {
  let minX = Infinity;
  let minY = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;

  const include = (x1: number, y1: number, x2: number, y2: number) => {
    if (!Number.isFinite(x1) || !Number.isFinite(y1) || !Number.isFinite(x2) || !Number.isFinite(y2)) return;
    if (x2 < x1 || y2 < y1) return;
    if (x1 < minX) minX = x1;
    if (y1 < minY) minY = y1;
    if (x2 > maxX) maxX = x2;
    if (y2 > maxY) maxY = y2;
  };

  const rootCtm = svg.getScreenCTM();
  const invRoot = rootCtm ? rootCtm.inverse() : null;
  if (invRoot) {
    const pt = svg.createSVGPoint();
    const candidates = svg.querySelectorAll<SVGGraphicsElement>(
      'path, rect, circle, ellipse, line, polygon, polyline, text',
    );
    for (const el of candidates) {
      if (el.closest('defs, marker, clipPath, mask')) continue;
      if (el.getAttribute('display') === 'none' || el.getAttribute('visibility') === 'hidden') continue;
      let b: DOMRect;
      try {
        b = el.getBBox();
      } catch {
        continue;
      }
      if (b.width === 0 && b.height === 0) continue;
      const elCtm = el.getScreenCTM();
      if (!elCtm) continue;
      const m = invRoot.multiply(elCtm);
      const strokePad = Math.max(2, (parseFloat(el.getAttribute('stroke-width') || '0') || 0));
      const corners = [
        [b.x - strokePad, b.y - strokePad],
        [b.x + b.width + strokePad, b.y - strokePad],
        [b.x + b.width + strokePad, b.y + b.height + strokePad],
        [b.x - strokePad, b.y + b.height + strokePad],
      ];
      let ex1 = Infinity, ey1 = Infinity, ex2 = -Infinity, ey2 = -Infinity;
      for (const [cx, cy] of corners) {
        pt.x = cx;
        pt.y = cy;
        const t = pt.matrixTransform(m);
        if (t.x < ex1) ex1 = t.x;
        if (t.y < ey1) ey1 = t.y;
        if (t.x > ex2) ex2 = t.x;
        if (t.y > ey2) ey2 = t.y;
      }
      include(ex1, ey1, ex2, ey2);
    }
  }

  try {
    const rootBox = svg.getBBox();
    if (rootBox.width > 0 && rootBox.height > 0) {
      include(rootBox.x, rootBox.y, rootBox.x + rootBox.width, rootBox.y + rootBox.height);
    }
  } catch {
    // Fallback handled below
  }

  const vb = svg.viewBox.baseVal;
  if (type !== 'c4' && vb.width > 0 && vb.height > 0) {
    include(vb.x, vb.y, vb.x + vb.width, vb.y + vb.height);
  }

  if (!Number.isFinite(minX) || !Number.isFinite(minY) || maxX <= minX || maxY <= minY) {
    return { left: 0, top: 0, width: 800, height: 600 };
  }

  const padX = type === 'er' || type === 'requirement' ? 44 : 38;
  const padY = 34;
  const left = Math.floor(minX) - padX;
  const top = Math.floor(minY) - padY;
  const right = Math.ceil(maxX) + padX;
  const bottom = Math.ceil(maxY) + padY;
  return { left, top, width: Math.max(120, right - left), height: Math.max(80, bottom - top) };
}

function normalize(markup: string, host: HTMLElement, colors: Colors, theme: DiagramTheme) {
  host.innerHTML = markup;
  const svg = host.querySelector('svg');
  if (!svg) throw new Error('Missing SVG');
  svg.style.removeProperty('max-width');
  svg.removeAttribute('height');
  recoverPaint(svg);
  const type = svg.getAttribute('aria-roledescription');
  if (type === 'journey') {
    svg.querySelectorAll<SVGTextElement>('text.journey-section, text.task').forEach(text => { text.style.fill = colors.textColor; });
  } else if (type === 'timeline') {
    svg.querySelectorAll('.timeline-node text[dy="1em"] > tspan:first-child[dy="1em"]').forEach(span => {
      span.parentElement?.removeAttribute('dy');
    });
  } else if (type === 'c4') {
    svg.querySelectorAll<SVGTextElement>('text[fill="#444444"]').forEach(text => {
      text.style.fontFamily = fontFamily;
      text.style.fontSize = '12px';
      text.setAttribute('fill', colors.textColor);
      text.setAttribute('dx', String(-text.getComputedTextLength() / 2));
      text.setAttribute('dy', text.hasAttribute('font-style') ? '-5' : '-11');
    });
    svg.querySelectorAll('marker path:not([fill="none"])').forEach(el => el.setAttribute('fill', colors.lineColor));
    svg.querySelectorAll('[stroke="#444444"], marker [stroke="#000000"]').forEach(el => el.setAttribute('stroke', colors.lineColor));
  }
  svg.style.fontFamily = fontFamily;
  bakePresentation(svg, colors);
  finishArtwork(svg, type, theme);
  if (theme === 'paper') enforceMonochromePaper(svg);
  if (type === 'xychart') {
    alignChartBaseline(svg);
    svg.querySelectorAll('[class^="line-plot-"] path').forEach(path => path.setAttribute('stroke-width', '3'));
  } else if (type === 'sequence') {
    svg.querySelectorAll('g.actor-man text.actor').forEach(text => {
      text.setAttribute('y', String(Number(text.getAttribute('y')) + 7));
    });
    addLabelBackdrops(svg, colors.background, 'sequence');
    svg.querySelectorAll('text.actor, text.actor tspan').forEach(el => {
      el.setAttribute('fill', colors.textColor);
      el.setAttribute('stroke', 'none');
    });
  }
  const halo = type === 'architecture' ? 'text, tspan'
    : type === 'er' || type === 'requirement' ? '.edgeLabel text, .edgeLabel tspan' : '';
  if (theme !== 'paper' && halo) {
    svg.querySelectorAll<SVGElement>(halo).forEach(el => {
      el.setAttribute('fill', colors.textColor);
      el.setAttribute('stroke', colors.background);
      el.setAttribute('stroke-width', '4');
      el.setAttribute('stroke-linejoin', 'round');
      el.setAttribute('paint-order', 'stroke');
    });
  }

  const { left, top, width, height } = computeTrueSvgBounds(svg, type);
  svg.setAttribute('data-diagram-theme', theme);
  svg.setAttribute('viewBox', `${left} ${top} ${width} ${height}`);
  svg.setAttribute('width', String(width));
  svg.setAttribute('height', String(height));
  svg.setAttribute('preserveAspectRatio', 'xMidYMid meet');
  svg.setAttribute('overflow', 'hidden');

  // Crisp full-bleed background covering 100% of the exact union bounds.
  const background = document.createElementNS(svg.namespaceURI, 'rect');
  background.setAttribute('data-diagram-bg', 'true');
  background.setAttribute('x', String(left));
  background.setAttribute('y', String(top));
  background.setAttribute('width', String(width));
  background.setAttribute('height', String(height));
  background.setAttribute('fill', colors.background);
  background.setAttribute('stroke', 'none');
  svg.prepend(background);
  return new XMLSerializer().serializeToString(svg);
}

/**
 * For flowcharts with ultra-long file paths inside quoted node labels (exceeding Mermaid's
 * 480px wrapping threshold), insert clean `<br/>` breaks at `/` path separators so Mermaid
 * never chops English path segments mid-word (e.g., `reconcilia` / `tion`).
 */
function wrapLongFlowchartPaths(code: string): string {
  const detected = detectDiagramType(code);
  if (detected !== 'flowchart') return code;
  const approxWidth = (s: string) => {
    let w = 0;
    for (const ch of s) w += ch.charCodeAt(0) > 0x7f ? 14 : 7.6;
    return w;
  };
  const wrapPathLine = (line: string): string => {
    if (!line.includes('/') || approxWidth(line) <= 420) return line;
    const segments = line.split('/');
    if (segments.length < 3) return line;
    const out: string[] = [];
    let current = '';
    for (let i = 0; i < segments.length; i += 1) {
      const piece = i < segments.length - 1 ? `${segments[i]}/` : segments[i];
      if (current && approxWidth(current + piece) > 410) {
        out.push(current);
        current = piece;
      } else {
        current += piece;
      }
    }
    if (current) out.push(current);
    return out.join('<br/>');
  };
  // Only transform quoted node label strings (`"..."`), leaving syntax & subgraph headers intact.
  return code.replace(/"([^"\n]+)"/g, (full, inner: string) => {
    if (!inner.includes('/') || approxWidth(inner) <= 420) return full;
    const wrapped = inner
      .split(/<br\s*\/?>/i)
      .map(wrapPathLine)
      .join('<br/>');
    return `"${wrapped}"`;
  });
}

// Mermaid's configuration and diagram databases are global. Serialize initialization,
// rendering, and full root-space measurement cleanly across all mounted editors.
export function renderDiagram(code: string, rawTheme: DiagramTheme | 'default' | 'forest', active: () => boolean) {
  const theme = normalizeDiagramTheme(rawTheme);
  const cleanedCode = stripMermaidFences(code);
  const renderSource = wrapLongFlowchartPaths(cleanedCode);
  const task = pending.then(async () => {
    if (!active() || !cleanedCode) return null;
    const useCase = isUseCaseDsl(cleanedCode);
    const mermaid = useCase ? null : (await import('mermaid')).default;
    await document.fonts.ready;
    if (!active()) return null;
    const host = document.createElement('div');
    // Use opacity:0 + spacious unconstrained offscreen canvas so WebKit measures true
    // SVG geometry without clamping wide subgraphs or skipping visibility:hidden layout.
    host.style.cssText = 'position:fixed;left:-24000px;top:0;width:4096px;height:4096px;overflow:visible;opacity:0;pointer-events:none;z-index:-1';
    document.body.append(host);
    const id = 'aexus-pad-mmd-' + ++sequence;
    try {
      const config = configuration(theme, renderSource);
      mermaid?.initialize(config);
      const svg = mermaid
        ? (await mermaid.render(id, renderSource, host)).svg
        : renderUseCaseDiagramSvg(cleanedCode, theme, id);
      return active() ? normalize(svg, host, config.themeVariables, theme) : null;
    } finally {
      host.remove();
      document.getElementById('d' + id)?.remove();
    }
  });
  pending = task.then(() => undefined, () => undefined);
  return task;
}
