import { useCallback, useEffect, useRef, useState } from 'react';
import { isTauri } from '@tauri-apps/api/core';
import { Download, ExternalLink, RefreshCw } from 'lucide-react';
import {
  cancelAppUpdate,
  checkForAppUpdate,
  getCachedAppUpdateInfo,
  installAppUpdate,
  listenAppUpdateProgress,
  openUpdateReleasePage,
} from '../../api';
import type { AppUpdateInfo, AppUpdateProgress } from '../../api';
import { message } from '../common/models';
import { useLanguage } from '../common/useLanguage';

declare const __AEXUS_APP_VERSION__: string;

interface Props {
  disabled: boolean;
  onBusyChange: (busy: boolean) => void;
  onBeforeMutation: () => Promise<void>;
  onNotice: (text: string) => void;
}

function localizeUpdateError(raw: string, t: (zh: string, en: string) => string): string {
  const lower = raw.toLowerCase();
  if (lower.includes('already in progress')) {
    return t('更新任务正在进行中，请稍候。', 'An update is already in progress.');
  }
  if (lower.includes('512 mib') || lower.includes('too large')) {
    return t('安装包体积超出安全限制（512 MiB），请前往 GitHub Releases 手动下载。', 'Installer exceeds the 512 MiB safety limit. Download manually from GitHub Releases.');
  }
  if (lower.includes('applications') || lower.includes('writable') || lower.includes('permission') || lower.includes('read-only') || lower.includes('translocat')) {
    return t('请先将应用移至“应用程序 (Applications)”目录，或前往 GitHub 手动更新。', 'Move the app to Applications first, or download manually from GitHub.');
  }
  if (lower.includes('platform') || lower.includes('unsupported os') || lower.includes('no asset')) {
    return t('当前系统平台暂不支持一键覆盖更新，请前往 GitHub Releases 手动下载。', 'In-place update is unavailable for this platform. Download from GitHub Releases.');
  }
  if (lower.includes('rate limit') || lower.includes('403')) {
    return t('GitHub API 请求受限，请稍后重试或前往 Releases 手动下载。', 'GitHub API rate-limited. Retry later or download from Releases.');
  }
  if (lower.includes('http ') || lower.includes('status 4') || lower.includes('status 5')) {
    return t(`更新服务器响应异常（${raw}），请稍后重试或手动下载。`, `Update server error (${raw}). Retry later or download manually.`);
  }
  if (lower.includes('timeout') || lower.includes('timed out') || lower.includes('dns') || lower.includes('connect') || lower.includes('network')) {
    return t('无法连接到更新服务器，请检查网络连接后重试。', 'Unable to reach update server. Check your connection and retry.');
  }
  if (lower.includes('checksum') || lower.includes('sha-256') || lower.includes('sha256')) {
    return t('安装包完整性校验失败，已中止更新。请重试或手动下载。', 'Installer checksum verification failed. Please retry or download manually.');
  }
  return raw;
}
function formatBytes(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return '0 MB';
  const mb = bytes / (1024 * 1024);
  if (mb >= 1) return `${mb.toFixed(1)} MB`;
  return `${Math.max(1, Math.round(bytes / 1024))} KB`;
}

export function UpdateSection({ disabled, onBusyChange, onBeforeMutation, onNotice }: Props) {
  const t = useLanguage();
  const desktop = isTauri();
  const [info, setInfo] = useState<AppUpdateInfo | null>(() => getCachedAppUpdateInfo());
  const [checking, setChecking] = useState(false);
  const [updating, setUpdating] = useState(false);
  const [progress, setProgress] = useState<AppUpdateProgress | null>(null);
  const [error, setError] = useState('');
  const updatingRef = useRef(false);
  const restartingRef = useRef(false);
  const restartWatchdogRef = useRef<number | null>(null);
  const onBusyChangeRef = useRef(onBusyChange);
  onBusyChangeRef.current = onBusyChange;

  useEffect(() => () => {
    if (restartWatchdogRef.current !== null) {
      window.clearTimeout(restartWatchdogRef.current);
      restartWatchdogRef.current = null;
    }
    if (updatingRef.current && !restartingRef.current) {
      onBusyChangeRef.current(false);
    }
  }, []);

  const runCheck = useCallback(async (force: boolean) => {
    if (!desktop) return;
    setChecking(true);
    setError('');
    try {
      const next = await checkForAppUpdate({ force });
      setInfo(next);
      window.dispatchEvent(new CustomEvent('aexus:update-checked', { detail: next }));
    } catch (failure) {
      setError(message(failure));
    } finally {
      setChecking(false);
    }
  }, [desktop]);

  useEffect(() => {
    if (!desktop) return;
    let active = true;
    if (!getCachedAppUpdateInfo()) {
      void runCheck(false);
    }
    const unlisten = listenAppUpdateProgress((event) => {
      if (!active) return;
      setProgress(event);
    });
    return () => {
      active = false;
      void unlisten.then((release) => release(), () => undefined);
    };
  }, [desktop, runCheck]);

  const startInstall = async (force: boolean) => {
    if (!desktop || updating || checking) return;
    setError('');
    updatingRef.current = true;
    restartingRef.current = false;
    setUpdating(true);
    onBusyChange(true);
    setProgress({ stage: 'checking', downloadedBytes: 0, totalBytes: null, percent: null, message: null });
    try {
      await onBeforeMutation();
      const result = await installAppUpdate(force);
      if (result.status === 'cancelled') {
        updatingRef.current = false;
        onNotice(t('已取消更新', 'Update cancelled'));
        setProgress(null);
        setUpdating(false);
        onBusyChange(false);
      } else if (result.status === 'up_to_date') {
        updatingRef.current = false;
        onNotice(t('当前已是最新版本', 'Already up to date'));
        setProgress(null);
        setUpdating(false);
        onBusyChange(false);
        void runCheck(true);
      } else if (result.status === 'restarting') {
        restartingRef.current = true;
        // Guard against any edge case where OS/window prevented process exit so Settings never traps the user.
        if (restartWatchdogRef.current !== null) window.clearTimeout(restartWatchdogRef.current);
        restartWatchdogRef.current = window.setTimeout(() => {
          restartWatchdogRef.current = null;
          updatingRef.current = false;
          restartingRef.current = false;
          setUpdating(false);
          setProgress(null);
          onBusyChangeRef.current(false);
          onNotice(t('更新已准备就绪，请手动退出并重新打开应用以完成安装。', 'Update is ready. Quit and reopen the app to finish installing.'));
        }, 8000);
      }
      // When status === 'restarting', keep the busy state visible while the app exits and relaunches.
    } catch (failure) {
      updatingRef.current = false;
      setError(message(failure));
      setProgress(null);
      setUpdating(false);
      onBusyChange(false);
    }
  };

  const cancelInstall = () => {
    void cancelAppUpdate().catch(() => undefined);
  };

  const openRelease = () => {
    void openUpdateReleasePage(info?.releaseUrl).catch((failure: unknown) => setError(message(failure)));
  };

  const currentVersion = info?.currentVersion ?? __AEXUS_APP_VERSION__;
  const stageLabel = (() => {
    if (!progress) return '';
    switch (progress.stage) {
      case 'checking': return t('正在连接 GitHub Releases…', 'Contacting GitHub Releases…');
      case 'downloading': {
        const pct = progress.percent !== null ? ` (${progress.percent}%)` : '';
        if (progress.totalBytes && progress.totalBytes > 0) {
          return t(
            `正在下载 ${formatBytes(progress.downloadedBytes)} / ${formatBytes(progress.totalBytes)}${pct}`,
            `Downloading ${formatBytes(progress.downloadedBytes)} / ${formatBytes(progress.totalBytes)}${pct}`,
          );
        }
        return t(
          `正在下载 ${formatBytes(progress.downloadedBytes)}…`,
          `Downloading ${formatBytes(progress.downloadedBytes)}…`,
        );
      }
      case 'verifying': return t('正在校验 SHA-256 文件完整性…', 'Verifying SHA-256 checksum…');
      case 'preparing': return t('正在校验并准备新版本安装包…', 'Validating and staging update…');
      case 'backing_up': return t('正在保存数据并创建更新前安全备份…', 'Saving workspace and creating safety backup…');
      case 'installing': return t('正在覆盖安装新版本…', 'Applying update…');
      case 'restarting': return t('更新完成，正在自动重启…', 'Update ready, restarting…');
      case 'cancelled': return t('已取消更新', 'Update cancelled');
      default: return progress.message ?? t('正在更新…', 'Updating…');
    }
  })();

  const statusText = (() => {
    if (!desktop) return t('仅桌面端支持一键更新', 'Desktop app required for one-click updates');
    if (checking) return t('正在检查更新…', 'Checking for updates…');
    if (info?.hasUpdate) {
      const size = info.sizeBytes ? ` · ${formatBytes(info.sizeBytes)}` : '';
      return t(`发现新版本 v${info.latestVersion}${size}`, `Update v${info.latestVersion} available${size}`);
    }
    if (info) return t('已是最新版本', 'Up to date');
    return t('尚未检查', 'Not checked yet');
  })();

  return <>
    <div className="ax-setting-row ax-update-row">
      <div className="ax-update-meta">
        <span>{t('当前版本', 'Current Version')} v{currentVersion}</span>
        <span className={'ax-update-status' + (info?.hasUpdate ? ' is-available' : '')} role="status">{statusText}</span>
      </div>
      <div className="ax-setting-control ax-update-actions">
        {desktop ? (
          updating ? (
            progress?.stage === 'downloading' || progress?.stage === 'checking' ? (
              <button type="button" className="ax-button" onClick={cancelInstall}>
                {t('取消', 'Cancel')}
              </button>
            ) : null
          ) : (
            <>
              {info?.hasUpdate && info.canInstallInPlace && (
                <button type="button" className="ax-button ax-button-primary" disabled={disabled || checking}
                  onClick={() => void startInstall(false)}>
                  <Download size={12} aria-hidden="true" />
                  {t('一键更新并重启', 'Update & Restart')}
                </button>
              )}
              <button type="button" className="ax-button" disabled={disabled || checking}
                onClick={() => void runCheck(true)}>
                <RefreshCw size={11} className={checking ? 'ax-spin' : undefined} aria-hidden="true" />
                {t('检查更新', 'Check')}
              </button>
            </>
          )
        ) : (
          <button type="button" className="ax-button" onClick={openRelease}>
            <ExternalLink size={12} aria-hidden="true" />
            {t('前往 GitHub 下载', 'Open GitHub Releases')}
          </button>
        )}
      </div>
    </div>

    {updating && progress && (
      <div className="ax-setting-row ax-update-progress-row" aria-live="polite">
        <div className="ax-update-progress-wrap">
          <div className="ax-update-progress-label">{stageLabel}</div>
          <div className="ax-update-progress-track" role="progressbar"
            aria-valuemin={0} aria-valuemax={100}
            aria-valuenow={progress.percent ?? undefined}>
            <div className={'ax-update-progress-fill' + (progress.percent === null ? ' is-indeterminate' : '')}
              style={progress.percent !== null ? { width: `${progress.percent}%` } : undefined} />
          </div>
        </div>
      </div>
    )}

    {(error || (info?.hasUpdate && !info.canInstallInPlace && info.installBlockReason)) && (
      <div className="ax-setting-row ax-update-error-row">
        <div className={error ? 'ax-inline-error' : 'ax-muted'} role={error ? 'alert' : 'status'}>
          {error ? localizeUpdateError(error, t) : localizeUpdateError(info?.installBlockReason ?? '', t)}
        </div>
        <div className="ax-setting-control">
          <button type="button" className="ax-button" onClick={openRelease}>
            <ExternalLink size={11} aria-hidden="true" />
            {t('手动下载', 'GitHub')}
          </button>
        </div>
      </div>
    )}

    <div className="ax-setting-row ax-update-caption-row">
      <p className="ax-update-caption">
        {t(
          '直接拉取 GitHub 正式安装包并校验 SHA-256；仅覆盖程序文件，笔记、多维表与附件完整保留（更新前自动备份数据库）。',
          'Pulls and SHA-256 verifies the official GitHub installer. Only the app binary is replaced; notes, databases, and attachments stay intact with an automatic pre-update backup.',
        )}
      </p>
    </div>
  </>;
}
