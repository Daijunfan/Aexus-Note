interface InertState {
  owners: number;
  previousInert: boolean;
  previousFocus: HTMLElement | null;
  afterRelease: Array<() => void>;
}

const leases = new WeakMap<HTMLElement, InertState>();

/**
 * Run a focus-restoration callback immediately when the workspace body is
 * interactive, or right after the outermost workspace inert lease releases.
 */
export function afterWorkspaceInert(callback: () => void): void {
  if (typeof document === 'undefined' || !document.body) return;
  const state = leases.get(document.body);
  if (!state && !document.body.inert) {
    callback();
    return;
  }
  if (state) {
    state.afterRelease.push(callback);
  }
}

/**
 * Keep a workspace quiescent across overlapping readiness, flush, and close work.
 * The first owner remembers the DOM's prior state and active element; only the
 * last owner restores them so sidebar/keyboard navigation never drops to <body>.
 * This helper has no desktop/API dependency and is also safe in non-DOM consumers.
 */
export function acquireWorkspaceInert(): () => void {
  if (typeof document === 'undefined' || !document.body) return () => undefined;
  const body = document.body;
  const active = document.activeElement instanceof HTMLElement && document.activeElement !== body
    ? document.activeElement : null;
  const state = leases.get(body) ?? { owners: 0, previousInert: body.inert, previousFocus: active, afterRelease: [] };
  if (!state.previousFocus && active) state.previousFocus = active;
  leases.set(body, state);
  state.owners += 1;
  body.inert = true;
  let released = false;
  return () => {
    if (released) return;
    released = true;
    state.owners -= 1;
    if (state.owners === 0) {
      leases.delete(body);
      body.inert = state.previousInert;
      if (!body.inert) {
        const callbacks = state.afterRelease.splice(0);
        for (const callback of callbacks) callback();
        const current = document.activeElement;
        if ((!current || current === body) && state.previousFocus?.isConnected && !state.previousFocus.closest('[hidden], [inert]')) {
          state.previousFocus.focus({ preventScroll: true });
        }
      }
    }
  };
}
