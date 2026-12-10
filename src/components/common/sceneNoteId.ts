import { request } from '../../api';
import { items, record, text } from './models';

/** Native labels/routes normalize UUIDs; SQLite and the save queue require the stored spelling. */
export async function resolveSceneNoteId(sceneId: string): Promise<string> {
  const catalog = record(await request('catalog.snapshot', { includeDeleted: true }));
  const key = sceneId.toLowerCase();
  let storedId: string | undefined;
  for (const entry of items(catalog.notes)) {
    const id = text(record(entry).id);
    if (!id || id.toLowerCase() !== key) continue;
    // A case-sensitive store can contain two rows whose normalized routes coincide.
    // Refuse to transfer editing ownership to an arbitrary one of them.
    if (storedId && storedId !== id) throw new Error(document.documentElement.lang.startsWith('en')
      ? 'More than one note matches this window identifier.' : '此窗口标识匹配了多篇笔记，无法确定要打开的笔记。');
    storedId = id;
  }
  if (!storedId) throw new Error(document.documentElement.lang.startsWith('en')
    ? 'This note is no longer in the current workspace.' : '当前工作区中已找不到这篇笔记。');
  return storedId;
}
