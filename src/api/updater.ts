import { invoke, isTauri } from '@tauri-apps/api/core';
import { listen } from '@tauri-apps/api/event';
import type { UnlistenFn } from '@tauri-apps/api/event';

export interface AppUpdateInfo {
  currentVersion: string;
  latestVersion: string;
  hasUpdate: boolean;
  platform: string;
  supported: boolean;
  assetName: string | null;
  downloadUrl: string | null;
  sha256: string | null;
  sizeBytes: number | null;
  releaseUrl: string;
  publishedAt: string | null;
  notes: string | null;
  canInstallInPlace: boolean;
  installTarget: string | null;
  installBlockReason: string | null;
}

export type AppUpdateStage =
  | 'checking'
  | 'up_to_date'
  | 'downloading'
  | 'verifying'
  | 'preparing'
  | 'backing_up'
  | 'installing'
  | 'restarting'
  | 'cancelled'
  | 'error';

export interface AppUpdateProgress {
  stage: AppUpdateStage;
  downloadedBytes: number;
  totalBytes: number | null;
  percent: number | null;
  message: string | null;
}

export interface AppUpdateInstallResult {
  status: string;
  version: string;
  backupPath: string | null;
  targetPath: string | null;
}

const CACHE_TTL_MS = 5 * 60 * 1000;
let cachedCheck: { info: AppUpdateInfo; checkedAt: number } | null = null;

export function getCachedAppUpdateInfo(): AppUpdateInfo | null {
  if (!cachedCheck) return null;
  if (Date.now() - cachedCheck.checkedAt > CACHE_TTL_MS) return null;
  return cachedCheck.info;
}

export async function checkForAppUpdate(options?: { force?: boolean }): Promise<AppUpdateInfo> {
  if (!options?.force) {
    const cached = getCachedAppUpdateInfo();
    if (cached) return cached;
  }
  if (!isTauri()) {
    throw new Error('In-app updates are only available in the desktop app.');
  }
  const info = await invoke<AppUpdateInfo>('updater_check');
  cachedCheck = { info, checkedAt: Date.now() };
  return info;
}

export async function installAppUpdate(force = false): Promise<AppUpdateInstallResult> {
  if (!isTauri()) {
    throw new Error('In-app updates are only available in the desktop app.');
  }
  return invoke<AppUpdateInstallResult>('updater_install', { force });
}

export async function cancelAppUpdate(): Promise<void> {
  if (!isTauri()) return;
  await invoke('updater_cancel');
}

export async function openUpdateReleasePage(url?: string | null): Promise<void> {
  const target = url || 'https://github.com/Daijunfan/Aexus-Note/releases/latest';
  if (isTauri()) {
    await invoke('updater_open_release_page', { url: target });
    return;
  }
  window.open(target, '_blank', 'noopener,noreferrer');
}

export async function listenAppUpdateProgress(
  handler: (progress: AppUpdateProgress) => void,
): Promise<UnlistenFn> {
  if (!isTauri()) return () => undefined;
  return listen<AppUpdateProgress>('aexus://update-progress', ({ payload }) => handler(payload));
}
