import { useEffect, useId, useState } from 'react';
import { isTauri } from '@tauri-apps/api/core';
import { listen } from '@tauri-apps/api/event';
import type { CSSProperties, KeyboardEvent as ReactKeyboardEvent, ReactNode } from 'react';
import { Check, FileText, HardDrive, Lock, Settings as SettingsIcon } from 'lucide-react';
import { Dialog, ConfirmDialog } from '../common/Dialog';
import { PasswordDialog } from '../notes/PasswordDialog';
import { useMasterPassword } from '../notes/useMasterPassword';
import { enableNativeAuth, request } from '../../api';
import type { NativeAuthStatus } from '../../api';
import { NativeAuthControl } from './NativeAuthControl';
import { useDatabaseCopy } from './DatabaseCopyDialog';
import { useStorageLocation } from './StorageLocationSection';
import { backupWorkspace, exportAllNotes } from '../common/files';
import { withWorkspaceWriteBarrier } from '../../store';
import { useLanguage } from '../common/useLanguage';
import { isMac, message, primaryKey } from '../common/models';
import type { AppPreferences } from '../common/models';
import { contrastingAccentColor } from '../../styles/theme';
import { SettingsPicker, SettingsSlider } from './SettingsControls';
import { UpdateSection } from './UpdateSection';
import './settings.css';

interface Props {
  standalone?: boolean;
  authentication: {
    status: NativeAuthStatus | null;
    error: string | null;
    loading: boolean;
    reload: () => Promise<void>;
  };
  value: AppPreferences;
  error: string | null;
  onChange: (changes: Record<string, unknown>) => Promise<void>;
  onClose: () => void;
  onChanged: () => void;
  onNotice: (message: string) => void;
  onBeforeMutation: () => Promise<void>;
  onReload: () => Promise<void>;
  onImportFiles: () => Promise<string[]>;
  onImportFolder: () => Promise<string | null>;
  onOpenPassword?: () => Promise<void>;
  onBusyChange?: (busy: boolean) => void;
}

function Row({ title, children }: { title: string; children: ReactNode }) {
  return <div className="ax-setting-row"><div><span>{title}</span></div><div className="ax-setting-control">{children}</div></div>;
}

function Section({ title, children, disabled = false }: { title: string; children: ReactNode; disabled?: boolean }) {
  const heading = useId();
  return <section className="ax-settings-section" aria-labelledby={heading}>
    <h3 id={heading}>{title}</h3>
    <fieldset className="ax-settings-group" aria-labelledby={heading} disabled={disabled}>{children}</fieldset>
  </section>;
}

interface SegmentOption { value: string; label: string; }
function Segmented({ label, value, options, onChange }: {
  label: string; value: string; options: readonly SegmentOption[]; onChange: (value: string) => void;
}) {
  const selectByKey = (event: ReactKeyboardEvent<HTMLButtonElement>, index: number) => {
    let next: number;
    if (event.key === 'ArrowRight' || event.key === 'ArrowDown') next = (index + 1) % options.length;
    else if (event.key === 'ArrowLeft' || event.key === 'ArrowUp') next = (index + options.length - 1) % options.length;
    else if (event.key === 'Home') next = 0;
    else if (event.key === 'End') next = options.length - 1;
    else return;
    event.preventDefault(); event.stopPropagation();
    const option = options[next];
    if (!option) return;
    onChange(option.value);
    event.currentTarget.parentElement?.querySelectorAll<HTMLButtonElement>('[role="radio"]').item(next)?.focus();
  };
  return <div className="ax-settings-segmented" role="radiogroup" aria-label={label}>
    {options.map((option, index) => <button type="button" role="radio" key={option.value}
      aria-checked={value === option.value} tabIndex={value === option.value ? 0 : -1}
      onClick={() => onChange(option.value)} onKeyDown={(event) => selectByKey(event, index)}>{option.label}</button>)}
  </div>;
}

export function SettingsPanel({ standalone = false, authentication, value, error, onChange, onClose, onChanged, onNotice, onBeforeMutation, onReload, onImportFiles, onImportFolder, onOpenPassword, onBusyChange }: Props) {
  const t = useLanguage();
  const panelId = useId();
  const [tab, setTab] = useState(0);
  const [passwordMode, setPasswordMode] = useState<'set' | 'change' | null>(null);
  const [restore, setRestore] = useState(false);
  const [actionError, setActionError] = useState('');
  const [busy, setBusy] = useState(false);
  const [updating, setUpdating] = useState(false);
  const effectiveBusy = busy || updating;
  useEffect(() => { onBusyChange?.(effectiveBusy); }, [effectiveBusy, onBusyChange]);
  const databaseCopy = useDatabaseCopy({ active: tab === 3, busy: effectiveBusy, setBusy, onError: setActionError });
  const storageLocation = useStorageLocation({ active: tab === 3, busy: effectiveBusy, setBusy, onError: setActionError, onNotice });
  const master = useMasterPassword();
  useEffect(() => {
    const replaced = () => { setPasswordMode(null); setRestore(false); setActionError(''); };
    window.addEventListener('aexus:store-replaced', replaced);
    return () => window.removeEventListener('aexus:store-replaced', replaced);
  }, []);
  useEffect(() => {
    const select = (index: number) => {
      if (updating) return false;
      const dialogs = Array.from(document.querySelectorAll('[role="dialog"][aria-modal="true"]'));
      if (standalone ? dialogs.length > 0 : !dialogs.at(-1)?.classList.contains('ax-settings-dialog')) return false;
      if (!Number.isInteger(index) || index < 0 || index > 3) return false;
      setTab(index);
      requestAnimationFrame(() => document.getElementById(panelId + '-tab-' + index)?.focus({ preventScroll: true }));
      return true;
    };
    const key = (event: KeyboardEvent) => {
      if (event.defaultPrevented || event.isComposing || event.keyCode === 229 || event.altKey || event.shiftKey || !primaryKey(event)) return;
      if (select(Number(event.key) - 1)) event.preventDefault();
    };
    window.addEventListener('keydown', key);
    const unlisten = standalone ? listen<number>('aexus://settings-tab', ({ payload }) => select(payload)) : undefined;
    void unlisten?.catch((failure: unknown) => setActionError(message(failure)));
    return () => {
      window.removeEventListener('keydown', key);
      void unlisten?.then(release => release(), () => undefined);
    };
  }, [standalone, panelId, updating]);
  const change = (patch: Record<string, unknown>) => {
    setActionError('');
    void onChange(patch).catch((failure: unknown) => setActionError(message(failure)));
  };
  const run = async (action: () => Promise<unknown>, success: string) => {
    setBusy(true); setActionError('');
    try {
      const result = await withWorkspaceWriteBarrier(action);
      if (result !== false && result !== null && !(Array.isArray(result) && result.length === 0)) {
        onNotice(typeof result === 'string' ? result : success);
      }
    } catch (failure) { setActionError(message(failure)); }
    finally { onChanged(); setBusy(false); }
  };
  const toggle = (key: keyof AppPreferences, label: string) => <input type="checkbox" role="switch"
    checked={value[key] === true} aria-label={label} onChange={(event) => change({ [key]: event.target.checked })} />;
  const biometricLabel = isMac() ? t('使用触控 ID 解锁', 'Unlock with Touch ID')
    : t('使用 Windows Hello 解锁', 'Unlock with Windows Hello');
  const unavailable = isTauri() ? t('此设备不支持系统认证。', 'System authentication is unavailable on this device.')
    : t('系统认证仅在桌面应用中可用。', 'System authentication is only available in the desktop app.');
  const biometricHint = master.configured === true ? unavailable : t('请先设置笔记密码。', 'Set a notes password first.');
  const tabs = [
    { label: t('常规', 'General'), title: t('常规', 'General'), Icon: SettingsIcon },
    { label: t('编辑器', 'Editor'), title: t('编辑器', 'Editor'), Icon: FileText },
    { label: t('笔记锁定', 'Lock'), title: t('笔记锁定', 'Note Lock'), Icon: Lock },
    { label: t('数据', 'Data'), title: t('数据与备份', 'Data & Backup'), Icon: HardDrive },
  ];
  const accents = [
    { hex: '#E5A900', label: t('金色', 'Gold') }, { hex: '#FF9500', label: t('琥珀', 'Amber') },
    { hex: '#007AFF', label: t('蓝色', 'Blue') }, { hex: '#AF52DE', label: t('紫色', 'Purple') },
    { hex: '#FF2D55', label: t('粉色', 'Pink') }, { hex: '#00C7BE', label: t('青色', 'Teal') },
    { hex: '#34C759', label: t('绿色', 'Green') }, { hex: '#636366', label: t('石墨', 'Graphite') },
  ];
  const styles = [
    { value: 'title', label: t('标题', 'Title') }, { value: 'heading', label: t('一级标题', 'Heading') },
    { value: 'subheading', label: t('二级标题', 'Subheading') }, { value: 'body', label: t('正文', 'Body') },
    { value: 'monostyled', label: t('等宽文本', 'Monostyled') }, { value: 'blockQuote', label: t('引用', 'Block Quote') },
    { value: 'checklist', label: t('清单', 'Checklist') }, { value: 'bulletList', label: t('项目符号', 'Bulleted List') },
    { value: 'dashedList', label: t('短横线列表', 'Dashed List') }, { value: 'numberedList', label: t('编号列表', 'Numbered List') },
  ];
  const selectTabByKey = (event: ReactKeyboardEvent<HTMLButtonElement>, index: number) => {
    if (updating) return;
    let next: number;
    if (event.key === 'ArrowRight') next = (index + 1) % tabs.length;
    else if (event.key === 'ArrowLeft') next = (index + tabs.length - 1) % tabs.length;
    else if (event.key === 'Home') next = 0;
    else if (event.key === 'End') next = tabs.length - 1;
    else return;
    event.preventDefault(); setTab(next);
    event.currentTarget.parentElement?.querySelectorAll<HTMLButtonElement>('[role="tab"]').item(next)?.focus();
  };
  const savePassword = async (password: string, options: { oldPassword: string; hint: string }) => {
    if (!passwordMode) return;
    if (master.configured === null || (passwordMode === 'change') !== master.configured) {
      throw new Error(t('请关闭此对话框并重新检查密码状态。', 'Close this dialog and check the password status again.'));
    }
    await withWorkspaceWriteBarrier(async () => {
      await request(passwordMode === 'set' ? 'security.setPassword' : 'security.changePassword',
        passwordMode === 'set' ? { password, hint: options.hint }
          : { oldPassword: options.oldPassword, newPassword: password, hint: options.hint });
      master.reload();
      onNotice(t('密码已保存', 'Password saved'));
      if (value.useBiometricsForLockedNotes && authentication.status?.available) {
        try { await enableNativeAuth(password); }
        catch (failure) { setActionError(t('密码已保存，但系统认证未启用：', 'Password saved, but system authentication was not enabled: ') + message(failure)); }
      }
      window.dispatchEvent(new Event('aexus:auth-changed'));
      window.dispatchEvent(new Event('aexus:settings-changed'));
      onChanged();
    });
  };
  const content = <>
      <div className="ax-settings-tabbar">
        <div className="ax-settings-tabs" role="tablist" aria-label={t('设置', 'Settings')}
          style={{ '--ax-settings-tab-index': tab } as CSSProperties}>
          {tabs.map(({ label, title, Icon }, index) => <button type="button" key={index} role="tab"
            id={panelId + '-tab-' + index} aria-controls={panelId + '-page'} aria-selected={tab === index}
            aria-label={title} tabIndex={tab === index ? 0 : -1} data-autofocus={tab === index || undefined}
            disabled={updating && tab !== index}
            onClick={() => { if (!updating) setTab(index); }} onKeyDown={(event) => selectTabByKey(event, index)}>
            <Icon size={11} aria-hidden="true" />{label}
          </button>)}
        </div>
      </div>
      {(error || actionError) && <div className="ax-settings-alert">
        <p className="ax-inline-error" role="alert">{actionError || error}</p>
        {error && <button type="button" className="ax-button" onClick={() => void onReload().catch((failure: unknown) => setActionError(message(failure)))}>
          {t('重新载入设置', 'Reload Settings')}
        </button>}
      </div>}
      <div key={tab} id={panelId + '-page'} className="ax-settings-page" role="tabpanel"
        aria-labelledby={panelId + '-tab-' + tab}>
        {tab === 0 && <>
          <Section title={t('语言与地区', 'Language')}>
            <Row title={t('界面语言', 'Interface Language')}>
              <Segmented label={t('界面语言', 'Interface Language')} value={value.language === 'zh' ? 'zhHans' : value.language}
                options={[{ value: 'system', label: t('跟随系统', 'System') }, { value: 'zhHans', label: '简体中文' }, { value: 'en', label: 'English' }]}
                onChange={(language) => change({ language })} />
            </Row>
          </Section>
          <Section title={t('外观', 'Appearance')}>
            <Row title={t('主题', 'Theme')}>
              <Segmented label={t('主题', 'Theme')} value={value.appearance}
                options={[{ value: 'system', label: t('跟随系统', 'System') }, { value: 'light', label: t('浅色', 'Light') }, { value: 'dark', label: t('深色', 'Dark') }]}
                onChange={(appearance) => change({ appearance })} />
            </Row>
            <Row title={t('强调色', 'Accent Color')}>
              <div className="ax-settings-accents" role="group" aria-label={t('强调色', 'Accent Color')}>
                {accents.map(({ hex, label }) => <button type="button" key={hex} title={label} aria-label={label}
                  aria-pressed={value.accentColorHex.toUpperCase() === hex} onClick={() => change({ accentColorHex: hex })}>
                  <span style={{ background: hex, color: contrastingAccentColor(hex) }}>
                    {value.accentColorHex.toUpperCase() === hex && <Check size={9} strokeWidth={3} aria-hidden="true" />}
                  </span>
                </button>)}
              </div>
            </Row>
          </Section>
          <Section title={t('笔记列表', 'Note List')}>
            <Row title={t('排序方式', 'Sort By')}>
              <SettingsPicker className="ax-field" aria-label={t('排序方式', 'Sort By')} value={value.defaultSort}
                onChange={(event) => change({ defaultSort: event.target.value })}>
                {[['manual', t('手动', 'Manual')], ['dateEdited', t('编辑日期', 'Date Edited')], ['dateCreated', t('创建日期', 'Date Created')], ['title', t('标题', 'Title')]]
                  .map(([key, label]) => <option key={key} value={key}>{label}</option>)}
              </SettingsPicker>
            </Row>
            <Row title={t('排序方向', 'Sort Order')}>
              <SettingsPicker className="ax-field" aria-label={t('排序方向', 'Sort Order')} disabled={value.defaultSort === 'manual'}
                value={value.sortDirection} onChange={(event) => change({ sortDirection: event.target.value })}>
                <option value="ascending">{t('升序', 'Ascending')}</option><option value="descending">{t('降序', 'Descending')}</option>
              </SettingsPicker>
            </Row>
            <Row title={t('按日期分组', 'Group Notes by Date')}>{toggle('groupByDate', t('按日期分组', 'Group Notes by Date'))}</Row>
          </Section>
          <Section title={t('软件更新', 'Software Update')}>
            <UpdateSection disabled={busy} onBusyChange={setUpdating} onBeforeMutation={onBeforeMutation} onNotice={onNotice} />
          </Section>
        </>}
        {tab === 1 && <>
          <Section title={t('字体与缩放', 'Typography & Zoom')}>
            <Row title={t('新笔记的起始样式', 'New Notes Start With')}>
              <SettingsPicker className="ax-field" aria-label={t('新笔记的起始样式', 'New Notes Start With')} value={value.newNoteStartsWith}
                onChange={(event) => change({ newNoteStartsWith: event.target.value })}>
                {styles.map((style) => <option key={style.value} value={style.value}>{style.label}</option>)}
              </SettingsPicker>
            </Row>
            <Row title={t('正文字号', 'Body Font Size')}>
              <SettingsSlider min={12} max={28} step={1} value={value.defaultFontSize} label={t('正文字号', 'Body Font Size')}
                formatted={Math.round(value.defaultFontSize) + ' pt'} onChange={(defaultFontSize) => change({ defaultFontSize })} />
            </Row>
            <Row title={t('工作区缩放', 'Workspace Zoom')}>
              <SettingsSlider min={.7} max={2} step={.05} value={value.zoomScale} label={t('工作区缩放', 'Workspace Zoom')}
                formatted={Math.round(value.zoomScale * 100) + '%'} onChange={(zoom) => change({ zoomScale: Math.round(zoom * 100) / 100 })} />
            </Row>
            <div className="ax-font-preview" aria-label={t('字体预览', 'Font Preview')}
              style={{ fontSize: Math.min(35, value.defaultFontSize * value.zoomScale) }}>
              {t('灵感、想法与观察', 'Ideas, thoughts, and observations')}
            </div>
          </Section>
          <Section title={t('写作工具', 'Writing Tools')}>
            <Row title={t('已勾选的项目移至底部', 'Sort Checked Items to Bottom')}>{toggle('sortCheckedItemsToBottom', t('已勾选的项目移至底部', 'Sort Checked Items to Bottom'))}</Row>
            <Row title={t('Markdown 快捷输入', 'Markdown Shortcuts')}>{toggle('enableMarkdownShortcuts', t('Markdown 快捷输入', 'Markdown Shortcuts'))}</Row>
            <Row title={t('数学笔记', 'Math Notes')}>{toggle('enableMathNotes', t('数学笔记', 'Math Notes'))}</Row>
            <Row title={t('字数统计栏', 'Word Count Bar')}>{toggle('showWordCountBar', t('字数统计栏', 'Word Count Bar'))}</Row>
          </Section>
        </>}
        {tab === 2 && <>
          <Section title={t('密码', 'Password')}>
            <Row title={t('笔记密码', 'Notes Password')}>
              <span className="ax-muted" role="status">{master.error ? t('无法读取', 'Unavailable')
                : master.configured === null ? t('正在读取…', 'Checking…')
                  : master.configured ? t('已设置', 'Set') : t('未设置', 'Not Set')}</span>
            </Row>
            {master.error ? <div className="ax-setting-row">
              <div className="ax-inline-error" role="alert">{master.error}</div>
              <div className="ax-setting-control">
                <button type="button" className="ax-button" onClick={master.reload}>{t('重试', 'Retry')}</button>
              </div>
            </div> : master.configured !== null && <div className="ax-setting-row">
              <div className="ax-setting-control">
                <button type="button" className="ax-button" disabled={effectiveBusy}
                  onClick={() => {
                    if (onOpenPassword) void onOpenPassword().catch((failure: unknown) => setActionError(message(failure)));
                    else setPasswordMode(master.configured ? 'change' : 'set');
                  }}>
                  {master.configured ? t('更改密码…', 'Change Password…') : t('设置密码…', 'Set Password…')}
                </button>
              </div>
            </div>}
          </Section>
          <Section title={t('解锁', 'Unlock')} disabled={master.configured !== true}>
            {master.configured !== true || (authentication.status?.supported === false && !authentication.error)
              ? <>
                  <Row title={biometricLabel}>
                    <span title={biometricHint}><input type="checkbox" role="switch" aria-label={biometricLabel} aria-description={biometricHint}
                      checked={master.configured === true ? value.useBiometricsForLockedNotes : false} disabled readOnly /></span>
                  </Row>
                  <div className="ax-setting-row"><span className="ax-muted">{biometricHint}</span></div>
                </>
              : <NativeAuthControl status={authentication.status} loading={authentication.loading} error={authentication.error}
                  onReload={authentication.reload} onBeforeMutation={onBeforeMutation} />}
            <Row title={t('闲置后自动锁定', 'Auto-Lock When Idle')}>
              <SettingsPicker className="ax-field" aria-label={t('闲置后自动锁定', 'Auto-Lock When Idle')} value={value.autoLockMinutes}
                onChange={(event) => change({ autoLockMinutes: Number(event.target.value) })}>
                {Array.from(new Set([0, 1, 5, 15, 30, 60, value.autoLockMinutes])).sort((a, b) => a - b).map((minutes) =>
                  <option key={minutes} value={minutes}>{minutes === 0 ? t('手动', 'Manual') : t(minutes + ' 分钟', minutes + (minutes === 1 ? ' minute' : ' minutes'))}</option>)}
              </SettingsPicker>
            </Row>
            {master.configured === true && <Row title={t('立即锁定所有笔记', 'Lock All Notes Now')}>
              <button type="button" className="ax-button" disabled={effectiveBusy}
                onClick={() => void run(() => request('note.close'), t('所有笔记已锁定', 'All notes locked'))}>{t('锁定', 'Lock')}</button>
            </Row>}
          </Section>
        </>}
        {tab === 3 && <>
          <Section title={t('数据存储目录', 'Data Storage Location')}>{storageLocation.entry}</Section>
          <Section title={t('导入与导出', 'Import & Export')}>
            <Row title={t('Markdown、纯文本或富文本', 'Markdown, Plain Text, or Rich Text')}>
              <button type="button" className="ax-button" disabled={effectiveBusy}
                title={isTauri() ? t('Markdown、纯文本、RTF/RTFD、HTML 与 JSON', 'Markdown, plain text, RTF/RTFD, HTML and JSON')
                  : t('Markdown、纯文本、HTML 与文档 JSON', 'Markdown, plain text, HTML and document JSON')}
                onClick={() => void run(onImportFiles, t('笔记已导入', 'Notes imported'))}>{t('导入文件…', 'Import Files…')}</button>
            </Row>
            <Row title={t('保留原有目录层级', 'Preserve folder hierarchy')}>
              <button type="button" className="ax-button" disabled={effectiveBusy}
                onClick={() => void run(onImportFolder, t('文件夹已导入', 'Folder imported'))}>{t('导入文件夹…', 'Import Folder…')}</button>
            </Row>
            <Row title={t('导出为 Markdown', 'Export all notes as Markdown')}>
              <button type="button" className="ax-button" disabled={effectiveBusy}
                onClick={() => void run(() => exportAllNotes(), t('笔记已导出', 'Notes exported'))}>{t('导出笔记…', 'Export Notes…')}</button>
            </Row>
          </Section>
          <Section title={t('工作区备份', 'Workspace Backup')}>
            <Row title={t('保存完整工作区', 'Save full workspace snapshot')}>
              <button type="button" className="ax-button" disabled={effectiveBusy}
                onClick={() => void run(() => backupWorkspace(false), t('备份已创建', 'Backup created'))}>{t('创建备份…', 'Create Backup…')}</button>
            </Row>
            <Row title={t('从已有备份恢复', 'Restore from an existing backup')}>
              <button type="button" className="ax-button" disabled={effectiveBusy} onClick={() => setRestore(true)}>{t('恢复备份…', 'Restore Backup…')}</button>
            </Row>
          </Section>
          <Section title={t('工作区导入', 'Workspace Import')}>{databaseCopy.entry}</Section>
        </>}
      </div>
  </>;
  const title = t('设置', 'Settings');
  return <>
    {standalone ? <main className="ax-dialog ax-settings-dialog ax-settings-window" aria-label={title}>
      <div className="ax-dialog-content">{content}</div>
    </main> : <Dialog title={title} onClose={onClose} className="ax-settings-dialog" busy={effectiveBusy}>{content}</Dialog>}
    {storageLocation.dialog}
    {databaseCopy.dialog}
    {passwordMode && <PasswordDialog mode={passwordMode} passwordHint={master.hint} onClose={() => setPasswordMode(null)} onSubmit={savePassword} />}
    {restore && <ConfirmDialog title={t('恢复工作区备份', 'Restore Workspace Backup')}
      description={t('恢复将替换当前工作区数据。请先创建当前工作区的备份。', 'Restoring replaces the current workspace data. Create a backup of this workspace first.')}
      confirmLabel={t('选择备份…', 'Choose Backup…')} destructive onClose={() => setRestore(false)}
      onConfirm={async () => {
        await withWorkspaceWriteBarrier(async () => {
          if (await backupWorkspace(true)) { onChanged(); onNotice(t('工作区已恢复', 'Workspace restored')); }
        });
      }} />}
  </>;
}
