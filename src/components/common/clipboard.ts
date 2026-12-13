import { isTauri } from '@tauri-apps/api/core';
import { readText, writeText } from '@tauri-apps/plugin-clipboard-manager';

export async function writeClipboardText(value: string): Promise<void> {
  if (isTauri()) await writeText(value);
  else await navigator.clipboard.writeText(value);
}

export async function readClipboardText(): Promise<string> {
  if (isTauri()) return await readText();
  return navigator.clipboard?.readText ? await navigator.clipboard.readText() : '';
}
