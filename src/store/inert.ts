interface InertState {
  owners: number;
  previousInert: boolean;
}

const leases = new WeakMap<HTMLElement, InertState>();

/**
 * Keep a workspace quiescent across overlapping readiness, flush, and close work.
 * The first owner remembers the DOM's prior state; only the last owner restores it.
 * This helper has no desktop/API dependency and is also safe in non-DOM consumers.
 */
export function acquireWorkspaceInert(): () => void {
  if (typeof document === 'undefined' || !document.body) return () => undefined;
  const body = document.body;
  const state = leases.get(body) ?? { owners: 0, previousInert: body.inert };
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
    }
  };
}
