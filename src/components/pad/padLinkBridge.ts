import type { PadBridge } from './padNoteBridge';
import { record, stringValue, type DrawioEvent, type PadDiagram } from './types';

// The isolated Draw.io frame only routes double clicks through its binding channel.
// This reserved, non-UUID token lives exclusively inside the frame. On disk the
// cell has an aexusLinkTarget attribute and no Note binding or directed Note edge.
const prefix = 'AEXUS-LINK:';
function targetOf(value: unknown) {
  return typeof value === 'string' && value.startsWith(prefix) ? value.slice(prefix.length) : '';
}

function linkXml(xml: string, targets?: Set<string>, catalog?: PadDiagram[]) {
  if (!xml.includes(targets ? 'aexusLinkTarget' : prefix) && !(targets && xml.includes('↗'))) return xml;
  const doc = new DOMParser().parseFromString(xml, 'application/xml');
  if (doc.querySelector('parsererror')) throw new Error('Invalid Draw.io XML');
  let changed = false;
  for (const cell of doc.querySelectorAll('UserObject, object')) {
    if (!targets) {
      const target = targetOf(cell.getAttribute('aexusNoteId'));
      if (!target) continue;
      cell.removeAttribute('aexusNoteId');
      cell.setAttribute('aexusLinkTarget', target);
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
        label.textContent = '↗ ' + matches[0].title;
        cell.setAttribute('label', label.outerHTML + '<div data-aexus-spec="1">' + old[1] + '</div>');
      }
      targets.add(target);
      cell.removeAttribute('aexusLinkTarget');
      cell.setAttribute('aexusNoteId', prefix + target);
    }
    changed = true;
  }
  return changed ? new XMLSerializer().serializeToString(doc) : xml;
}

export function linkBridge(bridge: PadBridge, catalog: () => PadDiagram[]): PadBridge {
  const targets = new Set<string>();
  const overlays = (notes: unknown[]) => notes.concat([...targets].map(id => ({ noteId: prefix + id, title: '↗' })));
  return {
    dispose: () => bridge.dispose(),
    call<T>(method: string, ...args: unknown[]) {
      if (method === 'loadDiagram') {
        targets.clear();
        args[1] = linkXml(stringValue(args[1]), targets, catalog());
        const options = record(args[2]);
        args[2] = { ...options, metadataOverlays: overlays(options.metadataOverlays as unknown[]) };
      } else if (method === 'syncNoteMetadataOverlays') {
        args[0] = overlays(args[0] as unknown[]);
      } else if (method === 'insertNotesOnCanvas' && Array.isArray(args[0])) {
        args[0] = args[0].map(card => {
          if (!card.aexusLinkTarget) return card;
          targets.add(card.aexusLinkTarget);
          return { ...card, noteId: prefix + card.aexusLinkTarget };
        });
      }
      return bridge.call<T>(method, ...args);
    },
  };
}

export function linkEvent({ type, payload }: DrawioEvent): DrawioEvent | null {
  const target = targetOf(payload.noteId);
  if (target) {
    if (type !== 'selectionChanged' && type !== 'openBoundNote') return null;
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
