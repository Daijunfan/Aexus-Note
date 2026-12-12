import { useCallback, useEffect, useRef, useState } from 'react';
import { request } from '../../api';
import { message } from './models';

export interface Resource<T> {
  data: T | null; loading: boolean; error: string | null;
  reload: () => void; setData: (value: T | null | ((previous: T | null) => T | null)) => void;
  invalidate: (transform?: (previous: T | null) => T | null) => void;
}
export function useResource<T>(operation: string, payload: Record<string, unknown> = {}, revision = 0, enabled = true, active = true): Resource<T> {
  const serialized = JSON.stringify(payload);
  const requestKey = `${operation}:${serialized}`;
  const fetchKey = `${requestKey}:${revision}`;
  const [entry, setEntry] = useState<{ key: string | null; data: T | null }>({ key: null, data: null });
  const [loading, setLoading] = useState(enabled && active);
  const [error, setError] = useState<string | null>(null);
  const [reloadToken, setReloadToken] = useState(0);
  const sequence = useRef(0);
  const keyRef = useRef(requestKey);
  keyRef.current = requestKey;
  const completedKeyRef = useRef<string | null>(null);
  useEffect(() => {
    if (!enabled) {
      sequence.current += 1;
      completedKeyRef.current = null;
      setEntry({ key: null, data: null });
      setError(null);
      setLoading(false);
      return;
    }
    const targetKey = `${fetchKey}:${reloadToken}`;
    if (!active) {
      sequence.current += 1;
      setLoading(false);
      return;
    }
    if (completedKeyRef.current === targetKey) return;
    const current = ++sequence.current;
    setError(null);
    setLoading(true);
    void request<T>(operation, JSON.parse(serialized) as Record<string, unknown>).then(
      (value) => {
        if (sequence.current === current) {
          completedKeyRef.current = targetKey;
          setEntry({ key: requestKey, data: value });
          setLoading(false);
        }
      },
      (failure: unknown) => {
        if (sequence.current === current) {
          setEntry((prev) => prev.key === requestKey ? prev : { key: null, data: null });
          setError(message(failure));
          setLoading(false);
        }
      },
    );
    return () => { sequence.current += 1; };
  }, [operation, serialized, requestKey, fetchKey, enabled, active, reloadToken]);
  const setData = useCallback((value: T | null | ((previous: T | null) => T | null)) => {
    setEntry((prev) => {
      const current = prev.key === keyRef.current ? prev.data : null;
      const next = typeof value === 'function' ? (value as (previous: T | null) => T | null)(current) : value;
      return { key: next === null ? null : keyRef.current, data: next };
    });
  }, []);
  const invalidate = useCallback((transform?: (previous: T | null) => T | null) => {
    sequence.current += 1;
    completedKeyRef.current = null;
    if (transform) setData(transform);
    else setEntry({ key: null, data: null });
    setReloadToken((value) => value + 1);
  }, [setData]);
  const data = enabled && entry.key === requestKey ? entry.data : null;
  return { data, loading, error, reload: useCallback(() => setReloadToken((value) => value + 1), []), setData, invalidate };
}
