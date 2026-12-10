import { isTauri } from '@tauri-apps/api/core';
import { save } from '@tauri-apps/plugin-dialog';
import { writeFile, writeTextFile } from '@tauri-apps/plugin-fs';
import { writeText } from '@tauri-apps/plugin-clipboard-manager';

export async function copyPadText(text: string): Promise<void> {
  if (isTauri()) await writeText(text);
  else await navigator.clipboard.writeText(text);
}

export async function savePadFile(filename: string, content: string, mimeType: string, base64 = false, isCurrent?: () => boolean): Promise<void> {
  if (isCurrent?.() === false) return;
  const safeName = filename.replace(/[\\/:*?"<>|\u0000-\u001f]/g, '-').slice(0, 220) || 'canvas.drawio';
  const extension = safeName.includes('.') ? safeName.split('.').at(-1) : undefined;
  const bytes = base64 ? Uint8Array.from(atob(content.replace(/^data:[^,]*,/, '')), (character) => character.charCodeAt(0)) : null;
  if (isTauri()) {
    const path = await save({ defaultPath: safeName, filters: extension ? [{ name: extension.toUpperCase(), extensions: [extension] }] : undefined });
    if (!path || isCurrent?.() === false) return;
    if (bytes) await writeFile(path, bytes);
    else await writeTextFile(path, content);
    return;
  }
  const blob = new Blob(bytes ? [bytes] : [content], { type: mimeType });
  const url = URL.createObjectURL(blob);
  const anchor = document.createElement('a');
  anchor.href = url; anchor.download = safeName; anchor.style.display = 'none';
  document.body.append(anchor); anchor.click(); anchor.remove();
  window.setTimeout(() => URL.revokeObjectURL(url), 30_000);
}
