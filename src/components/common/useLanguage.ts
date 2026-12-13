import { useSyncExternalStore } from 'react';

const listeners = new Set<() => void>();
let observer: MutationObserver | null = null;
let cachedEnglish = false;

export function isEnglishDocument(): boolean {
  if (typeof document === 'undefined') return false;
  return !(document.documentElement.lang || navigator.language || 'zh').toLowerCase().startsWith('zh');
}

function subscribe(listener: () => void): () => void {
  listeners.add(listener);
  if (listeners.size === 1 && typeof document !== 'undefined' && typeof MutationObserver !== 'undefined') {
    cachedEnglish = isEnglishDocument();
    observer = new MutationObserver(() => {
      const next = isEnglishDocument();
      if (next === cachedEnglish) return;
      cachedEnglish = next;
      listeners.forEach(fn => fn());
    });
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ['lang'] });
  }
  return () => {
    listeners.delete(listener);
    if (listeners.size === 0 && observer) {
      observer.disconnect();
      observer = null;
    }
  };
}

function getSnapshot(): boolean {
  return observer ? cachedEnglish : isEnglishDocument();
}

const translateZh = (zh: string, _en: string): string => zh;
const translateEn = (_zh: string, en: string): string => en;

export function useIsEnglish(): boolean {
  return useSyncExternalStore(subscribe, getSnapshot, () => false);
}

export function useLanguage(): (zh: string, en: string) => string {
  return useIsEnglish() ? translateEn : translateZh;
}
