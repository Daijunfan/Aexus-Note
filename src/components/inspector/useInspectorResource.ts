import { useCallback, useEffect, useRef, useState } from 'react';
import { errorMessage } from './models';

export interface InspectorResource<T> {
  value: T;
  loading: boolean;
  error: string | null;
  reload: () => void;
}

export function useInspectorResource<T>(key: string, enabled: boolean, initial: T, load: () => Promise<T>): InspectorResource<T> {
  const loader = useRef(load);
  loader.current = load;
  const [attempt, setAttempt] = useState(0);
  const requestKey = `${key}:${attempt}`;
  const [state, setState] = useState<{ key: string; value: T; loading: boolean; error: string | null }>({
    key: '', value: initial, loading: false, error: null,
  });
  const reload = useCallback(() => setAttempt((value) => value + 1), []);
  useEffect(() => {
    if (!enabled) return;
    let current = true;
    setState({ key: requestKey, value: initial, loading: true, error: null });
    void loader.current().then((value) => {
      if (current) setState({ key: requestKey, value, loading: false, error: null });
    }, (error: unknown) => {
      if (current) setState({ key: requestKey, value: initial, loading: false, error: errorMessage(error) });
    });
    return () => { current = false; };
  }, [enabled, requestKey, initial]);
  return enabled && state.key === requestKey
    ? { ...state, reload }
    : { value: initial, loading: enabled, error: null, reload };
}

function currentLanguage(): string {
  const language = document.documentElement.lang || navigator.language || 'zh-CN';
  try { return Intl.getCanonicalLocales(language)[0] || 'zh-CN'; }
  catch { return navigator.language || 'zh-CN'; }
}

export function useInspectorLanguage(): { language: string; t: (zh: string, en: string) => string } {
  const [language, setLanguage] = useState(currentLanguage);
  useEffect(() => {
    const observer = new MutationObserver(() => setLanguage(currentLanguage()));
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ['lang'] });
    return () => observer.disconnect();
  }, []);
  return { language, t: (zh, en) => language.toLowerCase().startsWith('zh') ? zh : en };
}
