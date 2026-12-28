import type { PadBridge } from './padNoteBridge';
import { record, stringValue, type DrawioEvent, type PadDiagram } from './types';

// The isolated Draw.io frame only routes double clicks through its binding channel.
// This reserved, non-UUID token lives exclusively inside the frame. On disk the
// cell has an aexusLinkTarget attribute and no Note binding or directed Note edge.
const prefix = 'AEXUS-LINK:';
// The frame uppercases its transport IDs. Preserve case for imported diagrams.
function frameId(id: string) {
  return prefix + id.replace(/[a-z~]/g, ch => '~' + ch.toUpperCase());
}
function targetOf(value: unknown) {
  return typeof value === 'string' && value.startsWith(prefix)
    ? value.slice(prefix.length).replace(/~([A-Z~])/g, (_, ch: string) => ch.toLowerCase()) : '';
}

function linkXml(xml: string, targets?: Set<string>, catalog?: PadDiagram[]) {
  if (!xml.includes(prefix) && !(targets && (xml.includes('aexusLinkTarget') || xml.includes('↗')))) return xml;
  const doc = new DOMParser().parseFromString(xml, 'application/xml');
  if (doc.querySelector('parsererror')) throw new Error('Invalid Draw.io XML');
  let changed = false;
  if (targets) {
    // Imported files may store the link directly on mxCell. Draw.io needs
    // custom properties on the value object for selection and double-click.
    for (const vertex of doc.querySelectorAll('mxCell[aexusLinkTarget], mxCell[link^="AEXUS-LINK:"]')) {
      const id = vertex.getAttribute('aexusLinkTarget') || vertex.getAttribute('link')?.slice(prefix.length);
      if (!id) continue;
      let owner = vertex.parentElement;
      if (!owner) continue;
      if (owner.localName === 'root') {
        owner = doc.createElement('UserObject');
        owner.setAttribute('id', vertex.getAttribute('id') || '');
        owner.setAttribute('label', vertex.getAttribute('value') || '');
        vertex.removeAttribute('id');
        vertex.removeAttribute('value');
        vertex.replaceWith(owner);
        owner.append(vertex);
      }
      if (!owner.hasAttribute('aexusLinkTarget')) owner.setAttribute('aexusLinkTarget', id);
      vertex.removeAttribute('aexusLinkTarget');
      if (vertex.getAttribute('link')?.startsWith(prefix)) vertex.removeAttribute('link');
    }
  }
  for (const cell of doc.querySelectorAll('UserObject, object')) {
    if (!targets) {
      const target = targetOf(cell.getAttribute('aexusNoteId'));
      if (!target) continue;
      cell.removeAttribute('aexusNoteId');
      cell.setAttribute('aexusLinkTarget', target);
      const vertex = cell.querySelector('mxCell');
      const geometry = vertex?.querySelector('mxGeometry');
      if (vertex && geometry && !cell.hasAttribute('aexusMini')) {
        // Apply the compact preset once. Subsequent manual resizing is retained.
        cell.setAttribute('aexusMini', '1');
        if (geometry.getAttribute('width') === '216' && geometry.getAttribute('height') === '82') {
          geometry.setAttribute('width', '204');
          geometry.setAttribute('height', '60');
          vertex.setAttribute('style', 'rounded=1;arcSize=18;whiteSpace=wrap;html=1;align=center;verticalAlign=middle;fillColor=#EFF6FF;strokeColor=#8AB6EB;fontColor=#174F93;strokeWidth=1;fontSize=13;spacing=6;');
          const label = cell.getAttribute('label') ?? '';
          cell.setAttribute(
            'label',
            label.replace(
              'margin-top:3px;font-size:11px;color:inherit;opacity:0.72;',
              'display:table;margin:4px auto 0;padding:1px 8px;border-radius:9px;background:rgba(59,130,246,0.16);font-size:11px;line-height:1.35;color:inherit;',
            ),
          );
        }
      }
    } else {
      if (cell.getAttribute('aexusNoteId')) continue;
      let target = cell.getAttribute('aexusLinkTarget');
      if (!target) {
        // Only migrate the exact old card markup with an unambiguous destination.
        const old = /^<b>↗ (Diagram|Pad) · ([A-F0-9]{12})<\/b>/.exec(cell.getAttribute('label') ?? '');
        if (!old) continue;
        const matches = catalog?.filter(item => item.id.replaceAll('-', '').toUpperCase().startsWith(old[2]));
        if (matches?.length !== 1) continue;
        target = matches[0].id;
        const label = document.createElement('b');
        label.textContent = matches[0].title;
        cell.setAttribute('label', label.outerHTML + '<div data-aexus-spec="1">' + old[1] + '</div>');
      } else {
        // Earlier mini-nodes stored the decorative prefix, opaque light pill, or opacity < 1
        // (WebKit clips SVG foreignObject children with opacity < 1). Normalize on load.
        const label = cell.getAttribute('label');
        if (label) {
          let nextLabel = label.replace(/^(<b>)?↗ /, '$1');
          if (cell.hasAttribute('aexusMini')) {
            nextLabel = nextLabel
              .replace(/;?\s*opacity\s*:\s*0?\.\d+;?/gi, ';')
              .replace(/background\s*:\s*#DCEBFF;?/gi, 'background:rgba(59,130,246,0.16);')
              .replace(/width\s*:\s*fit-content;?/gi, 'display:table;');
          }
          if (nextLabel !== label) cell.setAttribute('label', nextLabel);
        }
        if (cell.hasAttribute('aexusMini')) {
          const vertex = cell.querySelector('mxCell');
          const style = vertex?.getAttribute('style') ?? '';
          if (vertex && style.includes('overflow=hidden;whiteSpace=nowrap;')) {
            vertex.setAttribute('style', style.replace('overflow=hidden;whiteSpace=nowrap;', 'whiteSpace=wrap;align=center;verticalAlign=middle;'));
          }
        }
      }
      targets.add(target);
      cell.removeAttribute('aexusLinkTarget');
      cell.setAttribute('aexusNoteId', frameId(target));
    }
    changed = true;
  }
  return changed ? new XMLSerializer().serializeToString(doc) : xml;
}

export function linkBridge(bridge: PadBridge, catalog: () => PadDiagram[]): PadBridge {
  const targets = new Set<string>();
  const overlays = (notes: unknown[] = []) => {
    if (!targets.size) return notes;
    const titles = new Map(catalog().map(item => [item.id, item.title]));
    return notes.concat([...targets].map(id => ({ noteId: frameId(id), title: titles.get(id) ?? '' })));
  };
  return {
    dispose: () => bridge.dispose(),
    call<T>(method: string, ...args: unknown[]) {
      if (method === 'loadDiagram') {
        targets.clear();
        args[1] = linkXml(stringValue(args[1]), targets, catalog());
        const options = record(args[2]);
        args[2] = { ...options, autoBindNewNodes: false, autoBindImportedVertices: false,
          metadataOverlays: overlays(options.metadataOverlays as unknown[]) };
      } else if (method === 'setDiagramPreferences') {
        args[0] = { ...record(args[0]), autoBindNewNodes: false };
      } else if (method === 'syncNoteMetadataOverlays') {
        args[0] = overlays(args[0] as unknown[]);
      } else if (method === 'insertNotesOnCanvas' && Array.isArray(args[0])) {
        args[0] = args[0].map(card => {
          if (!card.aexusLinkTarget) return card;
          targets.add(card.aexusLinkTarget);
          return { ...card, noteId: frameId(card.aexusLinkTarget) };
        });
      }
      return bridge.call<T>(method, ...args);
    },
  };
}

export function linkEvent({ type, payload }: DrawioEvent): DrawioEvent | null {
  const target = targetOf(payload.noteId);
  if (target) {
    if (!['selectionChanged', 'openBoundNote', 'requestPickExistingNoteForCell', 'requestUnbindNoteForCell'].includes(type)) return null;
    return { type: type === 'openBoundNote' ? 'openCanvasLink' : type,
      payload: { ...payload, noteId: undefined, hasLiveBoundNote: false, aexusLinkTarget: target } };
  }
  if (type === 'saveExportedFile' && payload.format === 'drawio') {
    return { type, payload: { ...payload, data: linkXml(stringValue(payload.data)) } };
  }
  if (Array.isArray(payload.nodes)) {
    const nodes = payload.nodes.filter(node => !targetOf(node.noteId));
    return nodes.length ? { type, payload: { ...payload, nodes } } : null;
  }
  if (Array.isArray(payload.unreferencedNoteIds)) {
    const ids = payload.unreferencedNoteIds.filter(id => !targetOf(id));
    return ids.length ? { type, payload: { ...payload, unreferencedNoteIds: ids } } : null;
  }
  return { type, payload };
}

export function linkSnapshot(source: Record<string, unknown>) {
  const xml = stringValue(source.xmlContent);
  if (!xml.includes(prefix)) return source;
  return {
    ...source, xmlContent: linkXml(xml),
    bindings: Array.isArray(source.bindings) ? source.bindings.filter(item => !targetOf(item.noteId)) : source.bindings,
    directedEdges: Array.isArray(source.directedEdges) ? source.directedEdges.filter(edge =>
      !targetOf(edge.sourceNoteId) && !targetOf(edge.targetNoteId)) : source.directedEdges,
  };
}
