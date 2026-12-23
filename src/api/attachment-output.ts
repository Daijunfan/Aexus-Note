import { invoke, isTauri } from '@tauri-apps/api/core';
import { toWorkspaceRequestError } from './errors';

export interface AttachmentArtwork {
  id: string;
  /** A session-authorized PNG for an image element. Discard on owner or workspace change. */
  dataUrl: string;
}

export interface AttachmentPdfPreview extends AttachmentArtwork {
  pageCount: number;
}

async function request<T>(command: string, id: string): Promise<T> {
  if (!isTauri()) throw new Error('Native attachment actions require the desktop application.');
  if (!id.trim()) throw new Error('An attachment identifier is required.');
  try {
    return await invoke<T>(command, { id });
  } catch (error) {
    throw toWorkspaceRequestError(command, error);
  }
}

/** Select the saved attachment in Finder or Explorer after an explicit user action. */
export function revealAttachment(id: string): Promise<void> {
  return request('reveal_attachment', id);
}

/** Start a native OS file drag session so the attachment can be dropped into other apps (QQ, Chrome, Finder, etc.). */
export function startAttachmentDrag(id: string): Promise<void> {
  return request('start_attachment_drag', id);
}

/** Fetch the operating system's file artwork without disclosing a filesystem path. */
export function getAttachmentFileIcon(id: string): Promise<AttachmentArtwork> {
  return request('get_attachment_file_icon', id);
}

/** The visible first page and total count come from the same PDF. */
export function getAttachmentPdfPreview(id: string): Promise<AttachmentPdfPreview> {
  return request('get_attachment_pdf_preview', id);
}
