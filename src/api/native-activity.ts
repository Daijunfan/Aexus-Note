import { invoke } from '@tauri-apps/api/core';

/** Report trusted input across every editor window without keeping idle sessions alive. */
export function installNativeActivity(reportError: (error: unknown) => void): () => void {
  const minimumInterval = 1_000;
  let lastSent = 0;
  let timer: ReturnType<typeof setTimeout> | undefined;
  let disposed = false;
  const send = () => {
    timer = undefined;
    if (disposed) return;
    lastSent = performance.now();
    void invoke('record_user_activity').catch(reportError);
  };
  const record = () => {
    const remaining = minimumInterval - (performance.now() - lastSent);
    if (remaining <= 0) {
      if (timer !== undefined) clearTimeout(timer);
      send();
    } else if (timer === undefined) {
      timer = setTimeout(send, remaining);
    }
  };
  const trusted = (event: Event) => { if (event.isTrusted) record(); };
  const types = ['pointerdown', 'keydown', 'input', 'wheel', 'compositionstart', 'compositionend'] as const;
  for (const type of types) document.addEventListener(type, trusted, { capture: true, passive: true });
  // The Draw.io adapter emits this only after validating the iframe source and trusted input.
  window.addEventListener('aexus:user-activity', record);
  return () => {
    disposed = true;
    if (timer !== undefined) clearTimeout(timer);
    for (const type of types) document.removeEventListener(type, trusted, true);
    window.removeEventListener('aexus:user-activity', record);
  };
}
