import { isTauri } from '@tauri-apps/api/core';
import { request } from '../../api';
import { openNoteWindow, printNote } from '../../api/note-output';
import { withWorkspaceWriteBarrier } from '../../store';
import { exportNote, saveNotePdf } from '../common/files';
import type { NoteExportFormat } from '../common/files';
import { writeClipboardText } from '../common/clipboard';
import { noteRecord, record, text } from '../common/models';
import type { NoteActionTarget, NoteRecord } from '../common/models';
import { useLanguage } from '../common/useLanguage';

interface Host {
  onChanged: () => void;
  onOpen: (section: 'pages' | 'pad', id: string) => void;
  onNotice: (message: string) => void;
}

export function useNoteActions(note: NoteActionTarget | null, host: Host) {
  const t = useLanguage();
  const readable = (value: NoteActionTarget) => !value.isDeleted && !value.isRedacted && (!value.isLocked || value.isUnlocked);
  const withReadableNote = async (action: (current: NoteRecord) => Promise<void>): Promise<boolean> => {
    if (!note || !readable(note)) return false;
    const id = note.id;
    await withWorkspaceWriteBarrier(async () => {
      const current = noteRecord(await request('note.get', { id }));
      if (!readable(current)) throw new Error(t('请先解锁笔记再执行此操作。', 'Unlock the note before performing this action.'));
      await action(current);
    });
    return true;
  };
  const exportActive = (format: NoteExportFormat) => withReadableNote(async (current) => {
    if (await exportNote(current.id, current.title, format)) host.onNotice(t('笔记已导出', 'Note exported'));
  });
  const exportPdf = () => withReadableNote(async (current) => {
    if (await saveNotePdf(current.id, current.title)) host.onNotice(t('PDF 已导出', 'PDF exported'));
  });
  const printCurrent = () => withReadableNote(async (current) => {
    if (isTauri()) await printNote(current.id);
    else window.print();
  });
  const copyMarkdown = () => withReadableNote(async (current) => {
    const result = record(await request('note.export', { id: current.id, format: 'markdown' }));
    if (typeof result.content !== 'string') throw new Error(t('导出响应缺少 Markdown 内容。', 'The export response has no Markdown content.'));
    await writeClipboardText(result.content);
    host.onNotice(t('已复制 Markdown 到剪贴板', 'Copied Markdown to clipboard'));
  });
  const copyDeepLink = async (): Promise<void> => {
    if (!note) return;
    await writeClipboardText(`aexus-cross://note/${note.id.toUpperCase()}`);
    host.onNotice(t('已复制链接到剪贴板', 'Copied link to clipboard'));
  };
  const openWindow = async (id: string): Promise<void> => {
    await withWorkspaceWriteBarrier(async () => { await openNoteWindow(id); });
  };
  const closeLockedNotes = async (): Promise<void> => {
    await withWorkspaceWriteBarrier(async () => { await request('note.close'); host.onChanged(); });
  };
  const convertToPage = () => withReadableNote(async (current) => {
    if (current.isLocked) throw new Error(t('请先移除笔记锁后再转换为块页面。', 'Remove the note lock before converting to a block page.'));
    const page = record(await request('pages.fromNote', { noteId: current.id }));
    const id = text(page.id);
    if (!id) throw new Error(t('块页面响应缺少有效 ID。', 'The block page response has no valid ID.'));
    host.onChanged(); host.onOpen('pages', id);
  });
  const compileToPad = () => withReadableNote(async (current) => {
    if (typeof current.updatedAt !== 'number' || !Number.isFinite(current.updatedAt)) throw new Error(t('笔记响应缺少有效版本标记。', 'The note response has no valid revision token.'));
    const diagram = record(await request('note.compileToCanvas', {
      id: current.id, expectedUpdatedAt: current.updatedAt, direction: 'leftToRight', splitHeadingsIntoSubNotes: true,
    }));
    const id = text(diagram.id);
    if (!id) throw new Error(t('节点流图响应缺少有效 ID。', 'The Node Flow response has no valid ID.'));
    host.onChanged(); host.onOpen('pad', id);
    host.onNotice(t('已将笔记结构生成节点流图', 'Compiled note structure into Node Flow'));
  });
  return { exportActive, exportPdf, printCurrent, copyMarkdown, copyDeepLink, openWindow, closeLockedNotes, convertToPage, compileToPad };
}
