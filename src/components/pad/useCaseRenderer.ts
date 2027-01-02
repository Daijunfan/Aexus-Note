import {
  DIAGRAM_FONT_FAMILY,
  DIAGRAM_MONO_FAMILY,
  DIAGRAM_PALETTES,
  escapeSvgText,
  measureTextWidth,
  normalizeDiagramTheme,
  type DiagramTheme,
} from './diagramThemes';

/**
 * Authentic Publication-Grade UML Use Case Diagram SVG renderer.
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
      const actorId = actorMatch[1];
      const hasQuoted = line.includes('"');
      const label = hasQuoted ? actorMatch[2] : actorId;
      const sideRaw = (hasQuoted ? actorMatch[3] : actorMatch[2])?.toLowerCase();
      const side: 'left' | 'right' = sideRaw === 'right' ? 'right' : 'left';
      if (seenActors.has(actorId) || seenCases.has(actorId)) throw new Error('Line ' + (index + 1) + ' · Duplicate ID ' + actorId);
      seenActors.add(actorId);
      actors.push({ id: actorId, label, side });
      continue;
    }

    const ucMatch = line.match(/^usecase\s+([A-Za-z0-9_]+)\s+"([^"]+)"$/i)
      || line.match(/^usecase\s+([A-Za-z0-9_]+)\s+(.+)$/i);
    if (ucMatch) {
      const ucId = ucMatch[1];
      const label = ucMatch[2].trim();
      if (seenActors.has(ucId) || seenCases.has(ucId)) throw new Error('Line ' + (index + 1) + ' · Duplicate ID ' + ucId);
      seenCases.add(ucId);
      usecases.push({ id: ucId, label });
      continue;
    }

    const relMatch = line.match(/^([A-Za-z0-9_]+)\s*(-->|--|\.\.>|\.\.)\s*([A-Za-z0-9_]+)(?:\s*:\s*(.+))?$/);
    if (relMatch) {
      const [, from, op, to, rawLabel] = relMatch;
      relations.push({
        line: index + 1,
        from,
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

  const resolved = normalizeDiagramTheme(theme);
  const p = DIAGRAM_PALETTES[resolved];
  const leftActors = actors.filter(a => a.side === 'left');
  const rightActors = actors.filter(a => a.side === 'right');

  const padX = 44;
  const actorColW = Math.max(118, ...actors.map(a => measureTextWidth(a.label, 13, 600) + 20));
  const hasLeft = leftActors.length > 0;
  const hasRight = rightActors.length > 0;
  const sysX = padX + (hasLeft ? actorColW + 48 : 0);

  const ovalRx = Math.max(88, ...usecases.map(uc => measureTextWidth(uc.label, 13, 600) / 2 + 26));
  const ovalRy = 25;
  const internalRelCount = relations.filter(r => seenCases.has(r.from) && seenCases.has(r.to)).length;
  const hasInternalRel = internalRelCount > 0;
  const extraInternalW = hasInternalRel ? Math.max(256, 150 + internalRelCount * 46) : 116;
  const sysW = Math.max(measureTextWidth(systemTitle, 14.5, 700) + 64, ovalRx * 2 + extraInternalW);
  const sysXEnd = sysX + sysW;
  const totalW = sysXEnd + (hasRight ? actorColW + 48 : 0) + padX;

  const headerH = 44;
  const ucRowGap = 74;
  const sysTop = 32;
  const sysContentH = Math.max(200, headerH + 34 + usecases.length * ucRowGap + 12);
  const actorBandH = Math.max(leftActors.length, rightActors.length) * 116 + 72;
  const sysH = Math.max(sysContentH, actorBandH);
  const totalH = sysTop + sysH + 32;

  const primaryAccent = p.series[0];
  const relAccent = p.series[1] ?? p.series[0];
  const ucFill = p.surfaces[0];
  const ucStroke = p.strokes[0];

  const coords = new Map<string, { x: number; y: number; rx: number; ry: number; kind: 'actor' | 'usecase' }>();

  leftActors.forEach((actor, idx) => {
    const x = padX + actorColW / 2;
    const y = sysTop + headerH + ((idx + 1) * (sysH - headerH)) / (leftActors.length + 1);
    coords.set(actor.id, { x, y, rx: 24, ry: 34, kind: 'actor' });
  });
  rightActors.forEach((actor, idx) => {
    const x = sysXEnd + 48 + actorColW / 2;
    const y = sysTop + headerH + ((idx + 1) * (sysH - headerH)) / (rightActors.length + 1);
    coords.set(actor.id, { x, y, rx: 24, ry: 34, kind: 'actor' });
  });
  usecases.forEach((uc, idx) => {
    const x = sysX + sysW / 2 - (hasInternalRel ? 22 : 0);
    const y = sysTop + headerH + 46 + idx * ucRowGap;
    coords.set(uc.id, { x, y, rx: ovalRx, ry: ovalRy, kind: 'usecase' });
  });

  const parts: string[] = [];
  parts.push(`<svg xmlns="http://www.w3.org/2000/svg" data-diagram-theme="${resolved}" viewBox="0 0 ${totalW} ${totalH}" width="${totalW}" height="${totalH}" preserveAspectRatio="xMidYMid meet" font-family='${DIAGRAM_FONT_FAMILY}'>`);
  parts.push(`<defs>
    <marker id="${id}-arrow" viewBox="0 0 10 10" refX="8.5" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
      <path d="M 1.5 1.5 L 8.5 5 L 1.5 8.5" fill="none" stroke="${relAccent}" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" />
    </marker>
    <marker id="${id}-solid-arrow" viewBox="0 0 10 10" refX="8.5" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
      <path d="M 1.5 1.5 L 8.5 5 L 1.5 8.5" fill="none" stroke="${p.line}" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" />
    </marker>
    <clipPath id="${id}-sys-clip">
      <rect x="${sysX}" y="${sysTop}" width="${sysW}" height="${sysH}" rx="14" />
    </clipPath>
  </defs>`);
  parts.push(`<rect data-diagram-bg="true" x="0" y="0" width="${totalW}" height="${totalH}" fill="${p.bg}" stroke="none" />`);

  // System Boundary card with refined tinted header band
  parts.push(`<rect x="${sysX}" y="${sysTop}" width="${sysW}" height="${sysH}" rx="14" fill="${p.card}" stroke="${p.border}" stroke-opacity="0.65" stroke-width="1.4" />`);
  parts.push(`<g clip-path="url(#${id}-sys-clip)">
    <rect x="${sysX}" y="${sysTop}" width="${sysW}" height="${headerH}" fill="${p.subtle}" />
    <line x1="${sysX}" y1="${sysTop + headerH}" x2="${sysXEnd}" y2="${sysTop + headerH}" stroke="${p.grid}" stroke-width="1.1" />
  </g>`);
  parts.push(`<text x="${sysX + sysW / 2}" y="${sysTop + headerH / 2}" text-anchor="middle" dominant-baseline="central" font-size="14.5" font-weight="700" fill="${p.ink}">${escapeSvgText(systemTitle)}</text>`);

  // Relations
  let internalIdx = 0;
  const placedInternalLabels: Array<{ x: number; y: number; w: number; h: number }> = [];
  for (const rel of relations) {
    const a = coords.get(rel.from);
    const b = coords.get(rel.to);
    if (!a || !b) throw new Error('Line ' + rel.line + ' · Unknown ID ' + (!a ? rel.from : rel.to));

    if (a.kind === 'usecase' && b.kind === 'usecase') {
      const offset = 68 + internalIdx * 44;
      internalIdx += 1;
      const sx = a.x + a.rx;
      const sy = a.y;
      const ex = b.x + b.rx;
      const ey = b.y;
      const cx = Math.max(sx, ex) + offset;
      const stroke = rel.dashed ? relAccent : p.line;
      const dash = rel.dashed ? 'stroke-dasharray="5 4"' : '';
      const marker = rel.arrow ? (rel.dashed ? `marker-end="url(#${id}-arrow)"` : `marker-end="url(#${id}-solid-arrow)"`) : '';
      parts.push(`<path d="M ${sx} ${sy} C ${cx} ${sy}, ${cx} ${ey}, ${ex} ${ey}" fill="none" stroke="${stroke}" stroke-width="1.55" ${dash} ${marker} />`);
      if (rel.label) {
        const lx = Math.max(sx, ex) + 0.75 * offset;
        let ly = (sy + ey) / 2;
        const pillW = Math.max(68, measureTextWidth(rel.label, 11, 600, true) + 18);
        const pillH = 22;
        for (let attempt = 0; attempt < 6; attempt += 1) {
          const hit = placedInternalLabels.some(
            prev => Math.abs(lx - prev.x) < (pillW + prev.w) / 2 + 6 && Math.abs(ly - prev.y) < (pillH + prev.h) / 2 + 4,
          );
          if (!hit) break;
          ly += attempt % 2 === 0 ? 26 * (Math.floor(attempt / 2) + 1) : -26 * (Math.floor(attempt / 2) + 1);
        }
        placedInternalLabels.push({ x: lx, y: ly, w: pillW, h: pillH });
        parts.push(`<rect x="${(lx - pillW / 2).toFixed(1)}" y="${(ly - 11).toFixed(1)}" width="${pillW}" height="22" rx="11" fill="${p.card}" stroke="${stroke}" stroke-opacity="0.45" stroke-width="1.1" />`);
        parts.push(`<text x="${lx.toFixed(1)}" y="${ly.toFixed(1)}" text-anchor="middle" dominant-baseline="central" font-family='${DIAGRAM_MONO_FAMILY}' font-size="10.5" font-weight="600" fill="${stroke}">${escapeSvgText(rel.label)}</text>`);
      }
      continue;
    }

    const dx = b.x - a.x;
    const dy = b.y - a.y;
    const dist = Math.hypot(dx, dy) || 1;
    const ux = dx / dist;
    const uy = dy / dist;
    const radius = (pt: typeof a) => dist / (Math.hypot(dx / pt.rx, dy / pt.ry) || 1);
    const sx = a.x + ux * radius(a);
    const sy = a.y + uy * radius(a);
    const ex = b.x - ux * radius(b);
    const ey = b.y - uy * radius(b);
    const stroke = rel.dashed ? relAccent : p.line;
    const dash = rel.dashed ? 'stroke-dasharray="5 4"' : '';
    const marker = rel.arrow ? (rel.dashed ? `marker-end="url(#${id}-arrow)"` : `marker-end="url(#${id}-solid-arrow)"`) : '';
    parts.push(`<line fill="none" x1="${sx.toFixed(1)}" y1="${sy.toFixed(1)}" x2="${ex.toFixed(1)}" y2="${ey.toFixed(1)}" stroke="${stroke}" stroke-opacity="0.8" stroke-width="1.45" ${dash} ${marker} />`);
    if (rel.label) {
      const mx = (sx + ex) / 2;
      const my = (sy + ey) / 2 - 8;
      parts.push(`<text x="${mx.toFixed(1)}" y="${my.toFixed(1)}" text-anchor="middle" font-size="11" fill="${p.muted}">${escapeSvgText(rel.label)}</text>`);
    }
  }

  // Use Case Ovals
  for (const uc of usecases) {
    const pos = coords.get(uc.id);
    if (!pos) continue;
    parts.push(`<ellipse cx="${pos.x}" cy="${pos.y}" rx="${pos.rx}" ry="${pos.ry}" fill="${ucFill}" stroke="${ucStroke}" stroke-width="1.4" />`);
    parts.push(`<text x="${pos.x}" y="${pos.y}" text-anchor="middle" dominant-baseline="central" font-size="13" font-weight="600" fill="${p.ink}">${escapeSvgText(uc.label)}</text>`);
  }

  // Refined UML Actor Figures with subtle avatar halo
  for (const actor of actors) {
    const pos = coords.get(actor.id);
    if (!pos) continue;
    const { x, y } = pos;
    const actorAccent = actor.side === 'left' ? primaryAccent : relAccent;
    parts.push(`<circle cx="${x}" cy="${y - 4}" r="28" fill="${actorAccent}" fill-opacity="${resolved === 'dark' ? '0.14' : '0.07'}" stroke="none" />`);
    parts.push(`<g stroke="${p.ink}" stroke-width="1.85" stroke-linecap="round" stroke-linejoin="round" fill="none">
      <circle cx="${x}" cy="${y - 21}" r="8.5" fill="${p.card}" stroke="${actorAccent}" stroke-width="1.9" />
      <line x1="${x}" y1="${y - 12}" x2="${x}" y2="${y + 7}" />
      <line x1="${x - 13}" y1="${y - 4}" x2="${x + 13}" y2="${y - 4}" />
      <line x1="${x}" y1="${y + 7}" x2="${x - 10}" y2="${y + 22}" />
      <line x1="${x}" y1="${y + 7}" x2="${x + 10}" y2="${y + 22}" />
    </g>`);
    parts.push(`<text x="${x}" y="${y + 39}" text-anchor="middle" font-size="12.5" font-weight="600" fill="${p.ink}">${escapeSvgText(actor.label)}</text>`);
  }

  parts.push('</svg>');
  return parts.join('\n');
}
