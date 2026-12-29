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

/**
 * Unified non-repeating delete shortcut for library trees and gallery views:
 * - Rejects key-repeat (holding the key must never chain-delete multiple documents).
 * - Rejects extra Shift/Alt modifiers (Cmd+Shift+Backspace must not trigger delete).
 * - Accepts Cmd+Backspace / Cmd+Delete (macOS), Ctrl+Backspace / Ctrl+Delete (Win/Linux),
 *   and plain unmodified Delete on both platforms.
 */
export function isDeleteShortcut(event: KeyboardLikeEvent & { repeat?: boolean }, mac = isMac()): boolean {
  if (isImeEvent(event) || event.repeat) return false;
  if (event.shiftKey || event.altKey) return false;
  if (event.key === "Delete" && !event.metaKey && !event.ctrlKey) return true;
  if (isModKey(event, mac) && (event.key === "Backspace" || event.key === "Delete")) return true;
  return false;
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
  /** Enable ArrowLeft/ArrowRight navigation across dialog footer buttons and Enter fallback. */
  enableButtonArrows?: boolean;
}

const activeModalStack: ModalKeyTrapOptions[] = [];

function queryFooterButtons(node: HTMLElement): HTMLButtonElement[] {
  const buttons = Array.from(
    node.querySelectorAll<HTMLButtonElement>(
      'footer button:not(:disabled), .ax-dialog-footer button:not(:disabled), .pad-code-confirm-actions button:not(:disabled)',
    ),
  );
  return buttons.filter(el => el.getClientRects().length > 0 && !el.closest('[inert]'));
}

/**
 * Hardened window-capture Escape + Tab + Footer Arrow/Enter focus trap shared across ALL dialogs:
 * - LIFO stack so only the topmost open modal intercepts Escape / Tab / Arrows.
 * - Yields Escape to open portaled menus/dropdowns/popovers (e.g. GlobalSearch scope menu).
 * - Always programmatically steps focusables on Tab / Shift+Tab so macOS WebKit
 *   (which skips <button> in native Tab order) never escapes to <body> or background <iframe>.
 * - Supports ArrowLeft / ArrowRight cycling across confirmation footer buttons and Enter activation.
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

    if (options.enableButtonArrows && !hasOpenTransientOverlay(node)) {
      const active = document.activeElement instanceof HTMLElement ? document.activeElement : null;
      const footerBtns = queryFooterButtons(node);
      const onFooterBtn = Boolean(active && footerBtns.includes(active as HTMLButtonElement));
      const onDialogContainer = active === node;
      if ((onFooterBtn || onDialogContainer) && (event.key === "ArrowLeft" || event.key === "ArrowRight")) {
        if (footerBtns.length >= 2) {
          event.preventDefault();
          event.stopPropagation();
          const idx = active ? footerBtns.indexOf(active as HTMLButtonElement) : -1;
          const step = event.key === "ArrowRight" ? 1 : -1;
          const next = idx < 0
            ? (event.key === "ArrowRight" ? footerBtns[footerBtns.length - 1] : footerBtns[0])
            : footerBtns[(idx + step + footerBtns.length) % footerBtns.length];
          next?.focus();
          return;
        }
      }
      if ((onFooterBtn || onDialogContainer) && event.key === "Enter" && !event.metaKey && !event.ctrlKey && !event.altKey) {
        if (onFooterBtn) {
          // Ensure Enter reliably activates the focused dialog button in WKWebView too.
          event.preventDefault();
          event.stopPropagation();
          (active as HTMLButtonElement).click();
          return;
        }
        if (onDialogContainer && footerBtns.length > 0) {
          event.preventDefault();
          event.stopPropagation();
          footerBtns[footerBtns.length - 1].click();
          return;
        }
      }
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
