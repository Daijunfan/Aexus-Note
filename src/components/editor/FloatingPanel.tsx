import { useEffect, useLayoutEffect, useRef } from "react";
import type { ReactNode } from "react";
import { arrow, autoUpdate, flip, FloatingArrow, FloatingFocusManager, FloatingPortal, offset, shift, size, useDismiss, useFloating, useInteractions, useRole } from "@floating-ui/react";
import type { Placement } from "@floating-ui/react";

// A caret moves on every keystroke. Keep the reference and the observation
// lifetime stable while WebKit lays out the filtering list. ResizeObserver
// delivery must not synchronously measure and write another placement.
const watchPanel: typeof autoUpdate = (reference, popup, update) => {
  if (!popup) return () => {};
  let frame: number | undefined;
  const schedule = () => {
    if (frame !== undefined) return;
    frame = requestAnimationFrame(() => {
      frame = undefined;
      if (popup.isConnected) update();
    });
  };
  const release = autoUpdate(reference, popup, schedule, { elementResize: false, layoutShift: false });
  let width = -1, height = -1;
  const observer = new ResizeObserver(([entry]) => {
    if (!entry) return;
    const next = entry.contentRect;
    if (width === next.width && height === next.height) return;
    width = next.width; height = next.height;
    schedule();
  });
  observer.observe(popup);
  return () => {
    release();
    observer.disconnect();
    if (frame !== undefined) cancelAnimationFrame(frame);
  };
};

export interface FloatingPanelProps {
  contextElement?: HTMLElement;
  anchorElement?: HTMLElement;
  getCaret?: () => DOMRect | null;
  anchor: DOMRect | null;
  onClose: () => void;
  children: ReactNode;
  className?: string;
  label: string;
  focus?: boolean;
  placementOffset?: number;
  placement?: Placement;
  role?: "dialog" | "listbox";
}
export function FloatingPanel({ anchor, contextElement, anchorElement, getCaret, onClose, children, className = "", label, focus = true,
  placementOffset = 4, placement = "bottom-start", role = focus ? "dialog" : "listbox" }: FloatingPanelProps) {
  const current = useRef({ anchor, getCaret });
  const arrowRef = useRef<SVGSVGElement>(null);
  const { refs, floatingStyles, context, update, isPositioned } = useFloating({
    open: anchor !== null, onOpenChange: open => { if (!open) onClose(); },
    placement, middleware: [offset(placementOffset), flip({ padding: 8 }), shift({ padding: 8 }),
      size({ padding: 8, apply({ availableHeight, elements }) {
        elements.floating.style.setProperty("--ax-floating-height", Math.floor(availableHeight) + "px");
      } }),
      anchorElement && arrow({ element: arrowRef, padding: 12 })],
    strategy: "fixed", whileElementsMounted: watchPanel,
  });
  const open = anchor !== null;
  const { setPositionReference, setReference } = refs;
  useLayoutEffect(() => {
    current.current = { anchor, getCaret };
  }, [anchor, getCaret]);
  useLayoutEffect(() => {
    if (!open) return;
    if (anchorElement) {
      setReference(anchorElement);
      return () => setReference(null);
    }
    setPositionReference({
      contextElement,
      getBoundingClientRect: () => current.current.getCaret?.() ?? current.current.anchor ?? new DOMRect(),
    });
  }, [anchorElement, contextElement, open, setPositionReference, setReference]);
  useLayoutEffect(() => {
    if (!anchor) return;
    const frame = requestAnimationFrame(update);
    return () => cancelAnimationFrame(frame);
  }, [anchor, update]);
  useEffect(() => {
    if (!anchor) return;
    const onFocusIn = (event: FocusEvent) => {
      if (event.target instanceof Element && event.target.closest('[aria-modal="true"]')) onClose();
    };
    window.addEventListener("resize", onClose); window.addEventListener("blur", onClose);
    document.addEventListener("focusin", onFocusIn, true);
    return () => {
      window.removeEventListener("resize", onClose); window.removeEventListener("blur", onClose);
      document.removeEventListener("focusin", onFocusIn, true);
    };
  }, [anchor, onClose]);
  const dismiss = useDismiss(context, { outsidePressEvent: "mousedown" });
  const semantics = useRole(context, { role });
  const { getFloatingProps } = useInteractions([dismiss, semantics]);
  if (!anchor) return null;
  const body = <div ref={refs.setFloating} data-positioned={isPositioned}
    style={{ ...floatingStyles, opacity: isPositioned ? undefined : 0,
      visibility: anchorElement && !isPositioned ? "hidden" : undefined }}
    className={"ax-editor-floating " + className} {...getFloatingProps({ "aria-label": label })}>
    {anchorElement && <FloatingArrow ref={arrowRef} context={context} fill="var(--aexus-card)" stroke="var(--aexus-glass-border)"
      strokeWidth={1} tipRadius={1} aria-hidden="true" />}
    {children}
  </div>;
  return <FloatingPortal>
    {focus ? <FloatingFocusManager context={context} modal={false} returnFocus={false}>{body}</FloatingFocusManager> : body}
  </FloatingPortal>;
}
