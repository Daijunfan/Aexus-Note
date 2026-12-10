import { isTauri } from '@tauri-apps/api/core';
import { request } from '../../api';
import { currentQuickNoteOwner, openQuickNoteWindow } from '../../api/note-output';
import { withWorkspaceWriteBarrier } from '../../store';
import { makeRichText } from '../editor/model';
import { record, text } from '../common/models';
import type { AppPreferences } from '../common/models';
import { useLanguage } from '../common/useLanguage';

export async function ensureQuickNote(preferences: AppPreferences, onChanged: () => void): Promise<string> {
  const owner = (await currentQuickNoteOwner())?.toLowerCase();
  const catalog = record(await request('catalog.snapshot'));
  const notes = Array.isArray(catalog.notes) ? catalog.notes.map(record) : [];
  const eligible = notes.filter((note) => note.isQuickNote === true && note.isDeleted !== true && note.isLocked !== true);
  const existing = eligible.find((note) => text(note.id).toLowerCase() === owner) ?? eligible[0];
  if (existing) return text(existing.id);
  const created = record(await request('note.create', {
    folderId: text(catalog.defaultFolderId) || undefined,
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
