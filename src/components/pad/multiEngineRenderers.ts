/**
 * Offline Multi-Engine Diagram Renderers & Transpilers:
 * - Graphviz DOT (genuine offline WASM via lazy-loaded `@viz-js/viz`)
 * - PlantUML (100% offline transpiler supporting @startmindmap, @startwbs, Use Case, Sequence, Class, State, Component/Activity)
 * - D2 (100% offline declarative architecture transpiler supporting containers, shapes & arrows)
 * - Raw SVG (DOMPurify-sanitized vector rendering with explicit bounds & clean theme framing)
 */
import DOMPurify from 'dompurify';
import katex from 'katex';
import {
  DIAGRAM_FONT_FAMILY,
  DIAGRAM_MONO_FAMILY,
  DIAGRAM_PALETTES,
  escapeSvgText,
  measureTextWidth,
  wrapTextLines,
  type DiagramTheme,
} from './diagramThemes';

/* ============================================================================
 * 1. DETECTION HELPERS
 * ========================================================================== */

export function isRawSvgCode(code: string): boolean {
  const s = code.trim();
  return /^(?:<\?xml[\s\S]*?\?>\s*)?(?:<!--[\s\S]*?-->\s*)*<svg\b[\s\S]*<\/svg>\s*$/i.test(s);
}

export function isGraphvizDotCode(code: string): boolean {
  const cleaned = code
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .split('\n')
    .map(l => l.trim())
    .find(l => l && !l.startsWith('//') && !l.startsWith('#'));
  if (!cleaned) return false;
  // Never hijack Mermaid flowcharts (`graph TD`, `graph LR`, etc.) that contain diamond `{}` nodes.
  if (/^graph\s+(?:TB|TD|BT|RL|LR)\b/i.test(cleaned)) return false;
  return /^(?:strict\s+)?(?:di)?graph(?:\s+(?:"[^"]*"|[A-Za-z0-9_.-]+))?\s*\{/i.test(cleaned)
    && code.includes('}');
}

export function isPlantUmlCode(code: string): boolean {
  const s = code.trim();
  if (/^@start(?:uml|mindmap|wbs)\b/im.test(s)) return true;
  if (/^\s*skinparam\b/im.test(s)) return true;
  // PlantUML Use Case syntax without @startuml
  if (/^\s*usecase\s+"[^"]+"\s+as\s+\w+/im.test(s) && /^\s*actor\s+/im.test(s)) return true;
  return false;
}

export function isDfdCode(code: string): boolean {
  const firstMeaningful = code
    .split('\n')
    .map(l => l.trim())
    .find(l => l.length > 0 && !l.startsWith('%%') && !l.startsWith('//'));
  return Boolean(firstMeaningful && /^(?:dfd|dfdDiagram|dataflow(?:Diagram)?)\b/i.test(firstMeaningful));
}

export function isMarkdownCode(code: string): boolean {
  const trimmed = code.trim();
  if (!trimmed) return false;
  const lines = trimmed.split('\n');
  const first = lines.find(l => l.trim().length > 0)?.trim() ?? '';
  // Reject known diagram headers explicitly
  if (/^(?:flowchart|graph|sequenceDiagram|architecture(?:-beta)?|classDiagram|erDiagram|stateDiagram|C4|requirementDiagram|gitGraph|gantt|timeline|packet|mindmap|block|journey|quadrantChart|xychart|sankey|pie|usecaseDiagram|dfd|dfdDiagram|dataflow|@start|(?:strict\s+)?(?:di)?graph\b|<svg)/i.test(first)) {
    return false;
  }
  const hasHeading = /^#{1,6}\s+\S/m.test(trimmed);
  const hasGfmTable = /^\s*\|.+\|\s*\n\s*\|[\s:|-]+\|/m.test(trimmed);
  const hasBlockMath = /\$\$[\s\S]+?\$\$/.test(trimmed);
  const hasCodeFence = /^`{3,}[a-z0-9_-]*\s*\n[\s\S]*?^`{3,}\s*$/m.test(trimmed);
  const hasMarkdownList = /^\s*(?:[-*+]\s+(?:\[[ xX]\]\s+)?|\d+\.\s+)\S/m.test(trimmed);
  const hasBlockquote = /^\s*>\s+\S/m.test(trimmed);
  const hasInlineFormat = /\*\*[^*\n]+\*\*|`[^`\n]+`|\$[^$\n]+\$/.test(trimmed);
  if (hasHeading) return true;
  if (hasGfmTable || hasBlockMath || hasCodeFence) return true;
  if ((hasMarkdownList || hasBlockquote) && (hasInlineFormat || lines.length >= 2)) return true;
  return false;
}

export function isD2Code(code: string): boolean {
  const rawTrimmed = code.trim();
  // Never steal Markdown documents that happen to contain "->" inside prose or code blocks
  if (/^#{1,6}\s+\S/.test(rawTrimmed) && (/\$\$|^\s*\|.+\|\s*$|^`{3,}|\*\*[^*]+\*\*/m.test(rawTrimmed))) {
    return false;
  }
  const lines = code
    .split('\n')
    .map(l => l.trim())
    .filter(l => l && !l.startsWith('#'));
  if (!lines.length) return false;
  // Reject Mermaid / DOT / PlantUML / SVG / UseCase / DFD keywords explicitly
  const first = lines[0];
  if (/^(?:flowchart|graph|sequenceDiagram|architecture|classDiagram|erDiagram|stateDiagram|C4|requirementDiagram|gitGraph|gantt|timeline|packet|mindmap|block|journey|quadrantChart|xychart|sankey|pie|usecaseDiagram|dfd|dfdDiagram|dataflow|@start|strict\s+digraph|digraph|<svg)/i.test(first)) {
    return false;
  }
  const hasD2Direction = lines.some(l => /^direction\s*:\s*(?:right|left|up|down)\b/i.test(l));
  const hasD2Shape = lines.some(l => /\.shape\s*:\s*(?:rectangle|square|page|parallelogram|document|cylinder|queue|package|step|callout|stored_data|person|diamond|oval|circle|hexagon|cloud|class|sql_table)\b/i.test(l));
  const hasD2Arrow = lines.some(l => /^[^:\n]+?\s*(?:->|<-|<->)\s*[^:\n]+/.test(l));
  const hasD2Container = lines.some(l => /^[A-Za-z0-9_.-]+(?:\s*:\s*[^\{]+)?\s*\{\s*$/.test(l));
  return (hasD2Direction || hasD2Shape || hasD2Container) && (hasD2Arrow || hasD2Shape)
    || (hasD2Arrow && !code.includes('-->') && !code.includes('->>'));
}

/* ============================================================================
 * 2. GRAPHVIZ DOT (OFFLINE WASM @viz-js/viz)
 * ========================================================================== */

type VizEngine = 'dot' | 'neato' | 'fdp' | 'circo' | 'twopi' | 'osage' | 'patchwork';
let vizInstancePromise: Promise<import('@viz-js/viz').Viz> | null = null;
let multiEngineIdSeq = 0;

async function getViz() {
  if (!vizInstancePromise) {
    vizInstancePromise = import('@viz-js/viz')
      .then(m => m.instance())
      .catch(err => {
        vizInstancePromise = null;
        throw err;
      });
  }
  return vizInstancePromise;
}

function detectDotLayoutEngine(source: string): VizEngine {
  const m = source.match(/^\s*(?:\/\/|#)\s*engine\s*:\s*(dot|neato|fdp|circo|twopi|osage|patchwork)\b/im);
  return (m?.[1]?.toLowerCase() as VizEngine | undefined) ?? 'dot';
}

export async function renderGraphvizDotSvg(source: string, theme: DiagramTheme): Promise<string> {
  const viz = await getViz();
  const p = DIAGRAM_PALETTES[theme];
  const engine = detectDotLayoutEngine(source);

  const svgEl = viz.renderSVGElement(source, {
    engine,
    graphAttributes: {
      bgcolor: 'transparent',
      fontname: 'Helvetica Neue, PingFang SC, Arial, sans-serif',
      fontcolor: p.ink,
      fontsize: '14',
      pad: '0.32',
      nodesep: '0.48',
      ranksep: '0.62',
      splines: 'spline',
    },
    nodeAttributes: {
      shape: 'box',
      style: 'rounded,filled',
      fontname: 'Helvetica Neue, PingFang SC, Arial, sans-serif',
      fontsize: '13',
      fontcolor: p.ink,
      fillcolor: p.surfaces[0],
      color: p.strokes[0],
      penwidth: '1.35',
      margin: '0.22,0.12',
    },
    edgeAttributes: {
      fontname: 'Helvetica Neue, PingFang SC, Arial, sans-serif',
      fontsize: '11.5',
      fontcolor: p.muted,
      color: p.line,
      penwidth: '1.4',
      arrowsize: '0.8',
    },
  });

  // Remove Graphviz's default white canvas polygon on `.graph > polygon` so our themed paper rect owns the canvas.
  const graphGroup = svgEl.querySelector('g.graph');
  const firstPoly = graphGroup?.querySelector(':scope > polygon');
  if (firstPoly) firstPoly.remove();

  // Harmonize clusters (`g.cluster > polygon`) with subtle semantic tints & crisp rounded corners
  svgEl.querySelectorAll('g.cluster').forEach((cluster, idx) => {
    const poly = cluster.querySelector<SVGPolygonElement>(':scope > polygon');
    if (!poly) return;
    const fill = poly.getAttribute('fill');
    const pts = (poly.getAttribute('points') ?? '').trim().split(/\s+/).map(pair => pair.split(',').map(Number));
    const xs = pts.map(pt => pt[0]).filter(Number.isFinite);
    const ys = pts.map(pt => pt[1]).filter(Number.isFinite);
    const isCustomFill = Boolean(fill && fill !== 'none' && fill !== 'transparent');
    if (xs.length >= 4 && ys.length >= 4) {
      const minX = Math.min(...xs);
      const maxX = Math.max(...xs);
      const minY = Math.min(...ys);
      const maxY = Math.max(...ys);
      const rect = document.createElementNS('http://www.w3.org/2000/svg', 'rect');
      rect.setAttribute('x', String(minX));
      rect.setAttribute('y', String(minY));
      rect.setAttribute('width', String(maxX - minX));
      rect.setAttribute('height', String(maxY - minY));
      rect.setAttribute('rx', '12');
      rect.setAttribute('ry', '12');
      rect.setAttribute('fill', isCustomFill ? fill! : p.surfaces[idx % p.surfaces.length]);
      rect.setAttribute('fill-opacity', isCustomFill ? '0.85' : (p.dark ? '0.24' : '0.42'));
      rect.setAttribute('stroke', p.strokes[idx % p.strokes.length]);
      rect.setAttribute('stroke-opacity', '0.55');
      rect.setAttribute('stroke-width', '1.35');
      poly.replaceWith(rect);
    } else if (!isCustomFill) {
      poly.setAttribute('fill', p.surfaces[idx % p.surfaces.length]);
      poly.setAttribute('fill-opacity', p.dark ? '0.24' : '0.42');
      poly.setAttribute('stroke', p.strokes[idx % p.strokes.length]);
      poly.setAttribute('stroke-opacity', '0.55');
      poly.setAttribute('stroke-width', '1.3');
    }
    cluster.querySelectorAll(':scope > text').forEach(t => {
      t.setAttribute('font-weight', '700');
      t.setAttribute('fill', p.ink);
    });
  });

  // Ensure crisp theme-aware readability in dark / paper modes
  if (theme === 'dark') {
    svgEl.querySelectorAll('text').forEach(el => {
      const f = el.getAttribute('fill');
      if (!f || f === '#000000' || f === 'black') el.setAttribute('fill', p.ink);
    });
  } else if (theme === 'paper') {
    svgEl.querySelectorAll('path, polygon, ellipse, rect').forEach(el => {
      const stroke = el.getAttribute('stroke');
      if (stroke && stroke !== 'none') el.setAttribute('stroke', '#171717');
      const fill = el.getAttribute('fill');
      if (fill && fill !== 'none' && fill !== 'transparent' && !/^#(?:fff|ffffff|f[0-9a-f]{5}|e[0-9a-f]{5})$/i.test(fill)) {
        el.setAttribute('fill', '#F4F4F5');
      }
    });
    svgEl.querySelectorAll('text').forEach(el => el.setAttribute('fill', '#111111'));
  }

  const vb = svgEl.getAttribute('viewBox') ?? '0 0 800 600';
  const parts = vb.trim().split(/[\s,]+/).map(Number);
  const [vx, vy, vw, vh] = parts.length === 4 && parts.every(Number.isFinite) ? parts : [0, 0, 800, 600];
  const pad = 22;
  const nx = Math.floor(vx - pad);
  const ny = Math.floor(vy - pad);
  const nw = Math.ceil(vw + pad * 2);
  const nh = Math.ceil(vh + pad * 2);

  svgEl.setAttribute('xmlns', 'http://www.w3.org/2000/svg');
  svgEl.setAttribute('data-diagram-theme', theme);
  svgEl.setAttribute('viewBox', `${nx} ${ny} ${nw} ${nh}`);
  svgEl.setAttribute('width', String(nw));
  svgEl.setAttribute('height', String(nh));
  svgEl.setAttribute('preserveAspectRatio', 'xMidYMid meet');
  svgEl.setAttribute('font-family', DIAGRAM_FONT_FAMILY);

  const bg = document.createElementNS('http://www.w3.org/2000/svg', 'rect');
  bg.setAttribute('data-diagram-bg', 'true');
  bg.setAttribute('x', String(nx));
  bg.setAttribute('y', String(ny));
  bg.setAttribute('width', String(nw));
  bg.setAttribute('height', String(nh));
  bg.setAttribute('fill', p.bg);
  bg.setAttribute('stroke', 'none');
  svgEl.prepend(bg);

  return sanitizeDiagramSvg(new XMLSerializer().serializeToString(svgEl));
}

/* ============================================================================
 * 3. UNIFIED STRICT SVG SANITIZER & RAW SVG FRAMER
 * ========================================================================== */

const SVG_FORBID_TAGS = [
  'script',
  'foreignObject',
  'animate',
  'animateMotion',
  'animateTransform',
  'set',
  'a',
  'style',
  'iframe',
  'object',
  'embed',
];

const SVG_FORBID_ATTR = [
  'onload',
  'onerror',
  'onclick',
  'onmouseover',
  'onmouseout',
  'onmouseenter',
  'onmouseleave',
  'onfocus',
  'onblur',
  'onanimationstart',
  'onanimationend',
  'onbegin',
  'onend',
  'onrepeat',
];

const EXTERNAL_URL_RE = /url\(\s*['"]?(?!#)[^)'"]+['"]?\s*\)/gi;

/**
 * Strict XSS sanitizer for Graphviz DOT and arbitrary user Raw SVG.
 * Strips script/foreignObject/animate* /a/style tags, event handlers, external
 * href/xlink:href references, and external url(...) references inside style/attributes.
 */
export function sanitizeDiagramSvg(svgMarkup: string): string {
  let cleaned = svgMarkup.trim().replace(/^<\?xml[\s\S]*?\?>\s*/i, '');
  if (/\bxlink:/i.test(cleaned) && !/\bxmlns:xlink\s*=/i.test(cleaned)) {
    cleaned = cleaned.replace(/<svg\b/i, '<svg xmlns:xlink="http://www.w3.org/1999/xlink"');
  }
  const fragment = DOMPurify.sanitize(cleaned, {
    USE_PROFILES: { svg: true, svgFilters: true },
    ADD_TAGS: ['use'],
    FORBID_TAGS: SVG_FORBID_TAGS,
    FORBID_ATTR: SVG_FORBID_ATTR,
    RETURN_DOM_FRAGMENT: true,
  });
  const svg = fragment?.querySelector('svg');
  if (!svg) {
    throw new Error('Invalid SVG markup');
  }
  const elements = [svg, ...Array.from(svg.querySelectorAll('*'))];
  for (const el of elements) {
    for (const attr of Array.from(el.attributes)) {
      const name = attr.name.toLowerCase();
      if (name.startsWith('on')) {
        el.removeAttribute(attr.name);
        continue;
      }
      if (name === 'href' || name === 'xlink:href') {
        const val = attr.value.trim();
        if (!val.startsWith('#')) {
          el.removeAttribute(attr.name);
        }
        continue;
      }
      if (EXTERNAL_URL_RE.test(attr.value)) {
        EXTERNAL_URL_RE.lastIndex = 0;
        const stripped = attr.value.replace(EXTERNAL_URL_RE, 'none').trim();
        if (name === 'style') {
          const safeDecls = stripped
            .split(';')
            .map(d => d.trim())
            .filter(d => d && !/:\s*none\s*$/i.test(d));
          if (safeDecls.length) el.setAttribute('style', safeDecls.join('; '));
          else el.removeAttribute('style');
        } else if (stripped && stripped !== 'none') {
          el.setAttribute(attr.name, stripped);
        } else {
          el.removeAttribute(attr.name);
        }
      }
    }
  }
  return new XMLSerializer().serializeToString(svg);
}

function parseSvgNumericAttr(raw: string | null): number {
  if (!raw) return NaN;
  const trimmed = raw.trim();
  if (trimmed.endsWith('%')) return NaN;
  const match = trimmed.match(/^([\d.]+(?:e[+-]?\d+)?)(?:px)?$/i);
  if (!match) return NaN;
  const n = Number(match[1]);
  return Number.isFinite(n) && n > 0 ? n : NaN;
}

export function renderRawSvg(source: string, theme: DiagramTheme): string {
  const sanitized = sanitizeDiagramSvg(source);
  const doc = new DOMParser().parseFromString(sanitized, 'image/svg+xml');
  const svg = doc.querySelector('svg');
  if (!svg || doc.querySelector('parsererror')) {
    throw new Error('Invalid SVG markup');
  }
  let w = NaN;
  let h = NaN;
  const vb = svg.getAttribute('viewBox');
  if (vb) {
    const nums = vb.trim().split(/[\s,]+/).map(Number).filter(Number.isFinite);
    if (nums.length === 4 && nums[2] > 0 && nums[3] > 0) {
      w = nums[2];
      h = nums[3];
    }
  }
  if (!Number.isFinite(w) || w <= 0) w = parseSvgNumericAttr(svg.getAttribute('width'));
  if (!Number.isFinite(h) || h <= 0) h = parseSvgNumericAttr(svg.getAttribute('height'));
  if (!Number.isFinite(w) || w <= 0) w = 800;
  if (!Number.isFinite(h) || h <= 0) h = 560;
  if (!vb) svg.setAttribute('viewBox', `0 0 ${w} ${h}`);
  svg.style.removeProperty('width');
  svg.style.removeProperty('height');
  if (!svg.getAttribute('style')?.trim()) svg.removeAttribute('style');
  svg.setAttribute('width', String(w));
  svg.setAttribute('height', String(h));
  svg.setAttribute('data-diagram-theme', theme);
  svg.setAttribute('preserveAspectRatio', 'xMidYMid meet');
  return new XMLSerializer().serializeToString(svg);
}

/* ============================================================================
 * 4. PLANTUML 100% OFFLINE TRANSPILER
 * Supports: @startmindmap, @startwbs, Use Case, Sequence, Class, State, Component/Flow
 * ========================================================================== */

export function transpilePlantUml(source: string): string {
  const raw = source.replace(/\r\n?/g, '\n').trim();
  const isMindmap = /^@start(?:mindmap|wbs)\b/im.test(raw);
  const bodyLines = raw
    .split('\n')
    .map(l => l.trim())
    .filter(l => l
      && !l.startsWith("'")
      && !/^@start\w*/i.test(l)
      && !/^@end\w*/i.test(l)
      && !/^skinparam\b/i.test(l)
      && !/^!(?:include|theme|pragma)\b/i.test(l)
      && !/^hide\s+/i.test(l)
      && !/^left\s+to\s+right\s+direction/i.test(l)
      && !/^top\s+to\s+bottom\s+direction/i.test(l));

  // A. PlantUML Mindmap / WBS (* / ** / *** or + / -) -> standard Mermaid mindmap
  if (isMindmap || bodyLines.every(l => /^[*+-]+\s+/.test(l))) {
    const out = ['mindmap'];
    for (const l of bodyLines) {
      const m = l.match(/^([*+-]+)(?:_)?\s+(.+)$/);
      if (!m) continue;
      const depth = m[1].length;
      const label = m[2].trim();
      const indent = '  '.repeat(depth);
      out.push(depth === 1 ? `${indent}root((${label}))` : `${indent}${label}`);
    }
    return out.join('\n');
  }

  const joined = bodyLines.join('\n');

  // B. PlantUML Use Case -> our bespoke UML Use Case DSL
  if (/\busecase\b/i.test(joined) || (/:\w+:/m.test(joined) && /\([^)]+\)/.test(joined))) {
    const out = ['usecaseDiagram'];
    let sysTitle = 'System';
    let inRect = false;
    let actorIdx = 0;
    const declaredActors = new Set<string>();
    const declaredCases = new Set<string>();

    for (const l of bodyLines) {
      const titleM = l.match(/^title\s+(.+)$/i);
      if (titleM) { sysTitle = titleM[1].replace(/^"|"$/g, '').trim(); continue; }
      const rectM = l.match(/^(?:rectangle|package|system)\s+"?([^"{]+)"?\s*\{/i);
      if (rectM) { sysTitle = rectM[1].trim(); inRect = true; continue; }
      if (l === '}') { inRect = false; continue; }

      const actorM = l.match(/^actor\s+"([^"]+)"\s+as\s+(\w+)/i)
        || l.match(/^actor\s+(\w+)\s+as\s+"([^"]+)"/i)
        || l.match(/^actor\s+:([^:]+):\s+as\s+(\w+)/i)
        || l.match(/^actor\s+(\w+)$/i);
      if (actorM) {
        const isFirstLabel = l.includes('"') ? l.indexOf('"') < l.indexOf(' as ') : l.includes(':');
        const id = actorM[2] ? (isFirstLabel ? actorM[2] : actorM[1]) : actorM[1];
        const label = actorM[2] ? (isFirstLabel ? actorM[1] : actorM[2]) : actorM[1];
        const side = actorIdx++ % 2 === 0 ? 'left' : 'right';
        if (!declaredActors.has(id)) {
          declaredActors.add(id);
          out.push(`  actor ${id} "${label}" ${side}`);
        }
        continue;
      }

      const ucM = l.match(/^usecase\s+"([^"]+)"\s+as\s+(\w+)/i)
        || l.match(/^usecase\s+\(([^)]+)\)\s+as\s+(\w+)/i)
        || l.match(/^\(([^)]+)\)\s+as\s+(\w+)/i);
      if (ucM) {
        const label = ucM[1].trim();
        const id = ucM[2].trim();
        if (!declaredCases.has(id)) {
          declaredCases.add(id);
          out.push(`  usecase ${id} "${label}"`);
        }
        continue;
      }

      const relM = l.match(/^(\w+)\s*(-->|->|--|\.\.>|\.>)\s*(\w+)(?:\s*:\s*(.+))?$/);
      if (relM) {
        const [, from, op, to, rawLabel] = relM;
        const normOp = op.includes('.') ? '..>' : op.includes('>') ? '-->' : '--';
        const lbl = rawLabel ? ` : ${rawLabel.trim()}` : '';
        out.push(`  ${from} ${normOp} ${to}${lbl}`);
        continue;
      }
      void inRect;
    }
    out.splice(1, 0, `  system "${sysTitle}"`);
    return out.join('\n');
  }

  // C. PlantUML Sequence -> Mermaid sequenceDiagram
  // Never steal Component/Deployment/State diagrams that use `package`/`component`/`[Comp]` or `[*] -->`!
  const isComponentLike = /^\s*(?:package|component|node|cloud|folder|frame)\s+/im.test(joined)
    || /^\s*\[[^\]]+\]\s*(?:-->|->|\.\.>|--)/im.test(joined);
  const isStateLike = /\[\*\]\s*-->/.test(joined) || /^\s*state\s+/im.test(joined);
  if (!isComponentLike && !isStateLike && (
    /^\s*(?:participant|actor|boundary|control|entity|database|queue|autonumber)\b/im.test(joined)
    || /^\s*\w+\s*(?:-->|->|->>|-->>)\s*\w+\s*:/im.test(joined)
  )) {
    const out = ['sequenceDiagram'];
    for (const l of bodyLines) {
      if (/^title\s+/i.test(l)) continue;
      if (/^autonumber\b/i.test(l)) { out.push('  autonumber'); continue; }
      const partM = l.match(/^(?:participant|boundary|control|entity|database|queue|collections)\s+"([^"]+)"\s+as\s+(\w+)/i);
      if (partM) { out.push(`  participant ${partM[2]} as ${partM[1]}`); continue; }
      const partM2 = l.match(/^(?:participant|boundary|control|entity|database|queue)\s+(\w+)(?:\s+as\s+"?([^"]+)"?)?/i);
      if (partM2) { out.push(partM2[2] ? `  participant ${partM2[1]} as ${partM2[2]}` : `  participant ${partM2[1]}`); continue; }
      const actM = l.match(/^actor\s+"([^"]+)"\s+as\s+(\w+)/i);
      if (actM) { out.push(`  actor ${actM[2]} as ${actM[1]}`); continue; }
      const actM2 = l.match(/^actor\s+(\w+)(?:\s+as\s+"?([^"]+)"?)?/i);
      if (actM2) { out.push(actM2[2] ? `  actor ${actM2[1]} as ${actM2[2]}` : `  actor ${actM2[1]}`); continue; }
      if (/^(?:alt|else|opt|loop|par|and|critical|break|end)\b/i.test(l)) {
        out.push(`  ${l}`);
        continue;
      }
      const noteM = l.match(/^note\s+(left|right|over)\s+([^:]+):\s*(.+)$/i);
      if (noteM) {
        const pos = noteM[1].toLowerCase() === 'over' ? 'over' : `${noteM[1].toLowerCase()} of`;
        out.push(`  Note ${pos} ${noteM[2].trim()}: ${noteM[3].trim()}`);
        continue;
      }
      const msgM = l.match(/^(\w+)\s*(-->>|->>|-->|->)\s*(\w+)\s*:\s*(.*)$/);
      if (msgM) {
        const arrow = msgM[2].startsWith('--') ? '-->>' : '->>';
        out.push(`  ${msgM[1]}${arrow}${msgM[3]}: ${msgM[4].trim()}`);
      }
    }
    return out.join('\n');
  }

  // D. PlantUML Class -> Mermaid classDiagram
  if (/^\s*(?:abstract\s+)?(?:class|interface|enum)\s+\w+/im.test(joined)) {
    const out = ['classDiagram'];
    for (const l of bodyLines) {
      if (/^title\s+/i.test(l)) continue;
      if (/^abstract\s+class\s+(\w+)/i.test(l)) {
        const name = l.match(/^abstract\s+class\s+(\w+)/i)![1];
        out.push(`  class ${name} {`);
        out.push(`    <<abstract>>`);
        if (!l.includes('{')) out.push('  }');
        continue;
      }
      if (/^interface\s+(\w+)/i.test(l)) {
        const name = l.match(/^interface\s+(\w+)/i)![1];
        out.push(`  class ${name} {`);
        out.push(`    <<interface>>`);
        if (!l.includes('{')) out.push('  }');
        continue;
      }
      if (/^enum\s+(\w+)/i.test(l)) {
        const name = l.match(/^enum\s+(\w+)/i)![1];
        out.push(`  class ${name} {`);
        out.push(`    <<enumeration>>`);
        if (!l.includes('{')) out.push('  }');
        continue;
      }
      out.push(`  ${l}`);
    }
    return out.join('\n');
  }

  // E. PlantUML State -> Mermaid stateDiagram-v2
  if (isStateLike) {
    const out = ['stateDiagram-v2'];
    for (const l of bodyLines) {
      if (/^title\s+/i.test(l)) continue;
      // Only upgrade standalone `->` without mangling existing `-->` into `- -->`
      out.push(`  ${l.replace(/([^-])\s*->\s*/g, '$1 --> ')}`);
    }
    return out.join('\n');
  }

  // F. PlantUML Component / Deployment / General Graph -> Mermaid flowchart LR
  const dir = /left\s+to\s+right/i.test(raw) ? 'LR' : 'TB';
  const out = [`flowchart ${dir}`];
  const aliasMap = new Map<string, string>();
  const normId = (s: string) => {
    const clean = s.replace(/^["[\](]+|["[\])]+$/g, '').trim();
    if (aliasMap.has(clean)) return aliasMap.get(clean)!;
    const id = clean.replace(/[^A-Za-z0-9_]/g, '_') || 'node';
    aliasMap.set(clean, id);
    return id;
  };
  let subDepth = 0;

  for (const l of bodyLines) {
    if (/^title\s+/i.test(l)) continue;
    const pkgM = l.match(/^(?:package|node|cloud|frame|folder|rectangle)\s+"?([^"{]+)"?(?:\s+as\s+(\w+))?\s*\{$/i);
    if (pkgM) {
      const label = pkgM[1].trim();
      const sid = pkgM[2] ?? `sg_${subDepth}_${label.replace(/[^A-Za-z0-9_]/g, '_')}`;
      out.push(`  subgraph ${sid}["${label}"]`);
      subDepth++;
      continue;
    }
    if (l === '}' && subDepth > 0) {
      out.push('  end');
      subDepth--;
      continue;
    }
    const declM = l.match(/^(?:component|database|queue|storage|artifact|interface|actor)\s+"?([^"]+)"?(?:\s+as\s+(\w+))?/i);
    if (declM) {
      const label = declM[1].replace(/^\[|\]$/g, '').trim();
      const id = declM[2] ?? normId(label);
      aliasMap.set(label, id);
      const isDb = /^(?:database|storage)/i.test(l);
      out.push(isDb ? `  ${id}[("${label}")]` : `  ${id}["${label}"]`);
      continue;
    }
    const bracketDecl = l.match(/^\[([^\]]+)\]\s+as\s+(\w+)/);
    if (bracketDecl) {
      aliasMap.set(bracketDecl[1].trim(), bracketDecl[2]);
      out.push(`  ${bracketDecl[2]}["${bracketDecl[1].trim()}"]`);
      continue;
    }
    const edgeM = l.match(/^(\[[^\]]+\]|"[^"]+"|\w+)\s*(-->|->|\.\.>|\.>|--)\s*(\[[^\]]+\]|"[^"]+"|\w+)(?:\s*:\s*(.+))?$/);
    if (edgeM) {
      const [, rawA, op, rawB, label] = edgeM;
      const aLabel = rawA.replace(/^["[]|["\]]$/g, '').trim();
      const bLabel = rawB.replace(/^["[]|["\]]$/g, '').trim();
      const aId = aliasMap.get(aLabel) ?? normId(aLabel);
      const bId = aliasMap.get(bLabel) ?? normId(bLabel);
      if (rawA.startsWith('[') || rawA.startsWith('"')) out.push(`  ${aId}["${aLabel}"]`);
      if (rawB.startsWith('[') || rawB.startsWith('"')) out.push(`  ${bId}["${bLabel}"]`);
      const arrow = op.includes('.') ? '-.->' : op === '--' ? '---' : '-->';
      out.push(label ? `  ${aId} ${arrow}|"${label.trim()}"| ${bId}` : `  ${aId} ${arrow} ${bId}`);
    }
  }
  while (subDepth-- > 0) out.push('  end');
  return out.join('\n');
}

/* ============================================================================
 * 5. D2 100% OFFLINE ARCHITECTURE TRANSPILER
 * Supports: direction, nested containers, shapes (cylinder/diamond/oval/hex/cloud), labeled arrows
 * ========================================================================== */

export function transpileD2ToFlowchart(source: string): string {
  const lines = source.replace(/\r\n?/g, '\n').split('\n');
  let direction = 'LR';
  const labels = new Map<string, string>();
  const shapes = new Map<string, string>();
  const edges: Array<{ from: string; to: string; op: string; label?: string }> = [];
  const containers = new Map<string, { title: string; members: Set<string> }>();
  const containerStack: string[] = [];

  const sanitizeId = (raw: string) =>
    raw.trim().replace(/^["']|["']$/g, '').replace(/[^A-Za-z0-9_]/g, '_') || 'n';

  const qualify = (token: string) => {
    const clean = token.trim().replace(/^["']|["']$/g, '');
    if (containerStack.length === 0 || clean.includes('.')) return sanitizeId(clean);
    return sanitizeId(`${containerStack.join('_')}_${clean}`);
  };

  const registerMember = (id: string, displayLabel: string) => {
    if (!labels.has(id)) labels.set(id, displayLabel);
    if (containerStack.length > 0) {
      const top = containerStack[containerStack.length - 1];
      containers.get(top)?.members.add(id);
    }
  };

  const stripD2Comment = (input: string) => {
    let inSingle = false;
    let inDouble = false;
    for (let idx = 0; idx < input.length; idx += 1) {
      const ch = input[idx];
      if (ch === '\\' && (inSingle || inDouble)) { idx += 1; continue; }
      if (ch === '"' && !inSingle) inDouble = !inDouble;
      else if (ch === "'" && !inDouble) inSingle = !inSingle;
      else if (ch === '#' && !inSingle && !inDouble) return input.slice(0, idx);
    }
    return input;
  };

  for (const rawLine of lines) {
    const line = stripD2Comment(rawLine).trim();
    if (!line) continue;

    const dirM = line.match(/^direction\s*:\s*(right|left|up|down)\b/i);
    if (dirM) {
      const d = dirM[1].toLowerCase();
      direction = d === 'right' ? 'LR' : d === 'left' ? 'RL' : d === 'up' ? 'BT' : 'TB';
      continue;
    }

    if (line === '}') {
      containerStack.pop();
      continue;
    }

    // Single-line inline block: `auth: "JWT Auth" { shape: diamond }` or `db { shape: cylinder }`
    const inlineBlockM = line.match(/^([A-Za-z0-9_.-]+)(?:\s*:\s*([^\{]+))?\s*\{\s*([^}]+)\s*\}$/);
    if (inlineBlockM) {
      const rawKey = inlineBlockM[1].trim();
      const id = qualify(rawKey);
      const display = (inlineBlockM[2] ?? rawKey.split('.').pop() ?? rawKey).trim().replace(/^["']|["']$/g, '');
      const body = inlineBlockM[3];
      const inlineShape = body.match(/\bshape\s*:\s*([A-Za-z0-9_]+)/i)?.[1]?.toLowerCase();
      if (inlineShape) shapes.set(id, inlineShape);
      labels.set(id, display);
      registerMember(id, display);
      continue;
    }

    // Container open: `tier: "Inference Cluster" {` or `tier {`
    const contM = line.match(/^([A-Za-z0-9_.-]+)(?:\s*:\s*([^\{]+))?\s*\{$/);
    if (contM) {
      const rawKey = contM[1].trim();
      const title = (contM[2] ?? rawKey).trim().replace(/^["']|["']$/g, '');
      const cid = sanitizeId(containerStack.length ? `${containerStack.join('_')}_${rawKey}` : rawKey);
      containers.set(cid, { title, members: new Set() });
      containerStack.push(cid);
      continue;
    }

    // Shape property: `db.shape: cylinder`
    const shapeM = line.match(/^([A-Za-z0-9_.-]+)\.shape\s*:\s*([A-Za-z0-9_]+)$/i);
    if (shapeM) {
      const targetId = qualify(shapeM[1]);
      shapes.set(targetId, shapeM[2].toLowerCase());
      registerMember(targetId, shapeM[1].split('.').pop() ?? shapeM[1]);
      continue;
    }

    // Ignore style sub-keys cleanly (`node.style.fill: ...`)
    if (/\.style\./i.test(line)) continue;

    // Arrow chain: `a -> b -> c: "RPC"` or `a <-> b: sync`
    if (/(?:<->|->|<-|--)/.test(line)) {
      const colonIdx = line.indexOf(':');
      const expr = colonIdx >= 0 ? line.slice(0, colonIdx).trim() : line;
      const edgeLabel = colonIdx >= 0 ? line.slice(colonIdx + 1).trim().replace(/^["']|["']$/g, '') : undefined;
      const tokens = expr.split(/\s*(<->|->|<-|--)\s*/).filter(Boolean);
      for (let i = 0; i + 2 < tokens.length; i += 2) {
        const rawFrom = tokens[i].trim().replace(/^["']|["']$/g, '');
        const op = tokens[i + 1];
        const rawTo = tokens[i + 2].trim().replace(/^["']|["']$/g, '');
        const fromId = qualify(rawFrom);
        const toId = qualify(rawTo);
        registerMember(fromId, rawFrom.split('.').pop() ?? rawFrom);
        registerMember(toId, rawTo.split('.').pop() ?? rawTo);
        edges.push({ from: fromId, to: toId, op, label: i + 3 >= tokens.length ? edgeLabel : undefined });
      }
      continue;
    }

    // Node label declaration: `api: "API Gateway"`
    const lblM = line.match(/^([A-Za-z0-9_.-]+)\s*:\s*(.+)$/);
    if (lblM) {
      const id = qualify(lblM[1]);
      const display = lblM[2].trim().replace(/^["']|["']$/g, '');
      labels.set(id, display);
      registerMember(id, display);
    }
  }

  const formatNode = (id: string) => {
    const label = (labels.get(id) ?? id).replace(/"/g, "'");
    const shape = shapes.get(id);
    if (shape === 'cylinder' || shape === 'stored_data') return `${id}[("${label}")]`;
    if (shape === 'diamond') return `${id}{"${label}"}`;
    if (shape === 'oval' || shape === 'circle' || shape === 'person') return `${id}(["${label}"])`;
    if (shape === 'hexagon') return `${id}{{"${label}"}}`;
    return `${id}["${label}"]`;
  };

  const out = [`flowchart ${direction}`];
  const emitted = new Set<string>();
  for (const [cid, info] of containers) {
    if (info.members.size === 0) continue;
    out.push(`  subgraph ${cid}["${info.title.replace(/"/g, "'")}"]`);
    for (const memberId of info.members) {
      out.push(`    ${formatNode(memberId)}`);
      emitted.add(memberId);
    }
    out.push('  end');
  }
  for (const [id] of labels) {
    if (!emitted.has(id)) out.push(`  ${formatNode(id)}`);
  }
  for (const e of edges) {
    const arrow = e.op === '<->' ? '<-->' : e.op === '--' ? '---' : e.op === '<-' ? '<--' : '-->';
    out.push(e.label ? `  ${e.from} ${arrow}|"${e.label.replace(/"/g, "'")}"| ${e.to}` : `  ${e.from} ${arrow} ${e.to}`);
  }
  return out.join('\n');
}

/* ============================================================================
 * 6. AUTHENTIC GANE-SARSON / YOURDON-DEMARCO DATA FLOW DIAGRAM (DFD) RENDERER
 * ========================================================================== */

interface DfdNode {
  id: string;
  kind: 'entity' | 'process' | 'store';
  code: string;
  label: string;
  side?: 'left' | 'right';
  x: number;
  y: number;
  w: number;
  h: number;
}

interface DfdFlow {
  from: string;
  to: string;
  label: string;
  bi: boolean;
}

export function renderDfdSvg(source: string, theme: DiagramTheme): string {
  const rawLines = source.replace(/\r\n?/g, '\n').split('\n');
  let title = '';
  const nodes: DfdNode[] = [];
  const nodeMap = new Map<string, DfdNode>();
  const flows: DfdFlow[] = [];
  let processSeq = 1;
  let storeSeq = 1;
  let entityCount = 0;

  const ensureNode = (id: string, kind: DfdNode['kind'] = 'process', label?: string, code?: string, side?: 'left' | 'right') => {
    const existing = nodeMap.get(id);
    if (existing) return existing;
    const node: DfdNode = {
      id,
      kind,
      code: code ?? (kind === 'process' ? `${processSeq++}.0` : kind === 'store' ? `D${storeSeq++}` : ''),
      label: label || id,
      side,
      x: 0,
      y: 0,
      w: 150,
      h: 64,
    };
    nodes.push(node);
    nodeMap.set(id, node);
    return node;
  };

  for (const rawLine of rawLines) {
    const line = rawLine.trim().replace(/[“”]/g, '"');
    if (!line || line.startsWith('%%') || line.startsWith('//') || /^(?:dfd|dfdDiagram|dataflow(?:Diagram)?)\b/i.test(line)) {
      continue;
    }
    const titleM = line.match(/^title\s*:?\s*"?([^"]+)"?$/i);
    if (titleM) { title = titleM[1].trim(); continue; }

    // External Entity: `entity Customer "外部用户" [left|right]`
    const entM = line.match(/^(?:entity|external|ext)\s+([A-Za-z0-9_]+)\s+"([^"]+)"(?:\s+(left|right))?$/i)
      || line.match(/^(?:entity|external|ext)\s+([A-Za-z0-9_]+)(?:\s+(left|right))?$/i);
    if (entM) {
      const id = entM[1];
      const hasQuoted = line.includes('"');
      const label = hasQuoted ? entM[2] : id;
      const sideRaw = (hasQuoted ? entM[3] : entM[2])?.toLowerCase();
      const side: 'left' | 'right' = sideRaw === 'right' ? 'right' : sideRaw === 'left' ? 'left' : (entityCount % 2 === 0 ? 'left' : 'right');
      entityCount += 1;
      ensureNode(id, 'entity', label, '', side);
      continue;
    }

    // Process: `process P1 "1.0" "验证订单"` or `process P1 "1.0 验证订单"` or `process P1 "验证订单"`
    const proc2M = line.match(/^process\s+([A-Za-z0-9_]+)\s+"([^"]+)"\s+"([^"]+)"$/i);
    if (proc2M) {
      ensureNode(proc2M[1], 'process', proc2M[3].trim(), proc2M[2].trim());
      continue;
    }
    const proc1M = line.match(/^process\s+([A-Za-z0-9_]+)\s+"([^"]+)"$/i)
      || line.match(/^process\s+([A-Za-z0-9_]+)\s+(.+)$/i);
    if (proc1M) {
      const rawText = proc1M[2].trim();
      const splitNum = rawText.match(/^(\d+(?:\.\d+)*)\s+(.+)$/);
      const code = splitNum ? splitNum[1] : `${processSeq++}.0`;
      const label = splitNum ? splitNum[2].trim() : rawText;
      ensureNode(proc1M[1], 'process', label, code);
      continue;
    }

    // Data Store: `store D1 "订单库"` or `store S1 "D1" "订单库"`
    const st2M = line.match(/^(?:store|datastore|db)\s+([A-Za-z0-9_]+)\s+"([^"]+)"\s+"([^"]+)"$/i);
    if (st2M) {
      ensureNode(st2M[1], 'store', st2M[3].trim(), st2M[2].trim());
      continue;
    }
    const st1M = line.match(/^(?:store|datastore|db)\s+([A-Za-z0-9_]+)\s+"([^"]+)"$/i)
      || line.match(/^(?:store|datastore|db)\s+([A-Za-z0-9_]+)\s+(.+)$/i);
    if (st1M) {
      const id = st1M[1];
      const code = /^D\d+$/i.test(id) ? id.toUpperCase() : `D${storeSeq++}`;
      ensureNode(id, 'store', st1M[2].trim(), code);
      continue;
    }

    // Data Flow: `A -> B : label` or `A <-> B : label`
    const flowM = line.match(/^([A-Za-z0-9_]+)\s*(<->|<-->|-->|->)\s*([A-Za-z0-9_]+)(?:\s*:\s*(.+))?$/);
    if (flowM) {
      const [, from, op, to, label] = flowM;
      ensureNode(from);
      ensureNode(to);
      flows.push({ from, to, label: (label || '').trim(), bi: op.startsWith('<') });
      continue;
    }
  }

  if (nodes.length === 0) {
    throw new Error('DFD requires at least one entity, process, or store (e.g. entity E1 "User" / process P1 "1.0" "Process" / store D1 "Orders")');
  }

  const p = DIAGRAM_PALETTES[theme];
  const leftEntities = nodes.filter(n => n.kind === 'entity' && n.side !== 'right');
  const rightEntities = nodes.filter(n => n.kind === 'entity' && n.side === 'right');
  const processes = nodes.filter(n => n.kind === 'process');
  const stores = nodes.filter(n => n.kind === 'store');

  // Measure card sizes
  for (const n of nodes) {
    if (n.kind === 'entity') {
      n.w = Math.max(132, measureTextWidth(n.label, 13.5, 700) + 38);
      n.h = 56;
    } else if (n.kind === 'process') {
      n.w = Math.max(146, measureTextWidth(n.label, 13.5, 600) + 36);
      n.h = 74;
    } else {
      const codeW = Math.max(36, measureTextWidth(n.code, 12, 700, true) + 18);
      const labelW = measureTextWidth(n.label, 13, 600) + 28;
      n.w = Math.max(148, codeW + labelW);
      n.h = 46;
    }
  }

  const padX = 50;
  const padBottom = 48;

  const leftColW = leftEntities.length ? Math.max(...leftEntities.map(e => e.w)) : 0;
  const rightColW = rightEntities.length ? Math.max(...rightEntities.map(e => e.w)) : 0;
  const maxFlowLabelW = flows.reduce((acc, f) => Math.max(acc, f.label ? measureTextWidth(f.label, 11.5, 600) + 28 : 0), 0);
  const sideGap = Math.max(118, Math.min(220, Math.ceil(maxFlowLabelW + 24)));

  // Arrange processes in 1 horizontal row (up to 4) or 2 balanced rows
  const procPerRow = processes.length <= 4 ? Math.max(1, processes.length) : Math.ceil(processes.length / 2);
  const procGapX = Math.max(104, Math.min(210, Math.ceil(maxFlowLabelW + 20)));
  const procGapY = 118;
  const procRows = Math.max(1, Math.ceil(processes.length / procPerRow));

  const procRowWidths: number[] = [];
  for (let r = 0; r < procRows; r++) {
    const slice = processes.slice(r * procPerRow, (r + 1) * procPerRow);
    const rw = slice.reduce((acc, item) => acc + item.w, 0) + Math.max(0, slice.length - 1) * procGapX;
    procRowWidths.push(rw);
  }
  const storeGapX = 96;
  const storeRowW = stores.reduce((acc, s) => acc + s.w, 0) + Math.max(0, stores.length - 1) * storeGapX;
  const centerW = Math.max(240, ...procRowWidths, storeRowW);

  const centerStartX = padX + (leftEntities.length ? leftColW + sideGap : 0);
  const centerMidX = centerStartX + centerW / 2;
  const totalW = centerStartX + centerW + (rightEntities.length ? sideGap + rightColW : 0) + padX;

  // First pass: assign preliminary X positions so we can count top-sweeping arcs before locking Y
  for (let r = 0; r < procRows; r++) {
    const slice = processes.slice(r * procPerRow, (r + 1) * procPerRow);
    const rw = procRowWidths[r];
    let cx = centerMidX - rw / 2;
    for (const proc of slice) {
      proc.x = cx + proc.w / 2;
      cx += proc.w + procGapX;
    }
  }
  if (stores.length) {
    let sx = centerMidX - storeRowW / 2;
    for (const st of stores) {
      st.x = sx + st.w / 2;
      sx += st.w + storeGapX;
    }
  }
  for (const ent of leftEntities) ent.x = padX + leftColW / 2;
  for (const ent of rightEntities) ent.x = centerStartX + centerW + sideGap + rightColW / 2;

  // Identify flows that must sweep cleanly above the process row (because another process sits directly between endpoints)
  const needsTopArc = (f: DfdFlow): boolean => {
    const a = nodeMap.get(f.from);
    const b = nodeMap.get(f.to);
    if (!a || !b) return false;
    if (a.kind === 'store' || b.kind === 'store') return false;
    const minX = Math.min(a.x, b.x);
    const maxX = Math.max(a.x, b.x);
    return processes.some(pr => pr.id !== a.id && pr.id !== b.id && pr.x > minX + 20 && pr.x < maxX - 20);
  };
  const topArcFlows = flows.filter(needsTopArc);
  const topArcRoom = topArcFlows.length > 0 ? 28 + topArcFlows.length * 36 : 0;
  const padTop = (title ? 72 : 34) + topArcRoom;

  // Final Y positions
  for (let r = 0; r < procRows; r++) {
    const slice = processes.slice(r * procPerRow, (r + 1) * procPerRow);
    const cy = padTop + 37 + r * (74 + procGapY);
    for (const proc of slice) proc.y = cy;
  }
  const procBottomY = processes.length ? padTop + 37 + (procRows - 1) * (74 + procGapY) + 37 : padTop + 60;
  const storeY = stores.length ? procBottomY + 132 : procBottomY;
  for (const st of stores) st.y = storeY;

  const bandTop = padTop + 12;
  const bandBottom = stores.length ? storeY - 24 : procBottomY + 12;
  const placeSideEntities = (list: DfdNode[]) => {
    list.forEach((ent, idx) => {
      ent.y = list.length === 1
        ? (padTop + 37 + (procRows - 1) * (74 + procGapY) / 2)
        : bandTop + ((idx + 0.5) / list.length) * Math.max(140, bandBottom - bandTop);
    });
  };
  if (leftEntities.length) placeSideEntities(leftEntities);
  if (rightEntities.length) placeSideEntities(rightEntities);

  const maxNodeBottom = Math.max(...nodes.map(n => n.y + n.h / 2));
  const totalH = Math.max(280, maxNodeBottom + padBottom);

  const out: string[] = [];
  const dfdArrowId = `dfd-arrow-${++multiEngineIdSeq}`;
  out.push(`<defs>
    <marker id="${dfdArrowId}" viewBox="0 0 10 10" refX="8.8" refY="5" markerWidth="7.5" markerHeight="7.5" orient="auto-start-reverse">
      <path d="M 1.2 1.6 L 8.8 5 L 1.2 8.4 z" fill="${p.line}" />
    </marker>
  </defs>`);

  if (title) {
    out.push(`<text x="${(totalW / 2).toFixed(1)}" y="36" text-anchor="middle" font-size="17" font-weight="700" fill="${p.ink}">${escapeSvgText(title)}</text>`);
  }

  // Detect reciprocal flow pairs (A->B and B->A) so they curve symmetrically with zero overlap
  const pairCount = new Map<string, number>();
  const pairSeen = new Map<string, number>();
  for (const f of flows) {
    const key = [f.from, f.to].sort().join('::');
    pairCount.set(key, (pairCount.get(key) ?? 0) + 1);
  }

  // Assign staggered lane heights to top-sweeping arcs (shorter spans stay lower, longer spans rise higher!)
  const sortedTopArcs = [...topArcFlows].sort((u, v) => {
    const au = nodeMap.get(u.from)!, bu = nodeMap.get(u.to)!;
    const av = nodeMap.get(v.from)!, bv = nodeMap.get(v.to)!;
    return Math.abs(au.x - bu.x) - Math.abs(av.x - bv.x);
  });
  const topArcLane = new Map<DfdFlow, number>();
  sortedTopArcs.forEach((f, idx) => topArcLane.set(f, idx));

  // Precompute top-lane vertical stem X positions so lower-lane label pills NEVER sit over a higher lane's vertical stem!
  const topArcAnchors = new Map<DfdFlow, { sx: number; ex: number; lane: number }>();
  const prePairSeen = new Map<string, number>();
  for (const f of flows) {
    const a = nodeMap.get(f.from);
    const b = nodeMap.get(f.to);
    if (!a || !b) continue;
    const key = [f.from, f.to].sort().join('::');
    const totalForPair = pairCount.get(key) ?? 1;
    const seenIdx = prePairSeen.get(key) ?? 0;
    prePairSeen.set(key, seenIdx + 1);
    const lane = topArcLane.get(f);
    if (lane !== undefined) {
      const anchorShift = totalForPair > 1 ? (seenIdx === 0 ? -16 : 16) : 0;
      topArcAnchors.set(f, { sx: a.x + anchorShift, ex: b.x + anchorShift, lane });
    }
  }

  // Track placed label rects to avoid collisions & emit ALL label pills in a second pass ABOVE every edge!
  const placedLabels: Array<{ x: number; y: number; w: number; h: number }> = [];
  const labelLayer: string[] = [];
  const storeEdgeIdx = new Map<string, number>();

  for (const f of flows) {
    const a = nodeMap.get(f.from);
    const b = nodeMap.get(f.to);
    if (!a || !b) continue;
    const key = [f.from, f.to].sort().join('::');
    const totalForPair = pairCount.get(key) ?? 1;
    const seenIdx = pairSeen.get(key) ?? 0;
    pairSeen.set(key, seenIdx + 1);

    const dx = b.x - a.x;
    const dy = b.y - a.y;
    const isHorizontal = Math.abs(dx) >= Math.abs(dy) * 0.9 && a.kind !== 'store' && b.kind !== 'store';
    const lane = topArcLane.get(f);

    let sx = a.x, sy = a.y, ex = b.x, ey = b.y;
    let pathD = '';
    let lx = 0, ly = 0;

    if (lane !== undefined) {
      // Staggered smooth rounded-orthogonal top lane: zero overlap between reciprocal/long arcs and processes!
      const anchorShift = totalForPair > 1 ? (seenIdx === 0 ? -16 : 16) : 0;
      sx = a.x + anchorShift;
      sy = a.y - a.h / 2;
      ex = b.x + anchorShift;
      ey = b.y - b.h / 2;
      const laneY = padTop - 24 - lane * 34;
      const r = 14;
      const dirX = ex >= sx ? 1 : -1;
      pathD = `M ${sx.toFixed(1)} ${sy.toFixed(1)} L ${sx.toFixed(1)} ${(laneY + r).toFixed(1)} Q ${sx.toFixed(1)} ${laneY.toFixed(1)} ${(sx + dirX * r).toFixed(1)} ${laneY.toFixed(1)} L ${(ex - dirX * r).toFixed(1)} ${laneY.toFixed(1)} Q ${ex.toFixed(1)} ${laneY.toFixed(1)} ${ex.toFixed(1)} ${(laneY + r).toFixed(1)} L ${ex.toFixed(1)} ${(ey - 2).toFixed(1)}`;
      lx = (sx + ex) / 2;
      ly = laneY;

      // Avoid placing this lane's pill over any vertical stem of a HIGHER top lane!
      if (f.label) {
        const pillHalfW = (measureTextWidth(f.label, 11.5, 600) + 16) / 2;
        const spanLo = Math.min(sx, ex) + 26;
        const spanHi = Math.max(sx, ex) - 26;
        const blockingStems: number[] = [];
        for (const other of topArcAnchors.values()) {
          if (other.lane <= lane) continue;
          if (other.sx > spanLo && other.sx < spanHi) blockingStems.push(other.sx);
          if (other.ex > spanLo && other.ex < spanHi) blockingStems.push(other.ex);
        }
        const collidesStem = blockingStems.some(bx => Math.abs(lx - bx) < pillHalfW + 12);
        if (collidesStem && blockingStems.length > 0) {
          blockingStems.sort((u, v) => u - v);
          const cuts = [spanLo, ...blockingStems, spanHi];
          let bestMid = lx;
          let bestW = -1;
          for (let ci = 0; ci < cuts.length - 1; ci++) {
            const segLo = cuts[ci] + (ci === 0 ? 0 : 14);
            const segHi = cuts[ci + 1] - (ci === cuts.length - 2 ? 0 : 14);
            const segW = segHi - segLo;
            if (segW > bestW) {
              bestW = segW;
              bestMid = (segLo + segHi) / 2;
            }
          }
          lx = bestMid;
        }
      }
    } else if (isHorizontal) {
      const sign = dx >= 0 ? 1 : -1;
      const offsetSlot = totalForPair > 1 ? (seenIdx === 0 ? -15 : 15) : 0;
      sx = a.x + sign * (a.w / 2);
      sy = a.y + offsetSlot;
      ex = b.x - sign * (b.w / 2 + 2);
      ey = b.y + offsetSlot;
      if (totalForPair > 1) {
        const bend = seenIdx === 0 ? -24 : 24;
        const mx = (sx + ex) / 2;
        const my = (sy + ey) / 2 + bend;
        pathD = `M ${sx.toFixed(1)} ${sy.toFixed(1)} Q ${mx.toFixed(1)} ${my.toFixed(1)}, ${ex.toFixed(1)} ${ey.toFixed(1)}`;
        lx = mx;
        ly = (sy + ey) / 2 + bend * 0.62;
      } else {
        const mx = (sx + ex) / 2;
        pathD = Math.abs(sy - ey) < 2
          ? `M ${sx.toFixed(1)} ${sy.toFixed(1)} L ${ex.toFixed(1)} ${ey.toFixed(1)}`
          : `M ${sx.toFixed(1)} ${sy.toFixed(1)} C ${mx.toFixed(1)} ${sy.toFixed(1)}, ${mx.toFixed(1)} ${ey.toFixed(1)}, ${ex.toFixed(1)} ${ey.toFixed(1)}`;
        lx = mx;
        ly = (sy + ey) / 2;
      }
    } else {
      // Process <-> Data Store flow: spread connection anchors along bottom/top edges & separate labels cleanly
      const sign = dy >= 0 ? 1 : -1;
      const fromSlot = storeEdgeIdx.get(a.id) ?? 0;
      storeEdgeIdx.set(a.id, fromSlot + 1);
      const toSlot = storeEdgeIdx.get(b.id) ?? 0;
      storeEdgeIdx.set(b.id, toSlot + 1);
      const aSpread = (fromSlot % 2 === 0 ? 0 : (fromSlot % 3 === 1 ? -22 : 22));
      const bSpread = (toSlot === 0 ? 0 : (b.x > a.x ? -24 : 24));
      sx = a.x + aSpread;
      sy = a.y + sign * (a.h / 2);
      ex = b.x + bSpread;
      ey = b.y - sign * (b.h / 2 + 2);
      const my = (sy + ey) / 2;
      if (Math.abs(sx - ex) < 2) {
        pathD = `M ${sx.toFixed(1)} ${sy.toFixed(1)} L ${ex.toFixed(1)} ${ey.toFixed(1)}`;
        lx = sx;
        ly = my;
      } else {
        const c1y = sy + sign * Math.max(46, Math.abs(dy) * 0.48);
        const c2y = ey - sign * Math.max(46, Math.abs(dy) * 0.48);
        pathD = `M ${sx.toFixed(1)} ${sy.toFixed(1)} C ${sx.toFixed(1)} ${c1y.toFixed(1)}, ${ex.toFixed(1)} ${c2y.toFixed(1)}, ${ex.toFixed(1)} ${ey.toFixed(1)}`;
        const tPos = dx < -120 ? 0.28 : 0.64;
        const u = 1 - tPos;
        lx = u * u * u * sx + 3 * u * u * tPos * sx + 3 * u * tPos * tPos * ex + tPos * tPos * tPos * ex;
        ly = u * u * u * sy + 3 * u * u * tPos * c1y + 3 * u * tPos * tPos * c2y + tPos * tPos * tPos * ey;
      }
    }

    out.push(`<path d="${pathD}" fill="none" stroke="${p.line}" stroke-width="1.6" stroke-linecap="round" ${f.bi ? `marker-start="url(#${dfdArrowId})"` : ''} marker-end="url(#${dfdArrowId})" />`);

    if (f.label) {
      const lw = measureTextWidth(f.label, 11.5, 600) + 16;
      const lh = 22;
      for (const prev of placedLabels) {
        if (Math.abs(lx - prev.x) < (lw + prev.w) / 2 + 6 && Math.abs(ly - prev.y) < (lh + prev.h) / 2 + 4) {
          ly += 26;
        }
      }
      placedLabels.push({ x: lx, y: ly, w: lw, h: lh });
      labelLayer.push(`<rect x="${(lx - lw / 2).toFixed(1)}" y="${(ly - lh / 2).toFixed(1)}" width="${lw.toFixed(1)}" height="${lh}" rx="11" fill="${p.card}" stroke="${p.border}" stroke-opacity="0.34" stroke-width="1" />`);
      labelLayer.push(`<text x="${lx.toFixed(1)}" y="${ly.toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="11.5" font-weight="600" fill="${p.ink}">${escapeSvgText(f.label)}</text>`);
    }
  }

  // Draw DFD Nodes in authentic Gane-Sarson notation
  const dfdNodePrefix = `dfd-proc-${++multiEngineIdSeq}`;
  nodes.forEach((n, idx) => {
    const x = n.x - n.w / 2;
    const y = n.y - n.h / 2;

    if (n.kind === 'entity') {
      // External Entity: Shaded Gane-Sarson double-edge shadow rectangle
      const accent = p.series[3];
      const stroke = p.strokes[3];
      const surface = p.surfaces[3];
      out.push(`<rect x="${(x + 4).toFixed(1)}" y="${(y + 4).toFixed(1)}" width="${n.w.toFixed(1)}" height="${n.h}" rx="4" fill="${stroke}" fill-opacity="${theme === 'dark' ? '0.28' : '0.18'}" stroke="${stroke}" stroke-opacity="0.45" stroke-width="1" />`);
      out.push(`<rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${n.w.toFixed(1)}" height="${n.h}" rx="4" fill="${surface}" stroke="${stroke}" stroke-width="1.6" />`);
      out.push(`<line x1="${(x + 6).toFixed(1)}" y1="${y.toFixed(1)}" x2="${(x + 6).toFixed(1)}" y2="${(y + n.h).toFixed(1)}" stroke="${accent}" stroke-width="2.2" />`);
      out.push(`<text x="${(n.x + 3).toFixed(1)}" y="${n.y.toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="13.5" font-weight="700" fill="${p.ink}">${escapeSvgText(n.label)}</text>`);
    } else if (n.kind === 'process') {
      // Numbered Process: Rounded Gane-Sarson split-header card (`1.0` header strip + process body)
      const stroke = p.strokes[0];
      const surface = p.surfaces[0];
      const accent = p.series[0];
      const headerH = 24;
      const clipId = `${dfdNodePrefix}-${idx}`;
      out.push(`<defs><clipPath id="${clipId}"><rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${n.w.toFixed(1)}" height="${n.h}" rx="12" /></clipPath></defs>`);
      out.push(`<rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${n.w.toFixed(1)}" height="${n.h}" rx="12" fill="${p.card}" stroke="${stroke}" stroke-width="1.55" />`);
      out.push(`<g clip-path="url(#${clipId})">
        <rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${n.w.toFixed(1)}" height="${headerH}" fill="${surface}" />
        <line x1="${x.toFixed(1)}" y1="${(y + headerH).toFixed(1)}" x2="${(x + n.w).toFixed(1)}" y2="${(y + headerH).toFixed(1)}" stroke="${stroke}" stroke-opacity="0.55" stroke-width="1.15" />
      </g>`);
      out.push(`<text x="${n.x.toFixed(1)}" y="${(y + headerH / 2).toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-family='${DIAGRAM_MONO_FAMILY}' font-size="11.5" font-weight="700" fill="${accent}">${escapeSvgText(n.code)}</text>`);
      out.push(`<text x="${n.x.toFixed(1)}" y="${(y + headerH + (n.h - headerH) / 2).toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="13.5" font-weight="600" fill="${p.ink}">${escapeSvgText(n.label)}</text>`);
    } else {
      // Open-Sided Data Store: Authentic Gane-Sarson (`D1 | Store Name`, open right edge!)
      const stroke = p.strokes[1];
      const surface = p.surfaces[1];
      const accent = p.series[1];
      const codeW = Math.max(38, measureTextWidth(n.code, 12, 700, true) + 18);
      out.push(`<rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${n.w.toFixed(1)}" height="${n.h}" fill="${p.card}" stroke="none" />`);
      out.push(`<rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${codeW.toFixed(1)}" height="${n.h}" fill="${surface}" stroke="none" />`);
      // Top, Left, Bottom borders (open on the right!) + vertical divider after ID cell
      out.push(`<path d="M ${(x + n.w).toFixed(1)} ${y.toFixed(1)} L ${x.toFixed(1)} ${y.toFixed(1)} L ${x.toFixed(1)} ${(y + n.h).toFixed(1)} L ${(x + n.w).toFixed(1)} ${(y + n.h).toFixed(1)}" fill="none" stroke="${stroke}" stroke-width="1.6" stroke-linecap="square" />`);
      out.push(`<line x1="${(x + codeW).toFixed(1)}" y1="${y.toFixed(1)}" x2="${(x + codeW).toFixed(1)}" y2="${(y + n.h).toFixed(1)}" stroke="${stroke}" stroke-width="1.35" />`);
      out.push(`<text x="${(x + codeW / 2).toFixed(1)}" y="${n.y.toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-family='${DIAGRAM_MONO_FAMILY}' font-size="12" font-weight="700" fill="${accent}">${escapeSvgText(n.code)}</text>`);
      out.push(`<text x="${(x + codeW + (n.w - codeW) / 2).toFixed(1)}" y="${n.y.toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="13" font-weight="600" fill="${p.ink}">${escapeSvgText(n.label)}</text>`);
    }
  });
  // Draw flow labels above nodes so long labels are never occluded by adjacent cards
  out.push(...labelLayer);

  const w = Math.ceil(totalW);
  const h = Math.ceil(totalH);
  return `<svg xmlns="http://www.w3.org/2000/svg" data-diagram-theme="${theme}" viewBox="0 0 ${w} ${h}" width="${w}" height="${h}" preserveAspectRatio="xMidYMid meet" font-family='${DIAGRAM_FONT_FAMILY}'>
<rect data-diagram-bg="true" x="0" y="0" width="${w}" height="${h}" fill="${p.bg}" stroke="none" />
${out.join('\n')}
</svg>`;
}

/* ============================================================================
 * 7. MARKDOWN + KATEX MATHML-TO-SVG + GFM TABLES DOCUMENT RENDERER (PURE SVG!)
 * Zero <foreignObject> -> 100% crisp SVG & 2x PNG export on every browser/WKWebView
 * ========================================================================== */

const MATH_SERIF_FONT = '"Times New Roman", "STIX Two Math", "Cambria Math", Georgia, serif';

interface MathBox {
  svg: string;
  width: number;
  ascent: number;
  descent: number;
}

function measureMathText(text: string, fontSize: number, italic = false, bold = false): number {
  if (typeof document !== 'undefined') {
    const canvas = document.createElement('canvas');
    const ctx = canvas.getContext('2d');
    if (ctx) {
      ctx.font = `${italic ? 'italic ' : ''}${bold ? '700 ' : '400 '}${fontSize}px ${MATH_SERIF_FONT}`;
      return Math.ceil(ctx.measureText(text).width);
    }
  }
  return Math.ceil(text.length * fontSize * 0.56);
}

function layoutMathMlNode(node: Element, fontSize: number, color: string): MathBox {
  const tag = node.localName.toLowerCase();
  const childEls = Array.from(node.children);

  if (tag === 'annotation' || tag === 'annotation-xml') {
    return { svg: '', width: 0, ascent: 0, descent: 0 };
  }

  if (tag === 'mi' || tag === 'mn' || tag === 'mo' || tag === 'mtext' || tag === 'ms') {
    const raw = (node.textContent ?? '').replace(/\u2061/g, '');
    if (!raw) return { svg: '', width: 0, ascent: fontSize * 0.72, descent: fontSize * 0.22 };
    const variant = node.getAttribute('mathvariant') ?? '';
    const isBigOp = tag === 'mo' && /^[∑∏∫∮∬⋃⋂⨁⨂lim]$/.test(raw.trim());
    const effSize = isBigOp ? fontSize * 1.48 : fontSize;
    const isItalic = (tag === 'mi' && raw.length === 1 && /^[A-Za-z]$/.test(raw) && variant !== 'normal')
      || variant.includes('italic');
    const isBold = variant.includes('bold');
    const padL = tag === 'mo' && !/^[()[\]{},.;:′'|]$/.test(raw.trim()) ? fontSize * 0.22 : 0;
    const padR = tag === 'mo' && !/^[()[\]{}′'|]$/.test(raw.trim()) ? fontSize * 0.22 : 0;
    const textW = measureMathText(raw, effSize, isItalic, isBold);
    const totalW = padL + textW + padR;
    const fontStyle = isItalic ? ' font-style="italic"' : '';
    const fontWeight = isBold ? ' font-weight="700"' : '';
    const family = tag === 'mtext' ? DIAGRAM_FONT_FAMILY : MATH_SERIF_FONT;
    const dy = isBigOp ? effSize * 0.14 : 0;
    return {
      svg: `<text x="${padL.toFixed(1)}" y="${dy.toFixed(1)}" font-family='${family}' font-size="${effSize.toFixed(1)}"${fontStyle}${fontWeight} fill="${color}">${escapeSvgText(raw)}</text>`,
      width: totalW,
      ascent: isBigOp ? effSize * 0.65 : effSize * 0.76,
      descent: isBigOp ? effSize * 0.42 : effSize * 0.24,
    };
  }

  if (tag === 'mspace') {
    const wAttr = node.getAttribute('width') ?? '0.25em';
    const em = parseFloat(wAttr) || 0.25;
    return { svg: '', width: Math.max(2, em * fontSize), ascent: fontSize * 0.5, descent: 0 };
  }

  if (tag === 'mfrac') {
    const numEl = childEls[0];
    const denEl = childEls[1];
    const subSize = Math.max(10, fontSize * 0.84);
    const num = numEl ? layoutMathMlNode(numEl, subSize, color) : { svg: '', width: 8, ascent: subSize * 0.7, descent: 2 };
    const den = denEl ? layoutMathMlNode(denEl, subSize, color) : { svg: '', width: 8, ascent: subSize * 0.7, descent: 2 };
    const barW = Math.max(num.width, den.width) + 8;
    const axisY = -fontSize * 0.28;
    const gap = 3.5;
    const numY = axisY - gap - num.descent;
    const denY = axisY + gap + den.ascent;
    const numX = (barW - num.width) / 2;
    const denX = (barW - den.width) / 2;
    const svg = `<g>
      <g transform="translate(${numX.toFixed(1)}, ${numY.toFixed(1)})">${num.svg}</g>
      <line x1="2" y1="${axisY.toFixed(1)}" x2="${(barW - 2).toFixed(1)}" y2="${axisY.toFixed(1)}" stroke="${color}" stroke-width="1.15" />
      <g transform="translate(${denX.toFixed(1)}, ${denY.toFixed(1)})">${den.svg}</g>
    </g>`;
    return {
      svg,
      width: barW + 4,
      ascent: Math.max(fontSize * 0.8, -(numY - num.ascent)),
      descent: Math.max(fontSize * 0.3, denY + den.descent),
    };
  }

  if (tag === 'msup' || tag === 'msub' || tag === 'msubsup') {
    const base = childEls[0] ? layoutMathMlNode(childEls[0], fontSize, color) : { svg: '', width: 0, ascent: fontSize * 0.7, descent: 0 };
    const scriptSize = Math.max(9.5, fontSize * 0.68);
    const sub = tag === 'msub' || tag === 'msubsup' ? (childEls[1] ? layoutMathMlNode(childEls[1], scriptSize, color) : null) : null;
    const sup = tag === 'msup' ? (childEls[1] ? layoutMathMlNode(childEls[1], scriptSize, color) : null)
      : tag === 'msubsup' ? (childEls[2] ? layoutMathMlNode(childEls[2], scriptSize, color) : null) : null;
    const sx = base.width + 1;
    const supY = -(base.ascent * 0.56);
    const subY = fontSize * 0.28;
    const parts = [base.svg];
    if (sup) parts.push(`<g transform="translate(${sx.toFixed(1)}, ${supY.toFixed(1)})">${sup.svg}</g>`);
    if (sub) parts.push(`<g transform="translate(${sx.toFixed(1)}, ${subY.toFixed(1)})">${sub.svg}</g>`);
    const scriptW = Math.max(sup?.width ?? 0, sub?.width ?? 0);
    return {
      svg: `<g>${parts.join('')}</g>`,
      width: base.width + scriptW + 2,
      ascent: Math.max(base.ascent, sup ? -supY + sup.ascent : 0),
      descent: Math.max(base.descent, sub ? subY + sub.descent : 0),
    };
  }

  if (tag === 'munder' || tag === 'mover' || tag === 'munderover') {
    const base = childEls[0] ? layoutMathMlNode(childEls[0], fontSize, color) : { svg: '', width: 0, ascent: fontSize * 0.7, descent: 0 };
    const scriptSize = Math.max(9.5, fontSize * 0.68);
    const under = tag === 'munder' || tag === 'munderover' ? (childEls[1] ? layoutMathMlNode(childEls[1], scriptSize, color) : null) : null;
    const over = tag === 'mover' ? (childEls[1] ? layoutMathMlNode(childEls[1], scriptSize, color) : null)
      : tag === 'munderover' ? (childEls[2] ? layoutMathMlNode(childEls[2], scriptSize, color) : null) : null;
    const totalW = Math.max(base.width, under?.width ?? 0, over?.width ?? 0) + 4;
    const parts = [`<g transform="translate(${((totalW - base.width) / 2).toFixed(1)}, 0)">${base.svg}</g>`];
    let ascent = base.ascent;
    let descent = base.descent;
    if (over) {
      const oy = -(base.ascent + over.descent + 2);
      parts.push(`<g transform="translate(${((totalW - over.width) / 2).toFixed(1)}, ${oy.toFixed(1)})">${over.svg}</g>`);
      ascent = Math.max(ascent, -oy + over.ascent);
    }
    if (under) {
      const uy = base.descent + under.ascent + 2;
      parts.push(`<g transform="translate(${((totalW - under.width) / 2).toFixed(1)}, ${uy.toFixed(1)})">${under.svg}</g>`);
      descent = Math.max(descent, uy + under.descent);
    }
    return { svg: `<g>${parts.join('')}</g>`, width: totalW, ascent, descent };
  }

  if (tag === 'msqrt' || tag === 'mroot') {
    const inner = childEls[0] ? layoutMathMlNode(childEls[0], fontSize, color) : { svg: '', width: 10, ascent: fontSize * 0.7, descent: 2 };
    const radW = 11;
    const topY = -(inner.ascent + 3);
    const botY = inner.descent + 1;
    const totalW = radW + inner.width + 4;
    const svg = `<g>
      <path d="M 1 ${(-inner.ascent * 0.25).toFixed(1)} L 4 ${botY.toFixed(1)} L ${radW.toFixed(1)} ${topY.toFixed(1)} L ${(totalW - 1).toFixed(1)} ${topY.toFixed(1)}" fill="none" stroke="${color}" stroke-width="1.2" stroke-linejoin="round" />
      <g transform="translate(${(radW + 2).toFixed(1)}, 0)">${inner.svg}</g>
    </g>`;
    return { svg, width: totalW, ascent: inner.ascent + 5, descent: inner.descent + 2 };
  }

  if (tag === 'mtable') {
    const rows = childEls.filter(el => el.localName.toLowerCase() === 'mtr');
    const grid = rows.map(row => Array.from(row.children).map(cell => layoutMathMlNode(cell, fontSize * 0.92, color)));
    const colCount = Math.max(1, ...grid.map(r => r.length));
    const colW = new Array(colCount).fill(0);
    for (const r of grid) r.forEach((cell, c) => { colW[c] = Math.max(colW[c], cell.width); });
    const colGap = 14;
    const rowGap = 8;
    const totalW = colW.reduce((a, b) => a + b, 0) + Math.max(0, colCount - 1) * colGap;
    const rowHeights = grid.map(r => ({
      asc: Math.max(fontSize * 0.65, ...r.map(c => c.ascent)),
      desc: Math.max(fontSize * 0.25, ...r.map(c => c.descent)),
    }));
    const totalH = rowHeights.reduce((a, b) => a + b.asc + b.desc, 0) + Math.max(0, grid.length - 1) * rowGap;
    let curY = -totalH / 2;
    const parts: string[] = [];
    grid.forEach((r, ri) => {
      const baseY = curY + rowHeights[ri].asc;
      let curX = 0;
      r.forEach((cell, ci) => {
        const cx = curX + (colW[ci] - cell.width) / 2;
        parts.push(`<g transform="translate(${cx.toFixed(1)}, ${baseY.toFixed(1)})">${cell.svg}</g>`);
        curX += colW[ci] + colGap;
      });
      curY += rowHeights[ri].asc + rowHeights[ri].desc + rowGap;
    });
    return { svg: `<g>${parts.join('')}</g>`, width: totalW, ascent: totalH / 2, descent: totalH / 2 };
  }

  // Default container (`math`, `semantics`, `mrow`, `mstyle`, `mpadded`, `mtd`)
  // Support stretchy fences (`\left( ... \right)`) cleanly when wrapping tall sub-expressions like fractions!
  const filtered = childEls.filter(ch => {
    const t = ch.localName.toLowerCase();
    return t !== 'annotation' && t !== 'annotation-xml';
  });
  const boxes = filtered.map(ch => ({ el: ch, box: layoutMathMlNode(ch, fontSize, color) }));
  let maxAsc = fontSize * 0.72;
  let maxDesc = fontSize * 0.22;
  for (const { box } of boxes) {
    if (box.ascent > maxAsc) maxAsc = box.ascent;
    if (box.descent > maxDesc) maxDesc = box.descent;
  }
  const rowTotalH = maxAsc + maxDesc;
  const isTallRow = rowTotalH > fontSize * 1.45;
  let x = 0;
  const parts: string[] = [];
  for (const { el, box } of boxes) {
    const chTag = el.localName.toLowerCase();
    const chTxt = (el.textContent ?? '').trim();
    const isFence = chTag === 'mo' && (el.getAttribute('fence') === 'true' || el.getAttribute('stretchy') === 'true') && /^[()[\]{}|‖]$/.test(chTxt);
    if (isTallRow && isFence) {
      const topY = -maxAsc + 1;
      const botY = maxDesc - 1;
      const midY = (topY + botY) / 2;
      const fw = 9;
      let pathD = '';
      if (chTxt === '(') {
        pathD = `M ${(fw - 1).toFixed(1)} ${topY.toFixed(1)} Q 1.5 ${midY.toFixed(1)} ${(fw - 1).toFixed(1)} ${botY.toFixed(1)}`;
      } else if (chTxt === ')') {
        pathD = `M 1.5 ${topY.toFixed(1)} Q ${(fw - 1).toFixed(1)} ${midY.toFixed(1)} 1.5 ${botY.toFixed(1)}`;
      } else if (chTxt === '[') {
        pathD = `M ${(fw - 1).toFixed(1)} ${topY.toFixed(1)} L 2 ${topY.toFixed(1)} L 2 ${botY.toFixed(1)} L ${(fw - 1).toFixed(1)} ${botY.toFixed(1)}`;
      } else if (chTxt === ']') {
        pathD = `M 1.5 ${topY.toFixed(1)} L ${(fw - 1).toFixed(1)} ${topY.toFixed(1)} L ${(fw - 1).toFixed(1)} ${botY.toFixed(1)} L 1.5 ${botY.toFixed(1)}`;
      } else {
        pathD = `M ${(fw / 2).toFixed(1)} ${topY.toFixed(1)} L ${(fw / 2).toFixed(1)} ${botY.toFixed(1)}`;
      }
      parts.push(`<g transform="translate(${(x + 1).toFixed(1)}, 0)"><path d="${pathD}" fill="none" stroke="${color}" stroke-width="1.35" stroke-linecap="round" /></g>`);
      x += fw + 3;
      continue;
    }
    if (box.svg) parts.push(`<g transform="translate(${x.toFixed(1)}, 0)">${box.svg}</g>`);
    x += box.width;
  }
  return { svg: `<g>${parts.join('')}</g>`, width: x, ascent: maxAsc, descent: maxDesc };
}

function renderLatexToMathBox(tex: string, fontSize: number, color: string, displayMode: boolean): MathBox {
  try {
    const html = katex.renderToString(tex.trim(), {
      output: 'mathml',
      displayMode,
      throwOnError: false,
      strict: false,
    });
    const doc = new DOMParser().parseFromString(html, 'text/html');
    const mathEl = doc.querySelector('math');
    if (mathEl) {
      return layoutMathMlNode(mathEl, fontSize, color);
    }
  } catch {
    // Graceful text fallback below
  }
  const clean = tex.trim();
  const w = measureMathText(clean, fontSize, true);
  return {
    svg: `<text x="0" y="0" font-family='${MATH_SERIF_FONT}' font-size="${fontSize}" font-style="italic" fill="${color}">${escapeSvgText(clean)}</text>`,
    width: w,
    ascent: fontSize * 0.75,
    descent: fontSize * 0.25,
  };
}

interface InlineRun {
  kind: 'text' | 'bold' | 'italic' | 'code' | 'math' | 'strike';
  text: string;
}

function parseMarkdownInline(text: string): InlineRun[] {
  const runs: InlineRun[] = [];
  const tokenRe = /(\$[^$\n]+?\$|`[^`\n]+?`|\*\*[^*\n]+?\*\*|~~[^~\n]+?~~|\*[^*\n]+?\*|\[([^\]]+)\]\([^)]+\))/g;
  let last = 0;
  let m: RegExpExecArray | null;
  while ((m = tokenRe.exec(text)) !== null) {
    if (m.index > last) runs.push({ kind: 'text', text: text.slice(last, m.index) });
    const tok = m[0];
    if (tok.startsWith('$') && tok.endsWith('$')) {
      runs.push({ kind: 'math', text: tok.slice(1, -1) });
    } else if (tok.startsWith('`') && tok.endsWith('`')) {
      runs.push({ kind: 'code', text: tok.slice(1, -1) });
    } else if (tok.startsWith('**') && tok.endsWith('**')) {
      runs.push({ kind: 'bold', text: tok.slice(2, -2) });
    } else if (tok.startsWith('~~') && tok.endsWith('~~')) {
      runs.push({ kind: 'strike', text: tok.slice(2, -2) });
    } else if (tok.startsWith('*') && tok.endsWith('*')) {
      runs.push({ kind: 'italic', text: tok.slice(1, -1) });
    } else if (m[2]) {
      runs.push({ kind: 'bold', text: m[2] });
    }
    last = m.index + tok.length;
  }
  if (last < text.length) runs.push({ kind: 'text', text: text.slice(last) });
  return runs.length ? runs : [{ kind: 'text', text }];
}

function renderInlineRunsSvg(
  text: string,
  startX: number,
  startY: number,
  maxWidth: number,
  fontSize: number,
  lineHeight: number,
  theme: DiagramTheme,
  align: 'left' | 'center' | 'right' = 'left',
  overrideColor?: string,
): { svg: string; height: number; width: number } {
  const p = DIAGRAM_PALETTES[theme];
  const ink = overrideColor ?? p.ink;
  const runs = parseMarkdownInline(text);

  type Atom =
    | { kind: 'text' | 'bold' | 'italic' | 'strike'; text: string; w: number; asc: number; desc: number }
    | { kind: 'code'; text: string; w: number; asc: number; desc: number }
    | { kind: 'math'; box: MathBox; w: number; asc: number; desc: number };

  const atoms: Atom[] = [];
  for (const run of runs) {
    if (run.kind === 'math') {
      const box = renderLatexToMathBox(run.text, fontSize * 1.04, p.series[0], false);
      atoms.push({ kind: 'math', box, w: box.width + 4, asc: box.ascent, desc: box.descent });
    } else if (run.kind === 'code') {
      const w = measureTextWidth(run.text, fontSize * 0.88, 500, true) + 12;
      atoms.push({ kind: 'code', text: run.text, w: w + 2, asc: fontSize * 0.82, desc: fontSize * 0.25 });
    } else {
      const parts = run.text.match(/[\u4e00-\u9fff\u3000-\u303f\uff00-\uffef]|[^\s\u4e00-\u9fff]+|\s+/g) ?? [run.text];
      for (const seg of parts) {
        const w = measureTextWidth(seg, fontSize, run.kind === 'bold' ? 700 : 400);
        atoms.push({ kind: run.kind, text: seg, w, asc: fontSize * 0.8, desc: fontSize * 0.25 });
      }
    }
  }

  // Word-wrap atoms into lines
  const lines: Atom[][] = [[]];
  let curLineW = 0;
  for (const atom of atoms) {
    if (curLineW > 0 && curLineW + atom.w > maxWidth) {
      if (atom.kind === 'text' && /^\s+$/.test(atom.text)) continue;
      lines.push([atom]);
      curLineW = atom.w;
    } else {
      if (curLineW === 0 && atom.kind === 'text' && /^\s+$/.test(atom.text)) continue;
      lines[lines.length - 1].push(atom);
      curLineW += atom.w;
    }
  }

  const out: string[] = [];
  let y = startY;
  let maxUsedW = 0;

  for (const line of lines) {
    const lw = line.reduce((acc, a) => acc + a.w, 0);
    maxUsedW = Math.max(maxUsedW, lw);
    const maxAsc = Math.max(fontSize * 0.82, ...line.map(a => a.asc));
    const maxDesc = Math.max(fontSize * 0.28, ...line.map(a => a.desc));
    const baselineY = y + maxAsc;
    let x = align === 'center' ? startX + (maxWidth - lw) / 2
      : align === 'right' ? startX + maxWidth - lw
        : startX;

    for (const atom of line) {
      if (atom.kind === 'math') {
        out.push(`<g transform="translate(${(x + 2).toFixed(1)}, ${baselineY.toFixed(1)})">${atom.box.svg}</g>`);
      } else if (atom.kind === 'code') {
        const cw = atom.w - 2;
        out.push(`<rect x="${x.toFixed(1)}" y="${(baselineY - fontSize * 0.86).toFixed(1)}" width="${cw.toFixed(1)}" height="${(fontSize * 1.18).toFixed(1)}" rx="4" fill="${p.subtle}" stroke="${p.grid}" stroke-width="0.8" />`);
        out.push(`<text x="${(x + 6).toFixed(1)}" y="${baselineY.toFixed(1)}" font-family='${DIAGRAM_MONO_FAMILY}' font-size="${(fontSize * 0.88).toFixed(1)}" font-weight="500" fill="${p.series[0]}">${escapeSvgText(atom.text)}</text>`);
      } else {
        const fw = atom.kind === 'bold' ? ' font-weight="700"' : '';
        const fs = atom.kind === 'italic' ? ' font-style="italic"' : '';
        const td = atom.kind === 'strike' ? ' text-decoration="line-through" opacity="0.65"' : '';
        out.push(`<text x="${x.toFixed(1)}" y="${baselineY.toFixed(1)}" font-size="${fontSize}"${fw}${fs}${td} fill="${ink}">${escapeSvgText(atom.text)}</text>`);
      }
      x += atom.w;
    }
    y += Math.max(lineHeight, maxAsc + maxDesc + 6);
  }

  return { svg: out.join('\n'), height: Math.max(lineHeight, y - startY), width: maxUsedW };
}

export function renderMarkdownSvg(source: string, theme: DiagramTheme): string {
  const p = DIAGRAM_PALETTES[theme];
  const lines = source.replace(/\r\n?/g, '\n').split('\n');
  const cardW = 780;
  const padX = 44;
  const contentW = cardW - padX * 2;
  let y = 42;
  const out: string[] = [];

  let i = 0;
  while (i < lines.length) {
    const raw = lines[i];
    const trimmed = raw.trim();

    if (!trimmed) { i += 1; continue; }

    // 1. Horizontal Rule
    if (/^(?:-{3,}|\*{3,}|_{3,})$/.test(trimmed)) {
      y += 6;
      out.push(`<line x1="${padX}" y1="${y.toFixed(1)}" x2="${padX + contentW}" y2="${y.toFixed(1)}" stroke="${p.grid}" stroke-width="1.2" />`);
      y += 16;
      i += 1;
      continue;
    }

    // 2. Display Math Block: `$$ ... $$` (single-line or multi-line)
    if (trimmed.startsWith('$$')) {
      let tex = '';
      if (trimmed.length > 4 && trimmed.endsWith('$$')) {
        tex = trimmed.slice(2, -2).trim();
        i += 1;
      } else {
        const buf: string[] = [];
        const firstRest = trimmed.slice(2).trim();
        if (firstRest) buf.push(firstRest);
        i += 1;
        while (i < lines.length && !lines[i].trim().endsWith('$$')) {
          buf.push(lines[i]);
          i += 1;
        }
        if (i < lines.length) {
          const endPart = lines[i].trim().slice(0, -2).trim();
          if (endPart) buf.push(endPart);
          i += 1;
        }
        tex = buf.join('\n').trim();
      }
      const box = renderLatexToMathBox(tex, 18.5, p.ink, true);
      const boxPadY = 18;
      const boxH = Math.max(54, box.ascent + box.descent + boxPadY * 2);
      const scale = box.width > contentW - 44 ? (contentW - 44) / box.width : 1;
      const drawW = box.width * scale;
      const mx = padX + (contentW - drawW) / 2;
      const my = y + boxPadY + box.ascent * scale;
      out.push(`<rect x="${padX}" y="${y.toFixed(1)}" width="${contentW}" height="${boxH.toFixed(1)}" rx="10" fill="${p.surfaces[0]}" fill-opacity="${theme === 'dark' ? '0.45' : '0.55'}" stroke="${p.strokes[0]}" stroke-opacity="0.32" stroke-width="1.1" />`);
      out.push(`<g transform="translate(${mx.toFixed(1)}, ${my.toFixed(1)}) scale(${scale.toFixed(3)})">${box.svg}</g>`);
      y += boxH + 16;
      continue;
    }

    // 3. Fenced Code Block
    const fenceM = trimmed.match(/^`{3,}\s*([a-zA-Z0-9_+-]*)\s*$/);
    if (fenceM) {
      const lang = fenceM[1] || 'code';
      const codeLines: string[] = [];
      i += 1;
      while (i < lines.length && !/^`{3,}\s*$/.test(lines[i].trim())) {
        codeLines.push(lines[i]);
        i += 1;
      }
      if (i < lines.length) i += 1;
      const lh = 19;
      const maxCodeW = contentW - 32;
      const wrappedCodeLines: string[] = [];
      for (const rawLine of codeLines) {
        if (!rawLine) { wrappedCodeLines.push(''); continue; }
        if (measureTextWidth(rawLine, 12, 400, true) <= maxCodeW) {
          wrappedCodeLines.push(rawLine);
          continue;
        }
        // Monospace-accurate hard-wrap that also breaks long unbroken identifiers
        let current = '';
        for (const ch of Array.from(rawLine)) {
          const candidate = current + ch;
          if (current && measureTextWidth(candidate, 12, 400, true) > maxCodeW) {
            wrappedCodeLines.push(current);
            current = ch;
          } else {
            current = candidate;
          }
        }
        if (current) wrappedCodeLines.push(current);
      }
      const headerBarH = 26;
      const boxH = Math.max(54, headerBarH + wrappedCodeLines.length * lh + 20);
      const codeBg = theme === 'dark' ? '#0D1016' : p.subtle;
      out.push(`<rect x="${padX}" y="${y.toFixed(1)}" width="${contentW}" height="${boxH.toFixed(1)}" rx="10" fill="${codeBg}" stroke="${p.grid}" stroke-width="1.15" />`);
      out.push(`<line x1="${padX}" y1="${(y + headerBarH).toFixed(1)}" x2="${padX + contentW}" y2="${(y + headerBarH).toFixed(1)}" stroke="${p.grid}" stroke-opacity="0.6" stroke-width="0.9" />`);
      const badgeW = measureTextWidth(lang, 10, 700, true) + 14;
      out.push(`<rect x="${(padX + contentW - badgeW - 10).toFixed(1)}" y="${(y + 4).toFixed(1)}" width="${badgeW.toFixed(1)}" height="18" rx="5" fill="${p.card}" stroke="${p.grid}" stroke-width="0.9" />`);
      out.push(`<text x="${(padX + contentW - badgeW / 2 - 10).toFixed(1)}" y="${(y + 13).toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-family='${DIAGRAM_MONO_FAMILY}' font-size="10" font-weight="700" fill="${p.muted}">${escapeSvgText(lang)}</text>`);
      wrappedCodeLines.forEach((cl, idx) => {
        out.push(`<text x="${padX + 16}" y="${(y + headerBarH + 17 + idx * lh).toFixed(1)}" xml:space="preserve" font-family='${DIAGRAM_MONO_FAMILY}' font-size="12" fill="${p.ink}">${escapeSvgText(cl)}</text>`);
      });
      y += boxH + 16;
      continue;
    }

    // 4. Headings (`#` .. `####`)
    const headM = trimmed.match(/^(#{1,4})\s+(.+)$/);
    if (headM) {
      const level = headM[1].length;
      const text = headM[2].trim();
      const size = level === 1 ? 23 : level === 2 ? 17.5 : level === 3 ? 15 : 13.5;
      const lh = size * 1.42;
      if (y > 46) y += level === 1 ? 10 : 8;
      const wrapped = wrapTextLines(text, contentW, size, 700);
      wrapped.forEach((line, idx) => {
        out.push(`<text x="${padX}" y="${(y + size * 0.85 + idx * lh).toFixed(1)}" font-size="${size}" font-weight="700" fill="${p.ink}">${escapeSvgText(line)}</text>`);
      });
      y += wrapped.length * lh;
      if (level === 1) {
        out.push(`<line x1="${padX}" y1="${(y + 4).toFixed(1)}" x2="${padX + contentW}" y2="${(y + 4).toFixed(1)}" stroke="${p.series[0]}" stroke-opacity="0.35" stroke-width="1.6" />`);
        y += 14;
      } else {
        y += 6;
      }
      i += 1;
      continue;
    }

    // 5. GFM Table
    if (trimmed.startsWith('|') && i + 1 < lines.length && /^\s*\|[\s:|-]+\|\s*$/.test(lines[i + 1])) {
      const parseRow = (row: string) => row.trim().replace(/^\|/, '').replace(/\|$/, '').split('|').map(c => c.trim());
      const headers = parseRow(trimmed);
      const sepCells = parseRow(lines[i + 1]);
      const aligns: Array<'left' | 'center' | 'right'> = headers.map((_, ci) => {
        const s = (sepCells[ci] ?? '').trim();
        if (s.startsWith(':') && s.endsWith(':')) return 'center';
        if (s.endsWith(':')) return 'right';
        return 'left';
      });
      i += 2;
      const bodyRows: string[][] = [];
      while (i < lines.length && lines[i].trim().startsWith('|')) {
        bodyRows.push(parseRow(lines[i]));
        i += 1;
      }
      const cols = headers.length;
      const colW = contentW / Math.max(1, cols);
      const headerH = 36;
      const measuredRows = bodyRows.map((row) => {
        let maxCellH = 18;
        const cells = row.slice(0, cols).map((cell, ci) => {
          const r = renderInlineRunsSvg(cell, padX + ci * colW + 12, 0, Math.max(36, colW - 24), 12.5, 18, theme, aligns[ci]);
          if (r.height > maxCellH) maxCellH = r.height;
          return { cell, ci };
        });
        return { cells, rowH: Math.max(34, Math.ceil(maxCellH + 16)) };
      });
      const tableH = headerH + measuredRows.reduce((acc, r) => acc + r.rowH, 0);
      const clipId = `md-tbl-${++multiEngineIdSeq}-${i}`;
      out.push(`<defs><clipPath id="${clipId}"><rect x="${padX}" y="${y.toFixed(1)}" width="${contentW}" height="${tableH.toFixed(1)}" rx="9" /></clipPath></defs>`);
      out.push(`<g clip-path="url(#${clipId})">`);
      out.push(`<rect x="${padX}" y="${y.toFixed(1)}" width="${contentW}" height="${headerH}" fill="${p.surfaces[0]}" />`);
      let ry = y + headerH;
      measuredRows.forEach((measured, ri) => {
        const curH = measured.rowH;
        out.push(`<rect x="${padX}" y="${ry.toFixed(1)}" width="${contentW}" height="${curH}" fill="${ri % 2 === 0 ? p.card : p.subtle}" />`);
        out.push(`<line x1="${padX}" y1="${ry.toFixed(1)}" x2="${padX + contentW}" y2="${ry.toFixed(1)}" stroke="${p.grid}" stroke-width="0.9" />`);
        measured.cells.forEach(({ cell, ci }) => {
          const rendered = renderInlineRunsSvg(cell, padX + ci * colW + 12, ry + 8, Math.max(36, colW - 24), 12.5, 18, theme, aligns[ci]);
          out.push(rendered.svg);
        });
        ry += curH;
      });
      headers.forEach((hdr, ci) => {
        const tx = aligns[ci] === 'center' ? padX + ci * colW + colW / 2
          : aligns[ci] === 'right' ? padX + (ci + 1) * colW - 12
            : padX + ci * colW + 12;
        const anchor = aligns[ci] === 'center' ? 'middle' : aligns[ci] === 'right' ? 'end' : 'start';
        out.push(`<text x="${tx.toFixed(1)}" y="${(y + headerH / 2).toFixed(1)}" text-anchor="${anchor}" dominant-baseline="central" font-size="12.5" font-weight="700" fill="${p.ink}">${escapeSvgText(hdr)}</text>`);
      });
      for (let c = 1; c < cols; c++) {
        const vx = padX + c * colW;
        out.push(`<line x1="${vx.toFixed(1)}" y1="${y.toFixed(1)}" x2="${vx.toFixed(1)}" y2="${(y + tableH).toFixed(1)}" stroke="${p.grid}" stroke-width="0.85" />`);
      }
      out.push(`</g>`);
      out.push(`<rect x="${padX}" y="${y.toFixed(1)}" width="${contentW}" height="${tableH.toFixed(1)}" rx="9" fill="none" stroke="${p.strokes[0]}" stroke-opacity="0.48" stroke-width="1.2" />`);
      y += tableH + 18;
      continue;
    }

    // 6. Blockquote (`> ...`)
    if (trimmed.startsWith('>')) {
      const qLines: string[] = [];
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        qLines.push(lines[i].trim().replace(/^>\s?/, ''));
        i += 1;
      }
      const qText = qLines.join(' ');
      const rendered = renderInlineRunsSvg(qText, padX + 18, y + 10, contentW - 30, 13, 21, theme, 'left', p.muted);
      const qH = rendered.height + 20;
      out.push(`<rect x="${padX}" y="${y.toFixed(1)}" width="${contentW}" height="${qH.toFixed(1)}" rx="8" fill="${p.surfaces[2]}" fill-opacity="${theme === 'dark' ? '0.32' : '0.45'}" />`);
      out.push(`<rect x="${padX}" y="${y.toFixed(1)}" width="3.5" height="${qH.toFixed(1)}" rx="1.75" fill="${p.series[2]}" />`);
      out.push(rendered.svg);
      y += qH + 14;
      continue;
    }

    // 7. Lists & Task Checklists
    const taskM = trimmed.match(/^[-*+]\s+\[([ xX])\]\s+(.+)$/);
    const bulletM = trimmed.match(/^[-*+]\s+(.+)$/);
    const numM = trimmed.match(/^(\d+)\.\s+(.+)$/);
    if (taskM || bulletM || numM) {
      const itemText = taskM ? taskM[2] : bulletM ? bulletM[1] : numM![2];
      const rendered = renderInlineRunsSvg(itemText, padX + 26, y, contentW - 28, 13.5, 22, theme);
      if (taskM) {
        const checked = taskM[1].toLowerCase() === 'x';
        out.push(`<rect x="${padX + 4}" y="${(y + 2).toFixed(1)}" width="14" height="14" rx="3.5" fill="${checked ? p.series[1] : p.card}" stroke="${checked ? p.series[1] : p.border}" stroke-width="1.3" />`);
        if (checked) {
          out.push(`<path d="M ${padX + 7.2} ${(y + 9.2).toFixed(1)} L ${padX + 10} ${(y + 12).toFixed(1)} L ${padX + 14.8} ${(y + 6.2).toFixed(1)}" fill="none" stroke="#FFFFFF" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" />`);
        }
      } else if (bulletM) {
        out.push(`<circle cx="${padX + 11}" cy="${(y + 9).toFixed(1)}" r="3" fill="${p.series[0]}" />`);
      } else if (numM) {
        out.push(`<text x="${padX + 18}" y="${(y + 11.5).toFixed(1)}" text-anchor="end" font-size="12.5" font-weight="700" fill="${p.series[0]}">${escapeSvgText(numM[1])}.</text>`);
      }
      out.push(rendered.svg);
      y += rendered.height + 6;
      i += 1;
      continue;
    }

    // 8. Standard Paragraph (merge consecutive plain lines)
    const paraLines: string[] = [trimmed];
    i += 1;
    while (i < lines.length) {
      const next = lines[i].trim();
      if (!next || /^#{1,4}\s|^`{3,}|^\$\$|^>|^\|.+\||^[-*+]\s|^\d+\.\s|^(?:-{3,}|\*{3,})$/.test(next)) break;
      paraLines.push(next);
      i += 1;
    }
    const rendered = renderInlineRunsSvg(paraLines.join(' '), padX, y, contentW, 13.5, 22, theme);
    out.push(rendered.svg);
    y += rendered.height + 12;
  }

  const totalH = Math.max(220, Math.ceil(y + 28));
  return `<svg xmlns="http://www.w3.org/2000/svg" data-diagram-theme="${theme}" viewBox="0 0 ${cardW} ${totalH}" width="${cardW}" height="${totalH}" preserveAspectRatio="xMidYMid meet" font-family='${DIAGRAM_FONT_FAMILY}'>
<rect data-diagram-bg="true" x="0" y="0" width="${cardW}" height="${totalH}" fill="${p.bg}" stroke="none" />
<rect x="14" y="14" width="${cardW - 28}" height="${totalH - 28}" rx="14" fill="${p.card}" stroke="${p.grid}" stroke-width="1.2" />
${out.join('\n')}
</svg>`;
}
