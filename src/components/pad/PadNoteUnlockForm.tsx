import { useEffect, useId, useLayoutEffect, useRef, useState } from 'react';
import { ArrowRightCircle, CircleAlert, CircleHelp, Eye, EyeOff, Fingerprint, KeyRound, Lightbulb, LoaderCircle, LockKeyhole } from 'lucide-react';
import { unlockNoteWithNativeAuth } from '../../api/auth';
import type { NoteVisibilityInvalidation } from '../../api/visibility-events';
import { message, preferences } from '../common/models';
import { useNativeAuthentication } from '../shell/useNativeAuthentication';
import { assertPadStore, padRequest, padStoreVersion, trackPadTask } from './padStore';
import { isPrivateNote } from './types';
import type { PadNoteSummary, Translate } from './types';
import './pad-note-unlock.css';

export interface PadNoteUnlockFormProps {
  noteId: string;
  noteTitle?: string | null;
  passwordHint?: string | null;
  t: Translate;
  onUnlocked: (fullNote: PadNoteSummary) => void;
  onError: (reason: unknown) => void;
}

export function PadNoteUnlockForm(props: PadNoteUnlockFormProps) {
  return <LockedNoteGate key={props.noteId} {...props} />;
}

function LockedNoteGate({ noteId, noteTitle, passwordHint, t, onUnlocked, onError }: PadNoteUnlockFormProps) {
  const authentication = useNativeAuthentication();
  const [biometrics, setBiometrics] = useState(false);
  const [password, setPassword] = useState(''), [revealed, setRevealed] = useState(false);
  const [showHint, setShowHint] = useState(false), [error, setError] = useState('');
  const [hint, setHint] = useState(passwordHint?.trim() || '');
  const [busy, setBusy] = useState<'password' | 'native' | null>(null);
  const input = useRef<HTMLInputElement>(null), errorId = useId();
  const version = useRef(padStoreVersion()).current, mounted = useRef(true);
  const attempt = useRef(0), pending = useRef(false);
  const handlers = useRef({ onUnlocked, onError }); handlers.current = { onUnlocked, onError };
  const title = noteTitle?.trim();
  const nativeEnabled = biometrics && !authentication.loading && authentication.status?.available === true && authentication.status.enabled;
  const nativeName = authentication.status?.method === 'windowsHello' ? 'Windows Hello' : t('触控 ID', 'Touch ID');

  useLayoutEffect(() => {
    mounted.current = true;
    const invalidate = (event: Event) => {
      const ids = (event as CustomEvent<NoteVisibilityInvalidation>).detail?.noteIds;
      if (ids?.length && !ids.some((id) => id.toUpperCase() === noteId.toUpperCase())) return;
      attempt.current += 1; pending.current = false;
      if (input.current) input.current.value = '';
      setBusy(null); setPassword(''); setRevealed(false); setShowHint(false); setHint(''); setError('');
    };
    window.addEventListener('aexus:note-visibility-invalidated', invalidate);
    window.addEventListener('aexus:store-replaced', invalidate);
    return () => {
      mounted.current = false; attempt.current += 1;
      window.removeEventListener('aexus:note-visibility-invalidated', invalidate);
      window.removeEventListener('aexus:store-replaced', invalidate);
    };
  }, [noteId]);

  useEffect(() => {
    let sequence = 0;
    const load = () => {
      if (version !== padStoreVersion()) return;
      const token = ++sequence; setBiometrics(false); setShowHint(false); setHint('');
      const current = () => mounted.current && version === padStoreVersion() && token === sequence;
      void padRequest<{ hasMasterPassword: boolean; passwordHint: string | null }>('security.status').then(status => {
        if (current()) setHint(status.hasMasterPassword ? status.passwordHint?.trim() || '' : '');
      }).catch(() => { if (current()) setHint(''); });
      void padRequest('settings.get').then(value => {
        if (mounted.current && version === padStoreVersion() && token === sequence) {
          setBiometrics(preferences(value).useBiometricsForLockedNotes === true);
        }
      }).catch(() => {
        // An unavailable preference never enables the native action. Password entry remains available.
        if (mounted.current && version === padStoreVersion() && token === sequence) setBiometrics(false);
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

  const unlock = (method: 'password' | 'native') => {
    if (!mounted.current || version !== padStoreVersion() || pending.current) return;
    if (method === 'password' ? !password : !nativeEnabled) return;
    const token = ++attempt.current;
    const current = () => mounted.current && token === attempt.current && version === padStoreVersion();
    pending.current = true; setBusy(method); setError('');
    void trackPadTask(async () => {
      assertPadStore(version);
      if (method === 'native') {
        await unlockNoteWithNativeAuth(noteId, t('在 Aexus-Note 中解锁此笔记', 'Unlock this note in Aexus-Note'));
      } else {
        await padRequest('note.unlock', { id: noteId, password });
      }
      assertPadStore(version);
      if (!current()) return;
      const note = await padRequest<PadNoteSummary>('note.get', { id: noteId });
      assertPadStore(version);
      if (!current()) return;
      if (note.id.toUpperCase() !== noteId.toUpperCase() || isPrivateNote(note) || note.document == null) {
        throw new Error(t('未能读取已解锁的笔记。', 'The unlocked note could not be read.'));
      }
      setPassword(''); setRevealed(false); handlers.current.onUnlocked(note);
    }).catch((reason: unknown) => {
      if (!current()) return;
      const detail = message(reason);
      setError(method === 'native' ? t(nativeName + ' 已取消或不可用。', nativeName + ' cancelled or unavailable.')
        : /incorrect password|invalid password|密码错误|密码不正确/i.test(detail)
          ? t('密码不正确，请重试。', 'Incorrect password — try again.') : detail);
      setPassword(''); setRevealed(false);
      handlers.current.onError(reason);
    }).finally(() => {
      if (!current()) return;
      pending.current = false; setBusy(null);
      requestAnimationFrame(() => { if (current()) input.current?.focus(); });
    });
  };

  const revealLabel = revealed ? t('隐藏密码', 'Hide password') : t('显示密码', 'Show password');
  return <div className="pad-note-unlock">
    <form className="pad-note-unlock-card" aria-busy={!!busy} onSubmit={event => { event.preventDefault(); unlock('password'); }}>
      <div className="pad-note-unlock-badge"><LockKeyhole size={24} strokeWidth={1.9} /></div>
      <div className="pad-note-unlock-intro">
        <h3>{t('已锁定笔记', 'Locked Note')}</h3>
        {title && <span title={title}>{title}</span>}
        <p>{t('请输入密码以查看和编辑此笔记。', 'Enter your password to view and edit this note.')}</p>
      </div>
      <div className="pad-note-unlock-controls">
        <div className={'pad-note-unlock-field' + (error ? ' has-error' : '')}>
          <KeyRound size={14} aria-hidden="true" />
          <input ref={input} autoFocus type={revealed ? 'text' : 'password'} value={password} disabled={!!busy}
            autoComplete="current-password" autoCapitalize="none" spellCheck={false}
            placeholder={t('密码', 'Password')} aria-label={t('笔记密码', 'Note password')} aria-invalid={!!error}
            aria-describedby={error ? errorId : undefined}
            onKeyDown={event => { if (event.key === 'Enter' && (event.nativeEvent.isComposing || event.keyCode === 229)) event.preventDefault(); }}
            onChange={event => { setPassword(event.target.value); setError(''); }} />
          <button type="button" aria-label={revealLabel} title={revealLabel} disabled={!!busy} aria-pressed={revealed}
            onClick={() => { setRevealed(value => !value); input.current?.focus(); }}>
            {revealed ? <EyeOff size={15} /> : <Eye size={15} />}
          </button>
          <button type="submit" disabled={!!busy || !password} aria-label={t('解锁笔记', 'Unlock Note')} title={t('解锁笔记 (↩)', 'Unlock Note (↩)')}>
            {busy === 'password' ? <LoaderCircle className="pad-spinner" size={20} /> : <ArrowRightCircle size={21} />}
          </button>
        </div>
        {error && <div className="pad-note-unlock-error" role="alert" id={errorId}><CircleAlert size={12} />{error}</div>}
        {hint && (showHint
          ? <div className="pad-note-unlock-hint"><Lightbulb size={12} />{t('密码提示：', 'Hint: ')}{hint}</div>
          : <button className="pad-note-unlock-show-hint" type="button" onClick={() => setShowHint(true)}><CircleHelp size={13} />{t('查看提示', 'Show Hint')}</button>)}
      </div>
      {nativeEnabled && <><hr /><button type="button" className="pad-note-unlock-native" disabled={!!busy} onClick={() => unlock('native')}>
        {busy === 'native' ? <LoaderCircle className="pad-spinner" size={15} /> : <Fingerprint size={16} />}
        {busy === 'native' ? t('正在验证…', 'Authenticating…') : t('使用' + nativeName + '解锁', 'Unlock with ' + nativeName)}
      </button></>}
    </form>
  </div>;
}
