const UUID = /^[\da-f]{8}-[\da-f]{4}-[\da-f]{4}-[\da-f]{4}-[\da-f]{12}$/i;
const kinds: Record<string, string> = {
  note: 'note', notes: 'note',
  page: 'blockPage', blockpage: 'blockPage', block_page: 'blockPage', workspace: 'blockPage', mission: 'blockPage',
  database: 'workspaceDatabase', workspacedatabase: 'workspaceDatabase', workspace_database: 'workspaceDatabase',
  item: 'workspaceItem', workspaceitem: 'workspaceItem', workspace_item: 'workspaceItem',
  mindmap: 'mindMap', mind_map: 'mindMap', xmind: 'mindMap',
  mindmapnode: 'mindMapNode', mind_map_node: 'mindMapNode', topic: 'mindMapNode',
  drawio: 'drawioDiagram', drawiodiagram: 'drawioDiagram', drawio_diagram: 'drawioDiagram', diagram: 'drawioDiagram',
  topologymap: 'topologyMap', topology: 'topologyMap', map: 'topologyMap',
};
const anchors = new Set(['sub', 'block', 'node', 'excerpt', 'paragraph', 'cell']);

type GuiLink = { command: 'new' | 'quick-note' } | { id: string; kind: string; subId?: string };

export function guiLink(raw: string): GuiLink | undefined {
  try {
    const url = new URL(raw);
    if (!['aexus-cross:', 'aexus-notes:', 'aexus:'].includes(url.protocol) || url.username || url.password || url.port) return;
    const host = url.hostname.toLowerCase();
    if ((host === 'new' || host === 'quick-note') && ['', '/'].includes(url.pathname)) return { command: host };
    const kind = Object.hasOwn(kinds, host) ? kinds[host] : undefined;
    const id = url.pathname.replace(/\/$/, '').slice(1);
    if (!kind || !UUID.test(id)) return;
    let subId: string | undefined;
    let padPage: string | undefined;
    url.searchParams.forEach((value, key) => {
      key = key.toLowerCase();
      if (subId === undefined && anchors.has(key)) subId = value.trim();
      if (padPage === undefined && ['page', 'pageid'].includes(key)) padPage = value.trim();
    });
    subId = subId || decodeURIComponent(url.hash.slice(1)).trim() || undefined;
    if (kind === 'drawioDiagram' && padPage) subId = `${padPage}:${subId ?? ''}`;
    return { id: id.toUpperCase(), kind, subId };
  } catch { return; }
}
