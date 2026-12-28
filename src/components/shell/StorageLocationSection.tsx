import { useCallback, useEffect, useRef, useState } from 'react';
import { isTauri } from '@tauri-apps/api/core';
import { FolderInput, FolderOpen, RotateCcw } from 'lucide-react';
import {
  applyStorageDirectory,
  getWorkspaceStorageInfo,
  pickStorageDirectory,
  prepareResetStorageDirectory,
  revealStorageDirectory,
} from '../../api/workspace-storage';
import type {
  StorageChangeSummary,
  StorageDirectoryPick,
  WorkspaceStorageInfo,
} from '../../api/workspace-storage';
import { withWorkspaceWriteBarrier } from '../../store';
import { Dialog } from '../common/Dialog';
import { isMac, message } from '../common/models';
import { useLanguage } from '../common/useLanguage';

interface Options {
  active: boolean;
  busy: boolean;
  setBusy: (busy: boolean) => void;
  onError: (value: string) => void;
  onNotice: (value: string) => void;
}

type Step =
  | { kind: 'review'; pick: StorageDirectoryPick; generation: number; isReset: boolean }
  | { kind: 'complete'; result: StorageChangeSummary }
  | { kind: 'error'; targetDir: string; detail: string };

function formatBytes(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return '0 B';
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
}

export function useStorageLocation({ active, busy, setBusy, onError, onNotice }: Options) {
  const t = useLanguage();
  const [info, setInfo] = useState<WorkspaceStorageInfo | null>(null);
  const [loadError, setLoadError] = useState('');
  const [step, setStep] = useState<Step | null>(null);
  const [cleanupSource, setCleanupSource] = useState(false);
  const [working, setWorking] = useState(false);
  const pending = useRef(false);
  const generation = useRef(0);

  const loadInfo = useCallback(() => {
    const current = ++generation.current;
    setLoadError('');
    if (!pending.current) {
      setStep((previous) => (previous?.kind === 'review' ? null : previous));
    }
    void getWorkspaceStorageInfo()
      .then((next) => {
        if (current === generation.current) setInfo(next);
      })
      .catch((failure: unknown) => {
        if (current === generation.current) setLoadError(message(failure));
      });
  }, []);

  useEffect(() => {
    if (!active) return;
    loadInfo();
    const onReplaced = () => loadInfo();
    window.addEventListener('aexus:store-replaced', onReplaced);
    return () => {
      generation.current += 1;
      window.removeEventListener('aexus:store-replaced', onReplaced);
    };
  }, [active, loadInfo]);

  const available = isTauri() && info?.available === true;
  const canReset = available && (info?.mode === 'custom' || info?.mode === 'imported');

  const handleOpenFolder = async () => {
    if (!isTauri() || busy || pending.current) return;
    onError('');
    try {
      await revealStorageDirectory();
    } catch (failure) {
      onError(message(failure));
    }
  };

  const handlePickFolder = async () => {
    if (!available || busy || pending.current) return;
    const current = generation.current;
    pending.current = true;
    setBusy(true);
    onError('');
    try {
      const pick = await withWorkspaceWriteBarrier(pickStorageDirectory);
      if (current !== generation.current || !pick) return;
      setCleanupSource(false);
      setStep({ kind: 'review', pick, generation: current, isReset: false });
    } catch (failure) {
      onError(message(failure));
    } finally {
      pending.current = false;
      setBusy(false);
    }
  };

  const handleResetDefault = async () => {
    if (!canReset || busy || pending.current) return;
    const current = generation.current;
    pending.current = true;
    setBusy(true);
    onError('');
    try {
      const pick = await withWorkspaceWriteBarrier(prepareResetStorageDirectory);
      if (current !== generation.current) return;
      setCleanupSource(false);
      setStep({ kind: 'review', pick, generation: current, isReset: true });
    } catch (failure) {
      onError(message(failure));
    } finally {
      pending.current = false;
      setBusy(false);
    }
  };

  const handleConfirm = async () => {
    if (step?.kind !== 'review' || pending.current || busy) return;
    const { pick, generation: current } = step;
    const mode: 'migrate' | 'switch' = pick.hasExistingDatabase ? 'switch' : 'migrate';
    pending.current = true;
    setWorking(true);
    try {
      const result = await withWorkspaceWriteBarrier(() => {
        if (current !== generation.current) {
          throw new Error(t('工作区已变更，请重新选择目录。', 'Workspace changed. Please select the folder again.'));
        }
        return applyStorageDirectory(pick.token, mode, mode === 'migrate' && cleanupSource);
      });
      setStep({ kind: 'complete', result });
      onNotice(
        mode === 'migrate'
          ? t('数据目录迁移完成', 'Data storage directory migrated')
          : t('已切换到目标数据目录', 'Switched to target storage directory'),
      );
      loadInfo();
    } catch (failure) {
      setStep({ kind: 'error', targetDir: pick.directory, detail: message(failure) });
    } finally {
      pending.current = false;
      setWorking(false);
    }
  };

  const modeLabel =
    info?.mode === 'custom'
      ? t('自定义目录', 'Custom')
      : info?.mode === 'imported'
        ? t('导入副本', 'Imported Copy')
        : info?.mode === 'external'
          ? t('外部覆写', 'External Override')
          : t('默认目录', 'Default');

  const footprintText = info
    ? info.databaseBytes > 0
      ? t(
          `数据库 ${formatBytes(info.databaseBytes)} · 附件 ${info.attachmentFiles.toLocaleString()} 个文件`,
          `Database ${formatBytes(info.databaseBytes)} · ${info.attachmentFiles.toLocaleString()} attachment files`,
        )
      : t(
          `附件 ${info.attachmentFiles.toLocaleString()} 个文件`,
          `${info.attachmentFiles.toLocaleString()} attachment files`,
        )
    : t('正在读取存储信息…', 'Loading storage details…');

  const hintText = !isTauri()
    ? t('请在桌面应用中更改或迁移本地数据存储目录。', 'Change or migrate the local data directory in the desktop app.')
    : loadError
      ? loadError
      : info && !info.available
        ? info.reason || t('当前启动模式不支持更改数据目录。', 'Changing the storage directory is unavailable in this mode.')
        : t(
            '支持将笔记数据库与附件无损迁移到自定义文件夹（如其他磁盘或云盘目录），或直接切换到已有笔记库。',
            'Move your database and attachments to any folder (such as another drive or sync folder), or switch to an existing library.',
          );

  const openFolderLabel = isMac() ? t('在访达中打开', 'Show in Finder') : t('打开目录', 'Open Folder');

  const entry = (
    <>
      <div className="ax-setting-row ax-storage-info-row">
        <div className="ax-storage-header">
          <div className="ax-storage-title-wrap">
            <span>{t('当前存储目录', 'Current Storage Folder')}</span>
            <span className={`ax-storage-badge is-${info?.mode ?? 'default'}`}>{modeLabel}</span>
          </div>
          <span className="ax-storage-stats">{footprintText}</span>
        </div>
        <div className="ax-storage-path-box" title={info?.currentDir || ''}>
          <code dir="auto">{info?.currentDir || t('加载中…', 'Loading…')}</code>
        </div>
      </div>
      <div className="ax-setting-row ax-storage-actions-row">
        <div className="ax-storage-hint">
          <p className={loadError ? 'ax-inline-error' : undefined}>{hintText}</p>
        </div>
        <div className="ax-setting-control ax-storage-buttons">
          {isTauri() && (
            <button
              type="button"
              className="ax-button ax-storage-btn"
              disabled={busy || !info?.currentDir}
              onClick={() => void handleOpenFolder()}
            >
              <FolderOpen size={13} aria-hidden="true" />
              {openFolderLabel}
            </button>
          )}
          <button
            type="button"
            className="ax-button ax-button-primary ax-storage-btn"
            disabled={!available || busy}
            onClick={() => void handlePickFolder()}
          >
            <FolderInput size={13} aria-hidden="true" />
            {t('更改目录…', 'Change Folder…')}
          </button>
          {canReset && (
            <button
              type="button"
              className="ax-button ax-storage-btn"
              disabled={busy}
              onClick={() => void handleResetDefault()}
            >
              <RotateCcw size={13} aria-hidden="true" />
              {t('恢复默认', 'Reset Default')}
            </button>
          )}
        </div>
      </div>
    </>
  );

  if (!step) return { entry, dialog: null };

  const close = () => {
    if (!pending.current) setStep(null);
  };

  let title = '';
  if (step.kind === 'review') {
    if (step.pick.hasExistingDatabase) {
      title = step.isReset
        ? t('切换回默认数据目录', 'Switch Back to Default Folder')
        : t('切换到已有笔记库', 'Switch to Existing Library');
    } else {
      title = step.isReset
        ? t('迁移回默认数据目录', 'Move Data Back to Default Folder')
        : t('迁移数据到新目录', 'Move Data to New Folder');
    }
  } else if (step.kind === 'complete') {
    title =
      step.result.mode === 'migrate'
        ? t('数据目录迁移完成', 'Storage Directory Migrated')
        : t('数据目录已切换', 'Storage Directory Switched');
  } else {
    title = t('更改数据目录失败', 'Storage Change Failed');
  }

  const dialog = (
    <Dialog
      key={step.kind}
      title={title}
      className="ax-database-copy-dialog ax-storage-dialog"
      busy={working}
      onClose={close}
      footer={
        <>
          <button type="button" className="ax-button" disabled={working} data-autofocus onClick={close}>
            {step.kind === 'review' ? t('取消', 'Cancel') : t('关闭', 'Close')}
          </button>
          {step.kind === 'review' && (
            <button
              type="button"
              className="ax-button ax-primary"
              disabled={working}
              onClick={() => void handleConfirm()}
            >
              {working
                ? step.pick.hasExistingDatabase
                  ? t('正在切换…', 'Switching…')
                  : t('正在迁移并校验…', 'Migrating & verifying…')
                : step.pick.hasExistingDatabase
                  ? t('切换到此目录', 'Switch to Folder')
                  : t('迁移并切换', 'Migrate & Switch')}
            </button>
          )}
        </>
      }
    >
      {step.kind === 'review' && !step.pick.hasExistingDatabase && (
        <>
          <p className="ax-dialog-description">
            {t(
              '应用会将当前 SQLite 数据库及全部附件完整复制并校验到目标目录，校验通过后立即切换生效，无需重启软件。',
              'The app will copy and integrity-check your SQLite database and attachments into the target folder, then switch immediately without restarting.',
            )}
          </p>
          <dl>
            <div>
              <dt>{t('当前目录', 'Current')}</dt>
              <dd dir="auto">{info?.currentDir || '-'}</dd>
            </div>
            <div>
              <dt>{t('目标目录', 'Target')}</dt>
              <dd dir="auto">{step.pick.directory}</dd>
            </div>
            <div>
              <dt>{t('数据规模', 'Data Size')}</dt>
              <dd>{footprintText}</dd>
            </div>
          </dl>
          <label className="ax-storage-cleanup-option">
            <input
              type="checkbox"
              checked={cleanupSource}
              disabled={working}
              onChange={(event) => setCleanupSource(event.target.checked)}
            />
            <span>
              {t(
                '迁移并验证成功后，自动删除原目录中的旧数据库与附件副本',
                'Delete old database and attachment copies from the previous folder after verification',
              )}
            </span>
          </label>
          <p className="ax-copy-detail">
            {t(
              '默认保留原目录文件作为安全备份。若开启自动清理，仅删除原目录的数据库与 Attachments 文件夹，不会影响其他文件。',
              'Previous files are kept as a backup by default. Enabling cleanup only removes the old database and Attachments folder.',
            )}
          </p>
        </>
      )}

      {step.kind === 'review' && step.pick.hasExistingDatabase && (
        <>
          <p className="ax-dialog-description">
            {t(
              '检测到目标目录中已存在兼容的 Aexus-Note 数据库。为防止覆盖数据，应用将直接切换到该笔记库，并完整保留当前目录的数据。',
              'A compatible Aexus-Note database was detected in this folder. To prevent overwriting data, the app will switch directly to it and keep your current folder intact.',
            )}
          </p>
          <dl>
            <div>
              <dt>{t('目标目录', 'Target')}</dt>
              <dd dir="auto">{step.pick.directory}</dd>
            </div>
            <div>
              <dt>{t('数据库文件', 'Database')}</dt>
              <dd dir="auto">{step.pick.databasePath}</dd>
            </div>
            <div>
              <dt>{t('已有笔记', 'Notes')}</dt>
              <dd>{(step.pick.existingNoteCount ?? 0).toLocaleString()}</dd>
            </div>
            <div>
              <dt>{t('文件体积', 'Size')}</dt>
              <dd>
                {formatBytes(step.pick.existingDatabaseBytes ?? 0)}
                {step.pick.existingAttachmentFiles > 0
                  ? t(
                      ` · ${step.pick.existingAttachmentFiles.toLocaleString()} 个附件`,
                      ` · ${step.pick.existingAttachmentFiles.toLocaleString()} attachments`,
                    )
                  : ''}
              </dd>
            </div>
          </dl>
          <p className="ax-copy-detail">
            {t(
              '切换后加锁笔记需要重新解锁。你随时可以在设置中切回其他目录或恢复默认目录。',
              'Locked notes must be unlocked again after switching. You can switch back or reset to default at any time.',
            )}
          </p>
        </>
      )}

      {step.kind === 'complete' && (
        <>
          <p className="ax-dialog-description" role="status">
            {step.result.mode === 'migrate'
              ? t(
                  '笔记数据库与附件已成功迁移并切换生效。下次启动将自动使用此目录。',
                  'Your database and attachments are now active in the new folder and will be used automatically on future launches.',
                )
              : t(
                  '已成功切换到目标数据目录。加锁笔记需要重新解锁。',
                  'Switched to the target storage folder. Locked notes must be unlocked again.',
                )}
          </p>
          <dl>
            <div>
              <dt>{t('当前目录', 'Folder')}</dt>
              <dd dir="auto">{step.result.directory}</dd>
            </div>
            <div>
              <dt>{t('数据库', 'Database')}</dt>
              <dd dir="auto">{step.result.databasePath}</dd>
            </div>
            <div>
              <dt>{t('笔记记录', 'Notes')}</dt>
              <dd>{step.result.noteCount.toLocaleString()}</dd>
            </div>
            <div>
              <dt>{t('附件文件', 'Attachments')}</dt>
              <dd>{step.result.attachmentFiles.toLocaleString()}</dd>
            </div>
            {step.result.mode === 'migrate' && (
              <div>
                <dt>{t('原目录旧文件', 'Previous Files')}</dt>
                <dd>
                  {step.result.cleanedSource
                    ? t('已安全清理', 'Cleaned up')
                    : step.result.cleanupWarning
                      ? t(`未完全清理：${step.result.cleanupWarning}`, `Cleanup warning: ${step.result.cleanupWarning}`)
                      : t('已保留作为备份', 'Preserved as backup')}
                </dd>
              </div>
            )}
          </dl>
        </>
      )}

      {step.kind === 'error' && (
        <>
          <p className="ax-inline-error" role="alert">
            {step.detail}
          </p>
          <dl>
            <div>
              <dt>{t('目标目录', 'Target')}</dt>
              <dd dir="auto">{step.targetDir}</dd>
            </div>
          </dl>
          <p className="ax-copy-detail">
            {t(
              '原工作区未受影响，请检查目录读写权限后重试。',
              'Your current workspace is untouched. Check folder permissions and try again.',
            )}
          </p>
        </>
      )}
    </Dialog>
  );

  return { entry, dialog };
}
