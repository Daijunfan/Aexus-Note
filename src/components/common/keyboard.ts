import { isMac } from "./models";

export interface KeyboardLikeEvent {
  key?: string;
  keyCode?: number;
  which?: number;
  isComposing?: boolean;
  shiftKey?: boolean;
  metaKey?: boolean;
  ctrlKey?: boolean;
  altKey?: boolean;
  nativeEvent?: {
    isComposing?: boolean;
    keyCode?: number;
    which?: number;
  };
}

/**
 * Shared IME composition guard across all editors, blocks, modals, and inputs.
 * WebKit / WKWebView may report `isComposing = false` while `keyCode === 229`
 * on the Enter key that confirms an IME candidate.
 */
export function isImeEvent(event: KeyboardLikeEvent): boolean {
  return (
    event.isComposing === true
    || event.nativeEvent?.isComposing === true
    || event.keyCode === 229
    || event.which === 229
    || event.nativeEvent?.keyCode === 229
    || event.nativeEvent?.which === 229
  );
}

/**
 * Shared multiline soft-break contract:
 * Shift+Enter, Cmd+Enter, Ctrl+Enter, and Option/Alt+Enter ALL insert a line break
 * inside table cells and multiline block inputs rather than jumping rows or splitting.
 */
export function isNewlineShortcut(event: KeyboardLikeEvent): boolean {
  return (
    !isImeEvent(event)
    && event.key === "Enter"
    && Boolean(event.shiftKey || event.metaKey || event.ctrlKey || event.altKey)
  );
}

/**
 * Plain unmodified Enter (non-IME): moves to next row in tables, commits inline inputs,
 * or splits blocks where applicable.
 */
export function isPlainEnter(event: KeyboardLikeEvent): boolean {
  return (
    !isImeEvent(event)
    && event.key === "Enter"
    && !event.shiftKey
    && !event.metaKey
    && !event.ctrlKey
    && !event.altKey
  );
}

/** Platform primary modifier (Cmd on macOS, Ctrl elsewhere) without the other pressed. */
export function isModKey(event: KeyboardLikeEvent, mac = isMac()): boolean {
  return mac ? Boolean(event.metaKey && !event.ctrlKey) : Boolean(event.ctrlKey && !event.metaKey);
}

const MODAL_FOCUSABLE_SELECTOR =
  'button:not(:disabled), input:not(:disabled), textarea:not(:disabled), select:not(:disabled), a[href], [tabindex="0"]';

const OPEN_TRANSIENT_OVERLAY_SELECTOR =
  '[role="menu"], .ax-settings-picker-menu, .ax-slash-rows, .ax-dropdown, .ax-dropdown-menu, .ax-sidebar-menu, .ax-color-picker-popover, .ax-date-popover, .ax-time-popover';

export function queryModalFocusables(container: HTMLElement | null): HTMLElement[] {
  if (!container) return [];
  return Array.from(container.querySelectorAll<HTMLElement>(MODAL_FOCUSABLE_SELECTOR)).filter(
    element => element.getClientRects().length > 0 && !element.closest("[inert]"),
  );
}

function hasOpenTransientOverlay(modalNode: HTMLElement): boolean {
  const overlays = document.querySelectorAll<HTMLElement>(OPEN_TRANSIENT_OVERLAY_SELECTOR);
  for (const el of overlays) {
    if (el === modalNode || el.contains(modalNode) || modalNode.contains(el)) continue;
    if (el.closest("[hidden], [inert]") || el.getClientRects().length === 0) continue;
    return true;
  }
  return false;
}

export interface ModalKeyTrapOptions {
  container: () => HTMLElement | null;
  onEscape: () => void;
  canEscape?: () => boolean;
  /** Optional predicate to skip handling when a nested menu/popover owns the keyboard. */
  isSuspended?: () => boolean;
}

const activeModalStack: ModalKeyTrapOptions[] = [];

/**
 * Hardened window-capture Escape + Tab focus trap shared across ALL dialogs:
 * - LIFO stack so only the topmost open modal intercepts Escape / Tab.
 * - Yields Escape to open portaled menus/dropdowns/popovers (e.g. GlobalSearch scope menu).
 * - Always programmatically steps focusables on Tab / Shift+Tab so macOS WebKit
 *   (which skips <button> in native Tab order) never escapes to <body> or background <iframe>.
 * - Never calls preventDefault() on IME composition events at capture phase.
 */
export function installModalKeyTrap(options: ModalKeyTrapOptions): () => void {
  activeModalStack.push(options);
  const onKeyDown = (event: KeyboardEvent) => {
    if (activeModalStack[activeModalStack.length - 1] !== options) return;
    if (event.defaultPrevented || isImeEvent(event)) return;
    const node = options.container();
    if (!node || options.isSuspended?.()) return;

    if (event.key === "Escape") {
      if (hasOpenTransientOverlay(node)) return;
      event.preventDefault();
      event.stopPropagation();
      if (options.canEscape ? options.canEscape() : true) options.onEscape();
      return;
    }

    if (event.key !== "Tab") return;
    if (hasOpenTransientOverlay(node)) return;

    event.preventDefault();
    event.stopPropagation();
    const focusables = queryModalFocusables(node);
    const first = focusables[0];
    const last = focusables[focusables.length - 1];
    if (!first || !last) {
      node.focus();
      return;
    }
    const active = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    const idx = active ? focusables.indexOf(active) : -1;
    if (idx < 0) {
      (event.shiftKey ? last : first).focus();
      return;
    }
    const step = event.shiftKey ? -1 : 1;
    focusables[(idx + step + focusables.length) % focusables.length].focus();
  };
  window.addEventListener("keydown", onKeyDown, true);
  return () => {
    window.removeEventListener("keydown", onKeyDown, true);
    const index = activeModalStack.lastIndexOf(options);
    if (index >= 0) activeModalStack.splice(index, 1);
  };
}
