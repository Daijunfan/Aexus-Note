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

export function renderUseCaseDiagramSvg(source: string, dark = false): string {
  let systemTitle = 'System';
  const actors: ActorSpec[] = [];
  const usecases: UseCaseSpec[] = [];
  const relations: RelationSpec[] = [];
  const seenActors = new Set<string>();
  const seenCases = new Set<string>();

  for (const rawLine of source.split('\n')) {
    const line = rawLine.trim();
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
      if (!seenActors.has(id)) {
        seenActors.add(id);
        actors.push({ id, label, side });
      }
      continue;
    }

    const ucMatch = line.match(/^usecase\s+([A-Za-z0-9_]+)\s+"([^"]+)"$/i)
      || line.match(/^usecase\s+([A-Za-z0-9_]+)\s+(.+)$/i);
    if (ucMatch) {
      const id = ucMatch[1];
      const label = ucMatch[2].trim();
      if (!seenCases.has(id)) {
        seenCases.add(id);
        usecases.push({ id, label });
      }
      continue;
    }

    const relMatch = line.match(/^([A-Za-z0-9_]+)\s*(-->|-->|--|\.\.>|\.\.)\s*([A-Za-z0-9_]+)(?:\s*:\s*(.+))?$/);
    if (relMatch) {
      const [, from, op, to, rawLabel] = relMatch;
      relations.push({
        from,
        to,
        dashed: op.includes('.'),
        arrow: op.includes('>'),
        label: rawLabel ? rawLabel.trim().replace(/^<<(.+)>>$/, '«$1»') : '',
      });
    }
  }

  if (actors.length === 0 && usecases.length === 0) {
    throw new Error('Add at least one actor or usecase (e.g. actor U1 "User" left / usecase UC1 "Login")');
  }

  const leftActors = actors.filter(a => a.side === 'left');
  const rightActors = actors.filter(a => a.side === 'right');

  const padX = 46;
  const actorColW = 136;
  const hasLeft = leftActors.length > 0;
  const hasRight = rightActors.length > 0;
  const sysX = padX + (hasLeft ? actorColW + 44 : 0);

  // Measure widest usecase label to size ovals & system boundary cleanly
  const maxLabelChars = usecases.reduce((acc, uc) => Math.max(acc, uc.label.length), 10);
  const ovalRx = Math.max(84, Math.min(132, maxLabelChars * 6.4 + 28));
  const ovalRy = 26;
  const hasInternalRel = relations.some(r => seenCases.has(r.from) && seenCases.has(r.to));
  const sysW = ovalRx * 2 + (hasInternalRel ? 180 : 108);
  const sysXEnd = sysX + sysW;
  const totalW = sysXEnd + (hasRight ? actorColW + 44 : 0) + padX;

  const ucRowGap = 78;
  const sysTop = 36;
  const sysContentH = Math.max(200, usecases.length * ucRowGap + 64);
  const actorBandH = Math.max(leftActors.length, rightActors.length) * 118 + 60;
  const sysH = Math.max(sysContentH, actorBandH);
  const totalH = sysTop + sysH + 36;

  // Palette (warm paper vs dark)
  const bg = dark ? '#1C1B18' : '#FAF8F4';
  const sysFill = dark ? '#25231F' : '#FFFFFF';
  const sysStroke = dark ? '#4A463E' : '#C9C0AE';
  const ink = dark ? '#F3EFE6' : '#1F1D19';
  const muted = dark ? '#A8A29E' : '#6B665E';
  const ucFill = dark ? '#2F2B24' : '#FFFDF7';
  const ucStroke = dark ? '#E5A900' : '#B47B12';
  const lineColor = dark ? '#9C9486' : '#57534E';
  const relColor = dark ? '#C084FC' : '#7C3AED';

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
    <marker id="uc-arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
      <path d="M 1 1.5 L 9 5 L 1 8.5" fill="none" stroke="${relColor}" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" />
    </marker>
    <marker id="uc-solid-arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
      <path d="M 1 1.5 L 9 5 L 1 8.5" fill="none" stroke="${lineColor}" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" />
    </marker>
  </defs>`);
  parts.push(`<rect x="0" y="0" width="${totalW}" height="${totalH}" rx="12" fill="${bg}" />`);

  // System Boundary box
  parts.push(`<rect x="${sysX}" y="${sysTop}" width="${sysW}" height="${sysH}" rx="14" fill="${sysFill}" stroke="${sysStroke}" stroke-width="1.75" />`);
  parts.push(`<text x="${sysX + sysW / 2}" y="${sysTop + 26}" text-anchor="middle" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="14" font-weight="700" fill="${ink}">${escapeXml(systemTitle)}</text>`);
  parts.push(`<line x1="${sysX + 18}" y1="${sysTop + 38}" x2="${sysXEnd - 18}" y2="${sysTop + 38}" stroke="${sysStroke}" stroke-opacity="0.5" stroke-width="1" />`);

  // Relations
  let internalIdx = 0;
  for (const rel of relations) {
    const a = coords.get(rel.from);
    const b = coords.get(rel.to);
    if (!a || !b) continue;

    if (a.kind === 'usecase' && b.kind === 'usecase') {
      // Smooth right-side arc between two Use Cases inside the boundary
      const offset = 38 + (internalIdx % 3) * 32;
      internalIdx += 1;
      const sx = a.x + a.rx;
      const sy = a.y;
      const ex = b.x + b.rx;
      const ey = b.y;
      const cx = Math.max(sx, ex) + offset;
      const stroke = rel.dashed ? relColor : lineColor;
      const dash = rel.dashed ? 'stroke-dasharray="5 4"' : '';
      const marker = rel.arrow ? (rel.dashed ? 'marker-end="url(#uc-arrow)"' : 'marker-end="url(#uc-solid-arrow)"') : '';
      parts.push(`<path d="M ${sx} ${sy} C ${cx} ${sy}, ${cx} ${ey}, ${ex} ${ey}" fill="none" stroke="${stroke}" stroke-width="1.5" ${dash} ${marker} />`);
      if (rel.label) {
        const lx = cx - 4;
        const ly = (sy + ey) / 2;
        const pillW = Math.max(66, rel.label.length * 7.2 + 16);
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
    const sx = a.x + ux * (a.kind === 'actor' ? 24 : a.rx);
    const sy = a.y + uy * (a.kind === 'actor' ? 10 : a.ry);
    const ex = b.x - ux * (b.kind === 'actor' ? 24 : b.rx);
    const ey = b.y - uy * (b.kind === 'actor' ? 10 : b.ry);
    const stroke = rel.dashed ? relColor : lineColor;
    const dash = rel.dashed ? 'stroke-dasharray="5 4"' : '';
    const marker = rel.arrow ? (rel.dashed ? 'marker-end="url(#uc-arrow)"' : 'marker-end="url(#uc-solid-arrow)"') : '';
    parts.push(`<line x1="${sx.toFixed(1)}" y1="${sy.toFixed(1)}" x2="${ex.toFixed(1)}" y2="${ey.toFixed(1)}" stroke="${stroke}" stroke-width="1.5" ${dash} ${marker} />`);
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
    parts.push(`<ellipse cx="${pos.x}" cy="${pos.y}" rx="${pos.rx}" ry="${pos.ry}" fill="${ucFill}" stroke="${ucStroke}" stroke-width="1.65" />`);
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
