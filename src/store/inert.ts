interface InertState {
  owners: number;
  previousInert: boolean;
}

interface TransitionState {
  owners: number;
  stopGuard: () => void;
}

const leases = new WeakMap<HTMLElement, InertState>();
const transitionLeases = new WeakMap<HTMLElement, TransitionState>();
const savedFocus = new WeakMap<HTMLElement, HTMLElement>();
const afterReleaseCallbacks = new WeakMap<HTMLElement, Array<() => void>>();

const TRANSITION_GUARD_EVENTS = [
  'beforeinput', 'keydown', 'keypress', 'paste', 'cut', 'drop',
  'pointerdown', 'mousedown', 'click', 'dblclick', 'auxclick', 'submit', 'contextmenu',
] as const;

const TRANSITION_INERT_SELECTOR = '.ax-toolbar, .ax-sidebar-host, .ax-sidebar-resizer, .ax-detail, .ax-inspector-host';

function shouldRegionStayInert(element: HTMLElement): boolean {
  if (element.hidden || element.getAttribute('aria-hidden') === 'true' || element.hasAttribute('data-closing')) return true;
  if (!element.classList.contains('ax-inspector-host') && !element.classList.contains('ax-toolbar')) {
    if (document.querySelector('.ax-inspector-drawer:not([data-closing])')) return true;
  }
  return false;
}

export function isWorkspaceInert(): boolean {
  if (typeof document === 'undefined' || !document.body) return false;
  return document.body.inert || document.body.dataset.workspaceBusy === 'true';
}

function rememberFocus(body: HTMLElement): HTMLElement | null {
  const active = document.activeElement instanceof HTMLElement && document.activeElement !== body
    ? document.activeElement : null;
  if (!savedFocus.has(body) && active) savedFocus.set(body, active);
  return active;
}

function flushAfterRelease(body: HTMLElement): void {
  if (leases.has(body) || transitionLeases.has(body) || body.inert) return;
  const preferredFocus = savedFocus.get(body) ?? null;
  savedFocus.delete(body);
  const callbacks = afterReleaseCallbacks.get(body)?.splice(0) ?? [];
  afterReleaseCallbacks.delete(body);
  for (const callback of callbacks) {
    try { callback(); } catch { /* Focus restoration failure must not break subsequent waiters. */ }
  }
  if (isWorkspaceInert()) return;
  const current = document.activeElement;
  if ((!current || current === body) && preferredFocus?.isConnected && !preferredFocus.closest('[hidden], [inert]')) {
    preferredFocus.focus({ preventScroll: true });
  }
}

/**
 * Run a focus-restoration callback immediately when the workspace body is
 * interactive, or right after the outermost workspace inert/transition lease releases.
 */
export function afterWorkspaceInert(callback: () => void): void {
  if (typeof document === 'undefined' || !document.body) return;
  const body = document.body;
  if (!leases.has(body) && !transitionLeases.has(body) && !body.inert) {
    callback();
    return;
  }
  const queue = afterReleaseCallbacks.get(body) ?? [];
  queue.push(callback);
  afterReleaseCallbacks.set(body, queue);
}

/**
 * Keep a workspace quiescent across overlapping readiness and close work.
 * The first owner remembers the DOM's prior state and active element; only the
 * last owner restores them so sidebar/keyboard navigation never drops to <body>.
 * This helper has no desktop/API dependency and is also safe in non-DOM consumers.
 */
export function acquireWorkspaceInert(): () => void {
  if (typeof document === 'undefined' || !document.body) return () => undefined;
  const body = document.body;
  rememberFocus(body);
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
      flushAfterRelease(body);
    }
  };
}

/**
 * Keep editor/sidebar mutations quiescent during write barriers while leaving
 * the main Activity Rail interactive so section switches queue cleanly instead
 * of being silently discarded. Windows without an Activity Rail fall back to
 * full-body inertness.
 */
export function acquireWorkspaceTransitionInert(): () => void {
  if (typeof document === 'undefined' || !document.body) return () => undefined;
  if (!document.querySelector('.ax-rail-host')) return acquireWorkspaceInert();
  const body = document.body;
  let state = transitionLeases.get(body);
  if (!state) {
    const active = rememberFocus(body);
    if (active instanceof HTMLIFrameElement) active.blur();
    const inerted: HTMLElement[] = [];
    for (const region of document.querySelectorAll<HTMLElement>(TRANSITION_INERT_SELECTOR)) {
      if (!region.inert) {
        region.inert = true;
        inerted.push(region);
      }
    }
    const guard = (event: Event) => {
      if (event.target instanceof Element && event.target.closest('.ax-rail-host, .ax-rail-menu')) return;
      event.preventDefault();
      event.stopImmediatePropagation();
    };
    for (const type of TRANSITION_GUARD_EVENTS) window.addEventListener(type, guard, true);
    body.dataset.workspaceBusy = 'true';
    state = {
      owners: 0,
      stopGuard: () => {
        for (const region of inerted) {
          if (region.isConnected && !shouldRegionStayInert(region)) region.inert = false;
        }
        for (const type of TRANSITION_GUARD_EVENTS) window.removeEventListener(type, guard, true);
        delete body.dataset.workspaceBusy;
      },
    };
    transitionLeases.set(body, state);
  }
  state.owners += 1;
  let released = false;
  return () => {
    if (released) return;
    released = true;
    state.owners -= 1;
    if (state.owners === 0) {
      transitionLeases.delete(body);
      state.stopGuard();
      flushAfterRelease(body);
    }
  };
}
