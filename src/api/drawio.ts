import { convertFileSrc, isTauri } from '@tauri-apps/api/core';
import { isEnglishDocument } from '../components/common/useLanguage';
import { isWorkspaceInert } from '../store/inert';
import { getInterfaceLanguage } from './platform';

const bridgeMsg = (zh: string, en: string) => isEnglishDocument() ? en : zh;

export interface DrawioEntryOptions {
  dark?: boolean;
  language?: string;
  parentOrigin?: string;
}

export function getDrawioEmbedUrl(options: DrawioEntryOptions = {}): string {
  const base = isTauri()
    ? convertFileSrc('index.html', 'aexus-drawio')
    : '/__aexus_drawio/index.html';
  const url = new URL(base, window.location.href);
  const parameters: Record<string, string> = {
    offline: '1', stealth: '1', pwa: '0', splash: '0', drafts: '0',
    nowarn: '1', picker: '0', browser: '0', sync: 'none', db: '0',
    gapi: '0', od: '0', ms365: '0', tr: '0', gh: '0', gl: '0',
    'math-output': 'svg',
    lang: getInterfaceLanguage(options.language),
    dark: options.dark ? '1' : '0',
    parentOrigin: options.parentOrigin ?? window.location.origin,
  };
  for (const [key, value] of Object.entries(parameters)) url.searchParams.set(key, value);
  return url.toString();
}

export const getDrawioEntryUrl = getDrawioEmbedUrl;

export interface DrawioEvent {
  type: string;
  payload: Record<string, unknown>;
  ts?: number;
}

export type DrawioIdentifierDropPayload = {
  diagramId: string;
  token: string;
  /** Viewport coordinates inside the iframe; the native bridge owns graph conversion. */
  dropPoint: { x: number; y: number };
};

export interface DrawioIdentifierDropEvent extends DrawioEvent {
  type: 'dropIdentifierString';
  payload: DrawioIdentifierDropPayload;
}

export function isDrawioIdentifierDropEvent(event: DrawioEvent): event is DrawioIdentifierDropEvent {
  if (event.type !== 'dropIdentifierString') return false;
  const { diagramId, token, dropPoint } = event.payload;
  if (typeof diagramId !== 'string' || !diagramId || typeof token !== 'string' || token !== token.trim()
    || !/^(?:(?:aexus-note|note|aexus-folder|folder):)?[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/.test(token)
    || !dropPoint || typeof dropPoint !== 'object' || Array.isArray(dropPoint)) return false;
  const point = dropPoint as Record<string, unknown>;
  return typeof point.x === 'number' && Number.isFinite(point.x) && point.x >= 0
    && typeof point.y === 'number' && Number.isFinite(point.y) && point.y >= 0;
}

export interface DrawioSnapshot {
  diagramId: string;
  xmlContent: string;
  svgPreview?: string | null;
  nodeCount: number;
  edgeCount: number;
  pageCount: number;
  bindings: Array<{
    pageId: string;
    pageName?: string;
    cellId: string;
    cellLabel?: string;
    noteId: string;
  }>;
  directedEdges?: Array<{ sourceNoteId: string; targetNoteId: string; label?: string }>;
}

export interface DrawioBridge {
  call<T = unknown>(method: string, ...args: unknown[]): Promise<T>;
  flush(expectedDiagramId?: string): Promise<DrawioSnapshot>;
  dispose(): void;
}

interface PendingCall {
  resolve(value: unknown): void;
  reject(error: Error): void;
  timer: ReturnType<typeof setTimeout>;
}

/** One bridge per mounted iframe. Disposal and reload reject all outstanding calls. */
export function createDrawioBridge(
  frame: HTMLIFrameElement,
  onEvent?: (event: DrawioEvent) => void,
  options: { timeoutMs?: number } = {},
): DrawioBridge {
  const pending = new Map<string, PendingCall>();
  const timeoutMs = options.timeoutMs ?? 20_000;
  const sessionId = globalThis.crypto?.randomUUID?.() ?? String(Date.now()) + '-' + Math.random().toString(36).slice(2);
  let sequence = 0;
  let disposed = false;
  let initialLoadObserved = false;

  function frameOrigin(): string {
    return new URL(frame.src, window.location.href).origin;
  }

  function rejectPending(reason: string): void {
    for (const call of pending.values()) {
      clearTimeout(call.timer);
      call.reject(new Error(reason));
    }
    pending.clear();
  }

  function receive(event: MessageEvent<unknown>): void {
    if (disposed || event.source !== frame.contentWindow) return;
    const origin = frameOrigin();
    if (origin !== 'null' && event.origin !== origin) return;
    const data = event.data;
    if (!data || typeof data !== 'object' || !('channel' in data)) return;
    if (data.channel === 'aexus-drawio-result') {
      const result = data as { requestId?: unknown; result?: unknown; error?: unknown };
      if (typeof result.requestId !== 'string') return;
      const call = pending.get(result.requestId);
      if (!call) return;
      clearTimeout(call.timer);
      pending.delete(result.requestId);
      if (result.error !== undefined && result.error !== null) {
        call.reject(new Error(String(result.error)));
      } else {
        call.resolve(result.result);
      }
    } else if (data.channel === 'aexus-drawio') {
      const message = data as { type?: unknown; payload?: unknown; ts?: unknown };
      if (typeof message.type !== 'string') return;
      if (message.type === 'userActivity') {
        window.dispatchEvent(new Event('aexus:user-activity'));
      } else if (message.type === 'canvasInteract') {
        window.dispatchEvent(new Event('aexus:pad-canvas-interact'));
        return;
      }
      const nextEvent: DrawioEvent = {
        type: message.type,
        payload: message.payload && typeof message.payload === 'object'
          ? message.payload as Record<string, unknown> : {},
        ts: typeof message.ts === 'number' ? message.ts : undefined,
      };
      if (nextEvent.type === 'dropIdentifierString') {
        // The iframe cannot inspect its cross-origin host's write/readiness lease.
        if (!isDrawioIdentifierDropEvent(nextEvent) || !frame.isConnected || isWorkspaceInert()
          || frame.closest('[inert], [hidden], [disabled], [aria-disabled="true"]')) return;
        const style = window.getComputedStyle(frame);
        if (style.visibility !== 'visible' || style.display === 'none' || style.pointerEvents === 'none'
          || frame.getClientRects().length === 0) return;
      }
      onEvent?.(nextEvent);
    }
  }

  function reload(): void {
    if (initialLoadObserved) rejectPending(bridgeMsg('画布框架在命令完成前重新载入。', 'The Pad frame reloaded before the command completed.'));
    initialLoadObserved = true;
  }

  const call: DrawioBridge['call'] = <T = unknown>(method: string, ...args: unknown[]) => {
    if (disposed) return Promise.reject<T>(new Error(bridgeMsg('画布桥接已释放。', 'The Pad bridge has been disposed.')));
    const target = frame.contentWindow;
    if (!target) return Promise.reject<T>(new Error(bridgeMsg('画布框架不可用。', 'The Pad frame is unavailable.')));
    const requestId = sessionId + ':' + String(++sequence);
    return new Promise<T>((resolve, reject) => {
      const timer = setTimeout(() => {
        pending.delete(requestId);
        reject(new Error(bridgeMsg('画布命令超时：' + method, 'The Pad command timed out: ' + method)));
      }, timeoutMs);
      pending.set(requestId, { resolve: (value) => resolve(value as T), reject, timer });
      try {
        const origin = frameOrigin();
        target.postMessage(
          { channel: 'aexus-drawio-command', requestId, method, args },
          origin === 'null' ? '*' : origin,
        );
      } catch (error) {
        clearTimeout(timer);
        pending.delete(requestId);
        reject(error instanceof Error ? error : new Error(String(error)));
      }
    });
  };

  window.addEventListener('message', receive);
  frame.addEventListener('load', reload);

  return {
    call,
    async flush(expectedDiagramId) {
      const snapshot = await call<DrawioSnapshot>('__flushChecked', expectedDiagramId);
      if (!snapshot || typeof snapshot.xmlContent !== 'string' || !Array.isArray(snapshot.bindings) ||
          (expectedDiagramId !== undefined && snapshot.diagramId !== expectedDiagramId)) {
        throw new Error(bridgeMsg('画布快照与原画板不匹配。', 'The Pad snapshot did not match its original diagram.'));
      }
      return snapshot;
    },
    dispose() {
      if (disposed) return;
      disposed = true;
      window.removeEventListener('message', receive);
      frame.removeEventListener('load', reload);
      rejectPending(bridgeMsg('画布连接在命令完成前已关闭。', 'The Pad bridge was disposed before the command completed.'));
    },
  };
}
