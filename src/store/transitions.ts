import { unlockNoteWithNativeAuth } from '../api/auth';
import { request } from '../api/request';
import type { Note } from '../types';
import { acquireWorkspaceInert } from './inert';

export type WorkspaceFlush = () => void | Promise<void>;

export interface WorkspaceFlushOptions {
  /** Lower phases flush first: body/editor defaults to 0; metadata/rename uses 100. */
  priority?: number;
}

interface FlushRegistration {
  flush: WorkspaceFlush;
  priority: number;
  order: number;
}

const flushHandlers = new Set<FlushRegistration>();
let nextRegistrationOrder = 0;
let transitionQueue: Promise<void> = Promise.resolve();

/**
 * Register a mounted editor or canvas's durable flush. The owner must also flush
 * on teardown; removing a handler does not assert its pending content was saved.
 * Equal priorities follow registration order. Nonfinite priorities become 0.
 */
export function registerWorkspaceFlush(
  flush: WorkspaceFlush,
  options: WorkspaceFlushOptions = {},
): () => void {
  const priority = options.priority ?? 0;
  const registration = {
    flush,
    priority: Number.isFinite(priority) ? priority : 0,
    order: nextRegistrationOrder++,
  };
  flushHandlers.add(registration);
  return () => { flushHandlers.delete(registration); };
}

/** A rejected flush stops later phases and the transition, and reaches the caller. */
export async function flushWorkspaceChanges(): Promise<void> {
  const registrations = [...flushHandlers].sort((left, right) =>
    left.priority - right.priority || left.order - right.order);
  for (const registration of registrations) {
    if (flushHandlers.has(registration)) await registration.flush();
  }
}

/**
 * Navigation, import, or window-close owners use this barrier before changing
 * editor ownership. Rejections never poison later attempts.
 * Neither a registered flush nor the action may enter another barrier.
 */
export function withWorkspaceWriteBarrier<T>(action: () => T | Promise<T>): Promise<T> {
  return enqueueTransition(async () => {
    await flushWorkspaceChanges();
    return action();
  });
}

function enqueueTransition<T>(action: () => Promise<T>): Promise<T> {
  const result = transitionQueue.then(async () => {
    // Acquire before any flush phase: body input must not create a new draft
    // while a later metadata flush or the durable operation is still awaiting.
    const releaseInert = acquireWorkspaceInert();
    try {
      return await action();
    } finally {
      releaseInert();
    }
  });
  transitionQueue = result.then(() => undefined, () => undefined);
  return result;
}

export type DraftRecoveryCredential =
  | { kind: 'password'; password: string }
  | { kind: 'native'; reason: string };

/**
 * A revoked, encrypted draft cannot flush until its original session is readable.
 * Only restore access here. No action callback, draft bytes or write are accepted.
 * The editor owns the live draft/selection check and decides when to retry CAS.
 */
export async function recoverLockedNoteSession(
  id: string, credential: DraftRecoveryCredential, canRecover: (id: string) => boolean,
): Promise<void> {
  const stale = () => new Error('The protected draft or its workspace changed. Reopen the note.');
  if (!id.trim() || !canRecover(id)) throw stale();
  let replaced = false;
  const invalidate = () => { replaced = true; };
  window.addEventListener('aexus:store-replaced', invalidate);
  try {
    await enqueueTransition(async () => {
      if (replaced || !canRecover(id)) throw stale();
      const note = credential.kind === 'password'
        ? await request<Note>('note.unlock', { id, password: credential.password })
        : await unlockNoteWithNativeAuth(id, credential.reason);
      if (replaced || note.id !== id || !note.isLocked || !note.isUnlocked || note.isDeleted || note.isRedacted) {
        throw stale();
      }
    });
  } finally {
    window.removeEventListener('aexus:store-replaced', invalidate);
  }
}
