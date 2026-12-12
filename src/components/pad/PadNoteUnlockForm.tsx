import { useEffect, useRef, useState } from 'react';
import { LockedNoteGate } from '../notes/LockedNoteGate';
import { unlockNoteWithNativeAuth } from '../../api/auth';
import { preferences } from '../common/models';
import { useNativeAuthentication } from '../shell/useNativeAuthentication';
import { assertPadStore, padRequest, padStoreVersion, trackPadTask } from './padStore';
import { isPrivateNote } from './types';
import type { PadNoteSummary, Translate } from './types';

export interface PadNoteUnlockFormProps {
  noteId: string;
  noteTitle?: string | null;
  passwordHint?: string | null;
  t: Translate;
  onUnlocked: (fullNote: PadNoteSummary) => void;
  onError: (reason: unknown) => void;
}

export function PadNoteUnlockForm(props: PadNoteUnlockFormProps) {
  return <PadUnlockSession key={props.noteId} {...props} />;
}

function PadUnlockSession({ noteId, noteTitle, passwordHint, t, onUnlocked, onError }: PadNoteUnlockFormProps) {
  const authentication = useNativeAuthentication();
  const [biometrics, setBiometrics] = useState(false);
  const [hint, setHint] = useState(passwordHint?.trim() || '');
  const version = useRef(padStoreVersion()).current;
  const nativeEnabled = biometrics && !authentication.loading && authentication.status?.available && authentication.status.enabled;

  useEffect(() => {
    let sequence = 0;
    const load = () => {
      if (version !== padStoreVersion()) return;
      const token = ++sequence; setBiometrics(false); setHint('');
      const current = () => version === padStoreVersion() && token === sequence;
      void padRequest<{ hasMasterPassword: boolean; passwordHint: string | null }>('security.status').then(status => {
        if (current()) setHint(status.hasMasterPassword ? status.passwordHint?.trim() || '' : '');
      }).catch(() => { if (current()) setHint(''); });
      void padRequest('settings.get').then(value => {
        if (current()) {
          setBiometrics(preferences(value).useBiometricsForLockedNotes === true);
        }
      }).catch(() => {
        // An unavailable preference never enables the native action. Password entry remains available.
        if (current()) setBiometrics(false);
      });
    };
    load();
    window.addEventListener('aexus:settings-changed', load);
    window.addEventListener('aexus:note-visibility-invalidated', load);
    return () => {
      sequence += 1;
      window.removeEventListener('aexus:settings-changed', load);
      window.removeEventListener('aexus:note-visibility-invalidated', load);
    };
  }, [version]);

  const unlock = (password?: string) => trackPadTask(async () => {
    assertPadStore(version);
    if (password === undefined) {
      await unlockNoteWithNativeAuth(noteId, t('在 Aexus-Note 中解锁此笔记', 'Unlock this note in Aexus-Note'));
    } else {
      await padRequest('note.unlock', { id: noteId, password });
    }
    assertPadStore(version);
    const note = await padRequest<PadNoteSummary>('note.get', { id: noteId });
    if (note.id.toUpperCase() !== noteId.toUpperCase() || isPrivateNote(note) || note.document == null) {
      throw new Error(t('未能读取已解锁的笔记。', 'The unlocked note could not be read.'));
    }
    onUnlocked(note);
  });

  return <LockedNoteGate noteId={noteId} noteTitle={noteTitle} passwordHint={hint}
    nativeAuthLabel={authentication.status?.method === 'windowsHello' ? 'Windows Hello' : 'Touch ID'}
    onNativeUnlock={nativeEnabled ? () => unlock() : undefined}
    onUnlock={(_, password) => unlock(password)} onError={onError} />;
}
