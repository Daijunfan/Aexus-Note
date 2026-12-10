import { useCallback, useLayoutEffect, useRef, useState } from 'react';
import { flushSync } from 'react-dom';
import type { NoteVisibilityInvalidation } from '../../api';

/** Async readers capture this render's guard. A late response cannot restore
 * titles, snippets or tag membership after the session has been revoked. */
export function useSidebarProjection(clear: (detail: NoteVisibilityInvalidation) => void) {
  const [generation, setGeneration] = useState(0);
  const latest = useRef(0);
  const live = useRef(false);
  const clearRef = useRef(clear);
  useLayoutEffect(() => { clearRef.current = clear; });
  useLayoutEffect(() => {
    live.current = true;
    const invalidate = (event: Event) => {
      const detail = (event as CustomEvent<NoteVisibilityInvalidation>).detail;
      const next = ++latest.current;
      flushSync(() => {
        clearRef.current(detail);
        setGeneration(next);
      });
    };
    window.addEventListener('aexus:note-visibility-invalidated', invalidate);
    return () => {
      live.current = false;
      window.removeEventListener('aexus:note-visibility-invalidated', invalidate);
    };
  }, []);
  return useCallback(() => live.current && generation === latest.current, [generation]);
}
