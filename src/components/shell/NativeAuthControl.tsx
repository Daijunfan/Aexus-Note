import { useState } from 'react';
import { disableNativeAuth, enableNativeAuth } from '../../api';
import type { NativeAuthStatus } from '../../api';
import { PasswordDialog } from '../notes/PasswordDialog';
import { useLanguage } from '../common/useLanguage';
import { message } from '../common/models';
interface Props { status: NativeAuthStatus | null; error: string | null; loading: boolean; onReload: () => Promise<void>; onBeforeMutation: () => Promise<void>; }
export function NativeAuthControl({ status, error, loading, onReload, onBeforeMutation }: Props) {
  const t = useLanguage();
  const [enroll, setEnroll] = useState(false), [busy, setBusy] = useState(false), [cleanupPending, setCleanupPending] = useState(false), [failure, setFailure] = useState('');
  const method = status?.method === 'touchId' ? t('触控 ID', 'Touch ID') : status?.method === 'windowsHello' ? 'Windows Hello' : t('系统认证', 'System Authentication');
  const changed = async () => { window.dispatchEvent(new Event('aexus:settings-changed')); window.dispatchEvent(new Event('aexus:auth-changed')); await onReload(); };
  const disable = async () => {
    setBusy(true); setFailure('');
    try { await onBeforeMutation(); const result = await disableNativeAuth(); setCleanupPending(!result.credentialRemoved); await changed(); }
    catch (value) { setFailure(message(value)); } finally { setBusy(false); }
  };
  if (!status?.supported && !error) return null;
  const availability = status?.availability;
  const detail = availability === 'notConfigured' ? t('请先在系统设置中配置认证。', 'Set up authentication in system settings first.')
    : availability === 'lockedOut' ? t('系统认证暂时锁定，可使用主密码。', 'System authentication is temporarily locked. Use your master password.')
    : availability === 'notPresent' ? t('此设备没有可用的认证硬件。', 'No supported authentication hardware is available.')
    : availability === 'disabledByPolicy' ? t('系统当前禁用了此认证方式。', 'This authentication method is disabled by the system.')
    : availability === 'busy' ? t('系统认证正在使用中。', 'System authentication is busy.')
    : !status?.available ? t('系统认证当前不可用。', 'System authentication is unavailable.')
    : t('使用系统认证解锁已锁定的笔记。', 'Use system authentication to unlock locked notes.');
  return <><div className="ax-setting-row"><div><span>{t('使用 ', 'Use ')}{method}</span><small>{detail}</small></div><div className="ax-setting-control"><input type="checkbox" role="switch" aria-label={method} checked={status?.enabled === true} disabled={busy || loading || (!status?.available && !status?.enabled)} onChange={(event) => { if (event.target.checked) setEnroll(true); else void disable(); }} /></div></div>
    {(error || failure || cleanupPending) && <div className="ax-native-auth-message">{(error || failure) && <p className="ax-inline-error" role="alert">{failure || error}</p>}{cleanupPending && <p>{t('已关闭系统解锁，保存的凭据尚未移除。', 'System unlock is off. The saved credential has not been removed yet.')}</p>}<button type="button" className="ax-button" disabled={busy} onClick={() => { if (cleanupPending) void disable(); else void onReload(); }}>{t('重试', 'Retry')}</button></div>}
    {enroll && <PasswordDialog mode="unlock" title={t('启用 ', 'Enable ')+method} onClose={() => setEnroll(false)} onSubmit={async (password) => { await onBeforeMutation(); await enableNativeAuth(password); setCleanupPending(false); await changed(); }} />}
  </>;
}
