import { useCallback, useEffect, useRef, useState } from 'react';
import { request } from '../../api';
import { useWorkspaceStore } from '../../store';
import { message, record, text } from '../common/models';
import { isEnglishDocument } from '../common/useLanguage';

interface PasswordStatus { configured: boolean; hint: string | null; }

export async function readMasterPassword(): Promise<PasswordStatus> {
  const result = record(await request('security.status', {}));
  if (typeof result.hasMasterPassword !== 'boolean') {
    throw new Error(isEnglishDocument()
      ? 'Could not determine password status.' : '无法确定主密码状态。');
  }
  return { configured: result.hasMasterPassword, hint: text(result.passwordHint) || null };
}

export function useMasterPassword() {
  const revision = useWorkspaceStore((state) => state.revision);
  const [status, setStatus] = useState<PasswordStatus | null>(null);
  const [error, setError] = useState<string | null>(null);
  const generation = useRef(0);
  const reload = useCallback(() => {
    const current = ++generation.current;
    setError(null);
    void readMasterPassword().then((value) => {
      if (generation.current === current) setStatus(value);
    }).catch((failure: unknown) => {
      if (generation.current !== current) return;
      setStatus(null); setError(message(failure));
    });
  }, []);
  useEffect(() => {
    const replace = () => { setStatus(null); reload(); };
    reload();
    window.addEventListener('aexus:store-replaced', replace);
    return () => {
      generation.current += 1;
      window.removeEventListener('aexus:store-replaced', replace);
    };
  }, [revision, reload]);
  return { configured: status?.configured ?? null, hint: status?.hint ?? null, error, reload };
}
