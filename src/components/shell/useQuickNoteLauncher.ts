import { isTauri } from '@tauri-apps/api/core';
import { request } from '../../api';
import { currentQuickNoteOwner, openQuickNoteWindow } from '../../api/note-output';
import { withWorkspaceWriteBarrier } from '../../store';
import { makeRichText } from '../editor/model';
import { record, text } from '../common/models';
import type { AppPreferences } from '../common/models';
import { useLanguage } from '../common/useLanguage';

export async function findQuickNote() {
  const owner = (await currentQuickNoteOwner())?.toLowerCase();
  const notes = await request<{ id: string }[]>('note.list', { isQuickNote: true, isLocked: false, projection: 'sidebar' });
  return notes.find(note => note.id.toLowerCase() === owner)?.id ?? notes[0]?.id;
}

export async function ensureQuickNote(preferences: AppPreferences, onChanged: () => void): Promise<string> {
  const existing = await findQuickNote();
  if (existing) return existing;
  const created = record(await request('note.create', {
    isQuickNote: true,
    document: { schemaVersion: 1, segments: [makeRichText('', preferences.newNoteStartsWith)] },
  }));
  onChanged();
  return text(created.id);
}

export function useQuickNoteLauncher(preferences: AppPreferences, onChanged: () => void) {
  const t = useLanguage();
  return async (): Promise<void> => {
    if (!isTauri()) throw new Error(t('快速笔记窗口需要桌面应用。', 'The Quick Note window requires the desktop application.'));
    await withWorkspaceWriteBarrier(async () => {
      const id = await ensureQuickNote(preferences, onChanged);
      if (!id) throw new Error(t('快速笔记响应缺少有效 ID。', 'The Quick Note response has no valid ID.'));
      await openQuickNoteWindow(id);
    });
  };
}
