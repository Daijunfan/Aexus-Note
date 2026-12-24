import { isUseCaseDsl, renderUseCaseDiagramSvg } from './useCaseRenderer';

export type DiagramTheme = 'warm' | 'default' | 'neutral' | 'forest' | 'dark';
const fontFamily = 'Arial, "PingFang SC", "Microsoft YaHei", sans-serif';
let sequence = 0;
let pending = Promise.resolve();

export function diagramBackground(theme: DiagramTheme) {
  return theme === 'dark' ? '#191C22' : theme === 'warm' ? '#FAF8F4' : '#FFFFFF';
}

function configuration(theme: DiagramTheme, code: string) {
  const dark = theme === 'dark';
  const warm = theme === 'warm';
  const ink = dark ? '#F5F5F4' : '#20242C';
  const flowchart = /^\s*(?:flowchart|graph)\s+/m.test(code);
  const line = dark ? (flowchart ? '#E4E9F0' : '#D1D5DB') : '#475569';
  const background = diagramBackground(theme);
  const fill = dark ? '#303946' : theme === 'forest' ? '#E5F5EB' : theme === 'warm' ? '#FFF9E7' : '#EFF4FA';
  const border = dark ? '#ACC9F4' : theme === 'warm' ? '#A56A0C' : '#52647C';
  const palette = dark
    ? ['#315074', '#20574E', '#624671', '#77482F', '#764055', '#44572F', '#455684', '#79561B', '#285C70', '#704043', '#474571', '#49575F']
    : ['#C1DCF8', '#AFE5D5', '#E6C9F1', '#FAD2AA', '#F8C9DD', '#D8EBB4', '#CBD4FF', '#FFE09F', '#B7E6F4', '#FFC7C4', '#DAD1F7', '#D4E1E6'];
  // Mermaid shares the scale slots between timelines, mind maps and other renderers.
  const timeline = warm && /^\s*timeline\s*$/m.test(code);
  const cards = ['#EADAC1', '#F1CE8C', '#CCD9BE', '#D8D1C9'];
  const rules = ['#95714C', '#A96B15', '#607850', '#74665B'];
  const scales: Record<string, string> = {};
  palette.forEach((color, i) => {
    scales['pie' + (i + 1)] = color;
    scales['cScale' + i] = timeline ? cards[i % cards.length] : color;
    if (timeline) scales['cScaleInv' + i] = rules[i % rules.length];
    scales['cScaleLabel' + i] = ink;
  });
  return {
    startOnLoad: false, suppressErrorRendering: true, securityLevel: 'strict' as const,
    secure: ['secure', 'securityLevel', 'startOnLoad', 'maxTextSize', 'suppressErrorRendering', 'maxEdges', 'htmlLabels'],
    look: 'classic' as const, htmlLabels: false, fontFamily,
    theme: theme === 'warm' ? 'base' as const : theme,
    // Keep branch lines from showing through rotated commit names.
    themeCSS: '.commit-label-bkg { opacity: 1; }',
    themeVariables: {
      ...scales, darkMode: dark, background, fontFamily, textColor: ink, titleColor: ink,
      primaryColor: fill, primaryTextColor: ink, primaryBorderColor: border,
      secondaryColor: fill, secondaryTextColor: ink, tertiaryColor: background, tertiaryTextColor: ink,
      lineColor: line, defaultLinkColor: line, edgeLabelBackground: background,
      clusterBkg: background, clusterBorder: border, nodeTextColor: ink, labelTextColor: ink,
      actorBkg: fill, actorBorder: border, actorTextColor: ink, actorLineColor: line,
      signalColor: line, signalTextColor: ink, sequenceNumberColor: background,
      noteBkgColor: fill, noteBorderColor: border, noteTextColor: ink,
      sectionBkgColor: background, sectionBkgColor2: background, altSectionBkgColor: fill, gridColor: border,
      critBkgColor: dark ? '#872D47' : '#FFD5D1', critBorderColor: dark ? '#FF9BAF' : '#A33535',
      taskBkgColor: fill, taskBorderColor: border, taskTextColor: ink, taskTextOutsideColor: ink,
      taskTextDarkColor: ink, taskTextLightColor: ink, doneTaskBkgColor: fill,
      activeTaskBkgColor: theme === 'warm' ? '#F5E6B8' : palette[0],
      activeTaskBorderColor: theme === 'warm' ? '#B07D18' : border,
      pieTitleTextColor: ink, pieLegendTextColor: ink, quadrantPointFill: border,
      git0: warm ? '#9A6700' : '#35588B', git1: '#2E6F4E', git2: warm ? '#3A5A8C' : '#754991', git3: '#A04B38',
      gitBranchLabel0: '#FFFFFF', gitBranchLabel1: '#FFFFFF', gitBranchLabel2: '#FFFFFF', gitBranchLabel3: '#FFFFFF',
      commitLabelColor: ink, commitLabelBackground: background, commitLabelFontSize: '12px',
      tagLabelColor: ink, tagLabelBackground: fill, tagLabelBorder: border, tagLabelFontSize: '12px',
      xyChart: {
        plotColorPalette: dark ? '#4378AD,#FFE39A,#82DEC5,#E69ACA'
          : theme === 'forest' ? '#74B79A,#263B22,#B36822,#6F4891'
          : theme === 'neutral' ? '#A0A6B0,#242832,#617588,#98674B'
          : '#75A7E0,#392E79,#23806D,#A34538',
      },
      ...(warm && {
        xyChart: {
          plotColorPalette: '#C88722,#7A3E0A,#2E6F4E,#3A5A8C,#B0533C,#595149',
          xAxisLineColor: '#C7BEB0', xAxisTickColor: '#C7BEB0',
          yAxisLineColor: '#C7BEB0', yAxisTickColor: '#C7BEB0',
        },
        tagLabelColor: '#412807', tagLabelBackground: '#F5E6C1', tagLabelBorder: '#9A6700',
      }),
    },
    sankey: { width: 760, height: 410, nodePadding: 28, nodeWidth: 15, showValues: false },
    quadrantChart: { chartWidth: 620, chartHeight: 530, pointTextPadding: 10, pointLabelFontSize: 13 },
    sequence: { diagramMarginX: 20, actorMargin: 30, width: 120, height: 52, messageMargin: 28 },
    packet: { bitWidth: 25 },
    journey: {
      textPlacement: 'tspan', taskFontFamily: fontFamily, taskFontSize: 14,
      width: 108, leftMargin: 104, taskMargin: 18, diagramMarginX: 24,
    },
    timeline: { textPlacement: 'tspan' },
    c4: {
      diagramMarginX: 24, diagramMarginY: 18, c4ShapeMargin: 50, c4ShapePadding: 14, width: 190, height: 76, textPlacement: 'tspan',
      ...(warm && {
        person_bg_color: '#2E2721', person_border_color: '#211B17',
        system_bg_color: '#8A5A10', system_border_color: '#704709',
        container_bg_color: '#595149', container_border_color: '#403931',
        external_system_bg_color: '#595149', external_system_border_color: '#403931',
      }),
    },
    flowchart: { padding: 16, subGraphTitleMargin: { top: 10, bottom: 14 } },
    gantt: { useWidth: 920, barHeight: 28, barGap: 10, fontSize: 13, leftPadding: 126, rightPadding: 100 },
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

// Mermaid centers guards and messages across several actors. Cover just the
// portion of a lifeline behind the label, including the spaces between words.
function clearSequenceLabels(svg: SVGSVGElement, background: string) {
  const lifelines = Array.from(svg.querySelectorAll('line.actor-line'), line => Number(line.getAttribute('x1')));
  const labels = svg.querySelectorAll<SVGTextElement>('text.loopText, text.sectionTitle, text.messageText');
  const measured = Array.from(labels, text => ({ text, box: text.getBBox() }));
  for (const { text, box } of measured) {
    if (!box.width || !lifelines.some(x => x >= box.x - 4 && x <= box.x + box.width + 4)) continue;
    const plate = document.createElementNS(svg.namespaceURI, 'rect');
    plate.setAttribute('x', String(box.x - 4));
    plate.setAttribute('y', String(box.y - 2));
    plate.setAttribute('width', String(box.width + 8));
    plate.setAttribute('height', String(box.height + 4));
    plate.setAttribute('fill', background);
    plate.setAttribute('stroke', 'none');
    text.before(plate);
  }
}

// Measure the mounted, styled SVG at its intrinsic scale. The engine's viewBox can
// include intentional margins and negative origins that are absent from getBBox().
function normalize(markup: string, host: HTMLElement, colors: Colors) {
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
    svg.querySelectorAll<SVGElement>('[style*="fill:#999999"]').forEach(el => el.style.setProperty('fill', '#596676', 'important'));
    svg.querySelectorAll('marker path:not([fill="none"])').forEach(el => el.setAttribute('fill', colors.lineColor));
    svg.querySelectorAll('[stroke="#444444"], marker [stroke="#000000"]').forEach(el => el.setAttribute('stroke', colors.lineColor));
  }
  svg.style.fontFamily = fontFamily;
  bakePresentation(svg, colors);
  if (type === 'xychart') {
    svg.querySelectorAll('[class^="line-plot-"] path').forEach(path => path.setAttribute('stroke-width', '3'));
  } else if (type === 'sequence') {
    clearSequenceLabels(svg, colors.background);
    svg.querySelectorAll('text.actor, text.actor tspan').forEach(el => {
      el.setAttribute('fill', colors.textColor);
      el.setAttribute('stroke', 'none');
    });
  }
  const sankey = type === 'sankey' || type === 'sankey-beta';
  const darkSankey = sankey && colors.darkMode;
  if (sankey) {
    // Multiply on an almost black backdrop erases the ribbons. Keep native
    // gradients and paint the labels last with a contrasting halo.
    svg.querySelectorAll('.links, .links .link, .links path').forEach(el => {
      el.setAttribute('stroke-opacity', colors.darkMode ? '0.84' : '0.62');
    });
    const labels = svg.querySelector('.node-labels');
    if (labels) labels.parentNode?.appendChild(labels);
    else if (colors.darkMode) {
      // Without a label group, put ribbons behind the text instead.
      const links = svg.querySelector(':scope > .links');
      if (links) svg.prepend(links);
    }
  }
  // Keep relations visible without drawing through vertical service labels.
  const halo = darkSankey || type === 'architecture' ? 'text, tspan'
    : sankey ? '.node-labels text, .node-labels tspan' : type === 'c4' ? 'text[dx], text[dx] tspan'
    : type === 'er' || type === 'requirement' ? '.edgeLabel text, .edgeLabel tspan' : '';
  if (halo) {
    svg.querySelectorAll<SVGElement>(halo).forEach(el => {
      if (darkSankey) el.style.removeProperty('fill');
      el.setAttribute('fill', darkSankey ? '#F5F3EE' : colors.textColor);
      el.setAttribute('stroke', colors.background);
      el.setAttribute('stroke-width', darkSankey ? '3' : '4');
      el.setAttribute('stroke-linejoin', 'round');
      el.setAttribute('paint-order', 'stroke');
    });
  }
  const vb = svg.viewBox.baseVal;
  const box = svg.getBBox();
  const hasView = vb.width > 0 && vb.height > 0;
  // Requirement stereotypes extend beyond the outermost routing points.
  const marginX = type === 'requirement' ? 32 : 12;
  const left = Math.floor(Math.min(hasView ? vb.x : box.x, box.x - marginX));
  const top = Math.floor(Math.min(hasView ? vb.y : box.y, box.y - 12));
  const width = Math.ceil(Math.max(hasView ? vb.x + vb.width : box.x, box.x + box.width + marginX)) - left;
  const height = Math.ceil(Math.max(hasView ? vb.y + vb.height : box.y, box.y + box.height + 12)) - top;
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
export function renderDiagram(code: string, theme: DiagramTheme, active: () => boolean) {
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
      return active() ? normalize(svg, host, config.themeVariables) : null;
    } finally {
      host.remove();
      document.getElementById('d' + id)?.remove();
    }
  });
  pending = task.then(() => undefined, () => undefined);
  return task;
}
