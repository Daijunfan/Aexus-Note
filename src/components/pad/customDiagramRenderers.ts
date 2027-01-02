/**
 * Bespoke Publication-Grade SVG Renderers for standard Mermaid syntaxes whose built-in
 * Mermaid SVG layouts are visually subpar (mindmap, journey, xychart, pie, timeline,
 * packet, quadrantChart). Every renderer parses standard Mermaid DSL natively and
 * returns `null` on unsupported/exotic directives so the caller falls back cleanly.
 */
import {
  DIAGRAM_FONT_FAMILY,
  DIAGRAM_MONO_FAMILY,
  DIAGRAM_PALETTES,
  escapeSvgText,
  measureTextWidth,
  wrapTextLines,
  type DiagramTheme,
} from './diagramThemes';

let customSvgIdSeq = 0;

function wrapSvg(width: number, height: number, theme: DiagramTheme, body: string): string {
  const p = DIAGRAM_PALETTES[theme];
  const w = Math.ceil(width);
  const h = Math.ceil(height);
  return `<svg xmlns="http://www.w3.org/2000/svg" data-diagram-theme="${theme}" viewBox="0 0 ${w} ${h}" width="${w}" height="${h}" preserveAspectRatio="xMidYMid meet" font-family='${DIAGRAM_FONT_FAMILY}'>
<rect data-diagram-bg="true" x="0" y="0" width="${w}" height="${h}" fill="${p.bg}" stroke="none" />
${body}
</svg>`;
}

function renderMultilineText(
  lines: string[],
  x: number,
  centerY: number,
  lineHeight: number,
  attrs: string,
): string {
  const totalH = (lines.length - 1) * lineHeight;
  const startY = centerY - totalH / 2;
  if (lines.length === 1) {
    return `<text x="${x.toFixed(1)}" y="${startY.toFixed(1)}" dominant-baseline="central" ${attrs}>${escapeSvgText(lines[0])}</text>`;
  }
  const tspans = lines
    .map((line, idx) => `<tspan x="${x.toFixed(1)}" y="${(startY + idx * lineHeight).toFixed(1)}" dominant-baseline="central">${escapeSvgText(line)}</tspan>`)
    .join('');
  return `<text ${attrs}>${tspans}</text>`;
}

/* ============================================================================
 * 1. PUBLICATION-GRADE BALANCED HORIZONTAL BÉZIER MIND MAP (replaces dead-spider Mermaid mindmap)
 * ========================================================================== */

interface MindNode {
  label: string;
  shape: 'pill' | 'rect' | 'hex' | 'circle' | 'plain';
  depth: number;
  children: MindNode[];
  branchIndex: number;
  lines: string[];
  width: number;
  height: number;
  subtreeH: number;
  x: number;
  y: number;
  side: 'center' | 'left' | 'right';
}

function stripMindNodeSyntax(raw: string): { label: string; shape: MindNode['shape'] } {
  let s = raw.trim();
  // Strip optional Mermaid mindmap prefix ID like `root((Text))` or `id[Text]`
  const shapes: Array<[RegExp, MindNode['shape']]> = [
    [/^(?:[A-Za-z0-9_-]+)?\(\(([\s\S]+)\)\)$/, 'circle'],
    [/^(?:[A-Za-z0-9_-]+)?\)\)(([\s\S]+))\(\($/, 'pill'],
    [/^(?:[A-Za-z0-9_-]+)?\{\{([\s\S]+)\}\}$/, 'hex'],
    [/^(?:[A-Za-z0-9_-]+)?\[([\s\S]+)\]$/, 'rect'],
    [/^(?:[A-Za-z0-9_-]+)?\(([\s\S]+)\)$/, 'pill'],
  ];
  for (const [re, shape] of shapes) {
    const m = s.match(re);
    if (m) {
      s = m[1].trim();
      if ((s.startsWith('"') && s.endsWith('"')) || (s.startsWith('`') && s.endsWith('`'))) {
        s = s.slice(1, -1).trim();
      }
      return { label: s, shape };
    }
  }
  if ((s.startsWith('"') && s.endsWith('"')) || (s.startsWith('`') && s.endsWith('`'))) {
    s = s.slice(1, -1).trim();
  }
  return { label: s, shape: 'plain' };
}

export function renderMindMapSvg(source: string, theme: DiagramTheme): string | null {
  const rawLines = source.replace(/\r\n?/g, '\n').split('\n');
  const contentLines: Array<{ indent: number; text: string }> = [];
  let sawHeader = false;

  for (const line of rawLines) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith('%%')) continue;
    if (!sawHeader) {
      if (!/^mindmap\b/i.test(trimmed)) return null;
      sawHeader = true;
      continue;
    }
    if (/^::icon\(/i.test(trimmed) || /^:::/.test(trimmed)) continue;
    const expanded = line.replace(/\t/g, '  ');
    const indent = expanded.length - expanded.trimStart().length;
    contentLines.push({ indent, text: trimmed });
  }

  if (!sawHeader || contentLines.length === 0) return null;

  // Build tree from indentation
  const stack: Array<{ indent: number; node: MindNode }> = [];
  let root: MindNode | null = null;

  for (const entry of contentLines) {
    const { label, shape } = stripMindNodeSyntax(entry.text);
    if (!label) continue;
    const node: MindNode = {
      label,
      shape,
      depth: 0,
      children: [],
      branchIndex: 0,
      lines: [label],
      width: 0,
      height: 0,
      subtreeH: 0,
      x: 0,
      y: 0,
      side: 'center',
    };
    while (stack.length > 0 && stack[stack.length - 1].indent >= entry.indent) {
      stack.pop();
    }
    if (stack.length === 0) {
      if (root) return null; // Multiple roots — fall back to Mermaid
      root = node;
    } else {
      const parent = stack[stack.length - 1].node;
      node.depth = parent.depth + 1;
      parent.children.push(node);
    }
    stack.push({ indent: entry.indent, node });
  }

  if (!root) return null;

  // Assign branch index & compute exact node box dimensions
  const assignMetrics = (node: MindNode, branchIdx: number) => {
    node.branchIndex = branchIdx;
    const fontSize = node.depth === 0 ? 15.5 : node.depth === 1 ? 13.5 : 12.5;
    const fontWeight = node.depth === 0 ? 700 : node.depth === 1 ? 600 : 500;
    const maxTextW = node.depth === 0 ? 190 : node.depth === 1 ? 185 : 210;
    node.lines = wrapTextLines(node.label, maxTextW, fontSize, fontWeight);
    const maxLineW = Math.max(...node.lines.map(l => measureTextWidth(l, fontSize, fontWeight)));
    const padX = node.depth === 0 ? 28 : node.depth === 1 ? 20 : 14;
    const padY = node.depth === 0 ? 14 : node.depth === 1 ? 9 : 7;
    const lineH = fontSize * 1.38;
    node.width = Math.max(node.depth === 0 ? 118 : 74, Math.ceil(maxLineW + padX * 2));
    node.height = Math.ceil(node.lines.length * lineH + padY * 2);

    const vGap = node.depth === 0 ? 28 : node.depth === 1 ? 16 : 12;
    if (node.children.length === 0) {
      node.subtreeH = node.height;
    } else {
      let sum = 0;
      node.children.forEach((child, i) => {
        assignMetrics(child, node.depth === 0 ? i : branchIdx);
        sum += child.subtreeH;
      });
      sum += vGap * (node.children.length - 1);
      node.subtreeH = Math.max(node.height, sum);
    }
  };
  assignMetrics(root, 0);

  // Balance top-level branches cleanly between Right and Left sides (like XMind / academic taxonomy)
  const rightBranches: MindNode[] = [];
  const leftBranches: MindNode[] = [];
  if (root.children.length <= 2) {
    rightBranches.push(...root.children);
  } else {
    // Greedy height-balanced split preserving reading order
    let rightH = 0;
    let leftH = 0;
    const half = Math.ceil(root.children.length / 2);
    root.children.forEach((child, idx) => {
      if (idx < half) {
        rightBranches.push(child);
        rightH += child.subtreeH;
      } else {
        leftBranches.push(child);
        leftH += child.subtreeH;
      }
    });
    // Rebalance if one side is much heavier
    while (rightBranches.length > 1 && rightH - leftH > rightBranches[rightBranches.length - 1].subtreeH) {
      const moved = rightBranches.pop()!;
      leftBranches.unshift(moved);
      rightH -= moved.subtreeH;
      leftH += moved.subtreeH;
    }
  }

  const branchGap = 30;
  const hGapForDepth = (depth: number) => (depth === 1 ? 74 : depth === 2 ? 56 : 44);

  const stackHeight = (nodes: MindNode[]) =>
    nodes.length === 0 ? 0 : nodes.reduce((s, n) => s + n.subtreeH, 0) + branchGap * (nodes.length - 1);

  const layoutSide = (nodes: MindNode[], side: 'left' | 'right', rootX: number, rootY: number) => {
    const totalH = stackHeight(nodes);
    let cursorY = rootY - totalH / 2;

    const placeNode = (node: MindNode, parentEdgeX: number, topY: number) => {
      node.side = side;
      const gap = hGapForDepth(node.depth);
      const cy = topY + node.subtreeH / 2;
      node.y = cy;
      node.x = side === 'right' ? parentEdgeX + gap + node.width / 2 : parentEdgeX - gap - node.width / 2;

      if (node.children.length > 0) {
        const vGap = node.depth === 1 ? 16 : 12;
        const childrenH = node.children.reduce((s, c) => s + c.subtreeH, 0) + vGap * (node.children.length - 1);
        let childY = cy - childrenH / 2;
        const nextEdgeX = side === 'right' ? node.x + node.width / 2 : node.x - node.width / 2;
        for (const child of node.children) {
          placeNode(child, nextEdgeX, childY);
          childY += child.subtreeH + vGap;
        }
      }
    };

    const rootEdgeX = side === 'right' ? rootX + root.width / 2 : rootX - root.width / 2;
    for (const branch of nodes) {
      placeNode(branch, rootEdgeX, cursorY);
      cursorY += branch.subtreeH + branchGap;
    }
  };

  root.x = 0;
  root.y = 0;
  layoutSide(rightBranches, 'right', 0, 0);
  layoutSide(leftBranches, 'left', 0, 0);

  // Measure full bounds
  let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
  const collectBounds = (n: MindNode) => {
    minX = Math.min(minX, n.x - n.width / 2);
    maxX = Math.max(maxX, n.x + n.width / 2);
    minY = Math.min(minY, n.y - n.height / 2);
    maxY = Math.max(maxY, n.y + n.height / 2);
    n.children.forEach(collectBounds);
  };
  collectBounds(root);

  const padX = 48;
  const padY = 42;
  const shiftX = padX - minX;
  const shiftY = padY - minY;
  const totalW = maxX - minX + padX * 2;
  const totalH = maxY - minY + padY * 2;

  const p = DIAGRAM_PALETTES[theme];
  const edges: string[] = [];
  const nodesSvg: string[] = [];

  const drawEdges = (parent: MindNode) => {
    for (const child of parent.children) {
      const side = child.side;
      const sx = parent.x + shiftX + (side === 'right' ? parent.width / 2 : -parent.width / 2);
      const sy = parent.y + shiftY;
      const ex = child.x + shiftX + (side === 'right' ? -child.width / 2 : child.width / 2);
      const ey = child.y + shiftY;
      const dx = Math.abs(ex - sx);
      const c1x = side === 'right' ? sx + dx * 0.52 : sx - dx * 0.52;
      const c2x = side === 'right' ? ex - dx * 0.44 : ex + dx * 0.44;
      const stroke = p.series[child.branchIndex % p.series.length];
      const sw = child.depth === 1 ? 2.6 : child.depth === 2 ? 1.75 : 1.3;
      const op = child.depth === 1 ? 0.92 : 0.72;
      edges.push(
        `<path d="M ${sx.toFixed(1)} ${sy.toFixed(1)} C ${c1x.toFixed(1)} ${sy.toFixed(1)}, ${c2x.toFixed(1)} ${ey.toFixed(1)}, ${ex.toFixed(1)} ${ey.toFixed(1)}" fill="none" stroke="${stroke}" stroke-width="${sw}" stroke-opacity="${op}" stroke-linecap="round" />`,
      );
      drawEdges(child);
    }
  };
  drawEdges(root);

  const drawNodes = (n: MindNode) => {
    const cx = n.x + shiftX;
    const cy = n.y + shiftY;
    const x = cx - n.width / 2;
    const y = cy - n.height / 2;
    const accent = p.series[n.branchIndex % p.series.length];
    const tint = p.surfaces[n.branchIndex % p.surfaces.length];
    const strokeAccent = p.strokes[n.branchIndex % p.strokes.length];

    if (n.depth === 0) {
      const rx = Math.min(22, n.height / 2);
      const rootFill = theme === 'paper' ? '#171717' : theme === 'dark' ? '#25334B' : '#1E293B';
      const rootInk = '#FFFFFF';
      const rootStroke = theme === 'dark' ? '#60A5FA' : rootFill;
      nodesSvg.push(
        `<rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${n.width}" height="${n.height}" rx="${rx}" fill="${rootFill}" stroke="${rootStroke}" stroke-width="1.8" />`,
      );
      nodesSvg.push(
        renderMultilineText(
          n.lines,
          cx,
          cy,
          21,
          `text-anchor="middle" font-size="15.5" font-weight="700" fill="${rootInk}" letter-spacing="0.01em"`,
        ),
      );
    } else if (n.depth === 1) {
      const rx = 10;
      const barW = 4;
      const barX = n.side === 'right' ? x + 1 : x + n.width - barW - 1;
      nodesSvg.push(
        `<g>
          <rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${n.width}" height="${n.height}" rx="${rx}" fill="${tint}" stroke="${strokeAccent}" stroke-width="1.4" />
          <rect x="${barX.toFixed(1)}" y="${(y + 5).toFixed(1)}" width="${barW}" height="${Math.max(8, n.height - 10)}" rx="2" fill="${accent}" />
          ${renderMultilineText(n.lines, cx + (n.side === 'right' ? 2 : -2), cy, 18.5, `text-anchor="middle" font-size="13.5" font-weight="600" fill="${p.ink}"`)}
        </g>`,
      );
    } else {
      const rx = 8;
      const leafFill = theme === 'paper' ? '#FFFFFF' : p.card;
      nodesSvg.push(
        `<g>
          <rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${n.width}" height="${n.height}" rx="${rx}" fill="${leafFill}" stroke="${strokeAccent}" stroke-opacity="${theme === 'paper' ? '0.65' : '0.42'}" stroke-width="1.15" />
          ${renderMultilineText(n.lines, cx, cy, 17, `text-anchor="middle" font-size="12.5" font-weight="500" fill="${p.ink}"`)}
        </g>`,
      );
    }
    n.children.forEach(drawNodes);
  };
  drawNodes(root);

  return wrapSvg(totalW, totalH, theme, `${edges.join('\n')}\n${nodesSvg.join('\n')}`);
}

/* ============================================================================
 * 2. PUBLICATION-GRADE SERVICE BLUEPRINT / USER JOURNEY (NO cartoon smiley sticks!)
 * ========================================================================== */

interface JourneyTask {
  section: string;
  sectionIdx: number;
  label: string;
  score: number;
  actors: string[];
}

export function renderJourneySvg(source: string, theme: DiagramTheme): string | null {
  const lines = source.replace(/\r\n?/g, '\n').split('\n').map(l => l.trim()).filter(l => l && !l.startsWith('%%'));
  if (!lines.length || !/^journey\b/i.test(lines[0])) return null;

  let title = '';
  const sections: string[] = [];
  const tasks: JourneyTask[] = [];
  const actorOrder: string[] = [];
  let curSection = '';

  for (let i = 1; i < lines.length; i++) {
    const line = lines[i];
    if (/^title\s+/i.test(line)) {
      title = line.replace(/^title\s+/i, '').trim();
      continue;
    }
    if (/^section\s+/i.test(line)) {
      curSection = line.replace(/^section\s+/i, '').trim();
      sections.push(curSection);
      continue;
    }
    const parts = line.split(':');
    if (parts.length < 2) continue;
    const label = parts[0].trim();
    const score = Number(parts[1].trim());
    if (!Number.isFinite(score)) continue;
    const actors = (parts[2] ?? '')
      .split(',')
      .map(s => s.trim())
      .filter(Boolean);
    for (const a of actors) {
      if (!actorOrder.includes(a)) actorOrder.push(a);
    }
    if (!curSection) {
      curSection = 'Stage';
      sections.push(curSection);
    }
    tasks.push({
      section: curSection,
      sectionIdx: Math.max(0, sections.length - 1),
      label,
      score: Math.max(1, Math.min(5, score)),
      actors,
    });
  }

  if (tasks.length === 0) return null;

  const p = DIAGRAM_PALETTES[theme];
  const padX = 48;
  const topY = title ? 76 : 36;
  const colW = Math.max(118, Math.min(148, 920 / tasks.length));
  const axisW = 36;
  const plotLeft = padX + axisW;
  const plotW = colW * tasks.length;
  const sectionBarH = 34;
  const taskCardY = topY + sectionBarH + 12;
  const taskCardH = 66;
  const chartTop = taskCardY + taskCardH + 26;
  const chartH = 192;
  const chartBottom = chartTop + chartH;
  const totalW = plotLeft + plotW + padX;
  const totalH = chartBottom + 44;

  const scoreToY = (score: number) => chartBottom - ((score - 1) / 4) * (chartH - 28) - 14;
  const out: string[] = [];

  // Title + Actor Legend
  if (title) {
    out.push(`<text x="${plotLeft}" y="42" font-size="18" font-weight="700" fill="${p.ink}">${escapeSvgText(title)}</text>`);
  }
  let legX = plotLeft + plotW;
  for (let i = actorOrder.length - 1; i >= 0; i--) {
    const a = actorOrder[i];
    const tw = measureTextWidth(a, 11.5, 600);
    const pillW = tw + 24;
    legX -= pillW;
    const c = p.series[i % p.series.length];
    out.push(`<rect x="${legX.toFixed(1)}" y="${(title ? 26 : 10)}" width="${pillW}" height="22" rx="11" fill="${p.card}" stroke="${p.grid}" stroke-width="1" />`);
    out.push(`<circle cx="${(legX + 11).toFixed(1)}" cy="${(title ? 37 : 21)}" r="4" fill="${c}" />`);
    out.push(`<text x="${(legX + 20).toFixed(1)}" y="${(title ? 37 : 21)}" dominant-baseline="central" font-size="11.5" font-weight="600" fill="${p.ink}">${escapeSvgText(a)}</text>`);
    legX -= 8;
  }

  // Group columns by section for clean tinted swimlane bands
  let idx = 0;
  while (idx < tasks.length) {
    const secIdx = tasks[idx].sectionIdx;
    const start = idx;
    while (idx < tasks.length && tasks[idx].sectionIdx === secIdx) idx++;
    const span = idx - start;
    const sx = plotLeft + start * colW;
    const sw = span * colW;
    const fill = p.surfaces[secIdx % p.surfaces.length];
    const accent = p.series[secIdx % p.series.length];

    // Subtle column backdrop
    out.push(`<rect x="${(sx + 3).toFixed(1)}" y="${topY}" width="${(sw - 6).toFixed(1)}" height="${(chartBottom - topY)}" rx="10" fill="${fill}" fill-opacity="${theme === 'dark' ? '0.26' : '0.42'}" />`);
    // Section pill header
    out.push(`<rect x="${(sx + 3).toFixed(1)}" y="${topY}" width="${(sw - 6).toFixed(1)}" height="${sectionBarH}" rx="10" fill="${fill}" stroke="${accent}" stroke-opacity="0.35" stroke-width="1.2" />`);
    out.push(`<text x="${(sx + sw / 2).toFixed(1)}" y="${(topY + sectionBarH / 2).toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="13" font-weight="700" fill="${p.ink}">${escapeSvgText(tasks[start].section)}</text>`);
  }

  // Horizontal score gridlines (1..5)
  for (let s = 1; s <= 5; s++) {
    const gy = scoreToY(s);
    out.push(`<line x1="${plotLeft}" y1="${gy.toFixed(1)}" x2="${(plotLeft + plotW).toFixed(1)}" y2="${gy.toFixed(1)}" stroke="${p.grid}" stroke-width="1" stroke-dasharray="${s === 3 ? 'none' : '4 4'}" />`);
    out.push(`<text x="${(plotLeft - 12).toFixed(1)}" y="${gy.toFixed(1)}" text-anchor="end" dominant-baseline="central" font-size="11" font-family='${DIAGRAM_MONO_FAMILY}' fill="${p.muted}">${s}</text>`);
  }

  // Task cards
  const points: Array<{ x: number; y: number; task: JourneyTask }> = [];
  tasks.forEach((task, i) => {
    const cx = plotLeft + (i + 0.5) * colW;
    const cy = scoreToY(task.score);
    points.push({ x: cx, y: cy, task });

    const cw = colW - 16;
    const cx0 = cx - cw / 2;
    const accent = p.series[task.sectionIdx % p.series.length];
    out.push(`<rect x="${cx0.toFixed(1)}" y="${taskCardY}" width="${cw.toFixed(1)}" height="${taskCardH}" rx="8" fill="${p.card}" stroke="${p.grid}" stroke-width="1.2" />`);
    const labelLines = wrapTextLines(task.label, cw - 14, 12.5, 600).slice(0, 2);
    out.push(renderMultilineText(labelLines, cx, taskCardY + 23, 15.5, `text-anchor="middle" font-size="12.5" font-weight="600" fill="${p.ink}"`));

    // Actor color dots + initials inside card bottom
    if (task.actors.length > 0) {
      const dotRowW = task.actors.length * 14 - 4;
      let dx = cx - dotRowW / 2 + 4;
      for (const a of task.actors) {
        const ai = actorOrder.indexOf(a);
        const ac = p.series[(ai >= 0 ? ai : 0) % p.series.length];
        out.push(`<circle cx="${dx.toFixed(1)}" cy="${taskCardY + taskCardH - 13}" r="4.2" fill="${ac}" />`);
        dx += 14;
      }
    }
    // Delicate guide drop-line from card to curve dot
    out.push(`<line x1="${cx.toFixed(1)}" y1="${taskCardY + taskCardH}" x2="${cx.toFixed(1)}" y2="${(cy - 8).toFixed(1)}" stroke="${accent}" stroke-opacity="0.28" stroke-width="1.2" stroke-dasharray="3 3" />`);
  });

  // Smooth Bézier experience curve + soft area fill
  if (points.length >= 2) {
    let d = `M ${points[0].x.toFixed(1)} ${points[0].y.toFixed(1)}`;
    for (let i = 1; i < points.length; i++) {
      const prev = points[i - 1];
      const cur = points[i];
      const midX = ((prev.x + cur.x) / 2).toFixed(1);
      d += ` C ${midX} ${prev.y.toFixed(1)}, ${midX} ${cur.y.toFixed(1)}, ${cur.x.toFixed(1)} ${cur.y.toFixed(1)}`;
    }
    const areaD = `${d} L ${points[points.length - 1].x.toFixed(1)} ${chartBottom} L ${points[0].x.toFixed(1)} ${chartBottom} Z`;
    const curveColor = p.series[0];
    out.push(`<path d="${areaD}" fill="${curveColor}" fill-opacity="${theme === 'dark' ? '0.16' : '0.09'}" stroke="none" />`);
    out.push(`<path d="${d}" fill="none" stroke="${curveColor}" stroke-width="2.6" stroke-linecap="round" />`);
  }

  // Crisp data point rings + non-colliding score badges
  for (const pt of points) {
    const accent = p.series[pt.task.sectionIdx % p.series.length];
    out.push(`<circle cx="${pt.x.toFixed(1)}" cy="${pt.y.toFixed(1)}" r="7" fill="${p.card}" stroke="${accent}" stroke-width="2.5" />`);
    const badgeY = pt.task.score >= 3.5 ? pt.y + 22 : pt.y - 22;
    out.push(`<rect x="${(pt.x - 16).toFixed(1)}" y="${(badgeY - 9).toFixed(1)}" width="32" height="18" rx="9" fill="${p.card}" stroke="${accent}" stroke-opacity="0.45" stroke-width="1" />`);
    out.push(`<text x="${pt.x.toFixed(1)}" y="${badgeY.toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="10.5" font-weight="700" font-family='${DIAGRAM_MONO_FAMILY}' fill="${p.ink}">${pt.task.score}/5</text>`);
  }

  return wrapSvg(totalW, totalH, theme, out.join('\n'));
}

/* ============================================================================
 * 3. PUBLICATION-GRADE XY BAR / LINE CHART (Nature / Economist style)
 * ========================================================================== */

export function renderXyChartSvg(source: string, theme: DiagramTheme): string | null {
  const lines = source.replace(/\r\n?/g, '\n').split('\n').map(l => l.trim()).filter(l => l && !l.startsWith('%%'));
  if (!lines.length || !/^xychart(?:-beta)?\b/i.test(lines[0])) return null;
  if (/horizontal/i.test(lines[0])) return null; // Let Mermaid handle horizontal orientation

  let title = '';
  let xLabels: string[] = [];
  let yTitle = '';
  let yMin: number | null = null;
  let yMax: number | null = null;
  const bars: number[][] = [];
  const lineSeries: number[][] = [];

  const parseArray = (raw: string) =>
    raw.split(',').map(s => s.trim().replace(/^["']|["']$/g, '')).filter(Boolean);

  for (let i = 1; i < lines.length; i++) {
    const l = lines[i];
    const titleM = l.match(/^title\s+"?([^"]+)"?$/i);
    if (titleM) { title = titleM[1].trim(); continue; }
    const xM = l.match(/^x-axis\s+(?:"[^"]*"\s+)?\[([^\]]+)\]/i);
    if (xM) { xLabels = parseArray(xM[1]); continue; }
    const yM = l.match(/^y-axis\s+(?:"([^"]+)"\s*)?(?:(-?[\d.]+)\s*-->\s*(-?[\d.]+))?/i);
    if (yM) {
      if (yM[1]) yTitle = yM[1].trim();
      if (yM[2] && yM[3]) {
        yMin = Number(yM[2]);
        yMax = Number(yM[3]);
      }
      continue;
    }
    const barM = l.match(/^bar\s+(?:"[^"]*"\s+)?\[([^\]]+)\]/i);
    if (barM) { bars.push(parseArray(barM[1]).map(Number)); continue; }
    const lineM = l.match(/^line\s+(?:"[^"]*"\s+)?\[([^\]]+)\]/i);
    if (lineM) { lineSeries.push(parseArray(lineM[1]).map(Number)); continue; }
  }

  const allVals = [...bars.flat(), ...lineSeries.flat()].filter(Number.isFinite);
  if (allVals.length === 0) return null;
  const count = Math.max(xLabels.length, ...bars.map(b => b.length), ...lineSeries.map(l => l.length));
  if (xLabels.length < count) {
    for (let i = xLabels.length; i < count; i++) xLabels.push(String(i + 1));
  }

  const dataMin = Math.min(0, ...allVals);
  const dataMax = Math.max(...allVals);
  const minVal = yMin !== null && Number.isFinite(yMin) ? yMin : dataMin;
  const rawMax = yMax !== null && Number.isFinite(yMax)
    ? yMax
    : (dataMax > 0 ? dataMax * 1.12 : Math.max(0, dataMax * 0.88));
  const span = Math.max(1e-6, rawMax - minVal);
  const maxVal = rawMax;

  const p = DIAGRAM_PALETTES[theme];
  const padLeft = 64;
  const padRight = 36;
  const padTop = title ? (yTitle ? 84 : 68) : (yTitle ? 54 : 34);
  const padBottom = 52;
  const plotW = Math.max(560, Math.min(760, count * 58));
  const plotH = 330;
  const totalW = padLeft + plotW + padRight;
  const totalH = padTop + plotH + padBottom;

  const valToY = (v: number) => padTop + plotH - ((v - minVal) / span) * plotH;
  const out: string[] = [];

  if (title) {
    out.push(`<text x="${padLeft}" y="34" font-size="16" font-weight="700" fill="${p.ink}">${escapeSvgText(title)}</text>`);
  }
  if (yTitle) {
    out.push(`<text x="${padLeft}" y="${(title ? 58 : 30)}" font-size="12" font-weight="600" fill="${p.muted}">${escapeSvgText(yTitle)}</text>`);
  }

  // Horizontal dashed gridlines & clean Y ticks
  const tickCount = 5;
  for (let t = 0; t <= tickCount; t++) {
    const v = minVal + (span * t) / tickCount;
    const y = valToY(v);
    const label = Math.abs(v) >= 100 || Number.isInteger(v) ? String(Math.round(v)) : v.toFixed(1);
    out.push(`<line x1="${padLeft}" y1="${y.toFixed(1)}" x2="${(padLeft + plotW).toFixed(1)}" y2="${y.toFixed(1)}" stroke="${t === 0 ? p.border : p.grid}" stroke-width="${t === 0 ? 1.4 : 1}" stroke-dasharray="${t === 0 ? 'none' : '4 4'}" />`);
    out.push(`<text x="${(padLeft - 10).toFixed(1)}" y="${y.toFixed(1)}" text-anchor="end" dominant-baseline="central" font-size="11.5" font-family='${DIAGRAM_MONO_FAMILY}' fill="${p.muted}">${escapeSvgText(label)}</text>`);
  }

  // Y axis spine
  out.push(`<line x1="${padLeft}" y1="${padTop}" x2="${padLeft}" y2="${padTop + plotH}" stroke="${p.border}" stroke-width="1.2" />`);

  const slotW = plotW / count;
  const zeroY = valToY(Math.max(minVal, Math.min(maxVal, 0)));

  // Bars
  if (bars.length > 0) {
    const groupW = Math.min(slotW * 0.62, 44 * bars.length);
    const singleW = groupW / bars.length;
    bars.forEach((series, sIdx) => {
      const fill = theme === 'paper' ? (sIdx === 0 ? '#A3A3A3' : '#525252') : p.series[sIdx % p.series.length];
      series.forEach((val, i) => {
        if (!Number.isFinite(val)) return;
        const cx = padLeft + (i + 0.5) * slotW;
        const bx = cx - groupW / 2 + sIdx * singleW + 1;
        const bw = Math.max(8, singleW - 2);
        const y = valToY(val);
        const top = Math.min(y, zeroY);
        const bh = Math.max(1, Math.abs(zeroY - y));
        const r = Math.min(5, bw / 2, bh / 2);
        // Rounded top corners path
        const path = `M ${bx.toFixed(1)} ${(top + bh).toFixed(1)} L ${bx.toFixed(1)} ${(top + r).toFixed(1)} Q ${bx.toFixed(1)} ${top.toFixed(1)} ${(bx + r).toFixed(1)} ${top.toFixed(1)} L ${(bx + bw - r).toFixed(1)} ${top.toFixed(1)} Q ${(bx + bw).toFixed(1)} ${top.toFixed(1)} ${(bx + bw).toFixed(1)} ${(top + r).toFixed(1)} L ${(bx + bw).toFixed(1)} ${(top + bh).toFixed(1)} Z`;
        out.push(`<path d="${path}" fill="${fill}" fill-opacity="${theme === 'dark' ? '0.82' : '0.78'}" stroke="${fill}" stroke-width="0.8" />`);
      });
    });
  }

  // Lines
  lineSeries.forEach((series, sIdx) => {
    const stroke = theme === 'paper' ? '#111111' : p.series[(bars.length + sIdx) % p.series.length];
    const pts: Array<{ x: number; y: number }> = [];
    series.forEach((val, i) => {
      if (!Number.isFinite(val)) return;
      pts.push({ x: padLeft + (i + 0.5) * slotW, y: valToY(val) });
    });
    if (pts.length >= 2) {
      const poly = pts.map((pt, i) => `${i === 0 ? 'M' : 'L'} ${pt.x.toFixed(1)} ${pt.y.toFixed(1)}`).join(' ');
      out.push(`<path d="${poly}" fill="none" stroke="${stroke}" stroke-width="2.8" stroke-linecap="round" stroke-linejoin="round" />`);
    }
    for (const pt of pts) {
      out.push(`<circle cx="${pt.x.toFixed(1)}" cy="${pt.y.toFixed(1)}" r="4.5" fill="${p.card}" stroke="${stroke}" stroke-width="2.4" />`);
    }
  });

  // X labels
  xLabels.forEach((label, i) => {
    const cx = padLeft + (i + 0.5) * slotW;
    out.push(`<line x1="${cx.toFixed(1)}" y1="${padTop + plotH}" x2="${cx.toFixed(1)}" y2="${padTop + plotH + 5}" stroke="${p.border}" stroke-width="1" />`);
    out.push(`<text x="${cx.toFixed(1)}" y="${padTop + plotH + 20}" text-anchor="middle" font-size="12" font-weight="500" fill="${p.ink}">${escapeSvgText(label)}</text>`);
  });

  return wrapSvg(totalW, totalH, theme, out.join('\n'));
}

/* ============================================================================
 * 4. PUBLICATION-GRADE CLEAN DONUT CHART (replaces Excel-97 black-outline pie)
 * ========================================================================== */

export function renderPieSvg(source: string, theme: DiagramTheme): string | null {
  const lines = source.replace(/\r\n?/g, '\n').split('\n').map(l => l.trim()).filter(l => l && !l.startsWith('%%'));
  if (!lines.length || !/^pie\b/i.test(lines[0])) return null;
  const showData = /\bshowData\b/i.test(lines[0]);

  let title = '';
  const items: Array<{ label: string; value: number }> = [];
  for (let i = 1; i < lines.length; i++) {
    const l = lines[i];
    if (/^title\s+/i.test(l)) { title = l.replace(/^title\s+/i, '').trim(); continue; }
    const m = l.match(/^"([^"]+)"\s*:\s*([\d.]+)/);
    if (m) {
      const val = Number(m[2]);
      if (Number.isFinite(val) && val > 0) items.push({ label: m[1].trim(), value: val });
    }
  }
  if (items.length === 0) return null;

  const p = DIAGRAM_PALETTES[theme];
  const total = items.reduce((s, it) => s + it.value, 0);
  const outerR = 148;
  const innerR = 78;
  const cx = 200;
  const topPad = title ? 76 : 36;
  const cy = topPad + outerR + 12;

  const maxLabelW = Math.max(...items.map(it => measureTextWidth(it.label, 13, 500)));
  const legendX = cx + outerR + 58;
  const legendW = Math.max(180, maxLabelW + (showData ? 118 : 76));
  const totalW = legendX + legendW + 36;
  const totalH = Math.max(cy + outerR + 40, topPad + items.length * 36 + 60);

  const wedges = theme === 'paper'
    ? ['#171717', '#404040', '#737373', '#A3A3A3', '#D4D4D4', '#E5E5E5']
    : p.series;

  const out: string[] = [];
  if (title) {
    out.push(`<text x="${(totalW / 2).toFixed(1)}" y="40" text-anchor="middle" font-size="17" font-weight="700" fill="${p.ink}">${escapeSvgText(title)}</text>`);
  }

  let angle = -Math.PI / 2;
  items.forEach((it, idx) => {
    const frac = it.value / total;
    const sweep = frac * Math.PI * 2;
    const nextAngle = angle + sweep;
    const color = wedges[idx % wedges.length];

    if (items.length === 1 || frac >= 0.9999) {
      // Single-slice 360° arc collapses when start===end; render two 180° semicircles instead.
      const d = [
        `M ${cx} ${(cy - outerR).toFixed(2)}`,
        `A ${outerR} ${outerR} 0 1 1 ${cx} ${(cy + outerR).toFixed(2)}`,
        `A ${outerR} ${outerR} 0 1 1 ${cx} ${(cy - outerR).toFixed(2)}`,
        `M ${cx} ${(cy - innerR).toFixed(2)}`,
        `A ${innerR} ${innerR} 0 1 0 ${cx} ${(cy + innerR).toFixed(2)}`,
        `A ${innerR} ${innerR} 0 1 0 ${cx} ${(cy - innerR).toFixed(2)} Z`,
      ].join(' ');
      out.push(`<path d="${d}" fill="${color}" fill-rule="evenodd" stroke="${p.bg}" stroke-width="2" />`);
    } else {
      const largeArc = sweep > Math.PI ? 1 : 0;
      const x1 = cx + outerR * Math.cos(angle);
      const y1 = cy + outerR * Math.sin(angle);
      const x2 = cx + outerR * Math.cos(nextAngle);
      const y2 = cy + outerR * Math.sin(nextAngle);
      const x3 = cx + innerR * Math.cos(nextAngle);
      const y3 = cy + innerR * Math.sin(nextAngle);
      const x4 = cx + innerR * Math.cos(angle);
      const y4 = cy + innerR * Math.sin(angle);

      const d = `M ${x1.toFixed(2)} ${y1.toFixed(2)} A ${outerR} ${outerR} 0 ${largeArc} 1 ${x2.toFixed(2)} ${y2.toFixed(2)} L ${x3.toFixed(2)} ${y3.toFixed(2)} A ${innerR} ${innerR} 0 ${largeArc} 0 ${x4.toFixed(2)} ${y4.toFixed(2)} Z`;
      out.push(`<path d="${d}" fill="${color}" stroke="${p.bg}" stroke-width="2.5" stroke-linejoin="round" />`);
    }

    // Crisp percentage callout on sufficiently wide slices
    if (frac >= 0.075) {
      const mid = angle + sweep / 2;
      const lr = (outerR + innerR) / 2;
      const lx = cx + lr * Math.cos(mid);
      const ly = cy + lr * Math.sin(mid);
      const darkText = theme === 'paper' && idx >= 3;
      out.push(`<text x="${lx.toFixed(1)}" y="${ly.toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="12" font-weight="700" font-family='${DIAGRAM_MONO_FAMILY}' fill="${darkText ? '#111111' : '#FFFFFF'}">${Math.round(frac * 100)}%</text>`);
    }
    angle = nextAngle;
  });

  // Donut center total callout
  const totalStr = Number.isInteger(total) ? String(total) : total.toFixed(1);
  out.push(`<text x="${cx}" y="${cy - 8}" text-anchor="middle" dominant-baseline="central" font-size="24" font-weight="700" font-family='${DIAGRAM_MONO_FAMILY}' fill="${p.ink}">${escapeSvgText(totalStr)}</text>`);
  out.push(`<text x="${cx}" y="${cy + 16}" text-anchor="middle" dominant-baseline="central" font-size="11.5" font-weight="500" fill="${p.muted}">TOTAL</text>`);

  // Tabular right legend
  const legendStartY = cy - ((items.length - 1) * 36) / 2;
  const isPercentScale = Math.abs(total - 100) < 0.01;
  items.forEach((it, idx) => {
    const ly = legendStartY + idx * 36;
    const color = wedges[idx % wedges.length];
    const pct = `${Math.round((it.value / total) * 100)}%`;
    out.push(`<rect x="${legendX}" y="${(ly - 6).toFixed(1)}" width="12" height="12" rx="3.5" fill="${color}" />`);
    out.push(`<text x="${legendX + 22}" y="${ly.toFixed(1)}" dominant-baseline="central" font-size="13" font-weight="500" fill="${p.ink}">${escapeSvgText(it.label)}</text>`);
    const rightVal = showData && !isPercentScale ? `${it.value} (${pct})` : pct;
    out.push(`<text x="${(legendX + legendW).toFixed(1)}" y="${ly.toFixed(1)}" text-anchor="end" dominant-baseline="central" font-size="12" font-weight="600" font-family='${DIAGRAM_MONO_FAMILY}' fill="${p.muted}">${escapeSvgText(rightVal)}</text>`);
  });

  return wrapSvg(totalW, totalH, theme, out.join('\n'));
}

/* ============================================================================
 * 5. PUBLICATION-GRADE HORIZONTAL EDITORIAL ROADMAP TIMELINE
 * ========================================================================== */

export function renderTimelineSvg(source: string, theme: DiagramTheme): string | null {
  const lines = source.replace(/\r\n?/g, '\n').split('\n').map(l => l.trim()).filter(l => l && !l.startsWith('%%'));
  if (!lines.length || !/^timeline\b/i.test(lines[0])) return null;

  let title = '';
  const columns: Array<{ period: string; events: string[] }> = [];
  for (let i = 1; i < lines.length; i++) {
    const l = lines[i];
    if (/^title\s+/i.test(l)) { title = l.replace(/^title\s+/i, '').trim(); continue; }
    if (/^section\s+/i.test(l)) continue;
    if (l.startsWith(':')) {
      const ev = l.slice(1).trim();
      if (columns.length > 0 && ev) columns[columns.length - 1].events.push(ev);
      continue;
    }
    const parts = l.split(':').map(s => s.trim()).filter(Boolean);
    if (parts.length >= 1) {
      columns.push({ period: parts[0], events: parts.slice(1) });
    }
  }
  if (columns.length === 0) return null;

  const p = DIAGRAM_PALETTES[theme];
  const padX = 44;
  const colGap = 24;
  const colW = Math.max(176, Math.min(220, 880 / columns.length));
  const topY = title ? 78 : 38;
  const pillH = 38;
  const spineY = topY + pillH + 26;
  const cardStartY = spineY + 26;
  const cardGap = 12;

  const measuredCols = columns.map(col => ({
    period: col.period,
    cards: col.events.map(ev => {
      const wrapped = wrapTextLines(ev, colW - 30, 13, 500);
      return { lines: wrapped, h: Math.max(42, wrapped.length * 18 + 20) };
    }),
  }));

  const maxStackH = Math.max(
    80,
    ...measuredCols.map(c => c.cards.reduce((s, k) => s + k.h, 0) + Math.max(0, c.cards.length - 1) * cardGap),
  );

  const totalW = padX * 2 + columns.length * colW + Math.max(0, columns.length - 1) * colGap;
  const totalH = cardStartY + maxStackH + 38;
  const out: string[] = [];

  if (title) {
    out.push(`<text x="${(totalW / 2).toFixed(1)}" y="42" text-anchor="middle" font-size="18" font-weight="700" fill="${p.ink}">${escapeSvgText(title)}</text>`);
  }

  // Spine track
  const firstCx = padX + colW / 2;
  const lastCx = padX + (columns.length - 1) * (colW + colGap) + colW / 2;
  out.push(`<line x1="${(firstCx - 24).toFixed(1)}" y1="${spineY}" x2="${(lastCx + 24).toFixed(1)}" y2="${spineY}" stroke="${p.border}" stroke-opacity="0.45" stroke-width="2.5" stroke-linecap="round" />`);

  measuredCols.forEach((col, i) => {
    const x = padX + i * (colW + colGap);
    const cx = x + colW / 2;
    const accent = p.series[i % p.series.length];
    const tint = p.surfaces[i % p.surfaces.length];

    // Period pill badge
    out.push(`<rect x="${x.toFixed(1)}" y="${topY}" width="${colW}" height="${pillH}" rx="10" fill="${tint}" stroke="${accent}" stroke-width="1.5" />`);
    out.push(`<text x="${cx.toFixed(1)}" y="${(topY + pillH / 2).toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="14" font-weight="700" fill="${p.ink}">${escapeSvgText(col.period)}</text>`);

    // Connector from pill through spine down to cards
    out.push(`<line x1="${cx.toFixed(1)}" y1="${topY + pillH}" x2="${cx.toFixed(1)}" y2="${cardStartY}" stroke="${accent}" stroke-opacity="0.55" stroke-width="1.5" />`);
    out.push(`<circle cx="${cx.toFixed(1)}" cy="${spineY}" r="6.5" fill="${p.card}" stroke="${accent}" stroke-width="2.8" />`);

    // Stacked cards with subtle left accent bar
    let curY = cardStartY;
    col.cards.forEach(card => {
      out.push(`<rect x="${x.toFixed(1)}" y="${curY.toFixed(1)}" width="${colW}" height="${card.h}" rx="9" fill="${p.card}" stroke="${p.grid}" stroke-width="1.2" />`);
      out.push(`<rect x="${(x + 1).toFixed(1)}" y="${(curY + 6).toFixed(1)}" width="3.5" height="${card.h - 12}" rx="1.75" fill="${accent}" />`);
      out.push(renderMultilineText(card.lines, x + 16, curY + card.h / 2, 18, `text-anchor="start" font-size="13" font-weight="500" fill="${p.ink}"`));
      curY += card.h + cardGap;
    });
  });

  return wrapSvg(totalW, totalH, theme, out.join('\n'));
}

/* ============================================================================
 * 6. IEEE / RFC 32-BIT PROTOCOL PACKET FRAME DIAGRAM
 * ========================================================================== */

interface PacketField {
  start: number;
  end: number;
  label: string;
}

export function renderPacketSvg(source: string, theme: DiagramTheme): string | null {
  const lines = source.replace(/\r\n?/g, '\n').split('\n').map(l => l.trim()).filter(l => l && !l.startsWith('%%'));
  if (!lines.length || !/^packet(?:-beta)?\b/i.test(lines[0])) return null;

  let title = '';
  const fields: PacketField[] = [];
  let cursor = 0;

  for (let i = 1; i < lines.length; i++) {
    const l = lines[i];
    if (/^title\s+/i.test(l)) { title = l.replace(/^title\s+/i, '').trim(); continue; }
    const rangeM = l.match(/^(\d+)\s*-\s*(\d+)\s*:\s*"?([^"]+)"?$/);
    if (rangeM) {
      const start = Number(rangeM[1]);
      const end = Number(rangeM[2]);
      if (end >= start) {
        fields.push({ start, end, label: rangeM[3].trim() });
        cursor = end + 1;
      }
      continue;
    }
    const plusM = l.match(/^\+(\d+)\s*:\s*"?([^"]+)"?$/);
    if (plusM) {
      const len = Number(plusM[1]);
      if (len > 0) {
        fields.push({ start: cursor, end: cursor + len - 1, label: plusM[2].trim() });
        cursor += len;
      }
      continue;
    }
    const singleM = l.match(/^(\d+)\s*:\s*"?([^"]+)"?$/);
    if (singleM) {
      const bit = Number(singleM[1]);
      fields.push({ start: bit, end: bit, label: singleM[2].trim() });
      cursor = bit + 1;
    }
  }
  if (fields.length === 0) return null;

  const p = DIAGRAM_PALETTES[theme];
  const bitsPerRow = 32;
  const maxBit = Math.min(4096, Math.max(...fields.map(f => f.end)));
  const rowCount = Math.floor(maxBit / bitsPerRow) + 1;
  const bitW = 24;
  const rowH = 54;
  const padLeft = 72;
  const padRight = 36;
  const topY = title ? 76 : 38;
  const rulerH = 26;
  const gridTop = topY + rulerH;
  const gridW = bitsPerRow * bitW;
  const totalW = padLeft + gridW + padRight;
  const totalH = gridTop + rowCount * rowH + 34;

  const out: string[] = [];
  if (title) {
    out.push(`<text x="${(padLeft + gridW / 2).toFixed(1)}" y="38" text-anchor="middle" font-size="16" font-weight="700" fill="${p.ink}">${escapeSvgText(title)}</text>`);
  }

  // Top bit ruler (0..31)
  for (let b = 0; b <= bitsPerRow; b++) {
    const bx = padLeft + b * bitW;
    const major = b % 8 === 0 || b === 32;
    out.push(`<line x1="${bx}" y1="${gridTop - (major ? 10 : 5)}" x2="${bx}" y2="${gridTop}" stroke="${p.border}" stroke-opacity="${major ? 0.8 : 0.35}" stroke-width="1" />`);
    if (b < bitsPerRow && (b % 4 === 0 || b === 31)) {
      out.push(`<text x="${(bx + bitW / 2).toFixed(1)}" y="${gridTop - 14}" text-anchor="middle" font-size="10.5" font-weight="${b % 8 === 0 ? 700 : 500}" font-family='${DIAGRAM_MONO_FAMILY}' fill="${p.muted}">${b}</text>`);
    }
  }

  // Byte offset gutter
  for (let r = 0; r < rowCount; r++) {
    const ry = gridTop + r * rowH;
    const hex = '0x' + (r * 4).toString(16).toUpperCase().padStart(2, '0');
    out.push(`<text x="${padLeft - 14}" y="${(ry + rowH / 2).toFixed(1)}" text-anchor="end" dominant-baseline="central" font-size="11" font-family='${DIAGRAM_MONO_FAMILY}' fill="${p.muted}">${hex}</text>`);
  }

  // Render fields (split cleanly if a field spans across 32-bit row boundaries; clamp to [0, 4096] to avoid freezing WebView)
  fields.forEach((f, idx) => {
    if (f.start > 4096) return;
    const clampedStart = Math.max(0, f.start);
    const clampedEnd = Math.min(4096, Math.max(clampedStart, f.end));
    const tint = p.surfaces[idx % p.surfaces.length];
    const stroke = p.strokes[idx % p.strokes.length];
    let cur = clampedStart;
    while (cur <= clampedEnd) {
      const row = Math.floor(cur / bitsPerRow);
      const colStart = cur % bitsPerRow;
      const rowEndBit = Math.min(clampedEnd, (row + 1) * bitsPerRow - 1);
      const colSpan = rowEndBit - cur + 1;
      const x = padLeft + colStart * bitW + 1.5;
      const y = gridTop + row * rowH + 2;
      const w = colSpan * bitW - 3;
      const h = rowH - 4;
      const bitLen = clampedEnd - clampedStart + 1;
      out.push(`<rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${w.toFixed(1)}" height="${h}" rx="6" fill="${tint}" stroke="${stroke}" stroke-opacity="${theme === 'paper' ? 0.85 : 0.55}" stroke-width="1.2" />`);
      if (w >= 48) {
        out.push(`<text x="${(x + w / 2).toFixed(1)}" y="${(y + h / 2 - 4).toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="${w < 84 ? 11.5 : 13}" font-weight="600" fill="${p.ink}">${escapeSvgText(f.label)}</text>`);
        out.push(`<text x="${(x + w / 2).toFixed(1)}" y="${(y + h - 10).toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="9.5" font-family='${DIAGRAM_MONO_FAMILY}' fill="${p.muted}">${bitLen}b</text>`);
      } else {
        out.push(`<text x="${(x + w / 2).toFixed(1)}" y="${(y + h / 2).toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="10.5" font-weight="600" fill="${p.ink}">${escapeSvgText(f.label)}</text>`);
      }
      cur = rowEndBit + 1;
    }
  });

  return wrapSvg(totalW, totalH, theme, out.join('\n'));
}

/* ============================================================================
 * 7. PUBLICATION-GRADE 2×2 QUADRANT MATRIX (Gartner / Linear style)
 * ========================================================================== */

export function renderQuadrantSvg(source: string, theme: DiagramTheme): string | null {
  const lines = source.replace(/\r\n?/g, '\n').split('\n').map(l => l.trim()).filter(l => l && !l.startsWith('%%'));
  if (!lines.length || !/^quadrantChart\b/i.test(lines[0])) return null;

  let title = '';
  let xLow = '', xHigh = '', yLow = '', yHigh = '';
  const quads = ['', '', '', ''];
  const points: Array<{ label: string; x: number; y: number }> = [];

  for (let i = 1; i < lines.length; i++) {
    const l = lines[i];
    if (/^title\s+/i.test(l)) { title = l.replace(/^title\s+/i, '').trim(); continue; }
    const xm = l.match(/^x-axis\s+(.+?)\s*-->\s*(.+)$/i);
    if (xm) { xLow = xm[1].trim(); xHigh = xm[2].trim(); continue; }
    const ym = l.match(/^y-axis\s+(.+?)\s*-->\s*(.+)$/i);
    if (ym) { yLow = ym[1].trim(); yHigh = ym[2].trim(); continue; }
    const qm = l.match(/^quadrant-([1-4])\s+(.+)$/i);
    if (qm) { quads[Number(qm[1]) - 1] = qm[2].trim(); continue; }
    const pm = l.match(/^([^:]+):\s*\[\s*([\d.]+)\s*,\s*([\d.]+)\s*\]/);
    if (pm) {
      const x = Number(pm[2]);
      const y = Number(pm[3]);
      if (Number.isFinite(x) && Number.isFinite(y)) {
        points.push({ label: pm[1].trim(), x: Math.max(0.02, Math.min(0.98, x)), y: Math.max(0.02, Math.min(0.98, y)) });
      }
    }
  }
  if (points.length === 0) return null;

  const p = DIAGRAM_PALETTES[theme];
  const yAxisMaxW = Math.max(
    yHigh ? measureTextWidth(`${yHigh} ↑`, 12, 600) : 0,
    yLow ? measureTextWidth(`${yLow} ↓`, 12, 600) : 0,
  );
  const padLeft = Math.max(64, yAxisMaxW + 28);
  const padRight = 40;
  const padTop = title ? 72 : 36;
  const padBottom = 56;
  const sizeW = 600;
  const sizeH = 480;
  const halfW = sizeW / 2;
  const halfH = sizeH / 2;
  const totalW = padLeft + sizeW + padRight;
  const totalH = padTop + sizeH + padBottom;
  const out: string[] = [];

  if (title) {
    out.push(`<text x="${(padLeft + halfW).toFixed(1)}" y="38" text-anchor="middle" font-size="17" font-weight="700" fill="${p.ink}">${escapeSvgText(title)}</text>`);
  }

  // 4 soft quadrant panels clipped cleanly inside the rounded rx=12 frame
  const quadClipId = `quad-frame-clip-${++customSvgIdSeq}`;
  out.push(`<defs><clipPath id="${quadClipId}"><rect x="${padLeft}" y="${padTop}" width="${sizeW}" height="${sizeH}" rx="12" /></clipPath></defs>`);
  const qRects = [
    { q: 2, x: padLeft, y: padTop, tint: p.surfaces[1], accent: p.series[1], align: 'start', tx: padLeft + 16, ty: padTop + 24 },
    { q: 1, x: padLeft + halfW, y: padTop, tint: p.surfaces[0], accent: p.series[0], align: 'end', tx: padLeft + sizeW - 16, ty: padTop + 24 },
    { q: 3, x: padLeft, y: padTop + halfH, tint: p.surfaces[4], accent: p.muted, align: 'start', tx: padLeft + 16, ty: padTop + sizeH - 18 },
    { q: 4, x: padLeft + halfW, y: padTop + halfH, tint: p.surfaces[2], accent: p.series[2], align: 'end', tx: padLeft + sizeW - 16, ty: padTop + sizeH - 18 },
  ];
  out.push(`<g clip-path="url(#${quadClipId})">`);
  for (const qr of qRects) {
    out.push(`<rect x="${qr.x}" y="${qr.y}" width="${halfW}" height="${halfH}" fill="${qr.tint}" fill-opacity="${theme === 'dark' ? 0.42 : 0.65}" />`);
    const qLabel = quads[qr.q - 1];
    if (qLabel) {
      out.push(`<text x="${qr.tx}" y="${qr.ty}" text-anchor="${qr.align}" font-size="12.5" font-weight="700" fill="${qr.accent}" fill-opacity="0.88">${escapeSvgText(qLabel)}</text>`);
    }
  }
  out.push(`</g>`);

  // Outer rounded border + crisp center crosshairs
  out.push(`<rect x="${padLeft}" y="${padTop}" width="${sizeW}" height="${sizeH}" rx="12" fill="none" stroke="${p.border}" stroke-opacity="0.55" stroke-width="1.4" />`);
  out.push(`<line x1="${padLeft + halfW}" y1="${padTop}" x2="${padLeft + halfW}" y2="${padTop + sizeH}" stroke="${p.border}" stroke-opacity="0.45" stroke-width="1.2" stroke-dasharray="5 4" />`);
  out.push(`<line x1="${padLeft}" y1="${padTop + halfH}" x2="${padLeft + sizeW}" y2="${padTop + halfH}" stroke="${p.border}" stroke-opacity="0.45" stroke-width="1.2" stroke-dasharray="5 4" />`);

  // Axis labels
  if (xLow) out.push(`<text x="${padLeft + 12}" y="${padTop + sizeH + 26}" text-anchor="start" font-size="12" font-weight="600" fill="${p.muted}">← ${escapeSvgText(xLow)}</text>`);
  if (xHigh) out.push(`<text x="${padLeft + sizeW - 12}" y="${padTop + sizeH + 26}" text-anchor="end" font-size="12" font-weight="600" fill="${p.muted}">${escapeSvgText(xHigh)} →</text>`);
  if (yHigh) out.push(`<text x="${padLeft - 14}" y="${padTop + 26}" text-anchor="end" font-size="12" font-weight="600" fill="${p.muted}">${escapeSvgText(yHigh)} ↑</text>`);
  if (yLow) out.push(`<text x="${padLeft - 14}" y="${padTop + sizeH - 18}" text-anchor="end" font-size="12" font-weight="600" fill="${p.muted}">${escapeSvgText(yLow)} ↓</text>`);

  // Data points with soft halo + crisp pill label
  for (const pt of points) {
    const px = padLeft + pt.x * sizeW;
    const py = padTop + (1 - pt.y) * sizeH;
    const qColor = pt.y >= 0.5 ? (pt.x >= 0.5 ? p.series[0] : p.series[1]) : (pt.x >= 0.5 ? p.series[2] : p.series[3]);
    out.push(`<circle cx="${px.toFixed(1)}" cy="${py.toFixed(1)}" r="10" fill="${qColor}" fill-opacity="0.16" />`);
    out.push(`<circle cx="${px.toFixed(1)}" cy="${py.toFixed(1)}" r="5.2" fill="${qColor}" stroke="${p.card}" stroke-width="2" />`);
    const lw = measureTextWidth(pt.label, 12.5, 600) + 14;
    const labelY = pt.y > 0.88 ? py + 22 : py - 20;
    const clampedX = Math.max(padLeft + lw / 2 + 8, Math.min(padLeft + sizeW - lw / 2 - 8, px));
    out.push(`<rect x="${(clampedX - lw / 2).toFixed(1)}" y="${(labelY - 11).toFixed(1)}" width="${lw}" height="22" rx="6" fill="${p.card}" fill-opacity="0.92" stroke="${qColor}" stroke-opacity="0.35" stroke-width="1" />`);
    out.push(`<text x="${clampedX.toFixed(1)}" y="${labelY.toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="12.5" font-weight="600" fill="${p.ink}">${escapeSvgText(pt.label)}</text>`);
  }

  return wrapSvg(totalW, totalH, theme, out.join('\n'));
}

/* ============================================================================
 * 8. PUBLICATION-GRADE SEQUENCE DIAGRAM (replaces clunky Mermaid sequence SVG)
 * ========================================================================== */

interface SeqParticipant {
  id: string;
  label: string;
  kind: 'actor' | 'participant';
  colorIdx: number;
  x: number;
  width: number;
}

type SeqItem =
  | {
      kind: 'message';
      from: string;
      to: string;
      text: string;
      dashed: boolean;
      arrowKind: 'solid' | 'open' | 'cross' | 'async';
      activateTarget: boolean;
      deactivateSource: boolean;
      num?: number;
      y: number;
    }
  | {
      kind: 'note';
      pos: 'left' | 'right' | 'over';
      actors: string[];
      lines: string[];
      y: number;
      height: number;
    }
  | {
      kind: 'frame-start';
      frameId: number;
      keyword: string;
      label: string;
      depth: number;
      y: number;
    }
  | {
      kind: 'frame-divider';
      frameId: number;
      keyword: string;
      label: string;
      depth: number;
      y: number;
    }
  | {
      kind: 'frame-end';
      frameId: number;
      depth: number;
      y: number;
    };

export function renderSequenceDiagramSvg(source: string, theme: DiagramTheme): string | null {
  const rawLines = source.replace(/\r\n?/g, '\n').split('\n');
  let sawHeader = false;
  let autonumber = false;
  let title = '';
  const participants: SeqParticipant[] = [];
  const pMap = new Map<string, SeqParticipant>();
  const items: SeqItem[] = [];
  const frameStack: Array<{ id: number; keyword: string; minP: number; maxP: number; startY: number; endY: number; depth: number; label: string; dividers: Array<{ y: number; label: string; keyword: string }> }> = [];
  const allFrames: typeof frameStack = [];
  let nextFrameId = 1;
  let msgCounter = 0;

  const explicitActivations: Array<{ actor: string; startIdx: number; endIdx: number }> = [];
  const activeStack = new Map<string, number[]>();

  const ensureParticipant = (id: string, label?: string, kind: 'actor' | 'participant' = 'participant') => {
    const cleanId = id.trim();
    if (!cleanId) return null;
    const existing = pMap.get(cleanId);
    if (existing) {
      if (label && existing.label === existing.id) existing.label = label.trim();
      if (kind === 'actor') existing.kind = 'actor';
      return existing;
    }
    const entry: SeqParticipant = {
      id: cleanId,
      label: (label || cleanId).trim().replace(/^["']|["']$/g, ''),
      kind,
      colorIdx: participants.length,
      x: 0,
      width: 120,
    };
    participants.push(entry);
    pMap.set(cleanId, entry);
    return entry;
  };

  for (const rawLine of rawLines) {
    const line = rawLine.trim();
    if (!line || line.startsWith('%%')) continue;
    if (!sawHeader) {
      if (!/^sequenceDiagram\b/i.test(line)) return null;
      sawHeader = true;
      continue;
    }
    if (/^autonumber\b/i.test(line)) { autonumber = true; continue; }
    const titleM = line.match(/^title\s*:?\s*(.+)$/i);
    if (titleM) { title = titleM[1].trim(); continue; }
    if (/^(?:box|rect|link|links|properties|details|create|destroy)\b/i.test(line)) {
      if (/^(?:box|rect|create|destroy)\b/i.test(line)) return null;
      continue;
    }

    const partM = line.match(/^(actor|participant)\s+([^\s]+)(?:\s+as\s+(.+))?$/i);
    if (partM) {
      const kind = partM[1].toLowerCase() === 'actor' ? 'actor' : 'participant';
      ensureParticipant(partM[2], partM[3] || partM[2], kind);
      continue;
    }

    const actM = line.match(/^activate\s+([^\s]+)$/i);
    if (actM) {
      ensureParticipant(actM[1]);
      const st = activeStack.get(actM[1]) ?? [];
      st.push(items.length);
      activeStack.set(actM[1], st);
      continue;
    }
    const deactM = line.match(/^deactivate\s+([^\s]+)$/i);
    if (deactM) {
      const st = activeStack.get(deactM[1]);
      if (st && st.length > 0) {
        explicitActivations.push({ actor: deactM[1], startIdx: st.pop()!, endIdx: Math.max(0, items.length - 1) });
      }
      continue;
    }

    const blockStart = line.match(/^(alt|opt|loop|par|critical|break)\b(.*)$/i);
    if (blockStart) {
      const keyword = blockStart[1].toLowerCase();
      const label = blockStart[2].trim();
      const depth = frameStack.length;
      const frame = { id: nextFrameId++, keyword, label, depth, minP: Infinity, maxP: -Infinity, startY: 0, endY: 0, dividers: [] as Array<{ y: number; label: string; keyword: string }> };
      frameStack.push(frame);
      allFrames.push(frame);
      items.push({ kind: 'frame-start', frameId: frame.id, keyword, label, depth, y: 0 });
      continue;
    }

    const blockDiv = line.match(/^(else|and|option)\b(.*)$/i);
    if (blockDiv && frameStack.length > 0) {
      const top = frameStack[frameStack.length - 1];
      items.push({ kind: 'frame-divider', frameId: top.id, keyword: blockDiv[1].toLowerCase(), label: blockDiv[2].trim(), depth: top.depth, y: 0 });
      continue;
    }

    if (/^end$/i.test(line) && frameStack.length > 0) {
      const top = frameStack.pop()!;
      items.push({ kind: 'frame-end', frameId: top.id, depth: top.depth, y: 0 });
      continue;
    }

    const noteM = line.match(/^Note\s+(left of|right of|over)\s+([^:]+):\s*(.*)$/i);
    if (noteM) {
      const rawPos = noteM[1].toLowerCase();
      const pos: 'left' | 'right' | 'over' = rawPos.startsWith('left') ? 'left' : rawPos.startsWith('right') ? 'right' : 'over';
      const actors = noteM[2].split(',').map(s => s.trim()).filter(Boolean);
      actors.forEach(a => ensureParticipant(a));
      const text = noteM[3].trim();
      const lines = wrapTextLines(text, actors.length > 1 ? 260 : 190, 12, 500);
      items.push({ kind: 'note', pos, actors, lines, y: 0, height: Math.max(32, lines.length * 17 + 16) });
      continue;
    }

    const msgM = line.match(/^([^:\-\s]+)\s*(-->>|->>|-->|->|--x|-x|--\)|-\))([+-])?\s*([^:\s]+)\s*:\s*(.*)$/);
    if (msgM) {
      const [, fromRaw, arrow, actMod, toRaw, msgText] = msgM;
      const from = fromRaw.trim();
      const to = toRaw.trim();
      ensureParticipant(from);
      ensureParticipant(to);
      const dashed = arrow.startsWith('--');
      const arrowKind: 'solid' | 'open' | 'cross' | 'async' = arrow.endsWith('x')
        ? 'cross'
        : arrow.endsWith(')')
          ? 'async'
          : arrow.endsWith('>>')
            ? 'solid'
            : 'open';
      const activateTarget = actMod === '+';
      const deactivateSource = actMod === '-';
      msgCounter += 1;
      const itemIdx = items.length;
      if (activateTarget) {
        const st = activeStack.get(to) ?? [];
        st.push(itemIdx);
        activeStack.set(to, st);
      }
      if (deactivateSource) {
        const st = activeStack.get(from);
        if (st && st.length > 0) {
          explicitActivations.push({ actor: from, startIdx: st.pop()!, endIdx: itemIdx });
        }
      }
      items.push({
        kind: 'message',
        from,
        to,
        text: msgText.trim().replace(/<br\s*\/?>/gi, ' '),
        dashed,
        arrowKind,
        activateTarget,
        deactivateSource,
        num: autonumber ? msgCounter : undefined,
        y: 0,
      });
      continue;
    }

    return null;
  }

  if (!sawHeader || participants.length === 0 || frameStack.length > 0) return null;

  for (const [actor, stack] of activeStack.entries()) {
    while (stack.length > 0) {
      explicitActivations.push({ actor, startIdx: stack.pop()!, endIdx: items.length - 1 });
    }
  }

  const p = DIAGRAM_PALETTES[theme];
  const hasAnyActor = participants.some(pt => pt.kind === 'actor');
  const cardH = 44;
  const actorH = 74;
  const headerH = hasAnyActor ? actorH : cardH;

  for (const pt of participants) {
    const labelW = measureTextWidth(pt.label, 13.5, 700);
    pt.width = pt.kind === 'actor' ? Math.max(88, labelW + 24) : Math.max(122, labelW + 34);
  }

  const gaps: number[] = new Array(Math.max(0, participants.length - 1)).fill(176);
  const idxOf = (id: string) => participants.findIndex(pt => pt.id === id);

  for (let i = 0; i < participants.length - 1; i++) {
    const minPairGap = participants[i].width / 2 + participants[i + 1].width / 2 + 46;
    gaps[i] = Math.max(gaps[i], minPairGap);
  }
  for (const item of items) {
    if (item.kind !== 'message') continue;
    const fi = idxOf(item.from);
    const ti = idxOf(item.to);
    if (fi < 0 || ti < 0 || fi === ti) continue;
    const lo = Math.min(fi, ti);
    const hi = Math.max(fi, ti);
    const neededW = measureTextWidth(item.text, 12.5, 500) + (autonumber ? 74 : 46);
    const span = hi - lo;
    const perGap = neededW / span;
    for (let g = lo; g < hi; g++) {
      gaps[g] = Math.max(gaps[g], perGap);
    }
  }

  const padX = 52;
  const titleOffset = title ? 40 : 0;
  const topY = 28 + titleOffset;
  let curX = padX + participants[0].width / 2;
  participants[0].x = curX;
  for (let i = 1; i < participants.length; i++) {
    curX += gaps[i - 1];
    participants[i].x = curX;
  }
  const hasSelfRight = items.some(it => it.kind === 'message' && it.from === it.to && idxOf(it.from) === participants.length - 1);
  const totalW = participants[participants.length - 1].x + participants[participants.length - 1].width / 2 + padX + (hasSelfRight ? 110 : 0);

  const activeFrameIds: number[] = [];
  const frameById = new Map(allFrames.map(f => [f.id, f]));
  const touchFrameParticipant = (pIdx: number) => {
    for (const fid of activeFrameIds) {
      const f = frameById.get(fid);
      if (!f) continue;
      if (pIdx < f.minP) f.minP = pIdx;
      if (pIdx > f.maxP) f.maxP = pIdx;
    }
  };

  let curY = topY + headerH + 34;
  for (const item of items) {
    if (item.kind === 'frame-start') {
      curY += 10;
      item.y = curY;
      const f = frameById.get(item.frameId)!;
      f.startY = curY;
      activeFrameIds.push(item.frameId);
      curY += 42;
    } else if (item.kind === 'frame-divider') {
      curY += 8;
      item.y = curY;
      const f = frameById.get(item.frameId)!;
      f.dividers.push({ y: curY, label: item.label, keyword: item.keyword });
      curY += 36;
    } else if (item.kind === 'frame-end') {
      curY += 10;
      item.y = curY;
      const f = frameById.get(item.frameId)!;
      f.endY = curY;
      activeFrameIds.pop();
      curY += 22;
    } else if (item.kind === 'note') {
      item.y = curY;
      for (const a of item.actors) {
        const pi = idxOf(a);
        if (pi >= 0) touchFrameParticipant(pi);
      }
      curY += item.height + 22;
    } else if (item.kind === 'message') {
      const fi = idxOf(item.from);
      const ti = idxOf(item.to);
      if (fi >= 0) touchFrameParticipant(fi);
      if (ti >= 0) touchFrameParticipant(ti);
      curY += 14;
      item.y = curY;
      curY += item.from === item.to ? 52 : 34;
    }
  }

  const footerTopY = curY + 18;
  const totalH = footerTopY + headerH + 28;
  const lifelineStart = topY + headerH;
  const lifelineEnd = footerTopY;

  const activationBars: Array<{ actor: string; y1: number; y2: number }> = [];
  if (explicitActivations.length > 0) {
    for (const act of explicitActivations) {
      const startItem = items[act.startIdx];
      const endItem = items[act.endIdx];
      if (startItem && endItem) {
        activationBars.push({ actor: act.actor, y1: startItem.y - 4, y2: Math.max(startItem.y + 22, endItem.y + 6) });
      }
    }
  } else {
    const openCall = new Map<string, number>();
    for (const item of items) {
      if (item.kind !== 'message') continue;
      if (!item.dashed && item.from !== item.to) {
        if (!openCall.has(item.to)) openCall.set(item.to, item.y);
      } else if (item.dashed && openCall.has(item.from)) {
        const startY = openCall.get(item.from)!;
        activationBars.push({ actor: item.from, y1: startY - 2, y2: item.y + 4 });
        openCall.delete(item.from);
      }
    }
    for (const [actor, startY] of openCall.entries()) {
      activationBars.push({ actor, y1: startY - 2, y2: Math.min(lifelineEnd - 14, startY + 26) });
    }
  }

  const out: string[] = [];
  const seqPrefix = `seq-${++customSvgIdSeq}`;
  const seqArrowSolidId = `${seqPrefix}-arrow-solid`;
  const seqArrowOpenId = `${seqPrefix}-arrow-open`;
  out.push(`<defs>
    <marker id="${seqArrowSolidId}" viewBox="0 0 10 10" refX="8.8" refY="5" markerWidth="7.5" markerHeight="7.5" orient="auto-start-reverse">
      <path d="M 1 1.6 L 9 5 L 1 8.4 z" fill="${p.line}" />
    </marker>
    <marker id="${seqArrowOpenId}" viewBox="0 0 10 10" refX="8.5" refY="5" markerWidth="7.5" markerHeight="7.5" orient="auto-start-reverse">
      <path d="M 1.5 1.5 L 8.5 5 L 1.5 8.5" fill="none" stroke="${p.line}" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round" />
    </marker>
  </defs>`);

  if (title) {
    out.push(`<text x="${(totalW / 2).toFixed(1)}" y="34" text-anchor="middle" font-size="16.5" font-weight="700" fill="${p.ink}">${escapeSvgText(title)}</text>`);
  }

  const frameColors: Record<string, number> = { alt: 1, opt: 0, loop: 3, par: 4, critical: 2, break: 2 };
  const frameLabelLayer: string[] = [];
  for (const f of allFrames) {
    const minIdx = Number.isFinite(f.minP) ? f.minP : 0;
    const maxIdx = Number.isFinite(f.maxP) ? f.maxP : participants.length - 1;
    const fx = Math.max(16, participants[minIdx].x - Math.max(participants[minIdx].width / 2, 54) - (f.depth === 0 ? 12 : 4));
    const fxRight = Math.min(totalW - 16, participants[maxIdx].x + Math.max(participants[maxIdx].width / 2, 54) + (f.depth === 0 ? 12 : 4));
    const fw = Math.max(160, fxRight - fx);
    const fh = Math.max(54, f.endY - f.startY);
    const ci = frameColors[f.keyword] ?? 1;
    const fFill = p.surfaces[ci % p.surfaces.length];
    const fStroke = p.strokes[ci % p.strokes.length];
    const fAccent = p.series[ci % p.series.length];

    out.push(`<rect x="${fx.toFixed(1)}" y="${f.startY.toFixed(1)}" width="${fw.toFixed(1)}" height="${fh.toFixed(1)}" rx="10" fill="${fFill}" fill-opacity="${theme === 'dark' ? '0.2' : '0.32'}" stroke="${fStroke}" stroke-opacity="0.58" stroke-width="1.25" />`);

    const kwText = f.keyword.toUpperCase();
    const kwW = Math.max(44, measureTextWidth(kwText, 10.5, 700, true) + 18);
    frameLabelLayer.push(`<path d="M ${fx.toFixed(1)} ${(f.startY + 10).toFixed(1)} Q ${fx.toFixed(1)} ${f.startY.toFixed(1)} ${(fx + 10).toFixed(1)} ${f.startY.toFixed(1)} L ${(fx + kwW).toFixed(1)} ${f.startY.toFixed(1)} L ${(fx + kwW).toFixed(1)} ${(f.startY + 14).toFixed(1)} L ${(fx + kwW - 8).toFixed(1)} ${(f.startY + 23).toFixed(1)} L ${fx.toFixed(1)} ${(f.startY + 23).toFixed(1)} Z" fill="${fAccent}" />`);
    frameLabelLayer.push(`<text x="${(fx + kwW / 2 - 2).toFixed(1)}" y="${(f.startY + 11.5).toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-family='${DIAGRAM_MONO_FAMILY}' font-size="10.5" font-weight="700" fill="#FFFFFF">${escapeSvgText(kwText)}</text>`);

    if (f.label) {
      const condText = `[${f.label}]`;
      const condW = measureTextWidth(condText, 11.5, 600) + 16;
      const condX = fx + kwW + 10;
      frameLabelLayer.push(`<rect x="${condX.toFixed(1)}" y="${(f.startY + 3.5).toFixed(1)}" width="${condW.toFixed(1)}" height="20" rx="10" fill="${p.card}" stroke="${fStroke}" stroke-opacity="0.38" stroke-width="1" />`);
      frameLabelLayer.push(`<text x="${(condX + condW / 2).toFixed(1)}" y="${(f.startY + 13.5).toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="11.5" font-weight="600" fill="${p.ink}">${escapeSvgText(condText)}</text>`);
    }

    for (const div of f.dividers) {
      out.push(`<line x1="${fx.toFixed(1)}" y1="${div.y.toFixed(1)}" x2="${(fx + fw).toFixed(1)}" y2="${div.y.toFixed(1)}" stroke="${fStroke}" stroke-opacity="0.55" stroke-width="1.15" stroke-dasharray="5 4" />`);
      const divLabel = div.label ? `[${div.label}]` : div.keyword.toUpperCase();
      const dw = measureTextWidth(divLabel, 11.5, 600) + 16;
      const dx = fx + 12;
      frameLabelLayer.push(`<rect x="${dx.toFixed(1)}" y="${(div.y + 6).toFixed(1)}" width="${dw.toFixed(1)}" height="20" rx="10" fill="${p.card}" stroke="${fStroke}" stroke-opacity="0.38" stroke-width="1" />`);
      frameLabelLayer.push(`<text x="${(dx + dw / 2).toFixed(1)}" y="${(div.y + 16).toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="11.5" font-weight="600" fill="${p.ink}">${escapeSvgText(divLabel)}</text>`);
    }
  }

  for (const pt of participants) {
    out.push(`<line x1="${pt.x.toFixed(1)}" y1="${lifelineStart.toFixed(1)}" x2="${pt.x.toFixed(1)}" y2="${lifelineEnd.toFixed(1)}" stroke="${p.border}" stroke-opacity="0.4" stroke-width="1.3" stroke-dasharray="5 5" />`);
  }

  for (const bar of activationBars) {
    const pt = pMap.get(bar.actor);
    if (!pt) continue;
    const ci = pt.colorIdx % p.surfaces.length;
    out.push(`<rect x="${(pt.x - 5).toFixed(1)}" y="${bar.y1.toFixed(1)}" width="10" height="${Math.max(14, bar.y2 - bar.y1).toFixed(1)}" rx="3" fill="${p.surfaces[ci]}" stroke="${p.strokes[ci]}" stroke-width="1.2" />`);
  }
  out.push(...frameLabelLayer);

  const drawParticipantHeader = (pt: SeqParticipant, yTop: number, isFooter: boolean) => {
    const ci = pt.colorIdx % p.surfaces.length;
    const fill = p.surfaces[ci];
    const stroke = p.strokes[ci];
    const accent = p.series[ci];
    if (pt.kind === 'actor') {
      const cy = yTop + 30;
      out.push(`<circle cx="${pt.x.toFixed(1)}" cy="${cy.toFixed(1)}" r="24" fill="${accent}" fill-opacity="${theme === 'dark' ? '0.16' : '0.09'}" />`);
      out.push(`<g stroke="${p.ink}" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" fill="none">
        <circle cx="${pt.x.toFixed(1)}" cy="${(cy - 13).toFixed(1)}" r="7.5" fill="${p.card}" stroke="${accent}" stroke-width="1.8" />
        <line x1="${pt.x.toFixed(1)}" y1="${(cy - 5).toFixed(1)}" x2="${pt.x.toFixed(1)}" y2="${(cy + 10).toFixed(1)}" />
        <line x1="${(pt.x - 11).toFixed(1)}" y1="${(cy + 1).toFixed(1)}" x2="${(pt.x + 11).toFixed(1)}" y2="${(cy + 1).toFixed(1)}" />
        <line x1="${pt.x.toFixed(1)}" y1="${(cy + 10).toFixed(1)}" x2="${(pt.x - 9).toFixed(1)}" y2="${(cy + 22).toFixed(1)}" />
        <line x1="${pt.x.toFixed(1)}" y1="${(cy + 10).toFixed(1)}" x2="${(pt.x + 9).toFixed(1)}" y2="${(cy + 22).toFixed(1)}" />
      </g>`);
      out.push(`<text x="${pt.x.toFixed(1)}" y="${(yTop + headerH - 7).toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="13" font-weight="700" fill="${p.ink}">${escapeSvgText(pt.label)}</text>`);
    } else {
      const cy = isFooter ? yTop : yTop + (headerH - cardH) / 2;
      const rx = pt.x - pt.width / 2;
      const clipId = `${seqPrefix}-p-${pt.colorIdx}-${isFooter ? 'f' : 'h'}`;
      out.push(`<defs><clipPath id="${clipId}"><rect x="${rx.toFixed(1)}" y="${cy.toFixed(1)}" width="${pt.width.toFixed(1)}" height="${cardH}" rx="9" /></clipPath></defs>`);
      out.push(`<rect x="${rx.toFixed(1)}" y="${cy.toFixed(1)}" width="${pt.width.toFixed(1)}" height="${cardH}" rx="9" fill="${fill}" stroke="${stroke}" stroke-width="1.35" />`);
      out.push(`<rect x="${rx.toFixed(1)}" y="${cy.toFixed(1)}" width="${pt.width.toFixed(1)}" height="3.5" fill="${accent}" clip-path="url(#${clipId})" />`);
      out.push(`<text x="${pt.x.toFixed(1)}" y="${(cy + cardH / 2 + 1).toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="13" font-weight="700" fill="${p.ink}">${escapeSvgText(pt.label)}</text>`);
    }
  };

  for (const pt of participants) {
    drawParticipantHeader(pt, topY, false);
    drawParticipantHeader(pt, footerTopY, true);
  }

  for (const item of items) {
    if (item.kind === 'note') {
      const pts = item.actors.map(a => pMap.get(a)).filter(Boolean) as SeqParticipant[];
      if (pts.length === 0) continue;
      const maxLineW = Math.max(...item.lines.map(l => measureTextWidth(l, 12, 500)));
      let nw = Math.max(112, maxLineW + 28);
      let nx = pts[0].x - nw / 2;
      if (item.pos === 'left') {
        nx = pts[0].x - nw - 16;
      } else if (item.pos === 'right') {
        nx = pts[0].x + 16;
      } else if (pts.length > 1) {
        const minX = Math.min(...pts.map(pt => pt.x));
        const maxX = Math.max(...pts.map(pt => pt.x));
        nw = Math.max(nw, maxX - minX + 36);
        nx = (minX + maxX) / 2 - nw / 2;
      }
      nx = Math.max(16, Math.min(totalW - nw - 16, nx));
      const fold = 9;
      const ny = item.y;
      const nh = item.height;
      out.push(`<path d="M ${(nx + 7).toFixed(1)} ${ny.toFixed(1)} L ${(nx + nw - fold).toFixed(1)} ${ny.toFixed(1)} L ${(nx + nw).toFixed(1)} ${(ny + fold).toFixed(1)} L ${(nx + nw).toFixed(1)} ${(ny + nh - 7).toFixed(1)} Q ${(nx + nw).toFixed(1)} ${(ny + nh).toFixed(1)} ${(nx + nw - 7).toFixed(1)} ${(ny + nh).toFixed(1)} L ${(nx + 7).toFixed(1)} ${(ny + nh).toFixed(1)} Q ${nx.toFixed(1)} ${(ny + nh).toFixed(1)} ${nx.toFixed(1)} ${(ny + nh - 7).toFixed(1)} L ${nx.toFixed(1)} ${(ny + 7).toFixed(1)} Q ${nx.toFixed(1)} ${ny.toFixed(1)} ${(nx + 7).toFixed(1)} ${ny.toFixed(1)} Z" fill="${p.surfaces[2]}" stroke="${p.strokes[2]}" stroke-width="1.2" />`);
      out.push(`<path d="M ${(nx + nw - fold).toFixed(1)} ${ny.toFixed(1)} L ${(nx + nw - fold).toFixed(1)} ${(ny + fold).toFixed(1)} L ${(nx + nw).toFixed(1)} ${(ny + fold).toFixed(1)}" fill="none" stroke="${p.strokes[2]}" stroke-opacity="0.6" stroke-width="1.1" />`);
      out.push(renderMultilineText(item.lines, nx + nw / 2, ny + nh / 2, 17, `text-anchor="middle" font-size="12" font-weight="500" fill="${p.ink}"`));
      continue;
    }

    if (item.kind !== 'message') continue;
    const fromP = pMap.get(item.from);
    const toP = pMap.get(item.to);
    if (!fromP || !toP) continue;

    const dashAttr = item.dashed ? 'stroke-dasharray="5 4"' : '';
    const markerAttr = item.arrowKind === 'open' || item.arrowKind === 'async'
      ? `marker-end="url(#${seqArrowOpenId})"`
      : item.arrowKind === 'solid'
        ? `marker-end="url(#${seqArrowSolidId})"`
        : '';

    if (fromP === toP) {
      const x0 = fromP.x + 5;
      const loopW = 54;
      const loopH = 26;
      const y0 = item.y;
      out.push(`<path d="M ${x0.toFixed(1)} ${y0.toFixed(1)} L ${(x0 + loopW - 8).toFixed(1)} ${y0.toFixed(1)} Q ${(x0 + loopW).toFixed(1)} ${y0.toFixed(1)} ${(x0 + loopW).toFixed(1)} ${(y0 + 8).toFixed(1)} L ${(x0 + loopW).toFixed(1)} ${(y0 + loopH - 8).toFixed(1)} Q ${(x0 + loopW).toFixed(1)} ${(y0 + loopH).toFixed(1)} ${(x0 + loopW - 8).toFixed(1)} ${(y0 + loopH).toFixed(1)} L ${(x0 + 2).toFixed(1)} ${(y0 + loopH).toFixed(1)}" fill="none" stroke="${p.line}" stroke-width="1.55" ${dashAttr} ${markerAttr} />`);
      const badgePad = item.num !== undefined ? 24 : 0;
      const lw = measureTextWidth(item.text, 12.5, 500) + 12 + badgePad;
      const labelStartX = x0 + loopW + 6;
      out.push(`<rect x="${labelStartX.toFixed(1)}" y="${(y0 + loopH / 2 - 10).toFixed(1)}" width="${lw.toFixed(1)}" height="20" rx="5" fill="${p.bg}" fill-opacity="0.92" />`);
      if (item.num !== undefined) {
        out.push(`<circle cx="${(labelStartX + 12).toFixed(1)}" cy="${(y0 + loopH / 2).toFixed(1)}" r="8.5" fill="${p.series[0]}" />`);
        out.push(`<text x="${(labelStartX + 12).toFixed(1)}" y="${(y0 + loopH / 2).toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-family='${DIAGRAM_MONO_FAMILY}' font-size="9.5" font-weight="700" fill="#FFFFFF">${item.num}</text>`);
      }
      out.push(`<text x="${(labelStartX + 6 + badgePad).toFixed(1)}" y="${(y0 + loopH / 2).toFixed(1)}" text-anchor="start" dominant-baseline="central" font-size="12.5" font-weight="500" fill="${p.ink}">${escapeSvgText(item.text)}</text>`);
      continue;
    }

    const dir = toP.x > fromP.x ? 1 : -1;
    const x1 = fromP.x + dir * 6;
    const x2 = toP.x - dir * 7;
    const y = item.y;
    out.push(`<line x1="${x1.toFixed(1)}" y1="${y.toFixed(1)}" x2="${x2.toFixed(1)}" y2="${y.toFixed(1)}" stroke="${p.line}" stroke-width="1.55" ${dashAttr} ${markerAttr} />`);
    if (item.arrowKind === 'cross') {
      out.push(`<path d="M ${(x2 - 4).toFixed(1)} ${(y - 4).toFixed(1)} L ${(x2 + 4).toFixed(1)} ${(y + 4).toFixed(1)} M ${(x2 + 4).toFixed(1)} ${(y - 4).toFixed(1)} L ${(x2 - 4).toFixed(1)} ${(y + 4).toFixed(1)}" stroke="${p.line}" stroke-width="1.7" stroke-linecap="round" />`);
    }

    const midX = (x1 + x2) / 2;
    const labelY = y - 13;
    const numOffset = item.num !== undefined ? 22 : 0;
    const textW = measureTextWidth(item.text, 12.5, 500);
    const pillW = textW + numOffset + 14;
    const pillX = midX - pillW / 2;
    out.push(`<rect x="${pillX.toFixed(1)}" y="${(labelY - 10.5).toFixed(1)}" width="${pillW.toFixed(1)}" height="21" rx="6" fill="${p.bg}" fill-opacity="0.94" />`);

    if (item.num !== undefined) {
      const bx = pillX + 12;
      const badgeFill = theme === 'paper' ? '#FFFFFF' : p.series[0];
      const badgeStroke = theme === 'paper' ? '#171717' : 'none';
      const badgeInk = theme === 'paper' ? '#111111' : '#FFFFFF';
      out.push(`<circle cx="${bx.toFixed(1)}" cy="${labelY.toFixed(1)}" r="8.5" fill="${badgeFill}" stroke="${badgeStroke}" stroke-width="1.2" />`);
      out.push(`<text x="${bx.toFixed(1)}" y="${labelY.toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="10" font-weight="700" fill="${badgeInk}">${item.num}</text>`);
      out.push(`<text x="${(bx + 14).toFixed(1)}" y="${labelY.toFixed(1)}" text-anchor="start" dominant-baseline="central" font-size="12.5" font-weight="500" fill="${p.ink}">${escapeSvgText(item.text)}</text>`);
    } else {
      out.push(`<text x="${midX.toFixed(1)}" y="${labelY.toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="12.5" font-weight="500" fill="${p.ink}">${escapeSvgText(item.text)}</text>`);
    }
  }

  return wrapSvg(totalW, totalH, theme, out.join('\n'));
}

/* ============================================================================
 * 9. PUBLICATION-GRADE ARCHITECTURE DIAGRAM (replaces muddy Mermaid architecture-beta)
 * ========================================================================== */

interface ArchGroup {
  id: string;
  icon: string;
  label: string;
  parent?: string;
}

interface ArchNode {
  id: string;
  kind: 'service' | 'junction';
  icon: string;
  label: string;
  group?: string;
  gx: number;
  gy: number;
  x: number;
  y: number;
  w: number;
  h: number;
}

interface ArchEdge {
  from: string;
  fromSide: 'L' | 'R' | 'T' | 'B';
  to: string;
  toSide: 'L' | 'R' | 'T' | 'B';
  arrowLeft: boolean;
  arrowRight: boolean;
  label: string;
}

function drawArchIcon(icon: string, cx: number, cy: number, color: string, size = 18): string {
  const s = size / 24;
  const tx = cx - size / 2;
  const ty = cy - size / 2;
  const common = `fill="none" stroke="${color}" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"`;
  let inner = '';
  switch (icon.toLowerCase()) {
    case 'database':
      inner = `<ellipse cx="12" cy="5.5" rx="7.5" ry="3" ${common}/><path d="M4.5 5.5v13c0 1.66 3.36 3 7.5 3s7.5-1.34 7.5-3v-13" ${common}/><path d="M4.5 12c0 1.66 3.36 3 7.5 3s7.5-1.34 7.5-3" ${common}/>`;
      break;
    case 'disk':
      inner = `<rect x="4" y="3.5" width="16" height="17" rx="2.5" ${common}/><circle cx="12" cy="10.5" r="3.5" ${common}/><circle cx="12" cy="10.5" r="1" fill="${color}"/><line x1="8" y1="17" x2="16" y2="17" ${common}/>`;
      break;
    case 'cloud':
      inner = `<path d="M7.5 18.5h9.5a4 4 0 0 0 .8-7.92A5.5 5.5 0 0 0 7.2 8.7 4.2 4.2 0 0 0 7.5 18.5z" ${common}/>`;
      break;
    case 'internet':
      inner = `<circle cx="12" cy="12" r="8.5" ${common}/><ellipse cx="12" cy="12" rx="4" ry="8.5" ${common}/><line x1="3.8" y1="12" x2="20.2" y2="12" ${common}/>`;
      break;
    default:
      inner = `<rect x="3.5" y="4" width="17" height="6.5" rx="2" ${common}/><rect x="3.5" y="13.5" width="17" height="6.5" rx="2" ${common}/><circle cx="7.2" cy="7.25" r="1" fill="${color}"/><circle cx="7.2" cy="16.75" r="1" fill="${color}"/><line x1="11" y1="7.25" x2="17" y2="7.25" ${common}/><line x1="11" y1="16.75" x2="17" y2="16.75" ${common}/>`;
      break;
  }
  return `<g transform="translate(${tx.toFixed(1)}, ${ty.toFixed(1)}) scale(${s.toFixed(3)})">${inner}</g>`;
}

export function renderArchitectureSvg(source: string, theme: DiagramTheme): string | null {
  const rawLines = source.replace(/\r\n?/g, '\n').split('\n');
  let sawHeader = false;
  const groups: ArchGroup[] = [];
  const groupMap = new Map<string, ArchGroup>();
  const nodes: ArchNode[] = [];
  const nodeMap = new Map<string, ArchNode>();
  const edges: ArchEdge[] = [];

  for (const rawLine of rawLines) {
    const line = rawLine.trim();
    if (!line || line.startsWith('%%')) continue;
    if (!sawHeader) {
      if (!/^architecture(?:-beta)?\b/i.test(line)) return null;
      sawHeader = true;
      continue;
    }
    const gM = line.match(/^group\s+([A-Za-z0-9_-]+)(?:\(([^)]+)\))?\[([^\]]+)\](?:\s+in\s+([A-Za-z0-9_-]+))?$/i);
    if (gM) {
      const g: ArchGroup = { id: gM[1], icon: (gM[2] || 'cloud').trim(), label: gM[3].trim(), parent: gM[4] };
      groups.push(g);
      groupMap.set(g.id, g);
      continue;
    }
    const sM = line.match(/^service\s+([A-Za-z0-9_-]+)(?:\(([^)]+)\))?\[([^\]]+)\](?:\s+in\s+([A-Za-z0-9_-]+))?$/i);
    if (sM) {
      const n: ArchNode = { id: sM[1], kind: 'service', icon: (sM[2] || 'server').trim(), label: sM[3].trim(), group: sM[4], gx: 0, gy: 0, x: 0, y: 0, w: 132, h: 68 };
      nodes.push(n);
      nodeMap.set(n.id, n);
      continue;
    }
    const jM = line.match(/^junction\s+([A-Za-z0-9_-]+)(?:\s+in\s+([A-Za-z0-9_-]+))?$/i);
    if (jM) {
      const n: ArchNode = { id: jM[1], kind: 'junction', icon: 'junction', label: '', group: jM[2], gx: 0, gy: 0, x: 0, y: 0, w: 16, h: 16 };
      nodes.push(n);
      nodeMap.set(n.id, n);
      continue;
    }
    const eM = line.match(/^([A-Za-z0-9_-]+):([LRTB])\s*(<)?-(?:\[([^\]]+)\])?-(>)?\s*([LRTB]):([A-Za-z0-9_-]+)$/);
    if (eM) {
      edges.push({
        from: eM[1],
        fromSide: eM[2] as 'L' | 'R' | 'T' | 'B',
        arrowLeft: Boolean(eM[3]),
        label: (eM[4] || '').trim(),
        arrowRight: Boolean(eM[5]),
        toSide: eM[6] as 'L' | 'R' | 'T' | 'B',
        to: eM[7],
      });
      continue;
    }
    return null;
  }

  if (!sawHeader || nodes.length === 0) return null;

  const adj = new Map<string, Array<{ target: string; dx: number; dy: number }>>();
  const addAdj = (a: string, b: string, dx: number, dy: number) => {
    const list = adj.get(a) ?? [];
    list.push({ target: b, dx, dy });
    adj.set(a, list);
  };
  const sideDelta = (side: 'L' | 'R' | 'T' | 'B'): [number, number] =>
    side === 'R' ? [1, 0] : side === 'L' ? [-1, 0] : side === 'B' ? [0, 1] : [0, -1];

  for (const e of edges) {
    const [dx, dy] = sideDelta(e.fromSide);
    addAdj(e.from, e.to, dx, dy);
    addAdj(e.to, e.from, -dx, -dy);
  }

  const placed = new Set<string>();
  const occupied = new Set<string>();
  const keyOf = (gx: number, gy: number) => `${gx},${gy}`;

  let nextCompY = 0;
  for (const startNode of nodes) {
    if (placed.has(startNode.id)) continue;
    startNode.gx = 0;
    startNode.gy = nextCompY;
    placed.add(startNode.id);
    occupied.add(keyOf(0, nextCompY));
    const queue = [startNode];
    while (queue.length > 0) {
      const cur = queue.shift()!;
      for (const link of adj.get(cur.id) ?? []) {
        if (placed.has(link.target)) continue;
        const nb = nodeMap.get(link.target);
        if (!nb) continue;
        let tx = cur.gx + link.dx;
        let ty = cur.gy + link.dy;
        while (occupied.has(keyOf(tx, ty))) {
          tx += link.dx || 1;
          ty += link.dy;
        }
        nb.gx = tx;
        nb.gy = ty;
        placed.add(nb.id);
        occupied.add(keyOf(tx, ty));
        queue.push(nb);
      }
    }
    const maxY = Math.max(...nodes.filter(n => placed.has(n.id)).map(n => n.gy));
    nextCompY = maxY + 2;
  }

  const minGx = Math.min(...nodes.map(n => n.gx));
  const minGy = Math.min(...nodes.map(n => n.gy));
  for (const n of nodes) {
    n.gx -= minGx;
    n.gy -= minGy;
  }

  for (const n of nodes) {
    if (n.kind === 'service') {
      const lw = measureTextWidth(n.label, 13.5, 700);
      n.w = Math.max(132, lw + 66);
      n.h = 62;
    }
  }

  const maxGx = Math.max(...nodes.map(n => n.gx));
  const maxGy = Math.max(...nodes.map(n => n.gy));

  const colW = new Array(maxGx + 1).fill(0);
  for (let c = 0; c <= maxGx; c++) {
    const colNodes = nodes.filter(n => n.gx === c);
    const hasService = colNodes.some(n => n.kind === 'service');
    colW[c] = hasService ? Math.max(132, ...colNodes.map(n => n.w)) : 36;
  }

  const colX = new Array(maxGx + 1).fill(0);
  let cx = 64;
  for (let c = 0; c <= maxGx; c++) {
    if (c > 0) {
      const prevGroups = new Set(nodes.filter(n => n.gx === c - 1).map(n => n.group).filter(Boolean));
      const curGroups = new Set(nodes.filter(n => n.gx === c).map(n => n.group).filter(Boolean));
      const crossGroup = [...curGroups].some(g => !prevGroups.has(g));
      const gap = crossGroup ? 94 : (colW[c] <= 40 || colW[c - 1] <= 40 ? 52 : 76);
      cx += colW[c - 1] / 2 + gap + colW[c] / 2;
    } else {
      cx += colW[c] / 2;
    }
    colX[c] = cx;
  }

  const rowY = new Array(maxGy + 1).fill(0);
  let cy = 96;
  for (let r = 0; r <= maxGy; r++) {
    if (r > 0) cy += 174;
    rowY[r] = cy;
  }

  for (const n of nodes) {
    n.x = colX[n.gx];
    n.y = rowY[n.gy];
  }

  const p = DIAGRAM_PALETTES[theme];
  const groupBoxes = new Map<string, { x: number; y: number; w: number; h: number; idx: number }>();
  groups.forEach((g, idx) => {
    const members = nodes.filter(n => n.group === g.id);
    if (members.length === 0) return;
    const minX = Math.min(...members.map(m => m.x - m.w / 2)) - 26;
    const maxX = Math.max(...members.map(m => m.x + m.w / 2)) + 26;
    const minY = Math.min(...members.map(m => m.y - m.h / 2)) - 48;
    const maxY = Math.max(...members.map(m => m.y + m.h / 2)) + 26;
    const titleNeed = measureTextWidth(g.label, 13, 700) + 56;
    const w = Math.max(maxX - minX, titleNeed + 20);
    groupBoxes.set(g.id, { x: minX, y: minY, w, h: maxY - minY, idx });
  });

  let minBoundX = Infinity, minBoundY = Infinity, maxBoundX = -Infinity, maxBoundY = -Infinity;
  for (const b of groupBoxes.values()) {
    minBoundX = Math.min(minBoundX, b.x);
    minBoundY = Math.min(minBoundY, b.y);
    maxBoundX = Math.max(maxBoundX, b.x + b.w);
    maxBoundY = Math.max(maxBoundY, b.y + b.h);
  }
  for (const n of nodes) {
    minBoundX = Math.min(minBoundX, n.x - n.w / 2);
    minBoundY = Math.min(minBoundY, n.y - n.h / 2);
    maxBoundX = Math.max(maxBoundX, n.x + n.w / 2);
    maxBoundY = Math.max(maxBoundY, n.y + n.h / 2);
  }
  const shiftX = 36 - minBoundX;
  const shiftY = 34 - minBoundY;
  const totalW = maxBoundX - minBoundX + 72;
  const totalH = maxBoundY - minBoundY + 68;

  const out: string[] = [];
  const archArrowId = `arch-arrow-${++customSvgIdSeq}`;
  out.push(`<defs>
    <marker id="${archArrowId}" viewBox="0 0 10 10" refX="8.6" refY="5" markerWidth="7.5" markerHeight="7.5" orient="auto-start-reverse">
      <path d="M 1.2 1.6 L 8.8 5 L 1.2 8.4 z" fill="${p.line}" />
    </marker>
  </defs>`);
  out.push(`<g transform="translate(${shiftX.toFixed(1)}, ${shiftY.toFixed(1)})">`);

  for (const g of groups) {
    const box = groupBoxes.get(g.id);
    if (!box) continue;
    const ci = box.idx % p.surfaces.length;
    const gFill = p.surfaces[ci];
    const gStroke = p.strokes[ci];
    const gAccent = p.series[ci];
    out.push(`<rect x="${box.x.toFixed(1)}" y="${box.y.toFixed(1)}" width="${box.w.toFixed(1)}" height="${box.h.toFixed(1)}" rx="14" fill="${gFill}" fill-opacity="${theme === 'dark' ? '0.24' : '0.46'}" stroke="${gStroke}" stroke-opacity="0.58" stroke-width="1.35" stroke-dasharray="6 4" />`);
    out.push(`<rect x="${(box.x + 12).toFixed(1)}" y="${(box.y + 10).toFixed(1)}" width="24" height="24" rx="7" fill="${gAccent}" />`);
    out.push(drawArchIcon(g.icon, box.x + 24, box.y + 22, '#FFFFFF', 14));
    out.push(`<text x="${(box.x + 44).toFixed(1)}" y="${(box.y + 22.5).toFixed(1)}" text-anchor="start" dominant-baseline="central" font-size="13" font-weight="700" fill="${p.ink}">${escapeSvgText(g.label)}</text>`);
  }

  const portOf = (n: ArchNode, side: 'L' | 'R' | 'T' | 'B'): [number, number] => {
    const hw = n.kind === 'junction' ? 6 : n.w / 2;
    const hh = n.kind === 'junction' ? 6 : n.h / 2;
    if (side === 'L') return [n.x - hw, n.y];
    if (side === 'R') return [n.x + hw, n.y];
    if (side === 'T') return [n.x, n.y - hh];
    return [n.x, n.y + hh];
  };

  for (const e of edges) {
    const fn = nodeMap.get(e.from);
    const tn = nodeMap.get(e.to);
    if (!fn || !tn) continue;
    const [sx, sy] = portOf(fn, e.fromSide);
    const [ex, ey] = portOf(tn, e.toSide);
    const endMarker = e.arrowRight && tn.kind !== 'junction' ? `marker-end="url(#${archArrowId})"` : '';
    const startMarker = e.arrowLeft && fn.kind !== 'junction' ? `marker-start="url(#${archArrowId})"` : '';
    let pathD = '';
    if (Math.abs(sx - ex) < 1.5 || Math.abs(sy - ey) < 1.5) {
      pathD = `M ${sx.toFixed(1)} ${sy.toFixed(1)} L ${ex.toFixed(1)} ${ey.toFixed(1)}`;
    } else if ((e.fromSide === 'L' || e.fromSide === 'R') && (e.toSide === 'L' || e.toSide === 'R')) {
      const mx = (sx + ex) / 2;
      pathD = `M ${sx.toFixed(1)} ${sy.toFixed(1)} L ${mx.toFixed(1)} ${sy.toFixed(1)} L ${mx.toFixed(1)} ${ey.toFixed(1)} L ${ex.toFixed(1)} ${ey.toFixed(1)}`;
    } else {
      const c1x = e.fromSide === 'R' ? sx + 28 : e.fromSide === 'L' ? sx - 28 : sx;
      const c1y = e.fromSide === 'B' ? sy + 28 : e.fromSide === 'T' ? sy - 28 : sy;
      const c2x = e.toSide === 'R' ? ex + 28 : e.toSide === 'L' ? ex - 28 : ex;
      const c2y = e.toSide === 'B' ? ey + 28 : e.toSide === 'T' ? ey - 28 : ey;
      pathD = `M ${sx.toFixed(1)} ${sy.toFixed(1)} C ${c1x.toFixed(1)} ${c1y.toFixed(1)}, ${c2x.toFixed(1)} ${c2y.toFixed(1)}, ${ex.toFixed(1)} ${ey.toFixed(1)}`;
    }
    out.push(`<path d="${pathD}" fill="none" stroke="${p.line}" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" ${startMarker} ${endMarker} />`);

    if (e.label) {
      const mx = (sx + ex) / 2;
      const my = (sy + ey) / 2;
      const lw = measureTextWidth(e.label, 11.5, 600, true) + 16;
      out.push(`<rect x="${(mx - lw / 2).toFixed(1)}" y="${(my - 10.5).toFixed(1)}" width="${lw.toFixed(1)}" height="21" rx="10.5" fill="${p.card}" stroke="${p.border}" stroke-opacity="0.35" stroke-width="1" />`);
      out.push(`<text x="${mx.toFixed(1)}" y="${my.toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-family='${DIAGRAM_MONO_FAMILY}' font-size="11" font-weight="600" fill="${p.ink}">${escapeSvgText(e.label)}</text>`);
    }
  }

  nodes.forEach((n, idx) => {
    const gBox = n.group ? groupBoxes.get(n.group) : undefined;
    const ci = (gBox ? gBox.idx : idx) % p.series.length;
    const accent = p.series[ci];
    const stroke = p.strokes[ci];
    const surface = p.surfaces[ci];

    if (n.kind === 'junction') {
      out.push(`<circle cx="${n.x.toFixed(1)}" cy="${n.y.toFixed(1)}" r="6" fill="${p.card}" stroke="${accent}" stroke-width="2.2" />`);
      out.push(`<circle cx="${n.x.toFixed(1)}" cy="${n.y.toFixed(1)}" r="2.2" fill="${accent}" />`);
      return;
    }

    const x = n.x - n.w / 2;
    const y = n.y - n.h / 2;
    out.push(`<rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${n.w.toFixed(1)}" height="${n.h}" rx="11" fill="${p.card}" stroke="${stroke}" stroke-opacity="0.72" stroke-width="1.35" />`);
    out.push(`<rect x="${(x + 11).toFixed(1)}" y="${(y + 13).toFixed(1)}" width="36" height="36" rx="9" fill="${surface}" stroke="${stroke}" stroke-opacity="0.3" stroke-width="1" />`);
    out.push(drawArchIcon(n.icon, x + 29, y + 31, accent, 19));
    out.push(`<text x="${(x + 58).toFixed(1)}" y="${(y + n.h / 2).toFixed(1)}" text-anchor="start" dominant-baseline="central" font-size="13.5" font-weight="700" fill="${p.ink}">${escapeSvgText(n.label)}</text>`);
  });

  out.push(`</g>`);
  return wrapSvg(totalW, totalH, theme, out.join('\n'));
}

/* ============================================================================
 * 10. PUBLICATION-GRADE C4 ARCHITECTURE DIAGRAM (eliminates giant empty Person circles)
 * ========================================================================== */

interface C4Node {
  id: string;
  kind: 'person' | 'person_ext' | 'system' | 'system_ext' | 'container' | 'component' | 'db';
  stereotype: string;
  label: string;
  tech: string;
  descr: string;
  x: number;
  y: number;
  w: number;
  h: number;
}

interface C4Rel {
  from: string;
  to: string;
  label: string;
  tech: string;
  bi: boolean;
}

function splitC4Args(raw: string): string[] {
  const args: string[] = [];
  let cur = '';
  let quote: string | null = null;
  for (let i = 0; i < raw.length; i++) {
    const ch = raw[i];
    if (quote) {
      if (ch === quote && raw[i - 1] !== '\\') quote = null;
      else cur += ch;
    } else if (ch === '"' || ch === "'") {
      quote = ch;
    } else if (ch === ',') {
      args.push(cur.trim());
      cur = '';
    } else {
      cur += ch;
    }
  }
  if (cur.trim()) args.push(cur.trim());
  return args;
}

export function renderC4DiagramSvg(source: string, theme: DiagramTheme): string | null {
  const rawLines = source.replace(/\r\n?/g, '\n').split('\n');
  let sawHeader = false;
  let title = '';
  let colsPerRow = 3;
  const nodes: C4Node[] = [];
  const nodeMap = new Map<string, C4Node>();
  const rels: C4Rel[] = [];

  for (const rawLine of rawLines) {
    const line = rawLine.trim();
    if (!line || line.startsWith('%%')) continue;
    if (!sawHeader) {
      if (!/^C4(?:Context|Container|Component|Dynamic|Deployment)\b/i.test(line)) return null;
      sawHeader = true;
      continue;
    }
    const titleM = line.match(/^title\s+(.+)$/i);
    if (titleM) { title = titleM[1].trim(); continue; }
    if (/^(?:System_Boundary|Enterprise_Boundary|Container_Boundary|Boundary|Deployment_Node)\s*\(/i.test(line)) {
      return null;
    }
    const cfgM = line.match(/^UpdateLayoutConfig\(([\s\S]+)\)$/i);
    if (cfgM) {
      const colM = cfgM[1].match(/\$c4ShapeInRow\s*=\s*"?(\d+)"?/i);
      if (colM) colsPerRow = Math.max(1, Math.min(5, Number(colM[1])));
      continue;
    }

    const callM = line.match(/^([A-Za-z_]+)\(([\s\S]+)\)$/);
    if (!callM) continue;
    const fn = callM[1];
    const args = splitC4Args(callM[2]);

    if (/^(?:Person|Person_Ext|System|System_Ext|SystemDb|SystemDb_Ext|SystemQueue|Container|Container_Ext|ContainerDb|ContainerQueue|Component|Component_Ext|ComponentDb)$/i.test(fn)) {
      const id = args[0];
      const label = args[1] || id;
      const hasTech = /^(?:Container|Component)/i.test(fn) && args.length >= 4;
      const tech = hasTech ? args[2] : '';
      const descr = hasTech ? (args[3] || '') : (args[2] || '');
      const lower = fn.toLowerCase();
      const kind: C4Node['kind'] = lower.includes('db')
        ? 'db'
        : lower === 'person_ext'
          ? 'person_ext'
          : lower === 'person'
            ? 'person'
            : lower.includes('ext')
              ? 'system_ext'
              : lower.startsWith('container')
                ? 'container'
                : lower.startsWith('component')
                  ? 'component'
                  : 'system';
      const stereotype = kind === 'person'
        ? 'Person'
        : kind === 'person_ext'
          ? 'External Person'
          : kind === 'system_ext'
            ? 'External System'
            : kind === 'db'
              ? (tech ? `Database · ${tech}` : 'Database')
              : kind === 'container'
                ? (tech ? `Container · ${tech}` : 'Container')
                : kind === 'component'
                  ? (tech ? `Component · ${tech}` : 'Component')
                  : 'Software System';
      const node: C4Node = { id, kind, stereotype, label, tech, descr, x: 0, y: 0, w: 224, h: 98 };
      nodes.push(node);
      nodeMap.set(id, node);
      continue;
    }

    if (/^(?:Bi)?Rel(?:_[DULR]|_Back|_Neighbor)?$/i.test(fn) && args.length >= 3) {
      rels.push({
        from: args[0],
        to: args[1],
        label: args[2] || '',
        tech: args[3] || '',
        bi: fn.toLowerCase().startsWith('birel'),
      });
    }
  }

  if (!sawHeader || nodes.length === 0) return null;

  const p = DIAGRAM_PALETTES[theme];
  const cardW = 228;
  const cardH = 100;
  const gapX = 96;
  const gapY = 92;
  const padX = 48;
  const padTop = title ? 76 : 38;
  const padBottom = 42;

  const cols = Math.min(colsPerRow, nodes.length);
  const rows = Math.ceil(nodes.length / cols);

  nodes.forEach((n, i) => {
    const col = i % cols;
    const row = Math.floor(i / cols);
    n.w = cardW;
    n.h = cardH;
    n.x = padX + col * (cardW + gapX) + cardW / 2;
    n.y = padTop + row * (cardH + gapY) + cardH / 2;
  });

  const totalW = padX * 2 + cols * cardW + Math.max(0, cols - 1) * gapX;
  const totalH = padTop + rows * cardH + Math.max(0, rows - 1) * gapY + padBottom;

  const out: string[] = [];
  const c4ArrowId = `c4-arrow-${++customSvgIdSeq}`;
  out.push(`<defs>
    <marker id="${c4ArrowId}" viewBox="0 0 10 10" refX="8.6" refY="5" markerWidth="7.5" markerHeight="7.5" orient="auto-start-reverse">
      <path d="M 1.2 1.6 L 8.8 5 L 1.2 8.4 z" fill="${p.line}" />
    </marker>
  </defs>`);

  if (title) {
    out.push(`<text x="${(totalW / 2).toFixed(1)}" y="38" text-anchor="middle" font-size="17" font-weight="700" fill="${p.ink}">${escapeSvgText(title)}</text>`);
  }

  for (const rel of rels) {
    const a = nodeMap.get(rel.from);
    const b = nodeMap.get(rel.to);
    if (!a || !b) continue;
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    let sx = a.x, sy = a.y, ex = b.x, ey = b.y;
    if (Math.abs(dx) >= Math.abs(dy)) {
      const sign = dx >= 0 ? 1 : -1;
      sx = a.x + sign * (a.w / 2);
      ex = b.x - sign * (b.w / 2 + 2);
    } else {
      const sign = dy >= 0 ? 1 : -1;
      sy = a.y + sign * (a.h / 2);
      ey = b.y - sign * (b.h / 2 + 2);
    }
    const pathD = Math.abs(sx - ex) < 1.5 || Math.abs(sy - ey) < 1.5
      ? `M ${sx.toFixed(1)} ${sy.toFixed(1)} L ${ex.toFixed(1)} ${ey.toFixed(1)}`
      : `M ${sx.toFixed(1)} ${sy.toFixed(1)} C ${((sx + ex) / 2).toFixed(1)} ${sy.toFixed(1)}, ${((sx + ex) / 2).toFixed(1)} ${ey.toFixed(1)}, ${ex.toFixed(1)} ${ey.toFixed(1)}`;
    out.push(`<path d="${pathD}" fill="none" stroke="${p.line}" stroke-width="1.6" ${rel.bi ? `marker-start="url(#${c4ArrowId})"` : ''} marker-end="url(#${c4ArrowId})" />`);

    const labelText = rel.tech ? `${rel.label} [${rel.tech}]` : rel.label;
    if (labelText) {
      const mx = (sx + ex) / 2;
      const my = (sy + ey) / 2;
      const lw = measureTextWidth(labelText, 11.5, 600) + 18;
      out.push(`<rect x="${(mx - lw / 2).toFixed(1)}" y="${(my - 11).toFixed(1)}" width="${lw.toFixed(1)}" height="22" rx="11" fill="${p.card}" stroke="${p.border}" stroke-opacity="0.32" stroke-width="1" />`);
      out.push(`<text x="${mx.toFixed(1)}" y="${my.toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-size="11.5" font-weight="600" fill="${p.ink}">${escapeSvgText(labelText)}</text>`);
    }
  }

  const kindPalette = (kind: C4Node['kind']): number => {
    switch (kind) {
      case 'person': return 0;
      case 'person_ext': return 3;
      case 'system': return 1;
      case 'system_ext': return 3;
      case 'container': return 0;
      case 'db': return 4;
      default: return 2;
    }
  };

  nodes.forEach((n, idx) => {
    const ci = kindPalette(n.kind) % p.series.length;
    const accent = p.series[ci];
    const stroke = p.strokes[ci];
    const surface = p.surfaces[ci];
    const x = n.x - n.w / 2;
    const y = n.y - n.h / 2;
    const clipId = `${c4ArrowId}-card-${idx}`;

    out.push(`<defs><clipPath id="${clipId}"><rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${n.w}" height="${n.h}" rx="12" /></clipPath></defs>`);
    out.push(`<rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${n.w}" height="${n.h}" rx="12" fill="${surface}" stroke="${stroke}" stroke-width="1.4" />`);
    out.push(`<rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${n.w}" height="4" fill="${accent}" clip-path="url(#${clipId})" />`);

    const iconCx = x + 28;
    const iconCy = y + 32;
    out.push(`<circle cx="${iconCx.toFixed(1)}" cy="${iconCy.toFixed(1)}" r="15" fill="${p.card}" stroke="${stroke}" stroke-opacity="0.35" stroke-width="1.1" />`);
    if (n.kind === 'person' || n.kind === 'person_ext') {
      out.push(`<g stroke="${accent}" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" fill="none">
        <circle cx="${iconCx.toFixed(1)}" cy="${(iconCy - 4.2).toFixed(1)}" r="3.8" />
        <path d="M ${(iconCx - 6.8).toFixed(1)} ${(iconCy + 6.5).toFixed(1)} C ${(iconCx - 6.8).toFixed(1)} ${(iconCy + 2.2).toFixed(1)}, ${(iconCx + 6.8).toFixed(1)} ${(iconCy + 2.2).toFixed(1)}, ${(iconCx + 6.8).toFixed(1)} ${(iconCy + 6.5).toFixed(1)}" />
      </g>`);
    } else if (n.kind === 'db') {
      out.push(drawArchIcon('database', iconCx, iconCy, accent, 15));
    } else if (n.kind === 'system_ext') {
      out.push(drawArchIcon('cloud', iconCx, iconCy, accent, 15));
    } else {
      out.push(drawArchIcon('server', iconCx, iconCy, accent, 15));
    }

    const textX = x + 52;
    out.push(`<text x="${textX.toFixed(1)}" y="${(y + 24).toFixed(1)}" text-anchor="start" dominant-baseline="central" font-family='${DIAGRAM_MONO_FAMILY}' font-size="10" font-weight="600" fill="${accent}">«${escapeSvgText(n.stereotype)}»</text>`);
    out.push(`<text x="${textX.toFixed(1)}" y="${(y + 42).toFixed(1)}" text-anchor="start" dominant-baseline="central" font-size="14" font-weight="700" fill="${p.ink}">${escapeSvgText(n.label)}</text>`);
    if (n.descr) {
      const descLines = wrapTextLines(n.descr, n.w - 30, 12, 400).slice(0, 2);
      out.push(renderMultilineText(descLines, x + 16, y + 73, 16, `text-anchor="start" font-size="12" font-weight="400" fill="${p.muted}"`));
    }
  });

  return wrapSvg(totalW, totalH, theme, out.join('\n'));
}
