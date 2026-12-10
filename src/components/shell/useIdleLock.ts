import { useEffect, useRef } from 'react';
import { isTauri } from '@tauri-apps/api/core';
import { request } from '../../api';
import { useWorkspaceStore, withWorkspaceWriteBarrier } from '../../store';

export function useIdleLock(minutes: number, onError: (message: string) => void) {
  const report = useRef(onError); report.current = onError;
  useEffect(() => {
    // The native host shares trusted activity and flushes every editor before expiry.
    if (isTauri() || !Number.isFinite(minutes) || minutes <= 0) return;
    let lastActivity = Date.now(), lastClosedActivity = 0, busy = false;
    const activity = () => { lastActivity = Date.now(); };
    const events = ['pointerdown', 'keydown', 'input', 'wheel'] as const;
    for (const event of events) document.addEventListener(event, activity, { capture: true, passive: true });
    window.addEventListener('aexus:user-activity', activity);
    const timer = setInterval(() => {
      if (busy || lastClosedActivity === lastActivity || useWorkspaceStore.getState().isComposing || Date.now() - lastActivity < minutes * 60_000) return;
      busy = true;
      const checkpoint = lastActivity;
      void withWorkspaceWriteBarrier(async () => {
        if (lastActivity !== checkpoint || useWorkspaceStore.getState().isComposing) return;
        await request('note.close');
        lastClosedActivity = checkpoint;
        useWorkspaceStore.getState().refresh();
      }).catch((failure: unknown) => report.current(String(failure))).finally(() => { busy = false; });
    }, 20_000);
    return () => {
      clearInterval(timer);
      for (const event of events) document.removeEventListener(event, activity, true);
      window.removeEventListener('aexus:user-activity', activity);
    };
  }, [minutes]);
}
