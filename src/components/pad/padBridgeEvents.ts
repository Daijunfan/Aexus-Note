import type { PadController } from './PadController';
import { numberValue, record, stringValue } from './types';
import type { DrawioEvent, PadSelection, PadTool } from './types';
import { handlePadIdentifierDrop } from './padDropController';
import { useWorkspaceStore } from '../../store';

function syncPages(controller: PadController, payload: Record<string, unknown>): void {
  const changes: {pageId?: string; pages?: Array<{id: string; name: string; index: number}>} = {};
  if (typeof payload.pageId === 'string') changes.pageId = payload.pageId;
  if (Array.isArray(payload.pages)) changes.pages = payload.pages.map((item: unknown, index) => {
    const page = record(item);
    return { id: stringValue(page.id), name: stringValue(page.name), index: numberValue(page.index, index) };
  }).filter((page) => page.id).sort((a, b) => a.index - b.index);
  if (Object.keys(changes).length) controller.patch(changes);
}

const compositionEnds = new WeakMap<PadController, number>();

export async function dispatchPadEvent(controller: PadController, event: DrawioEvent): Promise<void> {
  if (!controller.isCurrent) return;
  const { type, payload } = event;
  const state = controller.getSnapshot();
  const diagram = state.diagram;
  const eventDiagram = stringValue(payload.diagramId);
  if (eventDiagram && diagram && eventDiagram !== diagram.id) return;
  switch (type) {
    case 'dropIdentifierString':
      await handlePadIdentifierDrop(controller, event);
      return;
    case 'htmlInputFocusChanged':
      if (controller.options.isActive) useWorkspaceStore.getState().setFocusContext(payload.focused === true ? 'editor' : 'canvas');
      return;
    case 'htmlInputCompositionChanged': {
      const composing = payload.composing === true;
      if (controller.options.isActive) useWorkspaceStore.getState().setComposing(composing);
      const sequence = (compositionEnds.get(controller) ?? 0) + 1;
      compositionEnds.set(controller, sequence);
      if (composing) {
        controller.setComposing(true);
        return;
      }
      if (payload.composing !== false) return;
      // PostConfig still protects the editor for 45 ms after compositionend.
      // Defer both bound-title syncs and preference updates until after that window.
      const bridge = controller.bridge;
      await new Promise<void>(resolve => window.setTimeout(resolve, 70));
      if (!controller.isCurrent || compositionEnds.get(controller) !== sequence) return;
      controller.setComposing(false);
      await controller.flushPendingPreferences();
      if (controller.isCurrent && controller.bridge === bridge && compositionEnds.get(controller) === sequence
        && diagram && controller.getSnapshot().diagram?.id === diagram.id && controller.notes.hasPendingTitles) {
        await controller.refreshNotes();
      }
      return;
    }
    case 'ready':
      controller.patch({ engineReady: true, error: state.privacyPending && state.failure ? state.error : '' });
      await controller.mountDiagram();
      return;
    case 'firstFrameReady':
      await controller.firstFrameReady();
      return;
    case 'openCanvasLink':
      if (controller.options.isActive && state.visualReady && !state.loading && (!payload.pageId || payload.pageId === state.pageId)) {
        controller.openCanvasLink(stringValue(payload.aexusLinkTarget));
      }
      return;
    case 'openElementBinding':
      if (controller.options.isActive && state.visualReady && !state.loading && !state.privacyPending) {
        const cellId = stringValue(payload.cellId);
        const pageId = stringValue(payload.pageId) || state.pageId;
        if (cellId) controller.options.onOpenElementBinding?.(cellId, pageId);
      }
      return;
    case 'selectionChanged': {
      const selection: PadSelection = {
        arrange: Array.isArray(payload.arrange) ? payload.arrange : [],
        selectionCount: numberValue(payload.selectionCount), cellId: stringValue(payload.cellId) || undefined,
        aexusLinkTarget: stringValue(payload.aexusLinkTarget) || undefined,
        hasLiveBoundNote: false, plainTitle: payload.noteId ? '' : stringValue(payload.plainTitle),
        isVertex: payload.isVertex === true, isEdge: payload.isEdge === true,
        fillColor: stringValue(payload.fillColor, '#FFFFFF'), strokeColor: stringValue(payload.strokeColor, '#CBD5E1'),
        strokeWidth: numberValue(payload.strokeWidth, 1.6), isDashed: payload.isDashed === true,
        isRounded: payload.isRounded !== false, edgeRouting: stringValue(payload.edgeRouting, 'orthogonal'),
      };
      controller.patch({ selection, zoom: Math.min(400, Math.max(10, numberValue(payload.zoomPercent, state.zoom))) });
      syncPages(controller, payload);
      return;
    }
    case 'zoomChanged':
      controller.patch({ zoom: Math.min(400, Math.max(10, numberValue(payload.zoomPercent, state.zoom))) });
      return;
    case 'chromeStateChanged': {
      const nextTool = stringValue(payload.toolMode);
      const tool: PadTool = nextTool === 'pan' || nextTool === 'connect' ? nextTool : 'select';
      controller.patch({
        tool,
        zoom: Math.min(400, Math.max(10, numberValue(payload.zoomPercent, state.zoom))),
        showGrid: typeof payload.showGrid === 'boolean' ? payload.showGrid : state.showGrid,
        advancedShapesOpen: typeof payload.advancedShapesOpen === 'boolean' ? payload.advancedShapesOpen : state.advancedShapesOpen,
      });
      return;
    }
    case 'pagesChanged': syncPages(controller, payload); return;
    case 'diagramRenamed': {
      const title = stringValue(payload.title).trim();
      if (title) await controller.update({ title });
      return;
    }
    case 'nodesCreated':
    case 'nodesRestored':
    case 'nodesRenamed':
    case 'nodesRemovedFromDiagram': {
      const bridge = controller.bridge;
      if (!diagram || !bridge) return;
      if ((type === 'nodesCreated' || type === 'nodesRestored') && Array.isArray(payload.nodes) && payload.nodes.length && !state.liveCanvasHasNodes) {
        controller.patch({ liveCanvasHasNodes: true });
      }
      return;
    }
    case 'diagramSnapshot': await controller.receiveSnapshot(payload); return;
    case 'requestPickExistingNoteForCell':
    case 'requestUnbindNoteForCell': {
      const cellId = stringValue(payload.cellId);
      if (cellId && !state.privacyPending && controller.options.isActive) controller.patch({ bindingTarget: {
        cellId, pageId: stringValue(payload.pageId) || state.pageId,
        plainTitle: payload.noteId ? '' : stringValue(payload.plainTitle),
        aexusLinkTarget: stringValue(payload.aexusLinkTarget) || undefined,
        unbind: type === 'requestUnbindNoteForCell',
      } });
      return;
    }
    case 'saveExportedFile': await controller.options.onExport(payload); return;
    case 'exportVectorPdf': await controller.options.onExportPdf(payload); return;
    case 'manualSaveTriggered': await controller.flush(); return;
    default: return;
  }
}
