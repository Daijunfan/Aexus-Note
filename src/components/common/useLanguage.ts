import { useEffect, useState } from 'react';
export function useLanguage() {
  const [english, setEnglish] = useState(() => document.documentElement.lang.toLowerCase().startsWith('en'));
  useEffect(() => {
    const observer = new MutationObserver(() => setEnglish(document.documentElement.lang.toLowerCase().startsWith('en')));
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ['lang'] });
    return () => observer.disconnect();
  }, []);
  return (zh: string, en: string): string => english ? en : zh;
}
