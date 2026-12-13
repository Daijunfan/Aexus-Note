import { isEnglishDocument } from '../common/useLanguage';
import { assertMapStoreCurrent, mapRequest as request, mapStoreGeneration, trackMapOperation } from './storeLifetime';
import type { AttachmentReference, CreatedAttachment } from '../editor/types';

interface AttachmentRecord {
  id: string; filename?: string; name?: string; mimeType?: string; dataBase64?: string;
}
export async function resolveMapAttachment(id: string): Promise<AttachmentReference | null> {
  const saved = await request<AttachmentRecord>('attachment.get', { id, includeData: true });
  if (typeof saved.dataBase64 !== 'string') return null;
  const mimeType = saved.mimeType || 'application/octet-stream';
  return { id: saved.id, name: saved.filename || saved.name, mimeType, url: 'data:' + mimeType + ';base64,' + saved.dataBase64 };
}
export function importMapAttachment(noteId: string, file: File): Promise<CreatedAttachment> {
  return trackMapOperation(importAttachmentData(noteId, file, mapStoreGeneration()));
}
async function importAttachmentData(noteId: string, file: File, generation: number): Promise<CreatedAttachment> {
  const bytes = new Uint8Array(await file.arrayBuffer());
  assertMapStoreCurrent(generation);
  let binary = '';
  for (let offset = 0; offset < bytes.length; offset += 8192) {
    binary += String.fromCharCode(...bytes.subarray(offset, offset + 8192));
  }
  const saved = await request<AttachmentRecord>('attachment.import', {
    noteId, filename: file.name, dataBase64: btoa(binary), ...(file.type ? { mimeType: file.type } : {}),
  });
  if (!saved.id) throw new Error(isEnglishDocument() ? 'The attachment was not saved.' : '附件未能保存。');
  return { id: saved.id, name: saved.filename || file.name, mimeType: saved.mimeType || file.type };
}
