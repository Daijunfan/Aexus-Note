import { useEffect, useRef, useState } from 'react';
import { Dialog } from '../common/Dialog';
import { useLanguage } from '../common/useLanguage';
import { message } from '../common/models';

interface Props {
  mode: 'unlock' | 'lock' | 'set' | 'change' | 'remove';
  title?: string;
  passwordHint?: string | null;
  onClose: () => void;
  onSubmit: (password: string, options: { oldPassword: string; hint: string }) => Promise<void>;
}
export function PasswordDialog({ mode, title: customTitle, passwordHint, onClose, onSubmit }: Props) {
  const t = useLanguage();
  const [password, setPassword] = useState(''), [repeat, setRepeat] = useState(''), [oldPassword, setOldPassword] = useState(''), [hint, setHint] = useState(mode === 'change' ? passwordHint ?? '' : '');
  const [busy, setBusy] = useState(false), [error, setError] = useState('');
  const busyRef = useRef(false), mounted = useRef(true);
  useEffect(() => { mounted.current = true; return () => { mounted.current = false; }; }, []);
  const creating = mode === 'set' || mode === 'change';
  const title = customTitle ?? (mode === 'unlock' ? t('解锁笔记', 'Unlock Note') : mode === 'lock' ? t('锁定笔记', 'Lock Note') : mode === 'remove' ? t('移除笔记锁', 'Remove Note Lock') : mode === 'change' ? t('更改主密码', 'Change Master Password') : t('设置主密码', 'Set Master Password'));
  const submit = async () => {
    if (busyRef.current) return;
    if (creating && password !== repeat) { setError(t('两次输入的密码不一致。', 'The passwords do not match.')); return; }
    if (!password) return;
    busyRef.current = true; setBusy(true); setError('');
    try {
      await onSubmit(password, { oldPassword, hint });
      if (mounted.current) onClose();
    } catch (failure) {
      if (mounted.current) setError(message(failure));
    } finally {
      busyRef.current = false;
      if (mounted.current) setBusy(false);
    }
  };
  return <Dialog title={title} onClose={onClose} busy={busy} footer={<><button type="button" className="ax-button" disabled={busy} onClick={onClose}>{t('取消', 'Cancel')}</button><button type="submit" form="ax-password-form" className="ax-button ax-primary" disabled={busy || !password || (creating && !repeat) || (mode === 'change' && !oldPassword)}>{busy ? t('处理中…', 'Working…') : title}</button></>}>
    <form id="ax-password-form" className="ax-form-stack"
      onKeyDown={(event) => { if (event.key === 'Enter' && (event.nativeEvent.isComposing || event.keyCode === 229)) event.preventDefault(); }}
      onSubmit={(event) => { event.preventDefault(); void submit(); }}>
      {mode === 'change' && <label>{t('当前密码', 'Current password')}<input data-autofocus className="ax-field" type="password" autoComplete="current-password" value={oldPassword} onChange={(event) => setOldPassword(event.target.value)} /></label>}
      <label>{creating ? t('新密码', 'New password') : t('密码', 'Password')}<input data-autofocus={mode !== 'change' || undefined} className="ax-field" type="password" autoComplete={creating ? 'new-password' : 'current-password'} value={password} onChange={(event) => setPassword(event.target.value)} /></label>
      {creating && <><label>{t('再次输入密码', 'Confirm password')}<input className="ax-field" type="password" autoComplete="new-password" value={repeat} onChange={(event) => setRepeat(event.target.value)} /></label><label>{t('密码提示（可选）', 'Password hint (optional)')}<input className="ax-field" value={hint} onChange={(event) => setHint(event.target.value)} /></label></>}
      {!creating && passwordHint && <small>{t('密码提示：', 'Hint: ')}{passwordHint}</small>}
      {error && <p className="ax-inline-error" role="alert">{error}</p>}
    </form>
  </Dialog>;
}
