import { useEffect, useLayoutEffect, useState } from 'react';
import type { AnimationEvent } from 'react';

/** Keep an exiting panel mounted until its own animation ends. */
export function usePanelPresence(open: boolean, enabled = true) {
  const [retained, setRetained] = useState(false);
  useLayoutEffect(() => {
    if (!enabled || open) setRetained(open && enabled);
  }, [enabled, open]);
  useEffect(() => {
    if (open || !retained || !enabled) return;
    // Hidden WebKit can suspend CSS animation events while timers still run.
    const duration = getComputedStyle(document.documentElement).getPropertyValue('--duration-panel').trim();
    const milliseconds = (parseFloat(duration) || 0) * (duration.endsWith('ms') ? 1 : 1000);
    const timeout = window.setTimeout(() => setRetained(false), milliseconds ? milliseconds + 80 : 0);
    return () => window.clearTimeout(timeout);
  }, [enabled, open, retained]);
  const finishExit = (event: AnimationEvent) => {
    if (!open && event.target === event.currentTarget) setRetained(false);
  };
  return { present: enabled && (open || retained), closing: !open, finishExit };
}
