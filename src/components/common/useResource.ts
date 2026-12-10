import { useCallback, useEffect, useRef, useState } from 'react';
import { request } from '../../api';
import { message } from './models';

export interface Resource<T> {
  data: T | null; loading: boolean; error: string | null;
  reload: () => void; setData: (value: T | null) => void;
}
export function useResource<T>(operation: string, payload: Record<string, unknown> = {}, revision = 0, enabled = true): Resource<T> {
  const [data, setData] = useState<T | null>(null);
  const [loading, setLoading] = useState(enabled);
  const [error, setError] = useState<string | null>(null);
  const [reloadToken, setReloadToken] = useState(0);
  const sequence = useRef(0);
  const serialized = JSON.stringify(payload);
  useEffect(() => {
    const current = ++sequence.current;
    setError(null);
    if (!enabled) { setData(null); setLoading(false); return; }
    setLoading(true);
    void request<T>(operation, JSON.parse(serialized) as Record<string, unknown>).then(
      (value) => { if (sequence.current === current) { setData(value); setLoading(false); } },
      (failure: unknown) => { if (sequence.current === current) { setError(message(failure)); setLoading(false); } },
    );
    return () => { sequence.current += 1; };
  }, [operation, serialized, revision, enabled, reloadToken]);
  return { data, loading, error, reload: useCallback(() => setReloadToken((value) => value + 1), []), setData };
}
