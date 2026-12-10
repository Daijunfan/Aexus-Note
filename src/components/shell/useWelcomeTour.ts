import { useCallback, useEffect, useRef, useState } from 'react';
import { getUiBootstrap } from '../../api';
import { message } from '../common/models';
import type { AppPreferences } from '../common/models';

const completedKey = 'aexus.onboarding.completed.v2';

export function useWelcomeTour(value: AppPreferences, loaded: boolean, update: (changes: Record<string, unknown>) => Promise<void>, onError: (error: string) => void) {
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const checked = useRef(false);
  const saving = useRef(false);
  const completed = value[completedKey] === true;
  useEffect(() => {
    if (!loaded || checked.current) return;
    let live = true;
    void getUiBootstrap().then(({ skipOnboarding }) => {
      if (!live || checked.current) return;
      checked.current = true;
      if (!skipOnboarding && !completed) setOpen(true);
    }).catch((failure: unknown) => { if (live) onError(message(failure)); });
    return () => { live = false; };
  }, [completed, loaded, onError]);
  const close = useCallback(() => {
    if (saving.current) return;
    checked.current = true;
    saving.current = true; setBusy(true); setError(null);
    void update({ [completedKey]: true }).then(() => setOpen(false)).catch((failure: unknown) => setError(message(failure))).finally(() => {
      saving.current = false; setBusy(false);
    });
  }, [update]);
  return { open, setOpen, close, busy, error };
}
