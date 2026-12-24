import { normalizeDiagramTheme, type DiagramTheme } from './diagramRenderer';

/**
 * Authentic UML Use Case Diagram SVG renderer.
 * Supports clean, readable syntax:
 *   usecaseDiagram
 *     system "System Name"
 *     actor U1 "User" left
 *     actor A1 "Admin" right
 *     usecase UC1 "Edit Notes"
 *     U1 -- UC1
 *     UC1 ..> UC2 : <<include>>
 */

interface ActorSpec {
  id: string;
  label: string;
  side: 'left' | 'right';
}

interface UseCaseSpec {
  id: string;
  label: string;
}

interface RelationSpec {
  line: number;
  from: string;
  to: string;
  dashed: boolean;
  arrow: boolean;
  label: string;
}

function escapeXml(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

export function isUseCaseDsl(source: string): boolean {
  const firstMeaningful = source
    .split('\n')
    .map(l => l.trim())
    .find(l => l.length > 0 && !l.startsWith('%%') && !l.startsWith('//'));
  return Boolean(firstMeaningful && /^usecaseDiagram\b/i.test(firstMeaningful));
}

export function renderUseCaseDiagramSvg(source: string, theme: DiagramTheme | 'default' | 'forest' = 'warm', id = 'uc'): string {
  let systemTitle = 'System';
  const actors: ActorSpec[] = [];
  const usecases: UseCaseSpec[] = [];
  const relations: RelationSpec[] = [];
  const seenActors = new Set<string>();
  const seenCases = new Set<string>();

  for (const [index, rawLine] of source.split('\n').entries()) {
    const line = rawLine.trim().replace(/[“”]/g, '"');
    if (!line || line.startsWith('%%') || line.startsWith('//') || /^usecaseDiagram\b/i.test(line)) {
      continue;
    }

    const sysMatch = line.match(/^system\s+"([^"]+)"/i) || line.match(/^system\s+(.+)$/i);
    if (sysMatch) {
      systemTitle = sysMatch[1].trim();
      continue;
    }

    const actorMatch = line.match(/^actor\s+([A-Za-z0-9_]+)\s+"([^"]+)"(?:\s+(left|right))?$/i)
      || line.match(/^actor\s+([A-Za-z0-9_]+)(?:\s+(left|right))?$/i);
    if (actorMatch) {
      const id = actorMatch[1];
      const hasQuoted = line.includes('"');
      const label = hasQuoted ? actorMatch[2] : id;
      const sideRaw = (hasQuoted ? actorMatch[3] : actorMatch[2])?.toLowerCase();
      const side: 'left' | 'right' = sideRaw === 'right' ? 'right' : 'left';
      if (seenActors.has(id) || seenCases.has(id)) throw new Error('Line ' + (index + 1) + ' · Duplicate ID ' + id);
      seenActors.add(id);
      actors.push({ id, label, side });
      continue;
    }

    const ucMatch = line.match(/^usecase\s+([A-Za-z0-9_]+)\s+"([^"]+)"$/i)
      || line.match(/^usecase\s+([A-Za-z0-9_]+)\s+(.+)$/i);
    if (ucMatch) {
      const id = ucMatch[1];
      const label = ucMatch[2].trim();
      if (seenActors.has(id) || seenCases.has(id)) throw new Error('Line ' + (index + 1) + ' · Duplicate ID ' + id);
      seenCases.add(id);
      usecases.push({ id, label });
      continue;
    }

    const relMatch = line.match(/^([A-Za-z0-9_]+)\s*(-->|--|\.\.>|\.\.)\s*([A-Za-z0-9_]+)(?:\s*:\s*(.+))?$/);
    if (relMatch) {
      const [, from, op, to, rawLabel] = relMatch;
      relations.push({
        line: index + 1, from,
        to,
        dashed: op.includes('.'),
        arrow: op.includes('>'),
        label: rawLabel ? rawLabel.trim().replace(/^<<(.+)>>$/, '«$1»') : '',
      });
      continue;
    }
    throw new Error('Line ' + (index + 1) + ' · Unknown use case statement');
  }

  if (actors.length === 0 && usecases.length === 0) {
    throw new Error('Add at least one actor or usecase (e.g. actor U1 "User" left / usecase UC1 "Login")');
  }

  const leftActors = actors.filter(a => a.side === 'left');
  const rightActors = actors.filter(a => a.side === 'right');

  const padX = 46;
  const context = typeof document === 'undefined' ? null : document.createElement('canvas').getContext('2d');
  if (context) context.font = '600 14px -apple-system, BlinkMacSystemFont, sans-serif';
  const measure = (label: string) => Math.ceil(context?.measureText(label).width ?? label.length * 14);
  const actorColW = Math.max(136, ...actors.map(a => measure(a.label) + 16));
  const hasLeft = leftActors.length > 0;
  const hasRight = rightActors.length > 0;
  const sysX = padX + (hasLeft ? actorColW + 44 : 0);

  // Measure widest usecase label to size ovals & system boundary cleanly
  const ovalRx = Math.max(84, ...usecases.map(uc => measure(uc.label) / 2 + 24));
  const ovalRy = 26;
  const hasInternalRel = relations.some(r => seenCases.has(r.from) && seenCases.has(r.to));
  const sysW = Math.max(measure(systemTitle) + 44, ovalRx * 2 + (hasInternalRel ? 252 : 108));
  const sysXEnd = sysX + sysW;
  const totalW = sysXEnd + (hasRight ? actorColW + 44 : 0) + padX;

  const ucRowGap = 78;
  const sysTop = 36;
  const sysContentH = Math.max(200, usecases.length * ucRowGap + 64);
  const actorBandH = Math.max(leftActors.length, rightActors.length) * 118 + 60;
  const sysH = Math.max(sysContentH, actorBandH);
  const totalH = sysTop + sysH + 36;

  const [bg, sysFill, sysStroke, ink, muted, ucFill, ucStroke, lineColor, relColor] = {
    paper:    ['#FFFFFF', '#FFFFFF', '#111111', '#111111', '#404040', '#F4F4F4', '#111111', '#111111', '#111111'],
    warm:     ['#FAF8F4', '#FFFDF9', '#8C7A63', '#1C1917', '#57534E', '#F3EDE2', '#8C7A63', '#57534E', '#786047'],
    academic: ['#FFFFFF', '#F8FAFC', '#1E3A5F', '#14263C', '#475569', '#EFF4FA', '#1E3A5F', '#1E3A5F', '#0F766E'],
    nature:   ['#FFFFFF', '#FAFCFA', '#2D5A43', '#172D24', '#40604F', '#F1F6F3', '#2D5A43', '#284B3B', '#B45309'],
    neutral:  ['#FFFFFF', '#FAFAFA', '#52525B', '#18181B', '#525252', '#F5F5F7', '#27272A', '#3F3F46', '#27272A'],
    dark:     ['#16181D', '#22262F', '#748399', '#F8FAFC', '#CBD5E1', '#364457', '#E5A93B', '#D3DCE9', '#60A5FA'],
  }[normalizeDiagramTheme(theme)];

  const coords = new Map<string, { x: number; y: number; rx: number; ry: number; kind: 'actor' | 'usecase' }>();

  leftActors.forEach((actor, idx) => {
    const x = padX + actorColW / 2;
    const y = sysTop + ((idx + 1) * sysH) / (leftActors.length + 1);
    coords.set(actor.id, { x, y, rx: 24, ry: 34, kind: 'actor' });
  });
  rightActors.forEach((actor, idx) => {
    const x = sysXEnd + 44 + actorColW / 2;
    const y = sysTop + ((idx + 1) * sysH) / (rightActors.length + 1);
    coords.set(actor.id, { x, y, rx: 24, ry: 34, kind: 'actor' });
  });
  usecases.forEach((uc, idx) => {
    const x = sysX + sysW / 2 - (hasInternalRel ? 18 : 0);
    const y = sysTop + 70 + idx * ucRowGap;
    coords.set(uc.id, { x, y, rx: ovalRx, ry: ovalRy, kind: 'usecase' });
  });

  const parts: string[] = [];
  parts.push(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${totalW} ${totalH}" width="${totalW}" height="${totalH}">`);
  parts.push(`<defs>
    <marker id="${id}-arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
      <path d="M 1 1.5 L 9 5 L 1 8.5" fill="none" stroke="${relColor}" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" />
    </marker>
    <marker id="${id}-solid-arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
      <path d="M 1 1.5 L 9 5 L 1 8.5" fill="none" stroke="${lineColor}" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" />
    </marker>
  </defs>`);
  parts.push(`<rect x="0" y="0" width="${totalW}" height="${totalH}" rx="12" fill="${bg}" stroke="none" />`);

  // System Boundary box
  parts.push(`<rect x="${sysX}" y="${sysTop}" width="${sysW}" height="${sysH}" rx="14" fill="${sysFill}" stroke="${sysStroke}" stroke-width="1.25" />`);
  parts.push(`<text x="${sysX + sysW / 2}" y="${sysTop + 26}" text-anchor="middle" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="14" font-weight="700" fill="${ink}">${escapeXml(systemTitle)}</text>`);
  parts.push(`<line fill="none" x1="${sysX + 18}" y1="${sysTop + 38}" x2="${sysXEnd - 18}" y2="${sysTop + 38}" stroke="${sysStroke}" stroke-opacity="0.5" stroke-width="1" />`);

  // Relations
  let internalIdx = 0;
  for (const rel of relations) {
    const a = coords.get(rel.from);
    const b = coords.get(rel.to);
    if (!a || !b) throw new Error('Line ' + rel.line + ' · Unknown ID ' + (!a ? rel.from : rel.to));

    if (a.kind === 'usecase' && b.kind === 'usecase') {
      // Smooth right-side arc between two Use Cases inside the boundary
      const offset = 72 + (internalIdx % 3) * 22;
      internalIdx += 1;
      const sx = a.x + a.rx;
      const sy = a.y;
      const ex = b.x + b.rx;
      const ey = b.y;
      const cx = Math.max(sx, ex) + offset;
      const stroke = rel.dashed ? relColor : lineColor;
      const dash = rel.dashed ? 'stroke-dasharray="5 4"' : '';
      const marker = rel.arrow ? (rel.dashed ? `marker-end="url(#${id}-arrow)"` : `marker-end="url(#${id}-solid-arrow)"`) : '';
      parts.push(`<path d="M ${sx} ${sy} C ${cx} ${sy}, ${cx} ${ey}, ${ex} ${ey}" fill="none" stroke="${stroke}" stroke-width="1.5" ${dash} ${marker} />`);
      if (rel.label) {
        const lx = sx + 0.75 * offset;
        const ly = (sy + ey) / 2;
        const pillW = Math.max(66, measure(rel.label) + 16);
        parts.push(`<rect x="${lx - pillW / 2}" y="${ly - 10}" width="${pillW}" height="20" rx="10" fill="${sysFill}" stroke="${stroke}" stroke-opacity="0.35" stroke-width="1" />`);
        parts.push(`<text x="${lx}" y="${ly + 4}" text-anchor="middle" font-family="ui-monospace, Menlo, monospace" font-size="10.5" font-weight="600" fill="${stroke}">${escapeXml(rel.label)}</text>`);
      }
      continue;
    }

    // Actor <-> Use Case straight connector touching boundary edges cleanly
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    const dist = Math.hypot(dx, dy) || 1;
    const ux = dx / dist;
    const uy = dy / dist;
    // Intersect the ray with the ellipse, including for diagonal arrows.
    const radius = (p: typeof a) => dist / (Math.hypot(dx / p.rx, dy / p.ry) || 1);
    const start = radius(a);
    const end = radius(b);
    const sx = a.x + ux * start;
    const sy = a.y + uy * start;
    const ex = b.x - ux * end;
    const ey = b.y - uy * end;
    const stroke = rel.dashed ? relColor : lineColor;
    const dash = rel.dashed ? 'stroke-dasharray="5 4"' : '';
    const marker = rel.arrow ? (rel.dashed ? `marker-end="url(#${id}-arrow)"` : `marker-end="url(#${id}-solid-arrow)"`) : '';
    parts.push(`<line fill="none" x1="${sx.toFixed(1)}" y1="${sy.toFixed(1)}" x2="${ex.toFixed(1)}" y2="${ey.toFixed(1)}" stroke="${stroke}" stroke-width="1.5" ${dash} ${marker} />`);
    if (rel.label) {
      const mx = (sx + ex) / 2;
      const my = (sy + ey) / 2 - 6;
      parts.push(`<text x="${mx.toFixed(1)}" y="${my.toFixed(1)}" text-anchor="middle" font-family="-apple-system, sans-serif" font-size="11" fill="${muted}">${escapeXml(rel.label)}</text>`);
    }
  }

  // Use Case Ovals
  for (const uc of usecases) {
    const pos = coords.get(uc.id);
    if (!pos) continue;
    parts.push(`<ellipse cx="${pos.x}" cy="${pos.y}" rx="${pos.rx}" ry="${pos.ry}" fill="${ucFill}" stroke="${ucStroke}" stroke-width="1.25" />`);
    parts.push(`<text x="${pos.x}" y="${pos.y + 4.5}" text-anchor="middle" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="13" font-weight="600" fill="${ink}">${escapeXml(uc.label)}</text>`);
  }

  // UML Stick-Figure Actors
  for (const actor of actors) {
    const pos = coords.get(actor.id);
    if (!pos) continue;
    const { x, y } = pos;
    parts.push(`<g stroke="${ink}" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" fill="none">
      <circle cx="${x}" cy="${y - 22}" r="9.5" fill="${sysFill}" />
      <line x1="${x}" y1="${y - 12.5}" x2="${x}" y2="${y + 8}" />
      <line x1="${x - 14}" y1="${y - 4}" x2="${x + 14}" y2="${y - 4}" />
      <line x1="${x}" y1="${y + 8}" x2="${x - 11}" y2="${y + 24}" />
      <line x1="${x}" y1="${y + 8}" x2="${x + 11}" y2="${y + 24}" />
    </g>`);
    parts.push(`<text x="${x}" y="${y + 41}" text-anchor="middle" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="12.5" font-weight="600" fill="${ink}">${escapeXml(actor.label)}</text>`);
  }

  parts.push('</svg>');
  return parts.join('\n');
}
