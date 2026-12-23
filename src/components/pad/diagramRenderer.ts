import { isUseCaseDsl, renderUseCaseDiagramSvg } from './useCaseRenderer';

export type DiagramTheme = 'warm' | 'default' | 'neutral' | 'forest' | 'dark';
const fontFamily = 'Arial, "PingFang SC", "Microsoft YaHei", sans-serif';
let sequence = 0;
let pending = Promise.resolve();

function configuration(theme: DiagramTheme, code: string) {
  const dark = theme === 'dark';
  const warm = theme === 'warm';
  const ink = dark ? '#F5F5F4' : '#20242C';
  const line = dark ? '#D1D5DB' : '#475569';
  const background = dark ? '#191C22' : theme === 'warm' ? '#FAF8F4' : '#FFFFFF';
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
    htmlLabels: false, fontFamily,
    theme: theme === 'warm' ? 'base' as const : theme,
    // Keep branch lines from showing through rotated commit names.
    themeCSS: warm ? '.commit-label-bkg { opacity: 1; }' : '',
    themeVariables: {
      ...scales, darkMode: dark, background, fontFamily, textColor: ink, titleColor: ink,
      primaryColor: fill, primaryTextColor: ink, primaryBorderColor: border,
      secondaryColor: fill, secondaryTextColor: ink, tertiaryColor: background, tertiaryTextColor: ink,
      lineColor: line, defaultLinkColor: line, edgeLabelBackground: background,
      clusterBkg: background, clusterBorder: border, nodeTextColor: ink, labelTextColor: ink,
      actorBkg: fill, actorBorder: border, actorTextColor: ink, actorLineColor: line,
      signalColor: line, signalTextColor: ink, sequenceNumberColor: background,
      noteBkgColor: fill, noteBorderColor: border, noteTextColor: ink,
      sectionBkgColor: background, altSectionBkgColor: fill, gridColor: border,
      taskBkgColor: fill, taskBorderColor: border, taskTextColor: ink, taskTextOutsideColor: ink,
      taskTextDarkColor: ink, taskTextLightColor: ink, doneTaskBkgColor: fill,
      activeTaskBkgColor: theme === 'warm' ? '#F5E6B8' : palette[0],
      activeTaskBorderColor: theme === 'warm' ? '#B07D18' : border,
      pieTitleTextColor: ink, pieLegendTextColor: ink, quadrantPointFill: border,
      gitBranchLabel0: ink,
      ...(warm && {
        xyChart: {
          plotColorPalette: '#C88722,#7A3E0A,#2E6F4E,#3A5A8C,#B0533C,#595149',
          xAxisLineColor: '#C7BEB0', xAxisTickColor: '#C7BEB0',
          yAxisLineColor: '#C7BEB0', yAxisTickColor: '#C7BEB0',
        },
        git0: '#9A6700', git1: '#2E6F4E', git2: '#3A5A8C', git3: '#B0533C',
        gitBranchLabel0: '#FFFFFF', gitBranchLabel1: '#FFFFFF', gitBranchLabel2: '#FFFFFF', gitBranchLabel3: '#FFFFFF',
        tagLabelColor: '#412807', tagLabelBackground: '#F5E6C1', tagLabelBorder: '#9A6700', tagLabelFontSize: '12px',
        commitLabelColor: '#2E2721', commitLabelBackground: background, commitLabelFontSize: '12px',
      }),
    },
    quadrantChart: { pointTextPadding: 10, pointLabelFontSize: 13 },
    sequence: { diagramMarginX: 20, actorMargin: 30, width: 120, height: 52, messageMargin: 28 },
    packet: { bitWidth: 22 },
    journey: {
      textPlacement: 'tspan', taskFontFamily: fontFamily, taskFontSize: 14,
      width: 132, leftMargin: 112, taskMargin: 24, diagramMarginX: 24,
    },
    timeline: { textPlacement: 'tspan' },
    c4: {
      diagramMarginX: 24, diagramMarginY: 18, c4ShapeMargin: 36, c4ShapePadding: 14, width: 190, height: 76, textPlacement: 'tspan',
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

// Measure the mounted, styled SVG at its intrinsic scale. The engine's viewBox can
// include intentional margins and negative origins that are absent from getBBox().
function normalize(markup: string, host: HTMLElement, colors: ReturnType<typeof configuration>['themeVariables']) {
  host.innerHTML = markup;
  const svg = host.querySelector('svg');
  if (!svg) throw new Error('Missing SVG');
  svg.style.removeProperty('max-width');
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
  const vb = svg.viewBox.baseVal;
  const box = svg.getBBox();
  const hasView = vb.width > 0 && vb.height > 0;
  const left = Math.floor(Math.min(hasView ? vb.x : box.x, box.x - 12));
  const top = Math.floor(Math.min(hasView ? vb.y : box.y, box.y - 12));
  const width = Math.ceil(Math.max(hasView ? vb.x + vb.width : box.x, box.x + box.width + 12)) - left;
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
  background.setAttribute('style', 'fill:' + colors.background + ';stroke:none');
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
