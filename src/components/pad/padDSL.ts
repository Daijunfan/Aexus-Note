import { padRequest as request } from './padStore';
import { record, stringValue } from './types';
import type { PadNoteSummary } from './types';

function resolvedNodes(nodes: unknown, idsByTitle: ReadonlyMap<string, string>): unknown[] {
  if (!Array.isArray(nodes)) return [];
  return nodes.map((raw: unknown) => {
    const node = record(raw);
    const title = stringValue(node.linkedNoteTitle).trim().toLocaleLowerCase();
    const resolved = !node.linkedNoteId && title ? idsByTitle.get(title) : undefined;
    return { ...node, ...(resolved ? { linkedNoteId: resolved } : {}), children: resolvedNodes(node.children, idsByTitle) };
  });
}

/** Native applyDSL resolves only unique active note titles and preserves imported XML. */
export async function compilePadSource(source: string, existingXml: string, notes: readonly PadNoteSummary[], dark: boolean): Promise<{ xmlContent: string; svgPreview: string; title?: string }> {
  const parsed = record(await request('canvas.dsl.parse', { source }));
  if (parsed.valid !== true || !parsed.document) {
    const diagnostics = Array.isArray(parsed.diagnostics) ? parsed.diagnostics.map(record) : [];
    throw new Error(diagnostics.map((item) => stringValue(item.message)).filter(Boolean).join('\n') || 'The canvas source is invalid.');
  }
  let document = record(parsed.document);
  if (document.kind !== 'diagram') document = record(record(await request('canvas.dsl.convert', { document, kind: 'diagram' })).document);
  const grouped = new Map<string, string[]>();
  for (const note of notes) {
    if (note.isDeleted) continue;
    const title = note.title.trim().toLocaleLowerCase();
    if (title) grouped.set(title, [...(grouped.get(title) ?? []), note.id]);
  }
  const unique = new Map<string, string>();
  for (const [title, ids] of grouped) if (ids.length === 1) unique.set(title, ids[0]);
  document = { ...document, nodes: resolvedNodes(document.nodes, unique) };
  const compiled = record(await request('canvas.dsl.compile', { document, kind: 'diagram', existingXml }));
  const xmlContent = stringValue(compiled.xml);
  if (!xmlContent.trim()) throw new Error('The canvas compiler did not return diagram XML.');
  const projection = await request('canvas.xml.decode', { xml: xmlContent });
  const preview = record(await request('canvas.dsl.svg', { document: projection, isDark: dark }));
  const svgPreview = stringValue(preview.svg);
  if (!svgPreview.trim()) throw new Error('The canvas compiler did not return a preview.');
  const title = stringValue(document.title).trim();
  return { xmlContent, svgPreview, ...(title && title !== 'Untitled Canvas' && title !== 'Untitled Diagram' ? { title } : {}) };
}
