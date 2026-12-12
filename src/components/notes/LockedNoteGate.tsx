import { useId, useLayoutEffect, useRef, useState } from 'react';
import { ArrowRightCircle, CircleAlert, CircleHelp, Eye, EyeOff, Fingerprint, KeyRound, Lightbulb, LoaderCircle, LockKeyhole } from 'lucide-react';
import type { NoteVisibilityInvalidation } from '../../api/visibility-events';
import { afterWorkspaceInert } from '../../store/inert';
import { isTextInput, message } from '../common/models';
import { useLanguage } from '../common/useLanguage';
import './locked-note.css';

export interface NoteUnlockActions {
  passwordHint?: string | null;
  onUnlock: (id: string, password: string) => Promise<void>;
  onNativeUnlock?: (id: string) => Promise<void>;
  nativeAuthLabel?: string;
}

interface Props extends NoteUnlockActions {
  noteId: string;
  noteTitle?: string | null;
  onError?: (error: unknown) => void;
}

export function LockedNoteGate({ noteId, noteTitle, passwordHint, nativeAuthLabel, onUnlock, onNativeUnlock, onError }: Props) {
  const t = useLanguage();
  const [password, setPassword] = useState(''), [revealed, setRevealed] = useState(false);
  const [showHint, setShowHint] = useState(false), [error, setError] = useState('');
  const [busy, setBusy] = useState<'password' | 'native' | null>(null);
  const input = useRef<HTMLInputElement>(null), errorId = useId();
  const attempt = useRef(0);
  const title = noteTitle?.trim(), hint = passwordHint?.trim();
  const nativeName = nativeAuthLabel === 'Windows Hello' ? 'Windows Hello' : t('触控 ID', 'Touch ID');

  useLayoutEffect(() => {
    if (!busy) afterWorkspaceInert(() => {
      // A late note load must not redirect typing from search or an open menu.
      if (isTextInput(document.activeElement) || document.querySelector('[aria-modal="true"], [role="menu"]')) return;
      input.current?.focus();
    });
  }, [busy]);

  useLayoutEffect(() => {
    const invalidate = (event: Event) => {
      const ids = (event as CustomEvent<NoteVisibilityInvalidation>).detail?.noteIds;
      if (ids?.length && !ids.some(id => id.toUpperCase() === noteId.toUpperCase())) return;
      attempt.current++;
      if (input.current) input.current.value = '';
      setBusy(null); setPassword(''); setRevealed(false); setShowHint(false); setError('');
    };
    window.addEventListener('aexus:note-visibility-invalidated', invalidate);
    window.addEventListener('aexus:store-replaced', invalidate);
    return () => {
      attempt.current++;
      window.removeEventListener('aexus:note-visibility-invalidated', invalidate);
      window.removeEventListener('aexus:store-replaced', invalidate);
    };
  }, [noteId]);

  const unlock = async (method: 'password' | 'native') => {
    if (busy || (method === 'password' ? !password : !onNativeUnlock)) return;
    const token = ++attempt.current;
    setBusy(method); setError('');
    try {
      if (method === 'native') await onNativeUnlock?.(noteId);
      else await onUnlock(noteId, password);
    } catch (reason) {
      if (token !== attempt.current) return;
      const detail = message(reason);
      setError(method === 'native' ? t(nativeName + ' 已取消或不可用。', nativeName + ' cancelled or unavailable.')
        : /incorrect password|invalid password|密码错误|密码不正确/i.test(detail)
          ? t('密码不正确，请重试。', 'Incorrect password — try again.') : detail);
      onError?.(reason);
    } finally {
      if (token === attempt.current) { setBusy(null); setPassword(''); setRevealed(false); }
    }
  };

  const revealLabel = revealed ? t('隐藏密码', 'Hide password') : t('显示密码', 'Show password');
  return <div className="ax-note-unlock">
    <form className="ax-note-unlock-card" aria-busy={!!busy} onSubmit={event => { event.preventDefault(); unlock('password'); }}>
      <div className={'ax-note-unlock-badge' + (error ? ' has-error' : '')}><LockKeyhole size={24} strokeWidth={1.9} /></div>
      <div className="ax-note-unlock-intro">
        <h3>{t('已锁定笔记', 'Locked Note')}</h3>
        {title && <span title={title}>{title}</span>}
        <p>{t('请输入密码以查看和编辑此笔记。', 'Enter your password to view and edit this note.')}</p>
      </div>
      <div className="ax-note-unlock-controls">
        <div className={'ax-note-unlock-field' + (error ? ' has-error' : '')}>
          <KeyRound size={14} aria-hidden="true" />
          <input ref={input} type={revealed ? 'text' : 'password'} value={password} disabled={!!busy}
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
            {busy === 'password' ? <LoaderCircle className="ax-spin" size={20} /> : <ArrowRightCircle size={21} />}
          </button>
        </div>
        {error && <div className="ax-note-unlock-error" role="alert" id={errorId}><CircleAlert size={12} />{error}</div>}
        {hint && (showHint
          ? <div className="ax-note-unlock-hint"><Lightbulb size={12} />{t('密码提示：', 'Hint: ')}{hint}</div>
          : <button className="ax-note-unlock-show-hint" type="button" onClick={() => setShowHint(true)}><CircleHelp size={13} />{t('查看提示', 'Show Hint')}</button>)}
      </div>
      {onNativeUnlock && <><hr /><button type="button" className="ax-note-unlock-native" disabled={!!busy} onClick={() => unlock('native')}>
        {busy === 'native' ? <LoaderCircle className="ax-spin" size={15} /> : <Fingerprint size={16} />}
        {busy === 'native' ? t('正在验证…', 'Authenticating…') : t('使用' + nativeName + '解锁', 'Unlock with ' + nativeName)}
      </button></>}
    </form>
  </div>;
}
