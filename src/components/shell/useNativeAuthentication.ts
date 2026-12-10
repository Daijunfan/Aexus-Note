import { useCallback, useEffect, useRef, useState } from 'react';
import { getNativeAuthStatus } from '../../api';
import type { NativeAuthStatus } from '../../api';
import { message } from '../common/models';

export function useNativeAuthentication() {
  const [status, setStatus] = useState<NativeAuthStatus | null>(null);
  const [loading, setLoading] = useState(true), [error, setError] = useState<string | null>(null);
  const sequence = useRef(0);
  const reload = useCallback(async () => {
    const token = ++sequence.current; setLoading(true);
    try { const value = await getNativeAuthStatus(); if (token === sequence.current) { setStatus(value); setError(null); } }
    catch (failure) { if (token === sequence.current) { setStatus(null); setError(message(failure)); } }
    finally { if (token === sequence.current) setLoading(false); }
  }, []);
  useEffect(() => {
    void reload();
    const changed = () => { void reload(); };
    window.addEventListener('aexus:auth-changed', changed);
    window.addEventListener('aexus:store-replaced', changed);
    return () => { sequence.current += 1; window.removeEventListener('aexus:auth-changed', changed); window.removeEventListener('aexus:store-replaced', changed); };
  }, [reload]);
  return { status, loading, error, reload };
}
