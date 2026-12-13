import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { isTauri } from '@tauri-apps/api/core';
import type { UnlistenFn } from '@tauri-apps/api/event';
import { request } from '../../api';
import { completeQuickNoteOpen, listenQuickNoteOpens, pendingQuickNoteOpens } from '../../api/note-output';
import type { QuickNoteOpen } from '../../api/note-output';
import { useWorkspaceStore, withWorkspaceWriteBarrier } from '../../store';
import { message, record, text } from '../common/models';
import { isEnglishDocument } from '../common/useLanguage';
import { resolveSceneNoteId } from '../common/sceneNoteId';

interface OwnerCommit { id: string; generation: number; resolve: () => void; reject: (error: Error) => void }
export interface QuickNoteTransition {
  assertCurrent: () => void;
  /** Already inside this window's write barrier; never enter another barrier here. */
  adopt: (id: string, stillRequested?: () => Promise<boolean>) => Promise<boolean>;
}

function closedError(): Error {
  return new Error(isEnglishDocument() ? 'The Quick Note window is no longer available.' : '快速笔记窗口已不可用。');
}

/** Owns only this scene. Native open events are wake-ups; the native queue owns order and identity. */
export function useQuickNoteOpening(initialId: string, onError: (error: string) => void) {
  const [noteId, setNoteId] = useState(initialId);
  const [switching, setSwitching] = useState(false);
  const container = useRef<HTMLDivElement>(null), currentId = useRef(initialId);
  const report = useRef(onError); report.current = onError;
  const generation = useRef(0), mounted = useRef(false), freezing = useRef(0);
  const previousInert = useRef(false), frozenElement = useRef<HTMLDivElement | null>(null);
  const previousFocus = useRef<Element | null>(null);
  const commits = useRef<OwnerCommit[]>([]);

  useLayoutEffect(() => {
    currentId.current = noteId;
    for (const pending of [...commits.current]) {
      if (pending.id !== noteId || pending.generation !== generation.current) continue;
      commits.current = commits.current.filter(item => item !== pending);
      pending.resolve();
    }
  }, [noteId]);
  useEffect(() => {
    const location = new URL(window.location.href);
    location.searchParams.set('quickNote', noteId.toLowerCase());
    window.history.replaceState(window.history.state, '', location);
  }, [noteId]);
  useEffect(() => {
    mounted.current = true; generation.current += 1;
    return () => {
      mounted.current = false; generation.current += 1;
      for (const pending of commits.current.splice(0)) pending.reject(closedError());
      if (frozenElement.current) frozenElement.current.inert = previousInert.current;
      frozenElement.current = null; freezing.current = 0;
    };
  }, []);

  const transition = useCallback(async <T,>(action: (scope: QuickNoteTransition) => T | Promise<T>): Promise<T> => {
    const token = generation.current;
    const assertCurrent = () => { if (!mounted.current || token !== generation.current) throw closedError(); };
    assertCurrent();
    if (useWorkspaceStore.getState().isComposing) throw new Error(isEnglishDocument()
      ? 'Finish the current text composition before switching Quick Notes.' : '请完成当前输入法组合，再切换快速笔记。');
    if (document.querySelector('[role="dialog"][aria-modal="true"]')) throw new Error(isEnglishDocument()
      ? 'Close the current dialog before switching Quick Notes.' : '请先关闭当前对话框，再切换快速笔记。');
    if (freezing.current === 0) {
      frozenElement.current = container.current;
      previousInert.current = container.current?.inert ?? false;
      previousFocus.current = document.activeElement;
      if (frozenElement.current) frozenElement.current.inert = true;
    }
    freezing.current += 1; setSwitching(true);
    try {
      return await withWorkspaceWriteBarrier(async () => {
        assertCurrent();
        const adopt = async (id: string, stillRequested?: () => Promise<boolean>): Promise<boolean> => {
          assertCurrent();
          const storedId = await resolveSceneNoteId(id);
          assertCurrent();
          const note = record(await request('note.get', { id: storedId })), resolvedId = text(note.id);
          assertCurrent();
          if (resolvedId !== storedId || note.isQuickNote !== true
            || note.isDeleted === true || note.isLocked === true || note.isRedacted === true || note.isLockedRedacted === true) {
            throw new Error(isEnglishDocument()
              ? 'This note is locked, deleted, or no longer a Quick Note.'
              : '这篇笔记已锁定、已删除或不再是快速笔记。');
          }
          if (stillRequested && !await stillRequested()) return false;
          assertCurrent();
          if (currentId.current === resolvedId) return true;
          await new Promise<void>((resolve, reject) => {
            commits.current.push({ id: resolvedId, generation: token, resolve, reject });
            setNoteId(resolvedId);
          });
          assertCurrent();
          return true;
        };
        return action({ adopt, assertCurrent });
      });
    } finally {
      // A StrictMode cleanup invalidates old work; it must not thaw a new generation.
      if (mounted.current && token === generation.current) {
        freezing.current = Math.max(0, freezing.current - 1);
        if (freezing.current === 0) {
          if (frozenElement.current) frozenElement.current.inert = previousInert.current;
          if (!previousInert.current && !document.body.inert && previousFocus.current instanceof HTMLElement && previousFocus.current.isConnected) {
            previousFocus.current.focus({ preventScroll: true });
          }
          previousFocus.current = null; frozenElement.current = null; setSwitching(false);
        }
      }
    }
  }, []);

  useEffect(() => {
    if (!isTauri()) return;
    let live = true, running = false, wakeAgain = false;
    let release: UnlistenFn | undefined, active: QuickNoteOpen | null = null;
    const drain = async (): Promise<void> => {
      wakeAgain = true;
      if (running || !live) return;
      running = true;
      try {
        while (live) {
          wakeAgain = false;
          const queued = await pendingQuickNoteOpens();
          if (!live) return;
          const next = queued[0];
          if (!next) { if (wakeAgain) continue; break; }
          active = next;
          let acknowledged = false, stale = false;
          try {
            await transition(async ({ adopt, assertCurrent }) => {
              // Re-read after the old owner flushes: its caller may have cancelled meanwhile.
              const current = await pendingQuickNoteOpens();
              assertCurrent();
              if (current[0]?.requestId !== next.requestId) { stale = true; return; }
              const switched = await adopt(next.id, async () => {
                const latest = await pendingQuickNoteOpens();
                return live && latest[0]?.requestId === next.requestId;
              });
              if (!switched) { stale = true; return; }
              await completeQuickNoteOpen(next.requestId);
              acknowledged = true;
            });
          } catch (failure: unknown) {
            if (!live) return;
            report.current(message(failure));
            try { await completeQuickNoteOpen(next.requestId, message(failure)); acknowledged = true; }
            catch (ackFailure: unknown) {
              // Cancellation removes its queue entry. Transport failure leaves it for a later wake-up.
              const latest = await pendingQuickNoteOpens();
              stale = !latest.some(item => item.requestId === next.requestId);
              if (!stale) report.current(message(ackFailure));
            }
          } finally { active = null; }
          if (!acknowledged && !stale) break;
        }
      } catch (failure: unknown) { if (live) report.current(message(failure)); }
      finally { running = false; if (live && wakeAgain) void drain(); }
    };
    const wake = () => { void drain(); };
    void listenQuickNoteOpens(wake).then(unlisten => {
      if (!live) { unlisten(); return; }
      release = unlisten;
      window.addEventListener('focus', wake);
      // Listener first, authoritative pending queue second: no bootstrap event can be lost.
      void drain();
    }).catch((failure: unknown) => { if (live) report.current(message(failure)); });
    return () => {
      live = false; release?.(); window.removeEventListener('focus', wake);
      if (active) void completeQuickNoteOpen(active.requestId, closedError().message).catch(() => undefined);
    };
  }, [transition]);

  return { noteId, switching, container, transition };
}
