import { isDrawioIdentifierDropEvent } from '../../api/drawio';
import { withWorkspaceWriteBarrier } from '../../store/transitions';
import type { PadController } from './PadController';
import { padApi } from './padApi';
import { buildPadFolderDrop, buildPadNoteDrop, parsePadDropToken } from './padDrop';
import type { PadDropInsertion } from './padDrop';
import { padRequest } from './padStore';
import { isPrivateNote, stringValue } from './types';
import type { DrawioEvent, PadNoteSummary, Translate } from './types';

const inserting = new WeakSet<PadController>();

/** A drop emits selectionChanged before the insert reply. Only skip automatic split follow. */
export function isPadDropInserting(controller: PadController): boolean {
  return inserting.has(controller);
}

interface PreparedDrop {
  insertion: PadDropInsertion;
  notes: PadNoteSummary[];
  splitNoteId?: string;
}

async function prepareDrop(raw: string, current: () => boolean, t: Translate): Promise<PreparedDrop | null> {
  let token = parsePadDropToken(raw);
  if (!token) {
    // The transport guard admits only recognized prefixes or a canonical bare UUID.
    const active = await padApi.notes();
    if (!current()) return null;
    token = parsePadDropToken(raw, active.filter((note) => !note.isDeleted).map((note) => note.id));
    if (!token) return null;
  }
  if (token.kind === 'note') {
    const note = await padApi.note(token.id);
    if (!current()) return null;
    const insertion = buildPadNoteDrop(note, t);
    if (!insertion || note.id.toUpperCase() !== token.id) {
      throw new Error(t('未找到可关联的笔记。', 'The note is no longer available.'));
    }
    return { insertion, notes: [note], splitNoteId: note.id };
  }

  const folderId = token.id;
  const catalog = await padRequest<PadNoteSummary[]>('note.list', { folderId });
  if (!current()) return null;
  // A locked summary does not tell us whether its session is unlocked. Hydrate
  // direct children only, in catalog order, with bounded concurrent reads.
  const members = catalog.filter((note) => !note.isDeleted && stringValue(note.folderId).toUpperCase() === folderId);
  const notes: PadNoteSummary[] = [];
  const batchSize = 4;
  for (let index = 0; index < members.length; index += batchSize) {
    const batch = members.slice(index, index + batchSize);
    const bodies = await Promise.all(batch.map((note) => padApi.note(note.id)));
    if (!current()) return null;
    for (const [offset, note] of bodies.entries()) {
      if (note.id.toUpperCase() !== batch[offset].id.toUpperCase()) {
        throw new Error(t('笔记与文件夹目录不一致。', 'A note no longer matches its folder entry.'));
      }
      if (!note.isDeleted && stringValue(note.folderId).toUpperCase() === folderId) notes.push(note);
    }
  }
  const emptyFolder = t('文件夹内没有未锁定的笔记', 'Folder has no unlocked notes');
  if (!notes.some((note) => !isPrivateNote(note) && note.document != null)) throw new Error(emptyFolder);
  const links = await padRequest<Array<{ sourceNoteId: string; targetNoteId: string }>>('note.link.list');
  if (!current()) return null;
  const insertion = buildPadFolderDrop(folderId, notes, links, t);
  if (!insertion.notes.length) throw new Error(emptyFolder);
  return { insertion, notes };
}

export async function handlePadIdentifierDrop(controller: PadController, event: DrawioEvent): Promise<void> {
  if (!isDrawioIdentifierDropEvent(event)) return;
  const { diagramId, token, dropPoint } = event.payload;
  const bridge = controller.bridge;
  const pageId = controller.getSnapshot().pageId;
  const current = () => {
    const state = controller.getSnapshot();
    return controller.isCurrent && controller.options.isActive && controller.bridge === bridge
      && state.engineReady && state.visualReady && !state.loading
      && state.diagram?.id === diagramId && state.pageId === pageId;
  };
  if (!bridge || !current()) return;
  const t: Translate = (chinese, english) => controller.options.language === 'zh' ? chinese : english;
  await withWorkspaceWriteBarrier(async () => {
    if (!current()) return;
    const prepared = await prepareDrop(token, current, t);
    if (!prepared || !current()) return;
    const { insertion, notes, splitNoteId } = prepared;
    for (const note of notes) controller.notes.rememberExisting(note);
    await bridge.call('syncNoteMetadataOverlays', controller.notes.overlays(), controller.notes.heatmap);
    if (!current()) return;

    let count: number;
    inserting.add(controller);
    try {
      count = await bridge.call<number>('insertNotesOnCanvas', insertion.notes, insertion.edges, dropPoint);
    } finally {
      inserting.delete(controller);
    }
    if (!current()) return;
    if (count !== insertion.notes.length) {
      throw new Error(t('未能把全部笔记插入画布。', 'Not all notes could be inserted into the canvas.'));
    }
    // External insertions bypass nodesCreated. Persist the actual iframe snapshot.
    await controller.flush();
    if (!current()) return;
    if (splitNoteId) controller.patch({ noteId: splitNoteId, noteDetached: false });
  });
}
