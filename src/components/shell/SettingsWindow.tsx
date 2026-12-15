import { useCallback, useEffect, useMemo, useState } from 'react';
import { createPortal } from 'react-dom';
import { invoke, isTauri } from '@tauri-apps/api/core';
import { emitTo } from '@tauri-apps/api/event';
import { getCurrentWindow } from '@tauri-apps/api/window';
import { getSettingsImportFolder } from '../../api/settings-window';
import { flushWorkspaceChanges, useWorkspaceStore } from '../../store';
import { importNoteFiles, importNoteFolderSummary } from '../common/files';
import { message } from '../common/models';
import { useLanguage } from '../common/useLanguage';
import { SETTINGS_FORWARDED_COMMANDS } from './commandMaps';
import { SettingsPanel } from './SettingsPanel';
import { useNativeAuthentication } from './useNativeAuthentication';
import { usePreferences } from './usePreferences';
import { useShellCommands } from './useShellCommands';
import type { ShellCommand } from './useShellCommands';

export function SettingsWindow() {
  const t = useLanguage();
  const preferences = usePreferences();
  const authentication = useNativeAuthentication();
  const refresh = useWorkspaceStore(state => state.refresh);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const title = t('设置', 'Settings');
  const close = useCallback(() => {
    if (busy) return;
    void getCurrentWindow().close().catch((failure: unknown) => setError(message(failure)));
  }, [busy]);
  useEffect(() => {
    if (!isTauri()) return;
    let active = true;
    const unlisten = getCurrentWindow().onCloseRequested((event) => {
      if (busy) event.preventDefault();
    });
    return () => {
      active = false;
      void unlisten.then((release) => { if (!active) release(); else release(); }, () => undefined);
    };
  }, [busy]);
  const handlers = useMemo(() => {
    const map: Record<string, ShellCommand> = {
      'file.close': close,
      'app.settings': () => true,
      'view.zoomIn': () => preferences.zoom(1),
      'view.zoomOut': () => preferences.zoom(-1),
      'view.actualSize': () => preferences.zoom(0),
    };
    for (const id of SETTINGS_FORWARDED_COMMANDS) {
      map[id] = () => {
        if (!isTauri()) return false;
        void invoke('dispatch_menu_command', { id }).catch((failure: unknown) => setError(message(failure)));
        return true;
      };
    }
    return map;
  }, [close, preferences.zoom]);
  useShellCommands(handlers, setError);
  useEffect(() => {
    void getCurrentWindow().setTitle(title).catch((failure: unknown) => setError(message(failure)));
  }, [title]);
  useEffect(() => {
    if (!notice) return;
    const timer = window.setTimeout(() => setNotice(null), 4500);
    return () => window.clearTimeout(timer);
  }, [notice]);
  const importFiles = async () => {
    const folderId = await getSettingsImportFolder();
    return importNoteFiles(folderId ?? undefined, id => emitTo('main', 'aexus://open-in-main', { id, kind: 'notes', reveal: false }));
  };
  return <>
    <SettingsPanel standalone authentication={authentication} value={preferences.value} error={error ?? preferences.error}
      onChange={preferences.update} onClose={close} onChanged={refresh} onNotice={setNotice} onBeforeMutation={flushWorkspaceChanges}
      onReload={async () => { setError(null); await preferences.reload(); }} onImportFiles={importFiles} onImportFolder={importNoteFolderSummary}
      onOpenPassword={() => emitTo('main', 'aexus://open-in-main', { openPassword: true })} onBusyChange={setBusy} />
    {notice && createPortal(<div className="ax-settings-window-notice" role="status">{notice}</div>, document.body)}
  </>;
}
