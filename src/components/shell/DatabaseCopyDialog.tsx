import { useEffect, useId, useRef, useState } from 'react';
import { isTauri } from '@tauri-apps/api/core';
import { getWorkspaceImportAvailability, importWorkspaceCopy, pickWorkspaceDatabase } from '../../api/workspace-import';
import type { WorkspaceDatabaseSelection, WorkspaceImportAvailability, WorkspaceImportSummary } from '../../api/workspace-import';
import { withWorkspaceWriteBarrier } from '../../store';
import { Dialog } from '../common/Dialog';
import { message } from '../common/models';
import { useLanguage } from '../common/useLanguage';
import './DatabaseCopy.css';

interface Options {
  active: boolean;
  busy: boolean;
  setBusy: (busy: boolean) => void;
  onError: (value: string) => void;
}

function committedCopy(result: WorkspaceImportSummary): boolean {
  if (result?.imported !== true || result.schemaVersion !== 7) return false;
  const { sourcePath, path, workspacePath, attachmentsPath, noteCount, attachmentFiles } = result;
  return [sourcePath, path, workspacePath, attachmentsPath].every(value => typeof value === 'string' && !!value.trim())
    && path !== sourcePath && Number.isSafeInteger(noteCount) && noteCount >= 0
    && Number.isSafeInteger(attachmentFiles) && attachmentFiles >= 0;
}

type Step = { kind: 'review'; selection: WorkspaceDatabaseSelection; generation: number }
  | { kind: 'complete'; result: WorkspaceImportSummary }
  | { kind: 'error'; sourcePath: string; detail: string };

export function useDatabaseCopy({ active, busy, setBusy, onError }: Options) {
  const t = useLanguage();
  const descriptionId = useId();
  const [availability, setAvailability] = useState<WorkspaceImportAvailability | null>(null);
  const [step, setStep] = useState<Step | null>(null);
  const [working, setWorking] = useState(false);
  const pending = useRef(false);
  const generation = useRef(0);

  useEffect(() => {
    if (!active) return;
    const check = () => {
      const current = ++generation.current;
      setAvailability(null);
      if (!pending.current) setStep(previous => previous?.kind === 'review' ? null : previous);
      void getWorkspaceImportAvailability().then(status => {
        if (current === generation.current) setAvailability(status);
      }).catch((failure: unknown) => {
        if (current === generation.current) setAvailability({ available: false, reason: message(failure) });
      });
    };
    check();
    window.addEventListener('aexus:store-replaced', check);
    return () => { generation.current += 1; window.removeEventListener('aexus:store-replaced', check); };
  }, [active]);

  const available = isTauri() && availability?.available === true;
  const select = async () => {
    if (!available || busy || pending.current) return;
    const current = generation.current;
    pending.current = true;
    setBusy(true);
    onError('');
    try {
      const selection = await withWorkspaceWriteBarrier(pickWorkspaceDatabase);
      if (current !== generation.current || !selection) return;
      if (!selection.sourcePath?.trim() || !selection.token?.trim()) {
        throw new Error(t('无法确认所选数据库的位置。', 'Could not identify the selected database.'));
      }
      setStep({ kind: 'review', selection, generation: current });
    } catch (failure) { onError(message(failure)); }
    finally { pending.current = false; setBusy(false); }
  };

  const confirm = async () => {
    if (step?.kind !== 'review' || pending.current || busy) return;
    const { selection, generation: current } = step;
    pending.current = true;
    setWorking(true);
    try {
      const result = await withWorkspaceWriteBarrier(() => {
        if (current !== generation.current) throw new Error(t('工作区已变更，请重新选择数据库。', 'Workspace changed. Select the database again.'));
        // Only the single-use picker token crosses IPC. The host owns the destination.
        return importWorkspaceCopy(selection);
      });
      if (!committedCopy(result)) {
        setStep({ kind: 'error', sourcePath: selection.sourcePath,
          detail: t('未能确认切换结果。请先检查当前工作区，再决定是否重新导入。', 'Could not confirm the switch. Check the active workspace before importing again.') });
        return;
      }
      // The native store-replaced event owns the session reset, settings and list refresh.
      setStep({ kind: 'complete', result });
    } catch (failure) {
      setStep({ kind: 'error', sourcePath: selection.sourcePath, detail: message(failure) });
    } finally { pending.current = false; setWorking(false); }
  };

  const description = !isTauri()
    ? t('请在桌面应用中选择 SQLite 文件。', 'Choose a SQLite file in the desktop app.')
    : !availability ? t('正在检查是否可导入…', 'Checking availability…')
      : available ? t('复制到新工作区并打开，保留源文件和当前工作区。', 'Open a new workspace and keep the source and current workspace intact.')
        : availability.reason || t('当前工作区不支持导入数据库副本。', 'This workspace cannot import a database copy.');
  const entry = <div className="ax-setting-row ax-database-copy-row">
    <div><span>{t('兼容的 SQLite 数据库', 'Compatible SQLite database')}</span><p id={descriptionId}>{description}</p></div>
    <div className="ax-setting-control">
      <button type="button" className="ax-button" disabled={!available || busy} aria-describedby={descriptionId}
        onClick={() => void select()}>{t('导入兼容数据库副本…', 'Import Compatible Database Copy…')}</button>
    </div>
  </div>;

  if (!step) return { entry, dialog: null };
  const close = () => { if (!pending.current) setStep(null); };
  const source = step.kind === 'review' ? step.selection.sourcePath
    : step.kind === 'complete' ? step.result.sourcePath : step.sourcePath;
  const title = step.kind === 'review' ? t('导入兼容数据库副本', 'Import Compatible Database Copy')
    : step.kind === 'complete' ? t('已打开数据库副本', 'Database Copy Opened') : t('导入未确认', 'Import Not Confirmed');
  const dialog = <Dialog key={step.kind} title={title} className="ax-database-copy-dialog" busy={working}
    onClose={close} footer={<>
      <button type="button" className="ax-button" disabled={working} data-autofocus onClick={close}>
        {step.kind === 'review' ? t('取消', 'Cancel') : t('关闭', 'Close')}
      </button>
      {step.kind === 'review' && <button type="button" className="ax-button ax-primary" disabled={working}
        onClick={() => void confirm()}>{working ? t('正在验证并复制…', 'Verifying and copying…') : t('导入并打开副本', 'Import and Open Copy')}</button>}
    </>}>
    {step.kind === 'review' && <p className="ax-dialog-description">
      {t('验证所选数据库后，应用会复制笔记和附件并切换到新的工作区。源文件与当前工作区都会保留。',
        'After verifying the database, the app will copy its notes and attachments and switch to a new workspace. The original file and current workspace will be preserved.')}
    </p>}
    {step.kind === 'complete' && <p className="ax-dialog-description" role="status">
      {t('已切换到新的工作区。加锁笔记需要重新解锁。', 'The new workspace is open. Locked notes must be unlocked again.')}
    </p>}
    {step.kind === 'error' && <p className="ax-inline-error" role="alert">{step.detail}</p>}
    <dl>
      <div><dt>{t('源数据库', 'Source')}</dt><dd dir="auto">{source}</dd></div>
      {step.kind === 'review' && <div><dt>{t('目标', 'Destination')}</dt>
        <dd>{t('应用数据目录中的新工作区，含独立的数据库和附件文件夹。', 'A new workspace in the app data directory, with its own database and attachments folder.')}</dd></div>}
      {step.kind === 'complete' && <>
        <div><dt>{t('新工作区', 'Workspace')}</dt><dd dir="auto">{step.result.workspacePath}</dd></div>
        <div><dt>{t('数据库副本', 'Copy')}</dt><dd dir="auto">{step.result.path}</dd></div>
        <div><dt>{t('附件文件夹', 'Attachments')}</dt><dd dir="auto">{step.result.attachmentsPath}</dd></div>
        <div><dt>{t('笔记记录', 'Note records')}</dt><dd>{step.result.noteCount.toLocaleString()}</dd></div>
        <div><dt>{t('附件文件', 'Attachment files')}</dt><dd>{step.result.attachmentFiles.toLocaleString()}</dd></div>
      </>}
    </dl>
    {step.kind === 'review' && <p className="ax-copy-detail">
      {t('仅支持兼容的 Aexus-Note v7 数据库。加锁笔记不会自动解锁。', 'Only compatible Aexus-Note v7 databases are supported. Locked notes stay locked.')}
    </p>}
  </Dialog>;
  return { entry, dialog };
}
