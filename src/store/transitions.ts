import { unlockNoteWithNativeAuth } from '../api/auth';
import { request } from '../api/request';
import { isEnglishDocument } from '../components/common/useLanguage';
import type { Note } from '../types';
import { acquireWorkspaceTransitionInert } from './inert';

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
let activeTransitions = 0;

function isPromiseLike<T>(value: unknown): value is PromiseLike<T> {
  return value !== null && (typeof value === 'object' || typeof value === 'function')
    && typeof (value as PromiseLike<T>).then === 'function';
}

function sortedRegistrations(): FlushRegistration[] {
  return [...flushHandlers].sort((left, right) =>
    left.priority - right.priority || left.order - right.order);
}

function runFlushPhases(registrations: FlushRegistration[], startIndex = 0): void | Promise<void> {
  for (let index = startIndex; index < registrations.length; index += 1) {
    const registration = registrations[index];
    if (!flushHandlers.has(registration)) continue;
    const outcome = registration.flush();
    if (isPromiseLike(outcome)) {
      return (async () => {
        await outcome;
        const rest = runFlushPhases(registrations, index + 1);
        if (isPromiseLike(rest)) await rest;
      })();
    }
  }
}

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
  const outcome = runFlushPhases(sortedRegistrations());
  if (isPromiseLike(outcome)) await outcome;
}

/**
 * Navigation, import, or window-close owners use this barrier before changing
 * editor ownership. Rejections never poison later attempts.
 * Neither a registered flush nor the action may enter another barrier.
 */
export function withWorkspaceWriteBarrier<T>(action: () => T | Promise<T>): Promise<T> {
  if (activeTransitions === 0) {
    activeTransitions += 1;
    let flushed: void | Promise<void>;
    try {
      flushed = runFlushPhases(sortedRegistrations());
    } catch (error) {
      activeTransitions = Math.max(0, activeTransitions - 1);
      return Promise.reject(error);
    }
    if (!isPromiseLike(flushed)) {
      let outcome: T | Promise<T>;
      try {
        outcome = action();
      } catch (error) {
        activeTransitions = Math.max(0, activeTransitions - 1);
        return Promise.reject(error);
      }
      if (!isPromiseLike(outcome)) {
        activeTransitions = Math.max(0, activeTransitions - 1);
        return Promise.resolve(outcome);
      }
      const releaseInert = acquireWorkspaceTransitionInert();
      const result = Promise.resolve(outcome).finally(() => {
        activeTransitions = Math.max(0, activeTransitions - 1);
        releaseInert();
      });
      transitionQueue = result.then(() => undefined, () => undefined);
      return result;
    }
    const releaseInert = acquireWorkspaceTransitionInert();
    const result = (async () => {
      try {
        await flushed;
        return await action();
      } finally {
        activeTransitions = Math.max(0, activeTransitions - 1);
        releaseInert();
      }
    })();
    transitionQueue = result.then(() => undefined, () => undefined);
    return result;
  }
  return enqueueTransition(async () => {
    await flushWorkspaceChanges();
    return action();
  });
}

function enqueueTransition<T>(action: () => Promise<T>): Promise<T> {
  activeTransitions += 1;
  const result = transitionQueue.then(async () => {
    // Acquire before any flush phase: body input must not create a new draft
    // while a later metadata flush or the durable operation is still awaiting.
    const releaseInert = acquireWorkspaceTransitionInert();
    try {
      return await action();
    } finally {
      activeTransitions = Math.max(0, activeTransitions - 1);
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
  const stale = () => new Error(isEnglishDocument()
    ? 'The protected draft or its workspace changed. Reopen the note.'
    : '受保护的草稿或工作区已变更，请重新打开此笔记。');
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
