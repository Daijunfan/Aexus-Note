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

const fontFamily = 'Arial, "PingFang SC", "Microsoft YaHei", sans-serif';
let sequence = 0;
let pending = Promise.resolve();

function swatches(theme: DiagramTheme) {
  return DIAGRAM_THEME_OPTIONS.find(option => option.id === theme)!.swatches;
}

export function diagramBackground(theme: DiagramTheme) {
  return swatches(theme)[0];
}

// Separate light/dark label surfaces from the higher-contrast series inks.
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
    startOnLoad: false, suppressErrorRendering: true, securityLevel: 'strict' as const,
    secure: ['secure', 'securityLevel', 'startOnLoad', 'maxTextSize', 'suppressErrorRendering', 'maxEdges', 'htmlLabels'],
    look: 'classic' as const, htmlLabels: false, fontFamily, theme: 'base' as const,
    themeCSS: '.commit-label-bkg { opacity: 1; }',
    themeVariables: {
      ...scales, darkMode: dark, background, fontFamily, textColor: ink, titleColor: ink,
      primaryColor: fill, primaryTextColor: ink, primaryBorderColor: border,
      secondaryColor: surfaces[0], secondaryTextColor: ink, tertiaryColor: background, tertiaryTextColor: ink,
      lineColor: connector, defaultLinkColor: connector, edgeLabelBackground: background,
      clusterBkg: background, clusterBorder: border, nodeTextColor: ink, labelTextColor: ink,
      actorBkg: fill, actorBorder: border, actorTextColor: ink, actorLineColor: line,
      signalColor: line, signalTextColor: ink, sequenceNumberColor: background,
      noteBkgColor: surfaces[0], noteBorderColor: border, noteTextColor: ink,
      sectionBkgColor: background, sectionBkgColor2: background, altSectionBkgColor: fill, gridColor: border,
      critBkgColor: surfaces[1], critBorderColor: series[1],
      taskBkgColor: fill, taskBorderColor: border, taskTextColor: ink, taskTextOutsideColor: ink,
      taskTextDarkColor: ink, taskTextLightColor: ink, doneTaskBkgColor: surfaces[0], doneTaskBorderColor: border,
      activeTaskBkgColor: surfaces[2], activeTaskBorderColor: series[2],
      pieTitleTextColor: ink, pieLegendTextColor: ink, pieSectionTextColor: ink, pieStrokeColor: line, pieOuterStrokeColor: line,
      quadrantPointFill: border, quadrant1Fill: fill, quadrant2Fill: surfaces[0], quadrant3Fill: fill, quadrant4Fill: surfaces[1],
      git0: series[0], git1: series[1], git2: series[2], git3: series[3],
      gitBranchLabel0: background, gitBranchLabel1: background, gitBranchLabel2: background, gitBranchLabel3: background,
      commitLabelColor: ink, commitLabelBackground: background, commitLabelFontSize: '12px',
      tagLabelColor: ink, tagLabelBackground: fill, tagLabelBorder: border, tagLabelFontSize: '12px',
      xyChart: {
        backgroundColor: background,
        plotColorPalette: [bars[theme], dark ? series[0] : line, ...series].join(','),
        xAxisLineColor: border, xAxisTickColor: border, yAxisLineColor: border, yAxisTickColor: border,
        titleColor: ink, xAxisLabelColor: ink, xAxisTitleColor: ink, yAxisLabelColor: ink, yAxisTitleColor: ink,
      },
    },
    sankey: { width: 760, height: 410, nodePadding: 28, nodeWidth: 15, showValues: false },
    quadrantChart: { chartWidth: 620, chartHeight: 530, pointTextPadding: 10, pointLabelFontSize: 13 },
    sequence: { diagramMarginX: 20, actorMargin: 42, width: 136, height: 46, messageMargin: 23, boxMargin: 16 },
    packet: { bitWidth: 22, paddingY: 16 },
    journey: {
      textPlacement: 'tspan', taskFontFamily: fontFamily, taskFontSize: 14, actorColours: series,
      width: 100, leftMargin: 90, taskMargin: 12, diagramMarginX: 18,
    },
    timeline: { textPlacement: 'tspan', leftMargin: 40 },
    c4: {
      diagramMarginX: 24, diagramMarginY: 18, c4ShapeMargin: 50, c4ShapePadding: 14, width: 190, height: 76, textPlacement: 'tspan',
      person_bg_color: surfaces[0], person_border_color: border,
      system_bg_color: fill, system_border_color: border,
      container_bg_color: fill, container_border_color: border,
      external_system_bg_color: surfaces[1], external_system_border_color: border,
    },
    er: { nodeSpacing: 34, rankSpacing: 156 },
    class: { nodeSpacing: 84, rankSpacing: 42 },
    flowchart: { padding: 16, subGraphTitleMargin: { top: 10, bottom: 14 } },
    gantt: { useWidth: 840, barHeight: 28, barGap: 11, fontSize: 13, leftPadding: 108, rightPadding: 112 },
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
    // Custom schemes can share the opaque origin "null" across different hosts.
    if (resolved.origin === 'null' && (resolved.protocol !== location.protocol || resolved.host !== location.host)) return '';
    return 'url(' + resolved.hash + ')';
  } catch {
    return '';
  }
}

function isBlack(value: string | null) {
  return /^(?:black|#000(?:000)?|rgb\(\s*0\s*,\s*0\s*,\s*0\s*\))$/i.test(value ?? '');
}

// A CSP-blocked stylesheet has no active sheet. Read only SVG presentation
// declarations from the generated rules; never install a replacement sheet.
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
  // Snapshot before writing: changing a parent can alter every child's
  // inherited paint. Do not copy visibility from the offscreen host.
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
      attrs.set('font-size', parseFloat(size) * 16 + 'px');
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
        fill: colors.textColor, 'font-family': fontFamily, 'font-size': '16px', 'font-weight': '400', 'text-anchor': 'start',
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
      // Some SVG engines leave inherited paint unresolved in the CSSOM.
      for (const key of ['fill', 'stroke']) {
        if (!el.getAttribute(key)) el.setAttribute(key, el.parentElement?.closest('[' + key + ']')?.getAttribute(key) || 'none');
      }
    }
  }
}

// Shield labels from connectors, Sankey ribbons or intersecting lifelines.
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
      // Mermaid interleaves relations and labels. Paint above later edges too.
      text.parentNode?.appendChild(text);
    } else if (type === 'sankey') {
      plate.setAttribute('rx', '3');
      plate.setAttribute('fill-opacity', '0.90');
    }
    text.before(plate);
  }
}

// Mermaid already measures these label backgrounds, but paints them at 50%.
// Clusters and edges live in sibling groups, so use their shared screen space.
function coverEdgeLabels(svg: SVGSVGElement, background: string) {
  const surfaces = Array.from(svg.querySelectorAll('.cluster > rect, .statediagram-cluster rect.inner'),
    el => ({ box: el.getBoundingClientRect(), fill: el.getAttribute('fill') }))
    .sort((a, b) => a.box.width * a.box.height - b.box.width * b.box.height);
  const labels = Array.from(svg.querySelectorAll('.edgeLabel rect.background'), rect => {
    const box = rect.getBoundingClientRect();
    const x = box.x + box.width / 2, y = box.y + box.height / 2;
    const surface = surfaces.find(({ box }) => x >= box.left && x <= box.right && y >= box.top && y <= box.bottom);
    return { rect, fill: surface?.fill };
  });
  for (const { rect, fill } of labels) {
    rect.setAttribute('fill', fill && fill !== 'none' ? fill : background);
    rect.setAttribute('opacity', '1');
    rect.setAttribute('fill-opacity', '1');
    rect.setAttribute('rx', '2');
  }
  svg.querySelectorAll('.edgeLabels').forEach(group => {
    const edges = group.parentElement?.querySelector(':scope > .edgePaths');
    if (edges && edges.nextElementSibling !== group) edges.after(group);
  });
}

// Mermaid 12 scales data points to the ticks but extends bars into the bottom
// label padding. Only correct vertical bars on a zero-based Y axis.
function alignChartBaseline(svg: SVGSVGElement) {
  const lastLabel = svg.querySelector('.left-axis .label text:last-child');
  const tick = svg.querySelector('.left-axis .ticks path:last-child');
  const horizontal = svg.querySelector<SVGPathElement>('.bottom-axis .axis-line path');
  const vertical = svg.querySelector<SVGPathElement>('.left-axis .axisl-line path');
  const bars = Array.from(svg.querySelectorAll('[class^="bar-plot-"] rect'));
  if (lastLabel?.textContent !== '0' || !tick || !horizontal || !vertical || !bars.length) return;
  // Read the serialized tick ordinate to avoid rounding it through a float32 bbox.
  const zero = Number(tick.getAttribute('d')?.match(/,([\d.-]+)/)?.[1]);
  const xAxis = horizontal.getBBox(), yAxis = vertical.getBBox();
  if (!Number.isFinite(zero) || zero >= xAxis.y) return;
  const heights = bars.map(bar => zero - Number(bar.getAttribute('y')));
  if (heights.some(height => height < 0)) return;
  bars.forEach((bar, i) => {
    // Derive both serialized values from one baseline to avoid rounding drift.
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

// Resolve named, HSL, RGB and hex paint with the browser's color parser. Each
// distinct paint is sampled once. The print ramp has strictly equal channels,
// unlike the subtly cool UI chips. Local gradients keep their IDs and geometry.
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
  // After conversion every opaque wedge has equal RGB channels, so R is luma.
  const wedges = svg.querySelectorAll('path.pieCircle');
  svg.querySelectorAll('text.slice').forEach((text, i) => {
    const fill = wedges[i]?.getAttribute('fill');
    if (fill && parseInt(fill.slice(1, 3), 16) < 135) text.setAttribute('fill', '#FFFFFF');
  });
}

// Some Mermaid renderers use fixed colors or CSS geometry outside themeVariables.
// Finish them in SVG coordinates so the editor and standalone exports agree.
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
      // Keep the outer frame's 1px stroke visible on both sides.
      rect.setAttribute('stroke', 'none');
      rect.setAttribute('x', String(Number(rect.getAttribute('x')) + .5));
      rect.setAttribute('width', String(Number(rect.getAttribute('width')) - 1));
    });
    coverEdgeLabels(svg, background);
  } else if (type === 'er') {
    // Mermaid's markers scale with line weight, crowding the first elbow
    // and the relation label. Size the glyphs independently in SVG units.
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
    // Mermaid offsets each line for start alignment. Anchor each at the
    // card center instead, preserving the layout engine's vertical offsets.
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
    // Use the same color for a node and both ends of its gradient links.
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
    // Paint text above the ribbons, with the backdrop measured at final weight.
    set('.links, .links .link, .links path', { 'stroke-opacity': theme === 'dark' ? '0.84' : '0.62' });
    const labels = svg.querySelector('.node-labels');
    if (labels) labels.parentNode?.appendChild(labels);
    addLabelBackdrops(svg, background, 'sankey');
  } else if (type === 'gantt') {
    set('.tick line', { stroke: line, 'stroke-dasharray': '3 4', 'stroke-width': '0.7', 'stroke-opacity': '0.45' });
    set('rect.task', weight);
    if (theme === 'paper') set('rect.task', { stroke: border });
    // Mermaid rotates the milestone using CSS, which the SVG export strips.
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
    // Anchor diagonal captions to the left of their branch instead of masking it.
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
    // Exclude the empty origin groups and old title from the content bounds.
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

// Measure the mounted, styled SVG at its intrinsic scale. The engine's viewBox can
// include intentional margins and negative origins that are absent from getBBox().
function normalize(markup: string, host: HTMLElement, colors: Colors, theme: DiagramTheme) {
  host.innerHTML = markup;
  const svg = host.querySelector('svg');
  if (!svg) throw new Error('Missing SVG');
  svg.style.removeProperty('max-width');
  recoverPaint(svg);
  // Correct presentation attributes emitted directly by individual renderers.
  const type = svg.getAttribute('aria-roledescription');
  if (type === 'journey') {
    svg.querySelectorAll<SVGTextElement>('text.journey-section, text.task').forEach(text => { text.style.fill = colors.textColor; });
  } else if (type === 'timeline') {
    // The first tspan already carries the baseline offset of its parent.
    svg.querySelectorAll('.timeline-node text[dy="1em"] > tspan:first-child[dy="1em"]').forEach(span => {
      span.parentElement?.removeAttribute('dy');
    });
  } else if (type === 'c4') {
    // Mermaid 12 adds half the label width to an already centered relation.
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
  // Keep relations visible without drawing through vertical service labels.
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
  const vb = svg.viewBox.baseVal;
  const box = svg.getBBox();
  const hasView = type !== 'c4' && vb.width > 0 && vb.height > 0;
  const padX = type === 'er' || type === 'requirement' ? 36 : 32;
  const padY = 26;
  const left = Math.floor(hasView ? Math.min(vb.x, box.x) : box.x) - padX;
  const top = Math.floor(hasView ? Math.min(vb.y, box.y) : box.y) - padY;
  const right = Math.ceil(Math.max(hasView ? vb.x + vb.width : -Infinity, box.x + box.width)) + padX;
  const bottom = Math.ceil(Math.max(hasView ? vb.y + vb.height : -Infinity, box.y + box.height)) + padY;
  const width = right - left, height = bottom - top;
  svg.setAttribute('data-diagram-theme', theme);
  svg.setAttribute('viewBox', [left, top, width, height].join(' '));
  svg.setAttribute('width', String(width));
  svg.setAttribute('height', String(height));
  // A real background keeps the exported file readable in external viewers.
  const background = document.createElementNS(svg.namespaceURI, 'rect');
  background.setAttribute('x', String(left));
  background.setAttribute('y', String(top));
  background.setAttribute('width', String(width));
  background.setAttribute('height', String(height));
  background.setAttribute('fill', colors.background);
  background.setAttribute('stroke', 'none');
  svg.prepend(background);
  return new XMLSerializer().serializeToString(svg);
}

// Mermaid's configuration and diagram databases are global. Keep initialization,
// rendering and measurement together even when multiple editors are mounted.
export function renderDiagram(code: string, rawTheme: DiagramTheme | 'default' | 'forest', active: () => boolean) {
  const theme = normalizeDiagramTheme(rawTheme);
  const task = pending.then(async () => {
    if (!active()) return null;
    const useCase = isUseCaseDsl(code);
    const mermaid = useCase ? null : (await import('mermaid')).default;
    await document.fonts.ready;
    if (!active()) return null;
    const host = document.createElement('div');
    host.style.cssText = 'position:fixed;left:-20000px;top:0;width:1200px;visibility:hidden;pointer-events:none';
    document.body.append(host);
    const id = 'aexus-pad-mmd-' + ++sequence;
    try {
      const config = configuration(theme, code);
      mermaid?.initialize(config);
      const svg = mermaid ? (await mermaid.render(id, code, host)).svg : renderUseCaseDiagramSvg(code, theme, id);
      return active() ? normalize(svg, host, config.themeVariables, theme) : null;
    } finally {
      host.remove();
      document.getElementById('d' + id)?.remove();
    }
  });
  pending = task.then(() => undefined, () => undefined);
  return task;
}
