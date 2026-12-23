import { invoke, isTauri } from '@tauri-apps/api/core';

type PreviewSource = { mode: 'srcdoc'; html: string } | { mode: 'url'; url: string };

const policy = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src data: blob:; connect-src 'none'; form-action 'none'; base-uri 'none'; worker-src 'none'; frame-src 'none'; object-src 'none'";

function withPreviewPolicy(html: string) {
  // Only inspect the document prefix. Never load user markup in the host DOM.
  const meta = `<meta http-equiv="Content-Security-Policy" content="${policy}">`;
  const source = html.replace(/^(?:\s|<!--.*?-->|<!doctype\s+html\b[^>]*>)*/is, '');
  const root = source.match(/^<html(?=[\s>])(?:[^>"']|"[^"]*"|'[^']*')*>/i)?.[0] ?? '';
  const body = source.slice(root.length).replace(/^(?:\s|<!--.*?-->)*/s, '');
  const head = body.match(/^<head(?=[\s>])(?:[^>"']|"[^"]*"|'[^']*')*>/i)?.[0];
  const content = head ? head + meta + body.slice(head.length) : `<head>${meta}</head>${body}`;
  return `<!doctype html>\n${root}${content}`;
}

export async function createHtmlPreviewUrl(html: string): Promise<PreviewSource> {
  if (new Blob([html]).size > 4 * 1024 * 1024) throw new Error('HTML preview exceeds 4 MiB');
  if (isTauri()) return { mode: 'url', url: await invoke<string>('create_html_preview_url', { html }) };
  return { mode: 'srcdoc', html: withPreviewPolicy(html) };
}

function release(url: string) {
  // The bounded native cache also expires entries if the webview closes mid-call.
  void invoke<void>('release_html_preview_url', { url }).catch(() => {});
}

/** Call only from a trusted UI click, never relay untrusted iframe messages. */
export async function openExternalUrl(url: string): Promise<void> {
  const target = new URL(url);
  if (!['http:', 'https:'].includes(target.protocol) || target.username || target.password || /[\r\n\t]/.test(url)) {
    throw new Error('Only HTTP(S) links without credentials are allowed');
  }
  if (isTauri()) return invoke<void>('open_external_url', { url: target.href });
  window.open(target.href, '_blank', 'noopener,noreferrer');
}

/** Dispose on edits/unmount so stale replies cannot replace a newer document. */
export function mountHtmlPreview(frame: HTMLIFrameElement, html: string, onError: (error: Error) => void) {
  let active = true;
  let nativeUrl: string | undefined;
  frame.setAttribute('sandbox', 'allow-scripts');
  frame.referrerPolicy = 'no-referrer';
  frame.removeAttribute('srcdoc');
  const timer = window.setTimeout(() => fail(new Error('HTML preview load timed out')), 8000);
  function loaded() {
    window.clearTimeout(timer);
  }
  function dispose() {
    if (!active) return;
    active = false;
    window.clearTimeout(timer);
    frame.removeEventListener('load', loaded);
    frame.removeEventListener('error', failed);
    frame.removeAttribute('src');
    frame.removeAttribute('srcdoc');
    if (nativeUrl) release(nativeUrl);
  }
  function fail(reason: unknown) {
    if (!active) return;
    dispose();
    onError(reason instanceof Error ? reason : new Error(String(reason)));
  }
  function failed() {
    fail(new Error('HTML preview failed to load'));
  }
  void createHtmlPreviewUrl(html).then(source => {
    if (!active) {
      if (source.mode === 'url') release(source.url);
      return;
    }
    frame.addEventListener('load', loaded, { once: true });
    frame.addEventListener('error', failed, { once: true });
    if (source.mode === 'srcdoc') frame.srcdoc = source.html;
    else {
      nativeUrl = source.url;
      frame.src = source.url;
    }
  }).catch(fail);
  return dispose;
}
