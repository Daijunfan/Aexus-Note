import { useEffect, useRef } from 'react';
import { invoke, isTauri } from '@tauri-apps/api/core';
import { listen } from '@tauri-apps/api/event';
import { dispatchWorkspaceCommand } from '../../store';
import { initializeDesktopIntegration } from '../../api/native';
import { message, record, text } from '../common/models';
import { guiLink } from './guiLink';

interface Routes {
  onOpen: (id: string, kind?: string, subId?: string) => Promise<void>;
  onFile: (path: string) => Promise<void>;
  onSelectTag: (tag: string) => void | Promise<void>;
  onNew: () => Promise<void>;
  onQuickNote: () => Promise<void>;
  onOpenPassword: () => void;
  onError: (message: string) => void;
}

/** Detached editors retain their own note; global links are handled by the main scene. */
export function useMainWindowNavigation(routes: Routes) {
  const current = useRef(routes); current.current = routes;
  useEffect(() => {
    if (!isTauri()) return;
    let live = true;
    const cleanups: Array<() => void> = [];
    const retain = (release: () => void) => { if (live) cleanups.push(release); else release(); };
    const report = (failure: unknown) => { if (live) current.current.onError(message(failure)); };
    const receive = async (payload: unknown) => {
      if (!live) return;
      const detail = record(payload), id = text(detail.id), tag = text(detail.tag), command = text(detail.command);
      if (detail.openPassword === true) current.current.onOpenPassword();
      else if (tag) await current.current.onSelectTag(tag);
      else if (id) await current.current.onOpen(id, text(detail.kind) || 'notes', text(detail.subId) || undefined);
      else if (command) {
        await dispatchWorkspaceCommand(command);
        if (command === 'file.newQuickNote' || command === 'window.quickNote' || command === 'app.settings') return;
      }
      else return;
      if (detail.reveal === false) return;
      await invoke('show_main_workspace');
    };
    void listen<unknown>('aexus://open-in-main', (event) => {
      void receive(event.payload).catch(report);
    }).then(retain).catch(report);

    let ready = false;
    let pending = Promise.resolve();
    const drain = () => {
      if (!ready || !live) return;
      pending = pending.then(async () => {
        if (!live) return;
        for (const target of await invoke<Array<string | { path: string }>>('pending_gui_links')) {
          if (!live) return;
          try {
            if (typeof target === 'string') {
              const link = guiLink(target);
              if (!link) continue;
              if ('id' in link) await current.current.onOpen(link.id, link.kind, link.subId);
              else if (link.command === 'new') await current.current.onNew();
              else await current.current.onQuickNote();
            } else {
              await current.current.onFile(target.path);
            }
            await invoke('show_main_workspace');
          } catch (failure) { report(failure); }
        }
      }).catch(report);
    };
    void listen('aexus://gui-open-pending', drain).then(async (release) => {
      retain(release);
      if (!live) return;
      retain(await initializeDesktopIntegration());
      ready = true;
      drain();
    }).catch(report);
    return () => { live = false; cleanups.forEach((release) => release()); };
  }, []);
}
