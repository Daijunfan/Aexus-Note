import { invoke, isTauri } from '@tauri-apps/api/core';
import { WorkspaceRequestError, toWorkspaceRequestError } from './errors';
import { isStoreReplacement, notifyStoreReplaced } from './store-events';
import { notifyBrowserVisibility } from './visibility-events';

export type RequestPayload = Record<string, unknown>;
export type RequestTransport = <T = unknown>(
  operation: string,
  payload: RequestPayload,
) => Promise<T>;

let configuredTransport: RequestTransport | null = null;

/** Allows the Manager's browser harness to connect to the same persistent Rust session. */
export function configureRequestTransport(transport: RequestTransport): () => void {
  const previous = configuredTransport;
  configuredTransport = transport;
  return () => {
    if (configuredTransport === transport) configuredTransport = previous;
  };
}

async function browserRequest<T>(operation: string, payload: RequestPayload): Promise<T> {
  const response = await fetch('/__aexus_rpc', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ operation, payload }),
    credentials: 'same-origin',
    cache: 'no-store',
  });
  const contentType = response.headers.get('content-type') ?? '';
  if (!contentType.includes('application/json')) {
    throw new WorkspaceRequestError(
      operation,
      'The local Rust workspace bridge is unavailable. Open Aexus-Note or start the configured development bridge.',
      'BRIDGE_UNAVAILABLE',
    );
  }
  const envelope: unknown = await response.json();
  if (!envelope || typeof envelope !== 'object' || !('ok' in envelope)) {
    throw new WorkspaceRequestError(operation, 'The workspace bridge returned an invalid response.', 'INVALID_RESPONSE');
  }
  const result = envelope as { ok: boolean; data?: T; error?: unknown; revokedNoteIds?: unknown };
  if (!response.ok || result.ok !== true) {
    // Session revalidation may have already removed stale credentials even on failure.
    notifyBrowserVisibility('session.refresh', undefined, result.revokedNoteIds);
    throw toWorkspaceRequestError(operation, result.error, 'REQUEST_FAILED');
  }
  notifyBrowserVisibility(operation, payload.id === undefined ? payload.noteId : payload.id, result.revokedNoteIds, purgedNoteIds(result.data));
  return result.data as T;
}

function purgedNoteIds(value: unknown): unknown {
  return value && typeof value === 'object' && 'purgedNoteIds' in value
    ? (value as { purgedNoteIds?: unknown }).purgedNoteIds
    : undefined;
}

/** The single persistence boundary. Errors propagate; writes are never silently retried. */
export async function request<T = unknown>(
  operation: string,
  payload: RequestPayload = {},
): Promise<T> {
  if (!operation.trim()) throw new WorkspaceRequestError(operation, 'A workspace operation is required.');
  try {
    // Native replacement events reach every editor window through the Rust host.
    if (!configuredTransport && isTauri()) return await invoke<T>('request', { operation, payload });
    let result: T;
    if (configuredTransport) {
      result = await configuredTransport<T>(operation, payload);
      notifyBrowserVisibility(operation, payload.id === undefined ? payload.noteId : payload.id, undefined, purgedNoteIds(result));
    } else {
      result = await browserRequest<T>(operation, payload);
    }
    if (isStoreReplacement(operation)) notifyStoreReplaced(operation);
    return result;
  } catch (error) {
    throw toWorkspaceRequestError(operation, error);
  }
}

export const api = { request };
