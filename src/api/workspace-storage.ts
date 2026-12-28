import { invoke, isTauri } from '@tauri-apps/api/core';
import { request } from './request';
import { toWorkspaceRequestError } from './errors';

export type StorageLocationMode = 'default' | 'custom' | 'imported' | 'external';

export interface WorkspaceStorageInfo {
  available: boolean;
  reason?: string | null;
  mode: StorageLocationMode;
  currentDir: string;
  defaultDir: string;
  databasePath: string;
  attachmentsPath: string;
  databaseBytes: number;
  attachmentFiles: number;
}

export interface StorageDirectoryPick {
  token: string;
  directory: string;
  databasePath: string;
  hasExistingDatabase: boolean;
  existingNoteCount: number | null;
  existingDatabaseBytes: number | null;
  existingAttachmentFiles: number;
  hasOtherFiles: boolean;
  isDefaultDir: boolean;
}

export interface StorageChangeSummary {
  changed: true;
  mode: 'migrate' | 'switch';
  isDefaultDir: boolean;
  directory: string;
  databasePath: string;
  attachmentsPath: string;
  noteCount: number;
  attachmentFiles: number;
  cleanedSource: boolean;
  cleanupWarning?: string;
}

const desktopOnly = 'Changing the data storage directory requires the desktop application.';

async function desktop<T>(command: string, args?: Record<string, unknown>): Promise<T> {
  if (!isTauri()) throw new Error(desktopOnly);
  try {
    return await invoke<T>(command, args);
  } catch (error) {
    throw toWorkspaceRequestError('workspace.storageChange', error);
  }
}

function parentDirOf(filePath: string): string {
  const normalized = filePath.replace(/[\\/]+$/, '');
  const idx = Math.max(normalized.lastIndexOf('/'), normalized.lastIndexOf('\\'));
  return idx > 0 ? normalized.slice(0, idx) : normalized;
}

export async function getWorkspaceStorageInfo(): Promise<WorkspaceStorageInfo> {
  if (isTauri()) {
    return desktop('workspace_storage_info');
  }
  const status = await request<Record<string, unknown>>('status', {});
  const databasePath = typeof status?.databasePath === 'string' ? status.databasePath : '';
  const attachmentsPath = typeof status?.attachmentsPath === 'string' ? status.attachmentsPath : '';
  const currentDir = databasePath ? parentDirOf(databasePath) : '';
  return {
    available: false,
    reason: desktopOnly,
    mode: 'default',
    currentDir,
    defaultDir: currentDir,
    databasePath,
    attachmentsPath,
    databaseBytes: 0,
    attachmentFiles: typeof status?.attachments === 'number' ? status.attachments : 0,
  };
}

export function pickStorageDirectory(): Promise<StorageDirectoryPick | null> {
  return desktop('pick_storage_directory');
}

export function prepareResetStorageDirectory(): Promise<StorageDirectoryPick> {
  return desktop('prepare_reset_storage_directory');
}

export function applyStorageDirectory(
  token: string,
  mode: 'migrate' | 'switch',
  cleanupSource: boolean,
): Promise<StorageChangeSummary> {
  return desktop('apply_storage_directory', { token, mode, cleanupSource });
}

export function revealStorageDirectory(): Promise<void> {
  return desktop('reveal_storage_directory');
}
