import { useEffect } from 'react';
import type { KeyboardEvent, RefObject } from 'react';
import { isTauri } from '@tauri-apps/api/core';
import { save } from '@tauri-apps/plugin-dialog';
import { writeFile } from '@tauri-apps/plugin-fs';
import { downloadBlob, safeFilename } from './files';

export async function downloadTextFile(filename: string, content: string, mime = 'text/plain;charset=utf-8'): Promise<boolean> {
  const cleanName = safeFilename(filename, 'export.txt');
  if (isTauri()) {
    const ext = cleanName.includes('.') ? cleanName.split('.').pop() : undefined;
    const path = await save({
      defaultPath: cleanName,
      filters: ext ? [{ name: ext.toUpperCase(), extensions: [ext] }] : undefined,
    });
    if (!path) return false;
    await writeFile(path, new TextEncoder().encode(content));
    return true;
  }
  downloadBlob(new Blob([content], { type: mime }), cleanName);
  return true;
}

export async function saveBinaryFile(filename: string, bytes: Uint8Array, mime: string): Promise<boolean> {
  const cleanName = safeFilename(filename, 'export.bin');
  if (isTauri()) {
    const ext = cleanName.includes('.') ? cleanName.split('.').pop() : undefined;
    const path = await save({
      defaultPath: cleanName,
      filters: ext ? [{ name: ext.toUpperCase(), extensions: [ext] }] : undefined,
    });
    if (!path) return false;
    await writeFile(path, bytes);
    return true;
  }
  downloadBlob(new Blob([bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer], { type: mime }), cleanName);
  return true;
}

export function parseSvgIntrinsicSize(svgMarkup: string): { width: number; height: number } | null {
  try {
    const doc = new DOMParser().parseFromString(svgMarkup, 'image/svg+xml');
    const svg = doc.querySelector('svg');
    if (!svg) return null;
    const vb = svg.getAttribute('viewBox')?.trim().split(/[\s,]+/).map(Number);
    if (vb && vb.length === 4 && Number.isFinite(vb[2]) && Number.isFinite(vb[3]) && vb[2] > 0 && vb[3] > 0) {
      return { width: vb[2], height: vb[3] };
    }
    const wAttr = (svg.getAttribute('width') || '').trim();
    const hAttr = (svg.getAttribute('height') || '').trim();
    if (wAttr.includes('%') || hAttr.includes('%')) return null;
    const w = parseFloat(wAttr);
    const h = parseFloat(hAttr);
    if (Number.isFinite(w) && Number.isFinite(h) && w > 0 && h > 0) return { width: w, height: h };
  } catch { /* fallback below */ }
  return null;
}

export type SvgPngExportOutcome = 'png' | 'svg' | 'cancelled';

/**
 * Rasterizes an SVG string to a 2x PNG download (clamped within WebKit's safe canvas budget),
 * falling back cleanly to crisp SVG if the canvas is tainted (e.g. `<foreignObject>`).
 */
export function exportSvgMarkupToPng(svgMarkup: string, baseName: string, backgroundColor: string): Promise<SvgPngExportOutcome> {
  if (!svgMarkup.trim()) return Promise.resolve('cancelled');
  const cleanName = safeFilename(baseName, 'diagram');
  const fallbackSize = parseSvgIntrinsicSize(svgMarkup);
  return new Promise((resolve, reject) => {
    const blob = new Blob([svgMarkup], { type: 'image/svg+xml;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const img = new Image();
    img.onload = () => {
      const baseW = img.naturalWidth || img.width || fallbackSize?.width || 800;
      const baseH = img.naturalHeight || img.height || fallbackSize?.height || 600;
      const MAX_DIM = 4096;
      const scale = Math.min(2, MAX_DIM / Math.max(1, baseW), MAX_DIM / Math.max(1, baseH));
      const canvas = document.createElement('canvas');
      canvas.width = Math.max(1, Math.round(baseW * scale));
      canvas.height = Math.max(1, Math.round(baseH * scale));
      const ctx = canvas.getContext('2d');
      if (!ctx) {
        URL.revokeObjectURL(url);
        reject(new Error('Could not acquire 2D canvas context for PNG export.'));
        return;
      }
      let bytes: Uint8Array | null = null;
      try {
        ctx.fillStyle = backgroundColor;
        ctx.fillRect(0, 0, canvas.width, canvas.height);
        ctx.scale(scale, scale);
        ctx.drawImage(img, 0, 0, baseW, baseH);
        const dataUrl = canvas.toDataURL('image/png');
        const b64 = dataUrl.startsWith('data:image/png;base64,') ? dataUrl.slice('data:image/png;base64,'.length) : '';
        if (b64.length > 0) {
          const bin = atob(b64);
          const out = new Uint8Array(bin.length);
          for (let i = 0; i < bin.length; i += 1) out[i] = bin.charCodeAt(i);
          bytes = out;
        }
      } catch {
        bytes = null;
      } finally {
        URL.revokeObjectURL(url);
      }
      if (bytes && bytes.length > 0) {
        void saveBinaryFile(`${cleanName}.png`, bytes, 'image/png')
          .then(saved => resolve(saved ? 'png' : 'cancelled'))
          .catch(reject);
      } else {
        void downloadTextFile(`${cleanName}.svg`, svgMarkup, 'image/svg+xml;charset=utf-8')
          .then(saved => resolve(saved ? 'svg' : 'cancelled'))
          .catch(reject);
      }
    };
    img.onerror = () => {
      URL.revokeObjectURL(url);
      void downloadTextFile(`${cleanName}.svg`, svgMarkup, 'image/svg+xml;charset=utf-8')
        .then(saved => resolve(saved ? 'svg' : 'cancelled'))
        .catch(reject);
    };
    img.src = url;
  });
}

/** Shared Tab (2-space indent) and Cmd/Ctrl+S save handler for studio code editors. */
export function handleCodeTextareaKeyDown(
  event: KeyboardEvent<HTMLTextAreaElement>,
  source: string,
  setSource: (next: string) => void,
  onSave: () => void,
  onDirty: () => void,
): void {
  if (event.nativeEvent.isComposing || event.keyCode === 229) return;
  if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 's') {
    event.preventDefault();
    onSave();
    return;
  }
  if (event.key === 'Tab') {
    event.preventDefault();
    const target = event.currentTarget;
    const start = target.selectionStart;
    const end = target.selectionEnd;
    setSource(source.slice(0, start) + '  ' + source.slice(end));
    onDirty();
    requestAnimationFrame(() => {
      target.selectionStart = target.selectionEnd = start + 2;
    });
  }
}

/** Native non-passive wheel zoom listener so zoom never emits browser passive-listener warnings. */
export function useWheelZoom(
  ref: RefObject<HTMLElement | null>,
  enabled: boolean,
  onFactor: (factor: number) => void,
  deps: readonly unknown[],
): void {
  useEffect(() => {
    const el = ref.current;
    if (!el || !enabled) return;
    const onWheel = (e: globalThis.WheelEvent) => {
      e.preventDefault();
      onFactor(e.deltaY < 0 ? 1.1 : 1 / 1.1);
    };
    el.addEventListener('wheel', onWheel, { passive: false });
    return () => el.removeEventListener('wheel', onWheel);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [ref, enabled, ...deps]);
}
