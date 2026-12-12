import { request } from '../../api';

/** Native labels/routes normalize UUIDs; SQLite and the save queue require the stored spelling. */
export async function resolveSceneNoteId(sceneId: string): Promise<string> {
  const matches = await request<{ id: string }[]>('note.list', {
    matchingId: sceneId, includeDeleted: true, projection: 'sidebar', limit: 2,
  });
  if (matches.length > 1) throw new Error(document.documentElement.lang.startsWith('en')
    ? 'More than one note matches this window identifier.' : '此窗口标识匹配了多篇笔记，无法确定要打开的笔记。');
  const storedId = matches[0]?.id;
  if (!storedId) throw new Error(document.documentElement.lang.startsWith('en')
    ? 'This note is no longer in the current workspace.' : '当前工作区中已找不到这篇笔记。');
  return storedId;
}
