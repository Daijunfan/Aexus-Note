import type { PadCodeDiagramType } from './padDiagramCatalog';
import {
  renderArchitectureSvg,
  renderC4DiagramSvg,
  renderJourneySvg,
  renderMindMapSvg,
  renderPacketSvg,
  renderPieSvg,
  renderQuadrantSvg,
  renderSequenceDiagramSvg,
  renderTimelineSvg,
  renderXyChartSvg,
} from './customDiagramRenderers';
import {
  DIAGRAM_FONT_FAMILY,
  DIAGRAM_MONO_FAMILY,
  DIAGRAM_PALETTES,
  DIAGRAM_THEME_OPTIONS,
  diagramBackground,
  normalizeDiagramTheme,
  type DiagramTheme,
} from './diagramThemes';
import {
  isD2Code,
  isDfdCode,
  isGraphvizDotCode,
  isMarkdownCode,
  isPlantUmlCode,
  isRawSvgCode,
  renderDfdSvg,
  renderGraphvizDotSvg,
  renderMarkdownSvg,
  renderRawSvg,
  transpileD2ToFlowchart,
  transpilePlantUml,
} from './multiEngineRenderers';
import { isUseCaseDsl, renderUseCaseDiagramSvg } from './useCaseRenderer';

export { DIAGRAM_THEME_OPTIONS, diagramBackground, normalizeDiagramTheme };
export type { DiagramTheme };

/**
 * Strip accidental Markdown code fences (e.g. ```mermaid, ```markdown, ```dfd, ```dot, ```plantuml, ```d2, ```svg)
 * copied from AI chats or docs, and normalize CRLF line endings cleanly.
 */
export function stripMermaidFences(raw: string): string {
  const normalized = raw.replace(/\r\n?/g, '\n');
  const trimmed = normalized.trim();
  const fenced = trimmed.match(/^(`{3,})[ \t]*(?:mermaid|mmd|markdown|md|dfd|dataflow|usecase|uml|dot|graphviz|plantuml|puml|d2|svg|xml)?[ \t]*\n([\s\S]*)\n[ \t]*\1\s*$/i);
  if (!fenced) return trimmed;
  // Avoid stripping if the inner body contains an unmatched fence (meaning the document itself is Markdown with multiple code blocks)
  const inner = fenced[2];
  const openTag = trimmed.match(/^`{3,}[ \t]*([a-z0-9_-]*)/i)?.[1]?.toLowerCase() ?? '';
  if (openTag !== 'markdown' && openTag !== 'md' && /^`{3,}/m.test(inner)) {
    return trimmed;
  }
  return inner.trim();
}

/**
 * Detect the diagram type from ANY supported language:
 * Raw SVG, PlantUML, Graphviz DOT, DFD, UML Use Case DSL, all 19 Mermaid syntaxes, D2, and Markdown + KaTeX.
 */
export function detectDiagramType(raw: string): PadCodeDiagramType | null {
  const trimmedRaw = raw.replace(/\r\n?/g, '\n').trim();
  if (/^`{3,}[ \t]*(?:markdown|md)\b/i.test(trimmedRaw)) return 'markdown';
  if (/^`{3,}[ \t]*(?:dfd|dataflow)\b/i.test(trimmedRaw)) return 'dfd';
  const cleaned = stripMermaidFences(trimmedRaw);
  if (!cleaned) return null;
  if (isRawSvgCode(cleaned)) return 'svg';
  if (isPlantUmlCode(cleaned)) return 'plantuml';
  if (isGraphvizDotCode(cleaned)) return 'graphviz';
  if (isDfdCode(cleaned)) return 'dfd';
  if (isUseCaseDsl(cleaned)) return 'usecase';
  const lines = cleaned.split('\n');
  let i = 0;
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
  if (header) {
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
  }
  if (isD2Code(cleaned)) return 'd2';
  if (isMarkdownCode(cleaned)) return 'markdown';
  return null;
}

const fontFamily = DIAGRAM_FONT_FAMILY;
let sequence = 0;
let pending = Promise.resolve();

function configuration(theme: DiagramTheme, code: string) {
  const p = DIAGRAM_PALETTES[theme];
  const { dark, bg: background, card: fill, ink, border, line, series, surfaces, strokes } = p;
  const scales: Record<string, string> = {};
  const wedges = theme === 'paper' ? ['#F5F5F5', '#DCDCDC', '#BEBEBE', '#969696', '#636363', '#333333'] : surfaces;
  for (let i = 0; i < 12; i++) {
    const surface = surfaces[i % surfaces.length];
    scales['pie' + (i + 1)] = wedges[i % wedges.length];
    scales['cScale' + i] = surface;
    scales['cScaleInv' + i] = series[i % series.length];
    scales['cScaleLabel' + i] = ink;
  }
  const connector = dark && /^\s*(?:flowchart|graph)\s+/m.test(code) ? '#CBD5E1' : line;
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
    fontSize: 13.5,
    theme: 'base' as const,
    themeCSS: '.commit-label-bkg { opacity: 1; }',
    themeVariables: {
      ...scales,
      darkMode: dark,
      background,
      fontFamily,
      fontSize: '13.5px',
      textColor: ink,
      titleColor: ink,
      primaryColor: fill,
      primaryTextColor: ink,
      primaryBorderColor: strokes[0],
      secondaryColor: surfaces[0],
      secondaryTextColor: ink,
      tertiaryColor: p.subtle,
      tertiaryTextColor: ink,
      lineColor: connector,
      defaultLinkColor: connector,
      edgeLabelBackground: background,
      clusterBkg: p.subtle,
      clusterBorder: border,
      nodeTextColor: ink,
      labelTextColor: ink,
      actorBkg: surfaces[0],
      actorBorder: strokes[0],
      actorTextColor: ink,
      actorLineColor: line,
      signalColor: line,
      signalTextColor: ink,
      sequenceNumberColor: background,
      noteBkgColor: surfaces[2],
      noteBorderColor: strokes[2],
      noteTextColor: ink,
      sectionBkgColor: background,
      sectionBkgColor2: p.subtle,
      altSectionBkgColor: p.subtle,
      gridColor: p.grid,
      critBkgColor: surfaces[2],
      critBorderColor: series[2],
      taskBkgColor: surfaces[0],
      taskBorderColor: strokes[0],
      taskTextColor: ink,
      taskTextOutsideColor: ink,
      taskTextDarkColor: ink,
      taskTextLightColor: ink,
      doneTaskBkgColor: surfaces[1],
      doneTaskBorderColor: strokes[1],
      activeTaskBkgColor: surfaces[3],
      activeTaskBorderColor: strokes[3],
      pieTitleTextColor: ink,
      pieLegendTextColor: ink,
      pieSectionTextColor: ink,
      pieStrokeColor: background,
      pieOuterStrokeColor: background,
      quadrantPointFill: series[0],
      quadrant1Fill: surfaces[0],
      quadrant2Fill: surfaces[1],
      quadrant3Fill: surfaces[4],
      quadrant4Fill: surfaces[2],
      git0: series[0],
      git1: series[1],
      git2: series[2],
      git3: series[3],
      gitBranchLabel0: '#FFFFFF',
      gitBranchLabel1: '#FFFFFF',
      gitBranchLabel2: '#FFFFFF',
      gitBranchLabel3: '#FFFFFF',
      commitLabelColor: ink,
      commitLabelBackground: background,
      commitLabelFontSize: '12px',
      tagLabelColor: ink,
      tagLabelBackground: surfaces[4],
      tagLabelBorder: strokes[4],
      tagLabelFontSize: '11.5px',
      xyChart: {
        backgroundColor: background,
        plotColorPalette: [series[0], series[2], ...series].join(','),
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
    flowchart: {
      htmlLabels: false,
      useMaxWidth: false,
      curve: 'basis' as const,
      wrappingWidth: 460,
      padding: 15,
      nodeSpacing: 44,
      rankSpacing: 52,
      diagramPadding: 18,
      subGraphTitleMargin: { top: 12, bottom: 16 },
    },
    sankey: { useMaxWidth: false, width: 820, height: 420, nodePadding: 28, nodeWidth: 16, showValues: false },
    quadrantChart: { useMaxWidth: false, chartWidth: 640, chartHeight: 520, pointTextPadding: 10, pointLabelFontSize: 13 },
    sequence: { useMaxWidth: false, diagramMarginX: 24, actorMargin: 48, width: 150, height: 46, messageMargin: 32, boxMargin: 16 },
    packet: { useMaxWidth: false, bitWidth: 24, paddingY: 16 },
    journey: {
      useMaxWidth: false,
      textPlacement: 'tspan',
      taskFontFamily: fontFamily,
      taskFontSize: 13.5,
      actorColours: [...series],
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
      c4ShapeMargin: 52,
      c4ShapePadding: 14,
      width: 210,
      height: 82,
      textPlacement: 'tspan',
      person_bg_color: surfaces[0],
      person_border_color: strokes[0],
      system_bg_color: surfaces[1],
      system_border_color: strokes[1],
      container_bg_color: fill,
      container_border_color: strokes[0],
      external_system_bg_color: surfaces[3],
      external_system_border_color: strokes[3],
    },
    er: { useMaxWidth: false, nodeSpacing: 46, rankSpacing: 138 },
    class: { useMaxWidth: false, nodeSpacing: 76, rankSpacing: 58 },
    state: { useMaxWidth: false, nodeSpacing: 48, rankSpacing: 64 },
    gitGraph: { useMaxWidth: false, mainBranchName: 'main' },
    pie: { useMaxWidth: false },
    gantt: { useMaxWidth: false, useWidth: 880, barHeight: 30, barGap: 12, fontSize: 13, leftPadding: 110, rightPadding: 110 },
  };
}

type Colors = ReturnType<typeof configuration>['themeVariables'];

const paint = ['fill', 'stroke', 'stroke-width', 'stroke-dasharray', 'stroke-dashoffset', 'stroke-linecap',
  'stroke-linejoin', 'fill-rule', 'fill-opacity', 'stroke-opacity', 'paint-order'];
const lettering = ['font-family', 'font-size', 'font-weight', 'font-style', 'text-anchor', 'dominant-baseline'];
const presentation = new Set([...paint, ...lettering, 'color', 'opacity', 'rx', 'ry', 'stop-color', 'stop-opacity']);
const edgeSelector = '.flowchart-link,.relationshipLine,.edgePaths path,path.path,path.transition,path.edge,path.relation,path.arrow,.links path,line,polyline';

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
    shapes + ',' + text + ',g,marker,stop,svg',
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
      attrs.set('font-size', parseFloat(size) * 13.5 + 'px');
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
        fill: colors.textColor, 'font-family': fontFamily, 'font-size': '13.5px', 'font-weight': '400', 'text-anchor': 'start',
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
      if (!el.hasAttribute('stroke-width')) el.setAttribute('stroke-width', '1.6');
      if (!el.hasAttribute('stroke-dasharray')) el.setAttribute('stroke-dasharray', 'none');
    } else if (el.matches(shapes)) {
      for (const key of ['fill', 'stroke']) {
        if (!el.getAttribute(key)) el.setAttribute(key, el.parentElement?.closest('[' + key + ']')?.getAttribute(key) || 'none');
      }
    }
  }
}

function addLabelBackdrops(svg: SVGSVGElement, background: string, borderColor: string, type: 'sequence' | 'sankey' | 'c4') {
  const lifelines = type === 'sequence'
    ? Array.from(svg.querySelectorAll('line.actor-line'), line => Number(line.getAttribute('x1'))) : null;
  const labels = svg.querySelectorAll<SVGTextElement>(type === 'c4' ? 'text[dx]'
    : type === 'sankey' ? '.node-labels text' : 'text.loopText, text.sectionTitle, text.messageText');
  const padX = type === 'c4' ? 4 : type === 'sankey' ? 7 : 5;
  const padY = type === 'c4' ? 2 : 3;
  const measured: { text: SVGTextElement; box: DOMRect }[] = [];
  for (const text of Array.from(labels)) {
    try {
      measured.push({ text, box: text.getBBox() });
    } catch {
      // Skip hidden or non-rendered SVG text elements
    }
  }
  for (const { text, box } of measured) {
    if (!box.width || (lifelines && !lifelines.some(x => x >= box.x - padX && x <= box.x + box.width + padX))) continue;
    const plate = document.createElementNS(svg.namespaceURI, 'rect');
    plate.setAttribute('x', String(box.x - padX));
    plate.setAttribute('y', String(box.y - padY));
    plate.setAttribute('width', String(box.width + padX * 2));
    plate.setAttribute('height', String(box.height + padY * 2));
    plate.setAttribute('fill', background);
    plate.setAttribute('stroke', type === 'sankey' ? borderColor : 'none');
    if (type === 'sankey') {
      plate.setAttribute('rx', '5');
      plate.setAttribute('fill-opacity', '0.94');
      plate.setAttribute('stroke-opacity', '0.28');
      plate.setAttribute('stroke-width', '1');
    } else if (type === 'c4') {
      plate.setAttribute('rx', '4');
      plate.setAttribute('fill-opacity', '0.96');
      text.parentNode?.appendChild(text);
    } else {
      plate.setAttribute('rx', '4');
    }
    text.before(plate);
  }
}

function coverEdgeLabels(svg: SVGSVGElement, background: string, borderColor: string) {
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
    const padX = 7;
    const padY = 3;
    labelGroup.querySelectorAll('rect.background').forEach(r => r.remove());
    const plate = document.createElementNS(svg.namespaceURI, 'rect');
    plate.setAttribute('class', 'background');
    plate.setAttribute('x', String(box.x - padX));
    plate.setAttribute('y', String(box.y - padY));
    plate.setAttribute('width', String(box.width + padX * 2));
    plate.setAttribute('height', String(box.height + padY * 2));
    plate.setAttribute('rx', '6');
    plate.setAttribute('ry', '6');
    plate.setAttribute('fill', fill);
    plate.setAttribute('fill-opacity', '1');
    plate.setAttribute('opacity', '1');
    plate.setAttribute('stroke', borderColor);
    plate.setAttribute('stroke-opacity', '0.2');
    plate.setAttribute('stroke-width', '0.8');
    textEl.before(plate);
  });

  svg.querySelectorAll('.edgeLabels').forEach(group => {
    const edges = group.parentElement?.querySelector(':scope > .edgePaths');
    if (edges && edges.nextElementSibling !== group) edges.after(group);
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
}

function finishArtwork(svg: SVGSVGElement, type: string | null, theme: DiagramTheme) {
  const p = DIAGRAM_PALETTES[theme];
  const { ink, line, border, surfaces, series, strokes, bg: background, card: fill, subtle, grid } = p;
  const set = (selector: string, attrs: Record<string, string>) => {
    svg.querySelectorAll(selector).forEach(el => {
      for (const [key, value] of Object.entries(attrs)) el.setAttribute(key, value);
    });
  };
  const weight = { 'stroke-width': '1.35' };

  if (type === 'flowchart' || type === 'flowchart-v2') {
    // Give clusters soft semantic tint & clean rounded corners
    svg.querySelectorAll<SVGRectElement>('.cluster > rect').forEach((rect, i) => {
      rect.setAttribute('rx', '12');
      rect.setAttribute('ry', '12');
      rect.setAttribute('fill', surfaces[i % surfaces.length]);
      rect.setAttribute('fill-opacity', theme === 'dark' ? '0.28' : '0.45');
      rect.setAttribute('stroke', strokes[i % strokes.length]);
      rect.setAttribute('stroke-opacity', '0.5');
      rect.setAttribute('stroke-width', '1.3');
    });
    set('.cluster-label text, .cluster-label tspan', { 'font-weight': '700', fill: ink });

    // Round sharp rectangular nodes
    svg.querySelectorAll<SVGRectElement>('.node rect.basic').forEach(rect => {
      if (!rect.getAttribute('rx') || rect.getAttribute('rx') === '0') {
        rect.setAttribute('rx', '8');
        rect.setAttribute('ry', '8');
      }
      rect.setAttribute('fill', fill);
      rect.setAttribute('stroke', strokes[0]);
      rect.setAttribute('stroke-width', '1.35');
    });

    // Reshape giant bloated 1:1 rotated-square decision diamonds into sleek ~1.85:1 publication diamonds
    // and smoothly extend any connected .flowchart-link paths so edges never detach!
    const reshapedDiamonds: Array<{ cx: number; cy: number; oldRx: number; oldRy: number; newRx: number; newRy: number }> = [];
    svg.querySelectorAll<SVGPolygonElement>('.node polygon.label-container').forEach(poly => {
      const pts = (poly.getAttribute('points') ?? '').trim().split(/\s+/).map(pair => pair.split(',').map(Number));
      const isDiamond = pts.length === 4 && pts.every(pt => pt.length === 2 && Number.isFinite(pt[0]) && Number.isFinite(pt[1]));
      if (!isDiamond) {
        // Subroutine / stadium / hex polygon -> cohesive teal accent instead of clashing orange
        poly.setAttribute('fill', surfaces[1]);
        poly.setAttribute('stroke', strokes[1]);
        poly.setAttribute('stroke-width', '1.35');
        poly.setAttribute('stroke-linejoin', 'round');
        return;
      }
      poly.setAttribute('fill', surfaces[2]);
      poly.setAttribute('stroke', strokes[2]);
      poly.setAttribute('stroke-width', '1.4');
      poly.setAttribute('stroke-linejoin', 'round');

      const xs = pts.map(pt => pt[0]);
      const ys = pts.map(pt => pt[1]);
      const oldW = Math.max(...xs) - Math.min(...xs);
      const oldH = Math.max(...ys) - Math.min(...ys);
      const oldRx = oldW / 2;
      const oldRy = oldH / 2;
      if (oldH > 96 && Math.abs(oldW - oldH) < 12) {
        const nodeGroup = poly.closest<SVGGElement>('.node');
        const labelText = nodeGroup?.querySelector<SVGGraphicsElement>('.label text, text');
        let tw = 64, th = 18;
        if (labelText) {
          try {
            const lb = labelText.getBBox();
            if (lb.width > 0 && lb.height > 0) { tw = lb.width; th = lb.height; }
          } catch { /* fallback */ }
        }
        const newRx = Math.min(oldRx, Math.max(tw * 0.64 + 26, 58));
        const newRy = Math.min(oldRy * 0.62, Math.max(th * 0.95 + 22, 36));
        const midX = (Math.min(...xs) + Math.max(...xs)) / 2;
        const midY = (Math.min(...ys) + Math.max(...ys)) / 2;
        const nextPts = [
          `${midX.toFixed(1)},${(midY + newRy).toFixed(1)}`,
          `${(midX + newRx).toFixed(1)},${midY.toFixed(1)}`,
          `${midX.toFixed(1)},${(midY - newRy).toFixed(1)}`,
          `${(midX - newRx).toFixed(1)},${midY.toFixed(1)}`,
        ].join(' ');
        poly.setAttribute('points', nextPts);

        const tr = nodeGroup?.getAttribute('transform') ?? '';
        const tm = tr.match(/translate\(\s*([-\d.]+)\s*[,\s]\s*([-\d.]+)\s*\)/);
        if (tm) {
          reshapedDiamonds.push({
            cx: Number(tm[1]),
            cy: Number(tm[2]),
            oldRx,
            oldRy,
            newRx,
            newRy,
          });
        }
      }
    });

    if (reshapedDiamonds.length > 0) {
      // Extend edge start/end anchors that previously met the old diamond boundary straight onto the sleek new diamond boundary
      const diamondBoundaryPt = (cx: number, cy: number, rx: number, ry: number, px: number, py: number): [number, number] => {
        const dx = px - cx;
        const dy = py - cy;
        const l1 = Math.abs(dx) / Math.max(1, rx) + Math.abs(dy) / Math.max(1, ry);
        if (l1 < 1e-4) return [cx, cy - ry];
        return [cx + dx / l1, cy + dy / l1];
      };
      svg.querySelectorAll<SVGPathElement>('.flowchart-link').forEach(link => {
        const d = link.getAttribute('d') ?? '';
        const startM = d.match(/^M\s*([-\d.]+)[,\s]+([-\d.]+)/);
        const endM = d.match(/([-\d.]+)[,\s]+([-\d.]+)\s*$/);
        let updatedD = d;
        if (startM) {
          const sx = Number(startM[1]), sy = Number(startM[2]);
          for (const dm of reshapedDiamonds) {
            const norm = Math.abs(sx - dm.cx) / dm.oldRx + Math.abs(sy - dm.cy) / dm.oldRy;
            if (norm >= 0.72 && norm <= 1.28) {
              const [nx, ny] = diamondBoundaryPt(dm.cx, dm.cy, dm.newRx, dm.newRy, sx, sy);
              updatedD = `M${nx.toFixed(1)},${ny.toFixed(1)}L${sx.toFixed(1)},${sy.toFixed(1)}` + updatedD.slice(startM[0].length);
              break;
            }
          }
        }
        if (endM) {
          const ex = Number(endM[1]), ey = Number(endM[2]);
          for (const dm of reshapedDiamonds) {
            const norm = Math.abs(ex - dm.cx) / dm.oldRx + Math.abs(ey - dm.cy) / dm.oldRy;
            if (norm >= 0.72 && norm <= 1.32) {
              const [nx, ny] = diamondBoundaryPt(dm.cx, dm.cy, dm.newRx + 3, dm.newRy + 3, ex, ey);
              updatedD = `${updatedD}L${nx.toFixed(1)},${ny.toFixed(1)}`;
              break;
            }
          }
        }
        if (updatedD !== d) link.setAttribute('d', updatedD);
      });
    }

    set('.node path.label-container', { fill: surfaces[1], stroke: strokes[1], 'stroke-width': '1.4' });
    set('.flowchart-link', { stroke: line, 'stroke-width': '1.6', 'stroke-linecap': 'round' });
    set('.edgeLabel text, .edgeLabel tspan', { stroke: 'none', 'font-size': '12.5px', 'font-weight': '600' });
    coverEdgeLabels(svg, background, border);
  } else if (type === 'stateDiagram' || type === 'state') {
    set('.statediagram-state rect.basic', { rx: '10', ry: '10', fill, stroke: strokes[0], 'stroke-width': '1.4' });
    // Center state labels cleanly inside their rounded pills (Mermaid 12 often left-aligns composite children!)
    svg.querySelectorAll<SVGGElement>('.statediagram-state:not(.statediagram-cluster)').forEach(node => {
      const rect = node.querySelector<SVGRectElement>('rect.basic');
      const labelG = node.querySelector<SVGGElement>(':scope > g.label');
      const textEl = labelG?.querySelector<SVGTextElement>('text');
      if (!rect || !labelG || !textEl) return;
      try {
        const rb = rect.getBBox();
        const tb = textEl.getBBox();
        if (rb.width > 0 && tb.width > 0) {
          const targetTx = rb.x + (rb.width - tb.width) / 2 - tb.x;
          const targetTy = rb.y + (rb.height - tb.height) / 2 - tb.y;
          labelG.setAttribute('transform', `translate(${targetTx.toFixed(1)}, ${targetTy.toFixed(1)})`);
        }
      } catch { /* ignore */ }
    });
    set('.statediagram-cluster rect.outer', { rx: '12', ry: '12', fill: surfaces[0], 'fill-opacity': theme === 'dark' ? '0.32' : '0.45', stroke: strokes[0], 'stroke-opacity': '0.58', 'stroke-width': '1.35' });
    svg.querySelectorAll('.statediagram-cluster rect.inner').forEach(rect => {
      rect.setAttribute('rx', '10');
      rect.setAttribute('fill', background);
      rect.setAttribute('stroke', 'none');
      rect.setAttribute('x', String(Number(rect.getAttribute('x')) + 0.5));
      rect.setAttribute('width', String(Number(rect.getAttribute('width')) - 1));
    });
    set('.statediagram-cluster .cluster-label text, .statediagram-cluster .cluster-label tspan', { 'font-weight': '700', fill: ink });
    set('.transition', { stroke: line, 'stroke-width': '1.55' });
    set('.edgeLabel text, .edgeLabel tspan', { stroke: 'none', 'font-size': '12px', 'font-weight': '600' });
    coverEdgeLabels(svg, background, border);
  } else if (type === 'sequence') {
    set('rect.actor', { rx: '8', ry: '8', fill: surfaces[0], stroke: strokes[0], 'stroke-width': '1.4' });
    set('line.actor-line', { stroke: border, 'stroke-opacity': '0.45', 'stroke-dasharray': '5 5', 'stroke-width': '1.2' });
    set('rect.note', { rx: '8', ry: '8', fill: surfaces[2], stroke: strokes[2], 'stroke-width': '1.25' });
    set('line.loopLine', { stroke: strokes[1], 'stroke-opacity': '0.6', 'stroke-width': '1.3' });
    set('polygon.labelBox', { fill: surfaces[1], stroke: strokes[1], 'stroke-width': '1.2' });
    set('text.labelText, text.labelText tspan', { fill: ink, 'font-weight': '700', 'font-size': '12px' });
    set('text.actor, text.actor tspan', { 'font-weight': '600' });
    if (theme === 'paper') set('marker[id$="sequencenumber"] circle', { fill: '#FFFFFF', stroke: '#111111' });
  } else if (type === 'classDiagram' || type === 'class') {
    const defs = svg.querySelector('defs') ?? (() => {
      const d = document.createElementNS(svg.namespaceURI, 'defs');
      svg.prepend(d);
      return d;
    })();
    svg.querySelectorAll<SVGGElement>('.node').forEach((node, idx) => {
      const outer = node.querySelector<SVGGraphicsElement>('.outer-path, .basic.label-container');
      const divider = node.querySelector<SVGPathElement>('.divider path');
      if (!outer) return;
      try {
        const bb = outer.getBBox();
        if (!Number.isFinite(bb.width) || bb.width <= 0 || bb.height <= 0) return;
        const clipId = `cls-clip-${sequence}-${idx}`;
        const cp = document.createElementNS(svg.namespaceURI, 'clipPath');
        cp.setAttribute('id', clipId);
        const cpRect = document.createElementNS(svg.namespaceURI, 'rect');
        cpRect.setAttribute('x', String(bb.x));
        cpRect.setAttribute('y', String(bb.y));
        cpRect.setAttribute('width', String(bb.width));
        cpRect.setAttribute('height', String(bb.height));
        cpRect.setAttribute('rx', '10');
        cpRect.setAttribute('ry', '10');
        cp.appendChild(cpRect);
        defs.appendChild(cp);

        // Replace jagged sharp-corner Mermaid paths with a razor-sharp rounded card
        outer.innerHTML = '';
        const bgRect = document.createElementNS(svg.namespaceURI, 'rect');
        bgRect.setAttribute('x', String(bb.x));
        bgRect.setAttribute('y', String(bb.y));
        bgRect.setAttribute('width', String(bb.width));
        bgRect.setAttribute('height', String(bb.height));
        bgRect.setAttribute('rx', '10');
        bgRect.setAttribute('ry', '10');
        bgRect.setAttribute('fill', fill);
        bgRect.setAttribute('stroke', strokes[0]);
        bgRect.setAttribute('stroke-width', '1.4');
        outer.appendChild(bgRect);

        if (divider) {
          const db = divider.getBBox();
          const headerH = db.y - bb.y;
          if (Number.isFinite(headerH) && headerH > 12 && headerH < 120) {
            const band = document.createElementNS(svg.namespaceURI, 'rect');
            band.setAttribute('x', String(bb.x));
            band.setAttribute('y', String(bb.y));
            band.setAttribute('width', String(bb.width));
            band.setAttribute('height', String(headerH));
            band.setAttribute('fill', surfaces[0]);
            band.setAttribute('stroke', 'none');
            band.setAttribute('clip-path', `url(#${clipId})`);
            outer.appendChild(band);
            // Re-stroke rounded outer border crisp on top
            const borderRect = bgRect.cloneNode() as SVGRectElement;
            borderRect.setAttribute('fill', 'none');
            outer.appendChild(borderRect);
          }
        }
      } catch {
        // Ignore unmeasurable nodes
      }
    });
    set('.divider path', { stroke: grid, 'stroke-width': '1' });
    set('.relation', { stroke: line, 'stroke-width': '1.5' });
    set('.label-group text, .label-group tspan', { 'font-weight': '700' });
    coverEdgeLabels(svg, background, border);
  } else if (type === 'er') {
    const defs = svg.querySelector('defs') ?? (() => {
      const d = document.createElementNS(svg.namespaceURI, 'defs');
      svg.prepend(d);
      return d;
    })();
    svg.querySelectorAll<SVGMarkerElement>('marker.er').forEach(marker => {
      const w = Number(marker.getAttribute('markerWidth')), h = Number(marker.getAttribute('markerHeight'));
      marker.setAttribute('markerUnits', 'userSpaceOnUse');
      marker.setAttribute('viewBox', `0 0 ${w} ${h}`);
      marker.setAttribute('markerWidth', String(w * .72));
      marker.setAttribute('markerHeight', String(h * .72));
      marker.setAttribute('stroke-width', '1.5');
    });
    set('.outer-path path[stroke="none"]', { fill: surfaces[0] });
    set('.row-rect-odd path[stroke="none"]', { fill });
    set('.row-rect-even path[stroke="none"]', { fill: subtle });
    set('.outer-path path[fill="none"], .relationshipLine', { stroke: strokes[0], ...weight });
    set('.row-rect-odd path[fill="none"], .row-rect-even path[fill="none"], .divider path[fill="none"]', { stroke: grid, 'stroke-width': '0.95' });

    // Round every ER entity card cleanly with clipPath & add semantic PK/FK/UK mini badges
    svg.querySelectorAll<SVGGElement>('.node').forEach((node, idx) => {
      const outer = node.querySelector<SVGGElement>('.outer-path');
      if (!outer) return;
      try {
        const bb = outer.getBBox();
        if (!Number.isFinite(bb.width) || bb.width <= 0 || bb.height <= 0) return;
        const clipId = `er-clip-${sequence}-${idx}`;
        const cp = document.createElementNS(svg.namespaceURI, 'clipPath');
        cp.setAttribute('id', clipId);
        const cpRect = document.createElementNS(svg.namespaceURI, 'rect');
        cpRect.setAttribute('x', String(bb.x));
        cpRect.setAttribute('y', String(bb.y));
        cpRect.setAttribute('width', String(bb.width));
        cpRect.setAttribute('height', String(bb.height));
        cpRect.setAttribute('rx', '10');
        cpRect.setAttribute('ry', '10');
        cp.appendChild(cpRect);
        defs.appendChild(cp);

        // Clip outer & row backgrounds cleanly into the rounded silhouette
        node.querySelectorAll('.outer-path, .row-rect-odd, .row-rect-even, .divider').forEach(g => {
          g.setAttribute('clip-path', `url(#${clipId})`);
        });
        outer.querySelectorAll('path[fill="none"]').forEach(pEl => pEl.remove());

        const crispBorder = document.createElementNS(svg.namespaceURI, 'rect');
        crispBorder.setAttribute('x', String(bb.x));
        crispBorder.setAttribute('y', String(bb.y));
        crispBorder.setAttribute('width', String(bb.width));
        crispBorder.setAttribute('height', String(bb.height));
        crispBorder.setAttribute('rx', '10');
        crispBorder.setAttribute('ry', '10');
        crispBorder.setAttribute('fill', 'none');
        crispBorder.setAttribute('stroke', strokes[0]);
        crispBorder.setAttribute('stroke-width', '1.45');
        node.appendChild(crispBorder);

        // Style PK / FK / UK constraint cells as crisp mini pills
        node.querySelectorAll<SVGTextElement>('text').forEach(tEl => {
          const txt = (tEl.textContent ?? '').trim();
          if (txt === 'PK' || txt === 'FK' || txt === 'UK') {
            try {
              const tb = tEl.getBBox();
              if (!tb.width || !tb.height) return;
              const ci = txt === 'PK' ? 2 : txt === 'FK' ? 0 : 1;
              const pill = document.createElementNS(svg.namespaceURI, 'rect');
              pill.setAttribute('x', String(tb.x - 5));
              pill.setAttribute('y', String(tb.y - 2));
              pill.setAttribute('width', String(tb.width + 10));
              pill.setAttribute('height', String(tb.height + 4));
              pill.setAttribute('rx', '4');
              pill.setAttribute('fill', surfaces[ci]);
              pill.setAttribute('stroke', strokes[ci]);
              pill.setAttribute('stroke-opacity', '0.55');
              pill.setAttribute('stroke-width', '0.9');
              tEl.before(pill);
              tEl.setAttribute('font-family', DIAGRAM_MONO_FAMILY);
              tEl.setAttribute('font-size', '10.5px');
              tEl.setAttribute('font-weight', '700');
              tEl.setAttribute('fill', series[ci]);
              tEl.querySelectorAll('tspan').forEach(ts => {
                ts.setAttribute('fill', series[ci]);
                ts.setAttribute('font-weight', '700');
              });
            } catch { /* ignore */ }
          }
        });
      } catch { /* ignore */ }
    });
    coverEdgeLabels(svg, background, border);
  } else if (type === 'architecture') {
    svg.querySelectorAll<SVGRectElement>('rect.node-bkg').forEach((rect, i) => {
      rect.setAttribute('rx', '14');
      rect.setAttribute('ry', '14');
      rect.setAttribute('fill', surfaces[i % surfaces.length]);
      rect.setAttribute('fill-opacity', theme === 'dark' ? '0.32' : '0.45');
      rect.setAttribute('stroke', strokes[i % strokes.length]);
      rect.setAttribute('stroke-opacity', '0.55');
      rect.setAttribute('stroke-width', '1.4');
      rect.setAttribute('stroke-dasharray', '6 4');
    });
    svg.querySelectorAll<SVGRectElement>('svg rect[width="80"][height="80"]').forEach((rect, i) => {
      rect.setAttribute('rx', '14');
      rect.setAttribute('ry', '14');
      rect.setAttribute('fill', series[i % series.length]);
    });
    set('path.edge', { stroke: line, 'stroke-width': '1.9', 'stroke-linecap': 'round' });
    set('polygon.arrow', { fill: line });
  } else if (type === 'c4') {
    set('text[dx], text[dx] tspan', { fill: ink, stroke: 'none' });
    addLabelBackdrops(svg, background, border, 'c4');
    set('.c4-shape .label-container rect', { rx: '12', ry: '12', 'stroke-width': '1.5' });
    set('.c4-shape .label-container circle', { 'stroke-width': '1.5' });
    set('.c4-shape text, .c4-shape tspan', { fill: ink, 'font-family': fontFamily, 'text-anchor': 'middle' });
    set('.c4-type text, .c4-type tspan, .c4-descr text, .c4-descr tspan', { 'font-size': '12px' });
    svg.querySelectorAll('.c4-shape > .label, .c4-shape > .label > g').forEach(group => {
      const transform = group.getAttribute('transform');
      if (transform) group.setAttribute('transform', transform.replace(/^translate\([^,]+,/, 'translate(0,'));
    });
  } else if (type === 'requirement') {
    const defs = svg.querySelector('defs') ?? (() => {
      const d = document.createElementNS(svg.namespaceURI, 'defs');
      svg.prepend(d);
      return d;
    })();
    svg.querySelectorAll<SVGGElement>('.node').forEach((node, idx) => {
      const outer = node.querySelector<SVGGraphicsElement>('.outer-path, .basic.label-container');
      const divider = node.querySelector<SVGPathElement>('.divider path');
      const isElement = /element/i.test(node.textContent ?? '');
      const ci = isElement ? 1 : 0;
      if (!outer) return;
      try {
        const bb = outer.getBBox();
        if (!Number.isFinite(bb.width) || bb.width <= 0 || bb.height <= 0) return;
        const clipId = `req-clip-${sequence}-${idx}`;
        const cp = document.createElementNS(svg.namespaceURI, 'clipPath');
        cp.setAttribute('id', clipId);
        const cpRect = document.createElementNS(svg.namespaceURI, 'rect');
        cpRect.setAttribute('x', String(bb.x));
        cpRect.setAttribute('y', String(bb.y));
        cpRect.setAttribute('width', String(bb.width));
        cpRect.setAttribute('height', String(bb.height));
        cpRect.setAttribute('rx', '10');
        cpRect.setAttribute('ry', '10');
        cp.appendChild(cpRect);
        defs.appendChild(cp);

        outer.innerHTML = '';
        const bgRect = document.createElementNS(svg.namespaceURI, 'rect');
        bgRect.setAttribute('x', String(bb.x));
        bgRect.setAttribute('y', String(bb.y));
        bgRect.setAttribute('width', String(bb.width));
        bgRect.setAttribute('height', String(bb.height));
        bgRect.setAttribute('rx', '10');
        bgRect.setAttribute('ry', '10');
        bgRect.setAttribute('fill', fill);
        bgRect.setAttribute('stroke', strokes[ci]);
        bgRect.setAttribute('stroke-width', '1.4');
        outer.appendChild(bgRect);

        if (divider) {
          const db = divider.getBBox();
          const headerH = db.y - bb.y;
          if (Number.isFinite(headerH) && headerH > 12 && headerH < 100) {
            const band = document.createElementNS(svg.namespaceURI, 'rect');
            band.setAttribute('x', String(bb.x));
            band.setAttribute('y', String(bb.y));
            band.setAttribute('width', String(bb.width));
            band.setAttribute('height', String(headerH));
            band.setAttribute('fill', surfaces[ci]);
            band.setAttribute('stroke', 'none');
            band.setAttribute('clip-path', `url(#${clipId})`);
            outer.appendChild(band);
            const borderRect = bgRect.cloneNode() as SVGRectElement;
            borderRect.setAttribute('fill', 'none');
            outer.appendChild(borderRect);
          }
        }
      } catch { /* ignore */ }
    });
    // Upgrade ALL ASCII << and >> (including multi-tspan stereotypes like <<Performance Requirement>>) to typographic «...»
    const walker = document.createTreeWalker(svg, NodeFilter.SHOW_TEXT);
    let textNode: Node | null;
    while ((textNode = walker.nextNode())) {
      if (textNode.textContent && (textNode.textContent.includes('<<') || textNode.textContent.includes('>>'))) {
        textNode.textContent = textNode.textContent.replace(/<</g, '«').replace(/>>/g, '»');
      }
    }
    // Center header stereotype & title groups cleanly inside every requirement/element card
    svg.querySelectorAll<SVGGElement>('.node').forEach(node => {
      const outer = node.querySelector<SVGGraphicsElement>('.outer-path, .basic.label-container');
      const divider = node.querySelector<SVGPathElement>('.divider path');
      if (!outer || !divider) return;
      try {
        const bb = outer.getBBox();
        const db = divider.getBBox();
        const cardCenterX = bb.x + bb.width / 2;
        node.querySelectorAll<SVGGElement>(':scope > g.label').forEach(lg => {
          const tr = lg.getAttribute('transform') ?? '';
          const tm = tr.match(/translate\(\s*([-\d.]+)\s*[,\s]\s*([-\d.]+)\s*\)/);
          if (!tm) return;
          const gy = Number(tm[2]);
          if (gy >= db.y - 2) return; // Body lines stay left-aligned
          const lb = lg.getBBox();
          if (lb.width > 0) {
            const targetGx = cardCenterX - (lb.x + lb.width / 2);
            lg.setAttribute('transform', `translate(${targetGx.toFixed(1)}, ${gy.toFixed(1)})`);
          }
        });
      } catch { /* ignore */ }
    });
    set('.divider path', { stroke: grid, 'stroke-width': '1' });
    set('.relationshipLine', { stroke: line, 'stroke-width': '1.5' });
    coverEdgeLabels(svg, background, border);
  } else if (type === 'block') {
    // Group block nodes by visual row so each architectural tier shares one cohesive semantic palette
    const rowBuckets: number[] = [];
    const getRowTier = (y: number) => {
      const idx = rowBuckets.findIndex(ry => Math.abs(ry - y) < 36);
      if (idx >= 0) return idx;
      rowBuckets.push(y);
      rowBuckets.sort((a, b) => a - b);
      return rowBuckets.findIndex(ry => Math.abs(ry - y) < 36);
    };
    const nodes = Array.from(svg.querySelectorAll<SVGGElement>('.node'));
    const metas = nodes.map(node => {
      const tr = node.getAttribute('transform') ?? '';
      const tm = tr.match(/translate\(\s*([-\d.]+)\s*[,\s]\s*([-\d.]+)\s*\)/);
      const y = tm ? Number(tm[2]) : 0;
      return { node, y };
    });
    metas.forEach(m => getRowTier(m.y));
    metas.forEach(({ node, y }) => {
      const rect = node.querySelector<SVGRectElement>('rect.basic');
      if (!rect) return;
      const tier = Math.max(0, getRowTier(y)) % surfaces.length;
      rect.setAttribute('rx', '9');
      rect.setAttribute('ry', '9');
      rect.setAttribute('fill', surfaces[tier]);
      rect.setAttribute('stroke', strokes[tier]);
      rect.setAttribute('stroke-width', '1.35');
    });
    set('.flowchart-link', { stroke: line, 'stroke-width': '1.55' });
  } else if (type === 'sankey' || type === 'sankey-beta') {
    const byColor = new Map<string, string>();
    svg.querySelectorAll<SVGRectElement>('.nodes rect').forEach((rect, i) => {
      const color = series[i % series.length];
      byColor.set(rect.getAttribute('fill')!, color);
      rect.setAttribute('fill', color);
      rect.setAttribute('rx', '3');
      rect.setAttribute('ry', '3');
    });
    svg.querySelectorAll('stop').forEach(stop => {
      const color = byColor.get(stop.getAttribute('stop-color')!);
      if (color) stop.setAttribute('stop-color', color);
    });
    set('text, tspan', { fill: ink, stroke: 'none', 'font-weight': '600', 'font-size': '13px' });
    set('.links, .links .link, .links path', { 'stroke-opacity': theme === 'dark' ? '0.62' : '0.46' });
    const labels = svg.querySelector('.node-labels');
    if (labels) labels.parentNode?.appendChild(labels);
    addLabelBackdrops(svg, fill, border, 'sankey');
  } else if (type === 'gantt') {
    set('.tick line', { stroke: grid, 'stroke-dasharray': '3 4', 'stroke-width': '1' });
    set('rect.task', { rx: '6', ry: '6', 'stroke-width': '1.35' });
    set('text.titleText', { 'font-weight': '700', 'font-size': '17px' });
    set('text.sectionTitle', { 'font-weight': '700', 'font-size': '13px' });
    svg.querySelectorAll<SVGRectElement>('rect.milestone').forEach(rect => {
      let bbox: DOMRect;
      try {
        bbox = rect.getBBox();
      } catch {
        return;
      }
      const { x, y, width, height } = bbox;
      const cx = x + width / 2, cy = y + height / 2;
      rect.removeAttribute('transform-origin');
      rect.setAttribute('transform', `rotate(45 ${cx} ${cy})`);
      rect.setAttribute('fill', series[2]);
      rect.setAttribute('stroke', series[2]);
      const text = svg.querySelector('#' + CSS.escape(rect.id + '-text'));
      if (text) {
        const left = text.getAttribute('text-anchor') === 'end';
        text.setAttribute('x', String(cx + (left ? -1 : 1) * (Math.hypot(width, height) / 2 + 10)));
      }
    });
    if (theme !== 'paper') set('text[class*="taskTextOutside"]', { stroke: background, 'stroke-width': '3', 'paint-order': 'stroke' });
  } else if (type === 'gitGraph') {
    set('.branchLabelBkg', { rx: '6', ry: '6' });
    set('.tag-label-bkg', { rx: '5', ry: '5' });
    if (theme === 'paper') set('.branchLabelBkg', { fill: '#F4F4F4', stroke: '#111111' });
    svg.querySelectorAll('circle.commit').forEach(c => {
      c.setAttribute('stroke', fill);
      c.setAttribute('stroke-width', '2.4');
    });
    svg.querySelectorAll('g[transform*="rotate"] > .commit-label-bkg').forEach(rect => {
      const text = rect.nextElementSibling;
      if (!text?.matches('text.commit-label')) return;
      const x = Number(rect.getAttribute('x')) + Number(rect.getAttribute('width')) / 2 - 10;
      rect.setAttribute('fill', 'none');
      text.setAttribute('x', String(x));
      text.setAttribute('text-anchor', 'end');
      rect.parentElement?.setAttribute('transform', `rotate(-45 ${x} ${text.getAttribute('y')})`);
    });
  }

  if (type === 'c4') {
    svg.querySelectorAll(':scope > g:empty').forEach(group => group.remove());
    const title = svg.querySelector<SVGTextElement>(':scope > text');
    if (title) {
      title.remove();
      try {
        const box = svg.getBBox();
        title.setAttribute('text-anchor', 'middle');
        title.setAttribute('x', String(box.x + box.width / 2));
        title.setAttribute('font-weight', '700');
        title.setAttribute('font-size', '16px');
        title.setAttribute('y', String(box.y - 24));
      } catch {
        // Fallback: keep title attributes as-is if getBBox fails
      }
      svg.append(title);
    }
  }
}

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
  let invRoot: DOMMatrix | null = null;
  if (rootCtm) {
    try {
      invRoot = rootCtm.inverse();
    } catch {
      invRoot = null;
    }
  }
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

  if (!Number.isFinite(minX) || !Number.isFinite(minY) || maxX <= minX || maxY <= minY) {
    const vb = svg.viewBox.baseVal;
    if (vb.width > 0 && vb.height > 0) {
      return { left: vb.x, top: vb.y, width: vb.width, height: vb.height };
    }
    return { left: 0, top: 0, width: 800, height: 600 };
  }

  const padX = type === 'er' || type === 'requirement' ? 38 : 30;
  const padY = 26;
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
  if (type === 'c4') {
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
  if (type === 'sequence') {
    svg.querySelectorAll('g.actor-man text.actor').forEach(text => {
      text.setAttribute('y', String(Number(text.getAttribute('y')) + 7));
    });
    addLabelBackdrops(svg, colors.background, colors.primaryBorderColor, 'sequence');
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
  return code.replace(/"([^"\n]+)"/g, (full, inner: string) => {
    if (!inner.includes('/') || approxWidth(inner) <= 420) return full;
    const wrapped = inner
      .split(/<br\s*\/?>/i)
      .map(wrapPathLine)
      .join('<br/>');
    return `"${wrapped}"`;
  });
}

function tryCustomRenderer(cleanedCode: string, theme: DiagramTheme, id: string): string | null {
  if (isUseCaseDsl(cleanedCode)) {
    return renderUseCaseDiagramSvg(cleanedCode, theme, id);
  }
  if (isDfdCode(cleanedCode)) {
    return renderDfdSvg(cleanedCode, theme);
  }
  const detected = detectDiagramType(cleanedCode);
  switch (detected) {
    case 'sequence': return renderSequenceDiagramSvg(cleanedCode, theme);
    case 'architecture': return renderArchitectureSvg(cleanedCode, theme);
    case 'c4': return renderC4DiagramSvg(cleanedCode, theme);
    case 'mindmap': return renderMindMapSvg(cleanedCode, theme);
    case 'journey': return renderJourneySvg(cleanedCode, theme);
    case 'xychart': return renderXyChartSvg(cleanedCode, theme);
    case 'pie': return renderPieSvg(cleanedCode, theme);
    case 'timeline': return renderTimelineSvg(cleanedCode, theme);
    case 'packet': return renderPacketSvg(cleanedCode, theme);
    case 'quadrant': return renderQuadrantSvg(cleanedCode, theme);
    case 'markdown': return renderMarkdownSvg(cleanedCode, theme);
    default: return null;
  }
}

// Mermaid's configuration and diagram databases are global. Serialize initialization,
// rendering, and full root-space measurement cleanly across all mounted editors.
export function renderDiagram(code: string, rawTheme: DiagramTheme | 'default' | 'forest', active: () => boolean) {
  const theme = normalizeDiagramTheme(rawTheme);
  const rawTrimmed = code.replace(/\r\n?/g, '\n').trim();
  const explicitlyMarkdown = /^`{3,}[ \t]*(?:markdown|md)\b/i.test(rawTrimmed);
  const cleanedCode = stripMermaidFences(rawTrimmed);
  const task = pending.then(async () => {
    if (!active() || !cleanedCode) return null;
    await document.fonts.ready;
    if (!active()) return null;
    const id = 'aexus-pad-mmd-' + ++sequence;

    // 0. Explicit ```markdown / ```md fence -> direct publication-grade Markdown + KaTeX SVG
    if (explicitlyMarkdown) {
      return active() ? renderMarkdownSvg(cleanedCode, theme) : null;
    }

    // 1. Raw SVG -> DOMPurify-sanitized direct vector render
    if (isRawSvgCode(cleanedCode)) {
      return active() ? renderRawSvg(cleanedCode, theme) : null;
    }

    // 2. Graphviz DOT -> genuine offline WASM Graphviz engine
    if (isGraphvizDotCode(cleanedCode)) {
      const svg = await renderGraphvizDotSvg(cleanedCode, theme);
      return active() ? svg : null;
    }

    // 3. Offline transpilers for PlantUML & D2 -> feed into our bespoke/Mermaid SVG pipeline
    let effectiveCode = cleanedCode;
    if (isPlantUmlCode(cleanedCode)) {
      effectiveCode = transpilePlantUml(cleanedCode);
    } else if (isD2Code(cleanedCode)) {
      effectiveCode = transpileD2ToFlowchart(cleanedCode);
    }

    // 4. Bespoke publication-grade native SVG engines (Sequence, Architecture, C4, DFD, Use Case, Markdown+KaTeX, Mind Map, Journey, XY, Donut, Timeline, Packet, Quadrant)
    const customSvg = tryCustomRenderer(effectiveCode, theme, id);
    if (customSvg) return active() ? customSvg : null;

    // 5. Mermaid core engine with publication-grade palette & SVG post-processing
    let renderSource = wrapLongFlowchartPaths(effectiveCode);
    const sankeyTokenMap = new Map<string, string>();
    const sankeyReverseMap = new Map<string, string>();
    if (/^\s*sankey(?:-beta)?\b/im.test(renderSource)) {
      let tokenIdx = 0;
      const mapLabel = (rawField: string) => {
        const trimmed = rawField.trim();
        const unquoted = trimmed.startsWith('"') && trimmed.endsWith('"')
          ? trimmed.slice(1, -1).replace(/""/g, '"')
          : trimmed;
        if (!unquoted || !/[^\x20-\x7E]/.test(unquoted)) return trimmed;
        let token = sankeyTokenMap.get(unquoted);
        if (!token) {
          token = `SNK_NODE_${tokenIdx++}`;
          sankeyTokenMap.set(unquoted, token);
          sankeyReverseMap.set(token, unquoted);
        }
        return token;
      };
      renderSource = renderSource.split('\n').map((line, idx) => {
        if (idx === 0) return line;
        const trimmed = line.trim();
        if (!trimmed || trimmed.startsWith('%%') || !trimmed.includes(',')) return line;
        const parts = line.split(',');
        if (parts.length < 3) return line;
        const val = parts.pop()!;
        const target = parts.pop()!;
        const source = parts.join(',');
        return `${mapLabel(source)},${mapLabel(target)},${val.trim()}`;
      }).join('\n');
    }
    const mermaid = (await import('mermaid')).default;
    if (!active()) return null;
    const host = document.createElement('div');
    host.style.cssText = 'position:fixed;left:-24000px;top:0;width:4096px;height:4096px;overflow:visible;opacity:0;pointer-events:none;z-index:-1';
    document.body.append(host);
    try {
      const config = configuration(theme, renderSource);
      mermaid.initialize(config);
      const { svg } = await mermaid.render(id, renderSource, host);
      let normalized = normalize(svg, host, config.themeVariables, theme);
      if (sankeyReverseMap.size > 0) {
        const doc = new DOMParser().parseFromString(normalized, 'image/svg+xml');
        const svgEl = doc.querySelector('svg');
        if (svgEl && !doc.querySelector('parsererror')) {
          svgEl.querySelectorAll('text, tspan').forEach(node => {
            const txt = (node.textContent ?? '').trim();
            const original = sankeyReverseMap.get(txt);
            if (original) node.textContent = original;
          });
          normalized = new XMLSerializer().serializeToString(svgEl);
        }
      }
      return active() ? normalized : null;
    } finally {
      host.remove();
      document.getElementById('d' + id)?.remove();
    }
  });
  pending = task.then(() => undefined, () => undefined);
  return task;
}
