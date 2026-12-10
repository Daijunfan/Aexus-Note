import { invoke, isTauri } from '@tauri-apps/api/core';
import type { NoteDocument, UUID } from '../types';

/** Main's native importer decodes RTF/RTFD, then imports the decoded plain text. */
export interface DecodedRichText {
  title: string;
  document: NoteDocument;
}

/** Keys use '/' relative paths, exactly as note.importFolder expects. */
export type ConvertedRichTextDocuments = Record<string, DecodedRichText>;

export interface NativeRtfFile {
  id: UUID;
  filename: string;
  format: 'rtf';
  mimeType: 'application/rtf';
  isBase64: true;
  data: string;
}

function requireDesktop(value: string, label: string): void {
  if (!isTauri()) {
    throw new Error('Native rich-text conversion requires the Aexus-Note desktop application.');
  }
  if (!value.trim()) {
    throw new Error(`${label} is required for native rich-text conversion.`);
  }
}

/** Read-only conversion. Pass the returned title/document to note.create. */
export async function decodeRichTextFile(path: string): Promise<DecodedRichText> {
  requireDesktop(path, 'A source path');
  return invoke<DecodedRichText>('native_import_rich_text', { path });
}

/** Preconvert all RTF/RTFD members, then pass this map to one note.importFolder call. */
export async function decodeRichTextFolder(path: string): Promise<ConvertedRichTextDocuments> {
  requireDesktop(path, 'A source folder');
  return invoke<ConvertedRichTextDocuments>('native_convert_rich_text_folder', { path });
}

/** The backend resolves the current authorized note; no client document is trusted. */
export async function exportNoteRtf(noteId: UUID): Promise<NativeRtfFile> {
  requireDesktop(noteId, 'A note ID');
  return invoke<NativeRtfFile>('native_export_rich_text', { noteId });
}
