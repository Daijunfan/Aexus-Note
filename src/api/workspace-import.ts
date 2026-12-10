import { invoke, isTauri } from '@tauri-apps/api/core';
import { toWorkspaceRequestError } from './errors';

export interface WorkspaceImportAvailability {
  available: boolean;
  reason?: string;
}

export interface WorkspaceDatabaseSelection {
  /** Single-use native selection, scoped to the current workspace. */
  token: string;
  sourcePath: string;
}

export interface WorkspaceImportSummary {
  imported: true;
  sourcePath: string;
  path: string;
  workspacePath: string;
  attachmentsPath: string;
  schemaVersion: 7;
  noteCount: number;
  attachmentFiles: number;
}

const desktopOnly = 'Importing a database copy requires the desktop application.';

async function desktop<T>(command: string, args?: Record<string, unknown>): Promise<T> {
  if (!isTauri()) throw new Error(desktopOnly);
  try {
    return await invoke<T>(command, args);
  } catch (error) {
    throw toWorkspaceRequestError('workspace.importCopy', error);
  }
}

export async function getWorkspaceImportAvailability(): Promise<WorkspaceImportAvailability> {
  if (!isTauri()) return { available: false, reason: desktopOnly };
  return desktop('workspace_import_availability');
}

/** The native dialog returns null on cancellation. No import occurs here. */
export function pickWorkspaceDatabase(): Promise<WorkspaceDatabaseSelection | null> {
  return desktop('pick_workspace_database');
}

/** Caller holds its own editor write barrier. The host retires every window on commit. */
export function importWorkspaceCopy(selection: WorkspaceDatabaseSelection): Promise<WorkspaceImportSummary> {
  return desktop('import_workspace_copy', { token: selection.token });
}
