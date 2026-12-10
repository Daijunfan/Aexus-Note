import { useCallback, useEffect, useState } from 'react';
import { isTauri } from '@tauri-apps/api/core';
import { save } from '@tauri-apps/plugin-dialog';
import { writeTextFile } from '@tauri-apps/plugin-fs';
import { writeText } from '@tauri-apps/plugin-clipboard-manager';
import type { Translate } from './types';

export function isTextInput(target: EventTarget | null): boolean {
  return target instanceof Element && Boolean(target.closest('input, textarea, select, [contenteditable="true"], [role="textbox"]'));
}
export function useMapLanguage(): Translate {
  const current = () => (document.documentElement.lang || navigator.language || 'zh').toLowerCase().startsWith('en');
  const [english, setEnglish] = useState(current);
  useEffect(() => {
    const observer = new MutationObserver(() => setEnglish(current()));
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ['lang'] });
    return () => observer.disconnect();
  }, []);
  return useCallback((zh: string, en: string) => english ? en : zh, [english]);
}
export async function copyMapText(text: string): Promise<void> {
  if (isTauri()) await writeText(text);
  else await navigator.clipboard.writeText(text);
}
export async function exportMapText(title: string, content: string, isCurrent: () => boolean): Promise<void> {
  if (!isCurrent()) return;
  const filename = (title.trim().replace(/[\\/:*?"<>|]/g, '-') || 'topology') + '.map.txt';
  if (isTauri()) {
    const path = await save({ defaultPath: filename, filters: [{ name: 'Topology code', extensions: ['txt'] }] });
    // The native save sheet can outlive a note session.
    if (path && isCurrent()) await writeTextFile(path, content);
    return;
  }
  const url = URL.createObjectURL(new Blob([content], { type: 'text/plain;charset=utf-8' }));
  const anchor = document.createElement('a');
  anchor.href = url; anchor.download = filename; anchor.click();
  window.setTimeout(() => URL.revokeObjectURL(url), 1000);
}
