import { useCallback, useEffect, useState } from 'react';
import { isMac as detectIsMac } from '../common/models';

function readEnvironment() {
  const root = document.documentElement;
  const resolved = root.dataset.resolvedTheme;
  const appearance = root.dataset.theme ?? root.dataset.appearance ?? 'system';
  const dark = resolved === 'dark' || (resolved !== 'light' && (appearance === 'dark' || (appearance === 'system' && window.matchMedia('(prefers-color-scheme: dark)').matches) || root.classList.contains('dark')));
  const language = (root.lang || navigator.language).toLowerCase().startsWith('zh') ? 'zh' as const : 'en' as const;
  return { dark, language };
}

export function usePadEnvironment() {
  const [environment, setEnvironment] = useState(readEnvironment);
  useEffect(() => {
    const update = () => setEnvironment((current) => {
      const next = readEnvironment();
      return current.dark === next.dark && current.language === next.language ? current : next;
    });
    const observer = new MutationObserver(update);
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ['lang', 'data-resolved-theme', 'data-theme', 'data-appearance', 'class'] });
    const media = window.matchMedia('(prefers-color-scheme: dark)');
    media.addEventListener('change', update);
    return () => { observer.disconnect(); media.removeEventListener('change', update); };
  }, []);
  const t = useCallback((chinese: string, english: string) => environment.language === 'zh' ? chinese : english, [environment.language]);
  const isMac = detectIsMac();
  return { ...environment, t, isMac, shortcut: isMac ? '⌘' : 'Ctrl+' };
}
