import type { PadCodeDiagramType } from './padDiagramCatalog';
import {
  renderJourneySvg,
  renderMindMapSvg,
  renderPacketSvg,
  renderPieSvg,
  renderQuadrantSvg,
  renderTimelineSvg,
  renderXyChartSvg,
} from './customDiagramRenderers';
import {
  DIAGRAM_FONT_FAMILY,
  DIAGRAM_PALETTES,
  DIAGRAM_THEME_OPTIONS,
  diagramBackground,
  normalizeDiagramTheme,
  type DiagramTheme,
} from './diagramThemes';
import {
  isD2Code,
  isGraphvizDotCode,
  isPlantUmlCode,
  isRawSvgCode,
  renderGraphvizDotSvg,
  renderRawSvg,
  transpileD2ToFlowchart,
  transpilePlantUml,
} from './multiEngineRenderers';
import { isUseCaseDsl, renderUseCaseDiagramSvg } from './useCaseRenderer';

export { DIAGRAM_THEME_OPTIONS, diagramBackground, normalizeDiagramTheme };
export type { DiagramTheme };

/**
 * Strip accidental Markdown code fences (e.g. ```mermaid, ```dot, ```plantuml, ```d2, ```svg)
 * copied from AI chats or docs, and normalize CRLF line endings cleanly.
 */
export function stripMermaidFences(raw: string): string {
  const normalized = raw.replace(/\r\n?/g, '\n');
  const trimmed = normalized.trim();
  const fenced = trimmed.match(/^`{3,}\s*(?:mermaid|mmd|usecase|uml|dot|graphviz|plantuml|puml|d2|svg|xml)?[ \t]*\n([\s\S]*?)\n[ \t]*`{3,}\s*$/i);
  return fenced ? fenced[1].trim() : trimmed;
}

/**
 * Detect the diagram type from ANY supported language:
 * Raw SVG, Graphviz DOT, PlantUML, D2, UML Use Case DSL, or all 19 Mermaid syntaxes.
 */
export function detectDiagramType(raw: string): PadCodeDiagramType | null {
  const cleaned = stripMermaidFences(raw);
  if (!cleaned) return null;
  if (isRawSvgCode(cleaned)) return 'svg';
  if (isPlantUmlCode(cleaned)) return 'plantuml';
  if (isGraphvizDotCode(cleaned)) return 'graphviz';
  if (isUseCaseDsl(cleaned)) return 'usecase';
  if (isD2Code(cleaned)) return 'd2';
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
    er: { useMaxWidth: false, nodeSpacing: 42, rankSpacing: 128 },
    class: { useMaxWidth: false, nodeSpacing: 76, rankSpacing: 48 },
    state: { useMaxWidth: false },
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
  const measured = Array.from(labels, text => ({ text, box: text.getBBox() }));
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

    // Round sharp rectangular nodes & differentiate decision diamonds cleanly
    svg.querySelectorAll<SVGRectElement>('.node rect.basic').forEach(rect => {
      if (!rect.getAttribute('rx') || rect.getAttribute('rx') === '0') {
        rect.setAttribute('rx', '8');
        rect.setAttribute('ry', '8');
      }
      rect.setAttribute('fill', fill);
      rect.setAttribute('stroke', strokes[0]);
      rect.setAttribute('stroke-width', '1.35');
    });
    svg.querySelectorAll<SVGPolygonElement>('.node polygon.label-container').forEach(poly => {
      poly.setAttribute('fill', surfaces[2]);
      poly.setAttribute('stroke', strokes[2]);
      poly.setAttribute('stroke-width', '1.4');
      poly.setAttribute('stroke-linejoin', 'round');
    });
    set('.node path.label-container', { fill: surfaces[1], stroke: strokes[1], 'stroke-width': '1.4' });
    set('.flowchart-link', { stroke: line, 'stroke-width': '1.6', 'stroke-linecap': 'round' });
    set('.edgeLabel text, .edgeLabel tspan', { stroke: 'none', 'font-size': '12.5px', 'font-weight': '600' });
    coverEdgeLabels(svg, background, border);
  } else if (type === 'stateDiagram' || type === 'state') {
    set('.statediagram-state rect.basic', { rx: '10', ry: '10', fill, stroke: strokes[0], 'stroke-width': '1.4' });
    set('.statediagram-cluster rect.outer', { rx: '12', ry: '12', fill: surfaces[0], 'fill-opacity': theme === 'dark' ? '0.32' : '0.45', stroke: strokes[0], 'stroke-opacity': '0.55', 'stroke-width': '1.35' });
    svg.querySelectorAll('.statediagram-cluster rect.inner').forEach(rect => {
      rect.setAttribute('rx', '10');
      rect.setAttribute('fill', background);
      rect.setAttribute('stroke', 'none');
      rect.setAttribute('x', String(Number(rect.getAttribute('x')) + 0.5));
      rect.setAttribute('width', String(Number(rect.getAttribute('width')) - 1));
    });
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
    svg.querySelectorAll<SVGGElement>('.node').forEach(node => {
      const box = node.querySelector<SVGGraphicsElement>('.basic.label-container, rect.outer, path.outer');
      const divider = node.querySelector<SVGPathElement>('.divider path');
      if (box) {
        if (box.localName === 'rect') {
          box.setAttribute('rx', '9');
          box.setAttribute('ry', '9');
        }
        box.setAttribute('fill', fill);
        box.setAttribute('stroke', strokes[0]);
        box.setAttribute('stroke-width', '1.35');
      }
      if (box && divider) {
        try {
          const bb = box.getBBox();
          const db = divider.getBBox();
          const headerH = db.y - bb.y;
          if (Number.isFinite(headerH) && headerH > 12 && headerH < 100) {
            const band = document.createElementNS(svg.namespaceURI, 'rect');
            band.setAttribute('x', String(bb.x + 0.8));
            band.setAttribute('y', String(bb.y + 0.8));
            band.setAttribute('width', String(Math.max(10, bb.width - 1.6)));
            band.setAttribute('height', String(headerH - 0.8));
            band.setAttribute('fill', surfaces[0]);
            band.setAttribute('stroke', 'none');
            box.after(band);
          }
        } catch {
          // Ignore unmeasurable nodes
        }
      }
    });
    set('.divider path', { stroke: grid, 'stroke-width': '1' });
    set('.relation', { stroke: line, 'stroke-width': '1.5' });
    set('.label-group text, .label-group tspan', { 'font-weight': '700' });
  } else if (type === 'er') {
    svg.querySelectorAll<SVGMarkerElement>('marker.er').forEach(marker => {
      const w = Number(marker.getAttribute('markerWidth')), h = Number(marker.getAttribute('markerHeight'));
      marker.setAttribute('markerUnits', 'userSpaceOnUse');
      marker.setAttribute('viewBox', `0 0 ${w} ${h}`);
      marker.setAttribute('markerWidth', String(w * .74));
      marker.setAttribute('markerHeight', String(h * .74));
      marker.setAttribute('stroke-width', '1.5');
    });
    set('.outer-path path[stroke="none"]', { fill: surfaces[0] });
    set('.row-rect-odd path[stroke="none"]', { fill });
    set('.row-rect-even path[stroke="none"]', { fill: subtle });
    set('.outer-path path[fill="none"], .relationshipLine', { stroke: strokes[0], ...weight });
    set('.row-rect-odd path[fill="none"], .row-rect-even path[fill="none"], .divider path[fill="none"]', { stroke: grid, 'stroke-width': '0.95' });
  } else if (type === 'architecture') {
    // Replace muddy brown square icons with crisp rounded semantic badges & soft group frames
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
    svg.querySelectorAll<SVGRectElement>('.node rect.basic').forEach((rect, i) => {
      rect.setAttribute('rx', '10');
      rect.setAttribute('ry', '10');
      rect.setAttribute('fill', i % 2 === 0 ? surfaces[0] : fill);
      rect.setAttribute('stroke', strokes[i % 2 === 0 ? 0 : 1]);
      rect.setAttribute('stroke-width', '1.35');
    });
    set('.relationshipLine', { stroke: line, 'stroke-width': '1.5' });
  } else if (type === 'block') {
    svg.querySelectorAll<SVGRectElement>('.node rect.basic').forEach((rect, i) => {
      rect.setAttribute('rx', '9');
      rect.setAttribute('ry', '9');
      const tier = Math.floor(i / 3) % surfaces.length;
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
      const { x, y, width, height } = rect.getBBox();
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
      const box = svg.getBBox();
      title.setAttribute('text-anchor', 'middle');
      title.setAttribute('x', String(box.x + box.width / 2));
      title.setAttribute('font-weight', '700');
      title.setAttribute('font-size', '16px');
      title.setAttribute('y', String(box.y - 24));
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
  const detected = detectDiagramType(cleanedCode);
  switch (detected) {
    case 'mindmap': return renderMindMapSvg(cleanedCode, theme);
    case 'journey': return renderJourneySvg(cleanedCode, theme);
    case 'xychart': return renderXyChartSvg(cleanedCode, theme);
    case 'pie': return renderPieSvg(cleanedCode, theme);
    case 'timeline': return renderTimelineSvg(cleanedCode, theme);
    case 'packet': return renderPacketSvg(cleanedCode, theme);
    case 'quadrant': return renderQuadrantSvg(cleanedCode, theme);
    default: return null;
  }
}

// Mermaid's configuration and diagram databases are global. Serialize initialization,
// rendering, and full root-space measurement cleanly across all mounted editors.
export function renderDiagram(code: string, rawTheme: DiagramTheme | 'default' | 'forest', active: () => boolean) {
  const theme = normalizeDiagramTheme(rawTheme);
  const cleanedCode = stripMermaidFences(code);
  const task = pending.then(async () => {
    if (!active() || !cleanedCode) return null;
    await document.fonts.ready;
    if (!active()) return null;
    const id = 'aexus-pad-mmd-' + ++sequence;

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

    // 4. Bespoke publication-grade native SVG engines (Use Case, Mind Map, Journey, XY, Donut, Timeline, Packet, Quadrant)
    const customSvg = tryCustomRenderer(effectiveCode, theme, id);
    if (customSvg) return active() ? customSvg : null;

    // 5. Mermaid core engine with publication-grade palette & SVG post-processing
    const renderSource = wrapLongFlowchartPaths(effectiveCode);
    const mermaid = (await import('mermaid')).default;
    if (!active()) return null;
    const host = document.createElement('div');
    host.style.cssText = 'position:fixed;left:-24000px;top:0;width:4096px;height:4096px;overflow:visible;opacity:0;pointer-events:none;z-index:-1';
    document.body.append(host);
    try {
      const config = configuration(theme, renderSource);
      mermaid.initialize(config);
      const { svg } = await mermaid.render(id, renderSource, host);
      return active() ? normalize(svg, host, config.themeVariables, theme) : null;
    } finally {
      host.remove();
      document.getElementById('d' + id)?.remove();
    }
  });
  pending = task.then(() => undefined, () => undefined);
  return task;
}
