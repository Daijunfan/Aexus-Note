import { useLayoutEffect } from 'react';
import type { NoteActionTarget } from './models';

/** The toolbar only needs public identity and access state, not the note body. */
export function useNoteActionTarget(note: NoteActionTarget | null, onChange?: (target: NoteActionTarget | null) => void) {
  const id = note?.id;
  const { isLocked, isUnlocked, isDeleted, isRedacted } = note ?? {};
  const title = isRedacted || (isLocked && !isUnlocked) ? '' : note?.title ?? '';
  useLayoutEffect(() => {
    if (!onChange || !id) return;
    onChange({ id, title, isLocked, isUnlocked, isDeleted, isRedacted });
    return () => onChange(null);
  }, [onChange, id, title, isLocked, isUnlocked, isDeleted, isRedacted]);
}
