import { invoke } from '@tauri-apps/api/core';
import { isEnglishDocument } from '../components/common/useLanguage';
import { acquireWorkspaceInert, isWorkspaceInert, useWorkspaceStore, withWorkspaceWriteBarrier } from '../store';

export interface NativeCloseRequest {
  requestId: string;
  quit: boolean;
  action: 'close' | 'quit' | 'lock' | 'replace' | 'snapshot';
}

interface ActiveRequest {
  request: NativeCloseRequest;
  cancelled: boolean;
  restored: boolean;
  releaseInert: () => void;
  previousFocus: Element | null;
}

/** One WebView vote stays quiescent until the native all-window coordinator resolves it. */
export function createNativeCloseCoordinator(
  menuTasks: Set<Promise<void>>,
  reportError: (error: unknown) => void,
) {
  const queued: NativeCloseRequest[] = [];
  let active: ActiveRequest | undefined;
  let processing = false;
  let disposed = false;
  const idleWaiters = new Set<() => void>();

  const notifyIdle = () => {
    if (!disposed && (processing || active || queued.length > 0)) return;
    for (const resolve of idleWaiters) resolve();
    idleWaiters.clear();
  };

  const restore = (entry: ActiveRequest, focus: boolean) => {
    if (entry.restored) return;
    entry.restored = true;
    entry.releaseInert();
    if (focus && !isWorkspaceInert() && (!document.activeElement || document.activeElement === document.body)
      && entry.previousFocus instanceof HTMLElement && entry.previousFocus.isConnected
      && !entry.previousFocus.closest('[hidden], [inert]')) {
      entry.previousFocus.focus({ preventScroll: true });
    }
  };

  const drain = async () => {
    if (processing || disposed) return;
    processing = true;
    try {
      while (!disposed && queued.length > 0) {
        const request = queued.shift();
        if (!request) break;
        const wasComposing = useWorkspaceStore.getState().isComposing;
        const entry: ActiveRequest = {
          request, cancelled: false, restored: false,
          // Reject a vote during IME without blurring the element holding marked text.
          previousFocus: wasComposing ? null : document.activeElement,
          releaseInert: wasComposing ? () => undefined : acquireWorkspaceInert(),
        };
        active = entry;
        let approved = false;
        try {
          if (wasComposing) {
            throw new Error(isEnglishDocument() ? 'Finish the current text composition before continuing.' : '输入法正在组合文字，请完成输入后重试。');
          }
          await Promise.allSettled([...menuTasks]);
          if (!entry.cancelled && !disposed) {
            await withWorkspaceWriteBarrier(async () => {
              if (entry.cancelled || disposed) return;
              await invoke('complete_close', { quit: request.quit, requestId: request.requestId });
              approved = true;
            });
          }
        } catch (error) {
          if (!entry.cancelled && !disposed) {
            // Preserve the actual local save error even if cancellation echoes back meanwhile.
            await invoke('cancel_close', { requestId: request.requestId }).catch(reportError);
            reportError(error);
          }
        } finally {
          const shouldFocus = queued.length === 0
            && (!approved || (request.action !== 'close' && request.action !== 'quit'));
          restore(entry, shouldFocus && !disposed);
          if (active === entry) active = undefined;
        }
      }
    } finally {
      processing = false;
      notifyIdle();
    }
  };

  return {
    get pending(): boolean { return active !== undefined || queued.length > 0; },
    waitUntilIdle(): Promise<void> {
      if (disposed || (!processing && !active && queued.length === 0)) return Promise.resolve();
      return new Promise<void>((resolve) => idleWaiters.add(resolve));
    },
    request(request: NativeCloseRequest): void {
      if (disposed) return;
      const existing = active?.request.requestId === request.requestId
        ? active.request : queued.find((entry) => entry.requestId === request.requestId);
      if (existing) {
        // Native may upgrade a collecting lock into quit without changing its ID.
        Object.assign(existing, request);
        return;
      }
      queued.push(request);
      void drain();
    },
    cancel(request: NativeCloseRequest): void {
      if (active?.request.requestId === request.requestId) active.cancelled = true;
      for (let index = queued.length - 1; index >= 0; index -= 1) {
        if (queued[index].requestId === request.requestId) queued.splice(index, 1);
      }
    },
    dispose(): void {
      disposed = true;
      queued.length = 0;
      if (active) {
        active.cancelled = true;
        restore(active, false);
      }
      notifyIdle();
    },
  };
}
