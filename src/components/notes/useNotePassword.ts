import { useEffect, useRef, useState } from 'react';
import { enableNativeAuth, request, unlockNoteWithNativeAuth } from '../../api';
import type { NativeAuthStatus } from '../../api';
import type { NoteUnlockActions } from './LockedNoteGate';
import type { RecoverAccess } from './useNoteSession';
import { withWorkspaceWriteBarrier } from '../../store';
import { message } from '../common/models';
import { useLanguage } from '../common/useLanguage';
import { readMasterPassword, useMasterPassword } from './useMasterPassword';

type NotePrompt = { mode: 'unlock' | 'lock' | 'remove'; id: string };
type Prompt = NotePrompt | { mode: 'set'; id?: string } | { mode: 'change' };
interface Host {
  auth: NativeAuthStatus | null;
  recoverAccess: RecoverAccess;
  useBiometrics: boolean;
  refresh: () => void;
  onError: (error: string) => void;
}

export function useNotePassword({ auth, useBiometrics, refresh, onError, recoverAccess }: Host) {
  const t = useLanguage();
  const master = useMasterPassword();
  const [password, show] = useState<Prompt | null>(null);
  const epoch = useRef(0);
  useEffect(() => {
    const replace = () => { epoch.current += 1; show(null); };
    window.addEventListener('aexus:store-replaced', replace);
    return () => { epoch.current += 1; window.removeEventListener('aexus:store-replaced', replace); };
  }, []);

  const prepare = (action: NotePrompt | 'master') => {
    if (action !== 'master' && action.mode === 'unlock') { show(action); return; }
    const current = epoch.current;
    void withWorkspaceWriteBarrier(async () => {
      if (current !== epoch.current) return;
      const status = await readMasterPassword();
      if (current !== epoch.current) return;
      if (action === 'master') { show(status.configured ? { mode: 'change' } : { mode: 'set' }); return; }
      if (!status.configured && action.mode === 'lock') { show({ mode: 'set', id: action.id }); return; }
      show(action);
    }).catch((failure: unknown) => { if (current === epoch.current) onError(message(failure)); });
  };

  const submitPassword = async (value: string, options: { oldPassword: string; hint: string }, operation = password) => {
    if (!operation) return;
    if (operation.mode === 'unlock') {
      const recovery = recoverAccess(operation.id, { kind: 'password', password: value });
      if (recovery) return recovery;
    }
    const current = epoch.current;
    await withWorkspaceWriteBarrier(async () => {
      if (current !== epoch.current) return;
      const warnings: string[] = [];
      if (operation.mode === 'set') {
        await request('security.setPassword', { password: value, hint: options.hint });
        if (operation.id && current === epoch.current) {
          // Setup is committed independently. Never retry it if just the follow-up lock failed.
          try { await request('note.lock', { id: operation.id, password: value }); }
          catch (failure) {
            warnings.push(t('主密码已设置，但笔记未锁定：', 'Password set, but the note was not locked: ') + message(failure));
          }
        }
      } else if (operation.mode === 'change') {
        await request('security.changePassword', { oldPassword: options.oldPassword, newPassword: value, hint: options.hint });
      } else {
        const command = operation.mode === 'unlock' ? 'note.unlock' : operation.mode === 'remove' ? 'note.removeLock' : 'note.lock';
        await request(command, { id: operation.id, password: value });
      }
      if (current !== epoch.current) return;
      refresh();
      if (operation.mode === 'set' || operation.mode === 'change') master.reload();
      if (operation.mode !== 'remove' && useBiometrics && auth?.available && (!auth.enabled || operation.mode === 'change' || operation.mode === 'set')) {
        try { await enableNativeAuth(value); }
        catch (failure) {
          warnings.push(t('操作已完成，但系统认证未启用：', 'Operation completed, but system authentication was not enabled: ') + message(failure));
        }
        window.dispatchEvent(new Event('aexus:auth-changed'));
        window.dispatchEvent(new Event('aexus:settings-changed'));
      }
      if (warnings.length && current === epoch.current) onError(warnings.join('\n'));
    });
  };

  const unlock: NoteUnlockActions = {
    passwordHint: master.hint,
    onUnlock: (id, value) => submitPassword(value, { oldPassword: '', hint: '' }, { mode: 'unlock', id }),
    nativeAuthLabel: auth?.method === 'windowsHello' ? 'Windows Hello' : 'Touch ID',
    onNativeUnlock: useBiometrics && auth?.available && auth.enabled ? async id => {
      const reason = t('在 Aexus-Note 中解锁此笔记', 'Unlock this note in Aexus-Note');
      const current = epoch.current;
      await (recoverAccess(id, { kind: 'native', reason }) ?? withWorkspaceWriteBarrier(async () => {
        if (current !== epoch.current) return;
        await unlockNoteWithNativeAuth(id, reason);
        if (current === epoch.current) refresh();
      }));
    } : undefined,
  };

  return {
    password, master, submitPassword, unlock,
    setPassword: (action: NotePrompt | null) => { if (action) prepare(action); else show(null); },
    openMasterPassword: () => prepare('master'),
  };
}
