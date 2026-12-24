import { convertFileSrc, isTauri } from '@tauri-apps/api/core';
import { open, save } from '@tauri-apps/plugin-dialog';
import { writeFile } from '@tauri-apps/plugin-fs';
import { exportNotePdf } from '../../api/note-output';
import { decodeRichTextFile, decodeRichTextFolder, exportNoteRtf } from '../../api/rich-text';
import { request } from '../../api';
import { record, text } from './models';
import { isEnglishDocument } from './useLanguage';

export type NoteExportFormat = 'markdown' | 'text' | 'html' | 'json' | 'rtf';
const extensions: Record<NoteExportFormat, string> = { markdown: 'md', text: 'txt', html: 'html', json: 'json', rtf: 'rtf' };
const mimeTypes: Record<NoteExportFormat, string> = { markdown: 'text/markdown;charset=utf-8', text: 'text/plain;charset=utf-8', html: 'text/html;charset=utf-8', json: 'application/json;charset=utf-8', rtf: 'application/rtf' };
export function safeFilename(name: string, fallback = 'Untitled'): string {
  const cleaned = name.replace(/[<>:"/\\|?*\u0000-\u001f]/g, '-').replace(/[. ]+$/g, '').trim().slice(0, 160) || fallback;
  return /^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)/i.test(cleaned) ? '_' + cleaned : cleaned;
}
export function downloadBlob(content: Blob, filename: string): void {
  const url = URL.createObjectURL(content);
  const link = document.createElement('a');
  link.href = url; link.download = safeFilename(filename); link.hidden = true;
  document.body.append(link); link.click(); link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 60_000);
}
export function chooseBrowserFiles(accept: string, multiple = true, directory = false): Promise<File[]> {
  return new Promise((resolve) => {
    const input = document.createElement('input');
    input.type = 'file'; input.accept = accept; input.multiple = multiple; input.hidden = true;
    if (directory) input.setAttribute('webkitdirectory', '');
    let settled = false;
    let cancelTimer: ReturnType<typeof setTimeout> | null = null;
    const finish = (files: File[]) => {
      if (settled) return;
      settled = true;
      if (cancelTimer) clearTimeout(cancelTimer);
      window.removeEventListener('focus', focus);
      input.remove(); resolve(files);
    };
    const focus = () => { cancelTimer = setTimeout(() => { if (!input.files?.length) finish([]); }, 350); };
    input.addEventListener('change', () => finish(Array.from(input.files ?? [])), { once: true });
    input.addEventListener('cancel', () => finish([]), { once: true });
    window.addEventListener('focus', focus);
    document.body.append(input); input.click();
  });
}
function importFormat(filename: string): NoteExportFormat | null {
  const extension = filename.split('.').at(-1)?.toLowerCase();
  if (extension === 'md' || extension === 'markdown') return 'markdown';
  if (extension === 'txt' || extension === 'text') return 'text';
  if (extension === 'html' || extension === 'htm') return 'html';
  return extension === 'json' ? 'json' : null;
}

async function importNote(payload: Record<string, unknown>, folderId?: string): Promise<string> {
  const note = record(await request('note.import', { ...payload, ...(folderId ? { folderId } : {}) }));
  const id = text(note.id);
  if (!id) throw new Error(isEnglishDocument() ? 'The import did not return a valid note ID.' : '导入响应缺少有效 ID。');
  return id;
}

export async function importNotePath(path: string, folderId?: string): Promise<string> {
  const conversion = /\.(rtf|rtfd)$/i.test(path) ? { convertedDocument: await decodeRichTextFile(path) } : {};
  return importNote({ path, filename: path.split(/[\\/]/).at(-1), ...conversion }, folderId);
}

export async function importNoteFiles(folderId?: string, onImported?: (lastId: string) => void | Promise<void>): Promise<string[]> {
  const english = isEnglishDocument();
  const imported: string[] = [], failures: string[] = [];
  const importOne = async (payload: Record<string, unknown>, filename: string) => {
    try {
      imported.push(typeof payload.path === 'string'
        ? await importNotePath(payload.path, folderId)
        : await importNote(payload, folderId));
    } catch (failure) { failures.push(filename + ': ' + String(failure)); }
  };
  if (isTauri()) {
    const paths = await open({ multiple: true, directory: false, filters: [{ name: english ? 'Notes' : '笔记', extensions: ['md', 'markdown', 'txt', 'text', 'html', 'htm', 'rtf', 'rtfd', 'json'] }] });
    if (!paths) return [];
    for (const path of typeof paths === 'string' ? [paths] : paths) await importOne({ path }, path.split(/[\\/]/).at(-1) ?? path);
  } else {
    const files = await chooseBrowserFiles('.md,.markdown,.txt,.text,.html,.htm,.json');
    for (const file of files) {
      const format = importFormat(file.name);
      if (!format) { failures.push(file.name + (english ? ': Unsupported file format.' : ': 不支持的文件格式。')); continue; }
      try { await importOne({ filename: file.name, content: await file.text(), format }, file.name); }
      catch (failure) { failures.push(file.name + ': ' + String(failure)); }
    }
  }
  const last = imported.at(-1);
  if (last) await onImported?.(last);
  if (failures.length) {
    const summary = english
      ? `Imported ${imported.length} notes. Failed to import ${failures.length} files.`
      : `已导入 ${imported.length} 篇笔记；${failures.length} 个文件失败。`;
    throw new Error(summary + '\n' + failures.join('\n'));
  }
  return imported;
}
export async function exportNote(id: string, title: string, format: NoteExportFormat): Promise<boolean> {
  const filename = `${safeFilename(title)}.${extensions[format]}`;
  if (isTauri()) {
    const path = await save({ defaultPath: filename, filters: [{ name: format, extensions: [extensions[format]] }] });
    if (!path) return false;
    if (format === 'rtf') {
      const file = await exportNoteRtf(id);
      if (file.isBase64 !== true || file.mimeType !== 'application/rtf' || typeof file.data !== 'string') throw new Error(loc('RTF 导出响应无效。', 'Invalid RTF export response.'));
      await writeFile(path, Uint8Array.from(atob(file.data), (character) => character.charCodeAt(0)));
    } else await request('note.export', { id, format, path });
  } else {
    if (format === 'rtf') throw new Error(loc('RTF 导出需要桌面应用。', 'RTF export requires the desktop app.'));
    const result = record(await request('note.export', { id, format }));
    if (typeof result.content !== 'string') throw new Error(loc('导出响应缺少文件内容。', 'Export response is missing file content.'));
    downloadBlob(new Blob([result.content], { type: mimeTypes[format] }), filename);
  }
  return true;
}
function loc(zh: string, en: string): string {
  return isEnglishDocument() ? en : zh;
}

export async function exportAllNotes(folderId?: string): Promise<boolean> {
  if (!isTauri()) throw new Error(loc('保留文件夹层级的批量导出需要桌面应用的目录选择器。', 'Exporting all notes with folders requires the desktop app.'));
  const path = await open({ directory: true, multiple: false, title: loc('导出全部笔记为 Markdown', 'Export All Notes as Markdown') });
  if (typeof path !== 'string') return false;
  await request('note.exportAll', { path, format: 'markdown', ...(folderId ? { folderId } : {}) });
  return true;
}
export async function backupWorkspace(restore: boolean): Promise<boolean> {
  if (!isTauri()) throw new Error(loc('工作区备份包的目录读写需要桌面应用。', 'Workspace backup and restore require the desktop app.'));
  const directory = await open({
    directory: true,
    multiple: false,
    title: restore ? loc('选择工作区备份', 'Choose Workspace Backup') : loc('创建工作区备份', 'Create Workspace Backup'),
  });
  if (typeof directory !== 'string') return false;
  const stamp = new Date().toISOString().replace(/[:.]/g, '-');
  const path = restore ? directory : `${directory.replace(/[\\/]$/, '')}/AexusNotes-${stamp}.aexusbackup`;
  await request(restore ? 'backup.restore' : 'backup.create', { path });
  if (restore) {
    window.dispatchEvent(new Event('aexus:settings-changed'));
  }
  return true;
}
export function fileBase64(file: File): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => {
      const data = typeof reader.result === 'string' ? reader.result : '';
      const comma = data.indexOf(',');
      if (comma < 0) reject(new Error(loc('无法读取附件内容。', 'Unable to read attachment data.'))); else resolve(data.slice(comma + 1));
    };
    reader.onerror = () => reject(reader.error ?? new Error(loc('无法读取附件。', 'Unable to read attachment.')));
    reader.readAsDataURL(file);
  });
}
export async function createAttachment(noteId: string, file: File) {
  const attachment = record(await request('attachment.import', { noteId, filename: file.name, mimeType: file.type || 'application/octet-stream', dataBase64: await fileBase64(file) }));
  const id = text(attachment.id);
  if (!id) throw new Error(loc('附件响应缺少有效 ID。', 'Attachment response is missing a valid ID.'));
  return { id, name: text(attachment.filename, file.name), mimeType: text(attachment.mimeType, file.type) };
}
export async function resolveAttachment(id: string) {
  const attachment = record(await request('attachment.get', { id, includeData: true }));
  const name = text(attachment.filename), mimeType = text(attachment.mimeType, 'application/octet-stream');
  if (typeof attachment.dataBase64 === 'string') return { url: `data:${mimeType};base64,${attachment.dataBase64}`, name, mimeType };
  const path = text(attachment.path);
  if (!path || !isTauri()) throw new Error(loc('附件文件不可用。', 'Attachment file is unavailable.'));
  return { url: convertFileSrc(path), name, mimeType };
}
export async function exportAttachment(id: string, filename: string, current: () => boolean = () => true): Promise<boolean> {
  if (!current()) return false;
  if (isTauri()) {
    const path = await save({ defaultPath: safeFilename(filename, 'attachment') });
    if (!path || !current()) return false;
    await request('attachment.export', { id, path });
  } else {
    const attachment = record(await request('attachment.get', { id, includeData: true }));
    if (!current()) return false;
    if (typeof attachment.dataBase64 !== 'string') throw new Error(loc('附件响应缺少文件内容。', 'Attachment response is missing file data.'));
    const bytes = Uint8Array.from(atob(attachment.dataBase64), (character) => character.charCodeAt(0));
    downloadBlob(new Blob([bytes], { type: text(attachment.mimeType, 'application/octet-stream') }), filename);
  }
  return true;
}

export async function saveNotePdf(id: string, title: string): Promise<boolean> {
  if (!isTauri()) throw new Error(loc('PDF 导出需要桌面应用。', 'PDF export requires the desktop app.'));
  const path = await save({ defaultPath: safeFilename(title) + '.pdf', filters: [{ name: 'PDF', extensions: ['pdf'] }] });
  if (!path) return false;
  const file = await exportNotePdf(id);
  if (file.isBase64 !== true || file.mimeType !== 'application/pdf' || typeof file.data !== 'string') throw new Error(loc('PDF 导出响应无效。', 'Invalid PDF export response.'));
  const bytes = Uint8Array.from(atob(file.data), (character) => character.charCodeAt(0));
  await writeFile(path, bytes);
  return true;
}

export async function importNoteFolder(parentFolderId?: string): Promise<Record<string, unknown> | null> {
  if (!isTauri()) throw new Error(loc('保留文件夹层级的导入需要桌面应用的目录选择器。', 'Importing folders requires the desktop app.'));
  const path = await open({ directory: true, multiple: false, title: loc('导入笔记文件夹', 'Import Notes Folder') });
  if (typeof path !== 'string') return null;
  const convertedDocuments = await decodeRichTextFolder(path);
  return record(await request('note.importFolder', { path, convertedDocuments, ...(parentFolderId ? { parentFolderId } : {}) }));
}

export async function importNoteFolderSummary(): Promise<string | null> {
  const result = await importNoteFolder();
  if (!result) return null;
  const notes = result.notesImported, folders = result.foldersCreated;
  if (typeof notes !== 'number' || typeof folders !== 'number') throw new Error(loc('导入响应缺少文件夹和笔记计数。', 'Import response is missing folder and note counts.'));
  return isEnglishDocument()
    ? `Imported ${notes} note${notes === 1 ? '' : 's'} in ${folders} folder${folders === 1 ? '' : 's'}`
    : `已导入 ${notes} 篇笔记与 ${folders} 个文件夹`;
}
