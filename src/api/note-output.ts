import { invoke, isTauri } from '@tauri-apps/api/core';
import type { UnlistenFn } from '@tauri-apps/api/event';
import { getCurrentWebviewWindow } from '@tauri-apps/api/webviewWindow';

export interface NotePdfFile {
  id: string;
  filename: string;
  format: 'pdf';
  mimeType: 'application/pdf';
  isBase64: true;
  data: string;
}

export interface NotePrintResult {
  id: string;
  /** A native dialog was requested; this does not assert that the user printed or saved. */
  dialogOpened: true;
  /** Windows retains its output preview until the user closes it. */
  windowLabel: string | null;
}

export interface NoteWindowResult {
  id: string;
  label: string;
  /** Only a same-scene switch needs an ACK after its local save and adoption. */
  ownerRequestId?: string;
}

/** Last confirmed quick-note owner, rechecked against the current workspace. */
export async function currentQuickNoteOwner(): Promise<string | null> {
  requireDesktop();
  return invoke<string | null>('current_quick_note_owner');
}

function requireDesktop(): void {
  if (!isTauri()) throw new Error('Native note output requires the Aexus-Note desktop application.');
}

/** Flush the editor before calling. Rust loads the freshly authorized, persisted note. */
export async function exportNotePdf(id: string): Promise<NotePdfFile> {
  requireDesktop();
  return invoke<NotePdfFile>('export_note_pdf', { id });
}

/** Presents actual platform print UI only after an explicit user action. */
export async function printNote(id: string): Promise<NotePrintResult> {
  requireDesktop();
  return invoke<NotePrintResult>('print_note', { id });
}

/** Opens or focuses the note's independent native editor scene. */
export async function openNoteWindow(id: string): Promise<NoteWindowResult> {
  requireDesktop();
  return invoke<NoteWindowResult>('open_note_window', { id });
}

export interface QuickNoteOpen {
  requestId: string;
  id: string;
}

/** Reused scenes acknowledge their save-aware owner switch before this resolves. */
export async function openQuickNoteWindow(id: string): Promise<NoteWindowResult> {
  requireDesktop();
  return invoke<NoteWindowResult>('open_quick_note_window', { id });
}

/** Subscribe first, then read the pending queue to recover listener-startup races. */
export async function listenQuickNoteOpens(onOpen: (request: QuickNoteOpen) => void): Promise<UnlistenFn> {
  requireDesktop();
  return getCurrentWebviewWindow().listen<QuickNoteOpen>('aexus://quick-note-open', event => onOpen(event.payload));
}

export async function pendingQuickNoteOpens(): Promise<QuickNoteOpen[]> {
  requireDesktop();
  return invoke<QuickNoteOpen[]>('pending_quick_note_opens');
}

export async function completeQuickNoteOpen(requestId: string, error?: string): Promise<void> {
  requireDesktop();
  return invoke<void>('complete_quick_note_open', { requestId, error });
}

/** Scene selection only; query parameters never grant access to locked content. */
function sceneNoteId(key: 'noteWindow' | 'quickNote'): string | null {
  if (typeof window === 'undefined') return null;
  const id = new URLSearchParams(window.location.search).get(key);
  return id && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)
    ? id.toLowerCase() : null;
}

export function getNoteWindowId(): string | null {
  return sceneNoteId('noteWindow');
}

export function getQuickNoteWindowId(): string | null {
  return sceneNoteId('quickNote');
}
