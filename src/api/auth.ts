import { invoke, isTauri } from '@tauri-apps/api/core';
import type { Note } from '../types';

export interface NativeAuthStatus {
  supported: boolean;
  available: boolean;
  enabled: boolean;
  method: 'touchId' | 'windowsHello' | 'unavailable';
  availability: 'available' | 'notConfigured' | 'notPresent' | 'lockedOut' | 'disabledByPolicy' | 'busy' | 'unavailable';
  credentialStore: 'macOSKeychain' | 'windowsCredentialManager' | 'unavailable';
}

function requireDesktop(): void {
  if (!isTauri()) throw new Error('Native authentication requires the Aexus-Note desktop application.');
}

let pendingStatus: Promise<NativeAuthStatus> | undefined;

/** Checks actual platform capability and enrollment without requesting authentication. */
export async function getNativeAuthStatus(): Promise<NativeAuthStatus> {
  if (!isTauri()) {
    return {
      supported: false, available: false, enabled: false, method: 'unavailable',
      availability: 'unavailable', credentialStore: 'unavailable',
    };
  }
  // Mounted controls share one read-only OS probe; results are never cached after it settles.
  const pending = pendingStatus ?? invoke<NativeAuthStatus>('native_auth_status');
  pendingStatus = pending;
  try {
    return await pending;
  } finally {
    if (pendingStatus === pending) pendingStatus = undefined;
  }
}

/** Verifies the password in core, stores it through the OS, then enables the preference. */
export async function enableNativeAuth(password: string): Promise<NativeAuthStatus> {
  requireDesktop();
  return invoke<NativeAuthStatus>('enable_native_auth', { password });
}

export interface DisableNativeAuthResult {
  enabled: false;
  credentialRemoved: boolean;
}

export async function disableNativeAuth(): Promise<DisableNativeAuthResult> {
  requireDesktop();
  return invoke<DisableNativeAuthResult>('disable_native_auth');
}

/** Called only from an explicit user action; the credential never enters JavaScript. */
export async function unlockNoteWithNativeAuth<T = Note>(id: string, reason: string): Promise<T> {
  requireDesktop();
  return invoke<T>('unlock_note_native', { id, reason });
}
