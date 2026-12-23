import type { PadController } from './PadController';
import { isPrivateNote, numberValue, record, stringValue } from './types';
import type { DrawioEvent, PadNoteSummary, PadSelection, PadTool } from './types';
import { padRequest as request } from './padStore';
import { padVersion } from './padVersion';
import { padApi } from './padApi';
import { handlePadIdentifierDrop, isPadDropInserting } from './padDropController';
import { padOutlineTitles, projectPadNote } from './padNoteActions';
import { useWorkspaceStore } from '../../store';
import { withWorkspaceWriteBarrier } from '../../store/transitions';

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
    case 'selectionChanged': {
      const noteId = stringValue(payload.noteId) || undefined;
      const note = noteId ? controller.notes.get(noteId) : undefined;
      const safeTitle = noteId && (!note || isPrivateNote(note)) ? '' : stringValue(payload.plainTitle);
      const selection: PadSelection = {
        arrange: Array.isArray(payload.arrange) ? payload.arrange : [],
        selectionCount: numberValue(payload.selectionCount), cellId: stringValue(payload.cellId) || undefined,
        aexusLinkTarget: stringValue(payload.aexusLinkTarget) || undefined,
        noteId, hasLiveBoundNote: payload.hasLiveBoundNote === true, plainTitle: safeTitle,
        isVertex: payload.isVertex === true, isEdge: payload.isEdge === true,
        fillColor: stringValue(payload.fillColor, '#FFFFFF'), strokeColor: stringValue(payload.strokeColor, '#CBD5E1'),
        strokeWidth: numberValue(payload.strokeWidth, 1.6), isDashed: payload.isDashed === true,
        isRounded: payload.isRounded !== false, edgeRouting: stringValue(payload.edgeRouting, 'orthogonal'),
      };
      controller.patch({ selection, zoom: Math.min(400, Math.max(10, numberValue(payload.zoomPercent, state.zoom))) });
      syncPages(controller, payload);
      if (!isPadDropInserting(controller) && noteId && noteId !== state.noteId && note && !note.isDeleted) await withWorkspaceWriteBarrier(() => {
        if (controller.getSnapshot().selection.noteId === noteId) controller.patch({ noteId, noteDetached: controller.notes.isDetached(noteId) });
      });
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
      await controller.writes.enqueue(() => controller.notes.handle(type, payload, diagram, bridge));
      controller.patch({ metadataRevision: state.metadataRevision + 1 });
      controller.options.onChanged();
      return;
    }
    case 'diagramSnapshot': await controller.receiveSnapshot(payload); return;
    case 'openBoundNote': {
      const id = stringValue(payload.noteId);
      if (id) await withWorkspaceWriteBarrier(() => {
        if (!controller.isCurrent) return;
        const note = controller.notes.get(id);
        if (!note || note.isDeleted) throw new Error(controller.options.language === 'zh' ? '未找到绑定的笔记。' : 'Bound note not found.');
        controller.patch({
          noteId: id,
          noteDetached: controller.notes.isDetached(id),
          floatingNote: controller.options.splitVisible ? null : {
            noteId: id, cellId: stringValue(payload.cellId) || undefined, pageId: stringValue(payload.pageId) || state.pageId,
            shapeLabel: isPrivateNote(note) ? '' : stringValue(payload.shapeLabel, note.title),
          },
        });
      });
      return;
    }
    case 'openNoteInSplitStudio': {
      const id = stringValue(payload.noteId);
      if (id) await withWorkspaceWriteBarrier(() => controller.patch({ noteId: id, noteDetached: controller.notes.isDetached(id), floatingNote: null, noteReveal: controller.getSnapshot().noteReveal + 1 }));
      return;
    }
    case 'jumpToFullNoteEditor': {
      const id = stringValue(payload.noteId);
      if (id && !controller.notes.isDetached(id)) controller.options.onOpenNote(id, {
        noteId: id, cellId: stringValue(payload.cellId) || undefined, pageId: stringValue(payload.pageId) || state.pageId,
        shapeLabel: stringValue(payload.shapeLabel) || undefined,
      });
      return;
    }
    case 'requestPickExistingNoteForCell':
    case 'requestUnbindNoteForCell': {
      const cellId = stringValue(payload.cellId), noteId = stringValue(payload.noteId) || undefined;
      const unbind = type === 'requestUnbindNoteForCell';
      if (cellId && (!unbind || noteId)) controller.patch({ bindingTarget: {
        cellId, noteId, pageId: stringValue(payload.pageId) || state.pageId,
        plainTitle: noteId ? '' : stringValue(payload.plainTitle), unbind,
      } });
      return;
    }
    case 'saveExportedFile': await controller.options.onExport(payload); return;
    case 'exportVectorPdf': await controller.options.onExportPdf(payload); return;
    case 'manualSaveTriggered': await controller.flush(); return;
    case 'requestProjectNoteSpec': {
      const id = stringValue(payload.noteId);
      const cell = stringValue(payload.cellId);
      if (!id || !cell || !controller.bridge) return;
      await withWorkspaceWriteBarrier(async () => {
        if (!controller.isCurrent) return;
        const note = controller.notes.isDetached(id) ? await padApi.detachedNote(id) : await padApi.note(id);
        if (isPrivateNote(note) || note.document == null) throw new Error(controller.options.language === 'zh' ? '请先解锁笔记。' : 'Unlock the note first.');
        const projection = projectPadNote(note);
        await controller.run('projectNoteSpecOntoCell', [cell, id, projection.title, projection.specSubtitle, projection.latexFormula]);
        await controller.flush();
      });
      return;
    }
    case 'expandNoteOutlineDownstream': {
      const id = stringValue(payload.noteId); const cell = stringValue(payload.cellId);
      if (!id || !cell || !diagram || controller.notes.isDetached(id)) return;
      await withWorkspaceWriteBarrier(async () => {
        if (controller.getSnapshot().diagram?.id !== diagram.id) return;
        const note = controller.notes.isDetached(id) ? await padApi.detachedNote(id) : await padApi.note(id);
        if (isPrivateNote(note) || note.document == null) throw new Error(controller.options.language === 'zh' ? '请先解锁笔记。' : 'Unlock the note first.');
        const titles = padOutlineTitles(note);
        if (!titles.length) throw new Error(controller.options.language === 'zh' ? '请先在笔记中添加标题或列表项。' : 'Add headings or list items to the note first.');
        const children: Array<{title: string; noteId: string}> = [];
        let acknowledgedParent = note;
        for (const title of titles) {
          const child = await padApi.createNote(crypto.randomUUID().toUpperCase(), title, '', stringValue(note.folderId, diagram.folderId ?? '') || null);
          controller.notes.rememberCreated(child); children.push({ title, noteId: child.id });
          const connection = await request<{note?: PadNoteSummary}>('note.connection.set', { sourceId: id, targetId: child.id, connected: true, expectedUpdatedAt: padVersion(acknowledgedParent) });
          if (connection.note) acknowledgedParent = connection.note;
        }
        await controller.refreshNotes();
        await controller.run('expandDownstreamChildren', [cell, children]);
        await controller.flush(); controller.options.onChanged();
      });
      return;
    }
    default: return;
  }
}
