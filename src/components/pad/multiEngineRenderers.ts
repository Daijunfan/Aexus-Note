/**
 * Offline Multi-Engine Diagram Renderers & Transpilers:
 * - Graphviz DOT (genuine offline WASM via lazy-loaded `@viz-js/viz`)
 * - PlantUML (100% offline transpiler supporting @startmindmap, @startwbs, Use Case, Sequence, Class, State, Component/Activity)
 * - D2 (100% offline declarative architecture transpiler supporting containers, shapes & arrows)
 * - Raw SVG (DOMPurify-sanitized vector rendering with explicit bounds & clean theme framing)
 */
import DOMPurify from 'dompurify';
import {
  DIAGRAM_FONT_FAMILY,
  DIAGRAM_PALETTES,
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
  return /^(?:strict\s+)?(?:di)?graph\b[\s\S]*\{?/i.test(cleaned)
    && code.includes('{')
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

export function isD2Code(code: string): boolean {
  const lines = code
    .split('\n')
    .map(l => l.trim())
    .filter(l => l && !l.startsWith('#'));
  if (!lines.length) return false;
  // Reject Mermaid / DOT / PlantUML / SVG / UseCase keywords explicitly
  const first = lines[0];
  if (/^(?:flowchart|graph|sequenceDiagram|classDiagram|erDiagram|stateDiagram|C4|requirementDiagram|gitGraph|gantt|timeline|packet|mindmap|block|journey|quadrantChart|xychart|sankey|pie|usecaseDiagram|@start|strict\s+digraph|digraph|<svg)/i.test(first)) {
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

async function getViz() {
  if (!vizInstancePromise) {
    vizInstancePromise = import('@viz-js/viz').then(m => m.instance());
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

  // Harmonize clusters (`g.cluster > polygon`) with subtle semantic tints unless explicitly filled by user
  svgEl.querySelectorAll('g.cluster').forEach((cluster, idx) => {
    const poly = cluster.querySelector<SVGPolygonElement>(':scope > polygon');
    if (!poly) return;
    const fill = poly.getAttribute('fill');
    if (!fill || fill === 'none' || fill === 'transparent') {
      poly.setAttribute('fill', p.surfaces[idx % p.surfaces.length]);
      poly.setAttribute('fill-opacity', p.dark ? '0.24' : '0.42');
      poly.setAttribute('stroke', p.strokes[idx % p.strokes.length]);
      poly.setAttribute('stroke-opacity', '0.55');
      poly.setAttribute('stroke-width', '1.3');
    }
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

  return new XMLSerializer().serializeToString(svgEl);
}

/* ============================================================================
 * 3. RAW SVG SANITIZER & FRAMER
 * ========================================================================== */

export function renderRawSvg(source: string, theme: DiagramTheme): string {
  const cleaned = source.trim().replace(/^<\?xml[\s\S]*?\?>\s*/i, '');
  const sanitized = DOMPurify.sanitize(cleaned, {
    USE_PROFILES: { svg: true, svgFilters: true },
    ADD_TAGS: ['use'],
    FORBID_TAGS: ['script', 'foreignObject'],
    FORBID_ATTR: ['onload', 'onerror', 'onclick', 'onmouseover'],
  });
  const doc = new DOMParser().parseFromString(sanitized, 'image/svg+xml');
  const svg = doc.querySelector('svg');
  if (!svg || doc.querySelector('parsererror')) {
    throw new Error('Invalid SVG markup');
  }
  const vb = svg.getAttribute('viewBox');
  let w = parseFloat(svg.getAttribute('width') || '');
  let h = parseFloat(svg.getAttribute('height') || '');
  if (vb) {
    const nums = vb.trim().split(/[\s,]+/).map(Number).filter(Number.isFinite);
    if (nums.length === 4 && nums[2] > 0 && nums[3] > 0) {
      if (!Number.isFinite(w) || w <= 0) w = nums[2];
      if (!Number.isFinite(h) || h <= 0) h = nums[3];
    }
  }
  if (!Number.isFinite(w) || w <= 0) w = 800;
  if (!Number.isFinite(h) || h <= 0) h = 560;
  if (!vb) svg.setAttribute('viewBox', `0 0 ${w} ${h}`);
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
  if (/^\s*(?:participant|actor|boundary|control|entity|database|queue|autonumber)\b/im.test(joined)
    || /^\s*\w+\s*(?:-->|->|->>|-->>)\s*\w+\s*:/im.test(joined)) {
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
  if (/\[\*\]\s*-->/.test(joined) || /^\s*state\s+/im.test(joined)) {
    const out = ['stateDiagram-v2'];
    for (const l of bodyLines) {
      if (/^title\s+/i.test(l)) continue;
      out.push(`  ${l.replace(/\s*->\s*/g, ' --> ')}`);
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

  for (const rawLine of lines) {
    const line = rawLine.replace(/#.*$/, '').trim();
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
