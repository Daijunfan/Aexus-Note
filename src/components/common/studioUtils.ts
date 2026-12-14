import { useEffect } from 'react';
import type { KeyboardEvent, RefObject } from 'react';
import { downloadBlob, safeFilename } from './files';

export function downloadTextFile(filename: string, content: string, mime = 'text/plain;charset=utf-8'): void {
  downloadBlob(new Blob([content], { type: mime }), filename);
}

/**
 * Rasterizes an SVG string to a 2x PNG download, falling back cleanly to crisp SVG
 * if WebView/Chromium taints the canvas (e.g. due to `<foreignObject>` or external images).
 */
export function exportSvgMarkupToPng(svgMarkup: string, baseName: string, backgroundColor: string): void {
  if (!svgMarkup.trim()) return;
  const cleanName = safeFilename(baseName, 'diagram');
  const blob = new Blob([svgMarkup], { type: 'image/svg+xml;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const img = new Image();
  img.onload = () => {
    try {
      const scale = 2;
      const canvas = document.createElement('canvas');
      canvas.width = Math.max(1, Math.round(img.width * scale));
      canvas.height = Math.max(1, Math.round(img.height * scale));
      const ctx = canvas.getContext('2d');
      if (!ctx) return;
      ctx.fillStyle = backgroundColor;
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.scale(scale, scale);
      ctx.drawImage(img, 0, 0);
      const dataUrl = canvas.toDataURL('image/png');
      const a = document.createElement('a');
      a.href = dataUrl;
      a.download = `${cleanName}.png`;
      a.hidden = true;
      document.body.append(a);
      a.click();
      a.remove();
    } catch {
      downloadTextFile(`${cleanName}.svg`, svgMarkup, 'image/svg+xml;charset=utf-8');
    } finally {
      URL.revokeObjectURL(url);
    }
  };
  img.onerror = () => URL.revokeObjectURL(url);
  img.src = url;
}

/** Shared Tab (2-space indent) and Cmd/Ctrl+S save handler for studio code editors. */
export function handleCodeTextareaKeyDown(
  event: KeyboardEvent<HTMLTextAreaElement>,
  source: string,
  setSource: (next: string) => void,
  onSave: () => void,
  onDirty: () => void,
): void {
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
