import { useCallback, useEffect, useRef, useState } from 'react';
import { useIsEnglish, useLanguage } from '../common/useLanguage';
import { errorMessage } from './models';

export interface InspectorResource<T> {
  value: T;
  loading: boolean;
  error: string | null;
  reload: () => void;
}

export function useInspectorResource<T>(key: string, enabled: boolean, initial: T, load: () => Promise<T>, ownerKey = key): InspectorResource<T> {
  const loader = useRef(load);
  loader.current = load;
  const [attempt, setAttempt] = useState(0);
  const requestKey = `${key}:${attempt}`;
  const [state, setState] = useState<{ owner: string; key: string; value: T; loading: boolean; error: string | null; loaded: boolean }>({
    owner: '', key: '', value: initial, loading: false, error: null, loaded: false,
  });
  const reload = useCallback(() => setAttempt((value) => value + 1), []);
  useEffect(() => {
    if (!enabled) return;
    let current = true;
    setState((previous) => previous.owner === ownerKey && previous.loaded && previous.error === null
      ? { ...previous, loading: false, error: null }
      : { owner: ownerKey, key: '', value: initial, loading: true, error: null, loaded: false });
    void loader.current().then((value) => {
      if (current) setState({ owner: ownerKey, key: requestKey, value, loading: false, error: null, loaded: true });
    }, (error: unknown) => {
      if (current) setState((previous) => ({
        owner: ownerKey, key: requestKey,
        value: previous.owner === ownerKey ? previous.value : initial,
        loading: false, error: errorMessage(error),
        loaded: previous.owner === ownerKey ? previous.loaded : false,
      }));
    });
    return () => { current = false; };
  }, [enabled, requestKey, ownerKey, initial]);
  if (!enabled) return { value: initial, loading: false, error: null, reload };
  if (state.owner === ownerKey && (state.loaded || state.error !== null)) return { value: state.value, loading: state.loading, error: state.error, reload };
  return { value: initial, loading: true, error: null, reload };
}

export function useInspectorLanguage(): { language: string; t: (zh: string, en: string) => string } {
  const english = useIsEnglish();
  const t = useLanguage();
  return { language: english ? 'en' : 'zh-CN', t };
}
