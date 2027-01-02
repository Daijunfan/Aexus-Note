import { useCallback, useEffect, useRef, useState } from 'react';
import { getInterfaceLanguage, request } from '../../api';
import { registerWorkspaceFlush } from '../../store';
import { defaultPreferences, message, preferences, record } from '../common/models';
import { applyAccent, applyPlatform, applyTheme, applyTypography, watchSystemTheme } from '../../styles/theme';
import { setNativeMenuLanguage } from '../../api/native';
import type { AppPreferences } from '../common/models';

export function usePreferences() {
  const [value, setValue] = useState<AppPreferences>(defaultPreferences);
  const [error, setError] = useState<string | null>(null);
  const [loaded, setLoaded] = useState(false);
  const bootstrapped = useRef(false);
  const loadWork = useRef<Promise<AppPreferences> | null>(null);
  const current = useRef(value); current.current = value;
  const pending = useRef<Record<string, unknown>>({});
  const work = useRef<Promise<void> | null>(null);
  const generation = useRef(0);
  const storeEpochRef = useRef(0);
  const load = useCallback(async () => {
    const token = ++generation.current;
    const epoch = storeEpochRef.current;
    try {
      if (work.current) await work.current.catch(() => undefined);
      if (loadWork.current) await loadWork.current.catch(() => undefined);
      if (token !== generation.current || epoch !== storeEpochRef.current) return;
      const read = async () => {
        let source = record(await request('settings.get'));
        if (epoch !== storeEpochRef.current) return current.current;
        const migrationKey = 'aexus.typographyDefaultsMigration.v3';
        if (!bootstrapped.current && source[migrationKey] !== true) {
          const patch: Record<string, unknown> = { [migrationKey]: true };
          if (typeof source.defaultFontSize === 'number' && (source.defaultFontSize === 18 || source.defaultFontSize <= 13) && !Object.hasOwn(pending.current, 'defaultFontSize')) patch.defaultFontSize = 15.5;
          if (typeof source.zoomScale === 'number' && (source.zoomScale < .7 || source.zoomScale > 2) && !Object.hasOwn(pending.current, 'zoomScale')) patch.zoomScale = 1;
          source = record(await request('settings.update', patch));
        }
        if (epoch === storeEpochRef.current) bootstrapped.current = true;
        return preferences(source);
      };
      const task = read().finally(() => { if (loadWork.current === task) loadWork.current = null; });
      loadWork.current = task;
      const settings = await task;
      if (token === generation.current && epoch === storeEpochRef.current) {
        current.current = preferences({ ...settings, ...pending.current });
        setValue(current.current); setLoaded(true); setError(null);
      }
    } catch (failure) { if (token === generation.current && epoch === storeEpochRef.current) setError(message(failure)); }
  }, []);
  useEffect(() => {
    void load();
    const changed = () => { void load(); };
    const replaced = () => {
      storeEpochRef.current += 1;
      pending.current = {};
      bootstrapped.current = false;
      loadWork.current = null;
      work.current = null;
      setError(null);
      void load();
    };
    window.addEventListener('aexus:settings-changed', changed);
    window.addEventListener('aexus:store-replaced', replaced);
    return () => { generation.current += 1; window.removeEventListener('aexus:settings-changed', changed); window.removeEventListener('aexus:store-replaced', replaced); };
  }, [load]);
  const update = useCallback((changes: Record<string, unknown>): Promise<void> => {
    const epoch = storeEpochRef.current;
    generation.current += 1;
    pending.current = { ...pending.current, ...changes };
    const next = preferences({ ...current.current, ...changes });
    current.current = next; setValue(next); setError(null);
    if (work.current) return work.current;
    const save = async () => {
      if (loadWork.current) await loadWork.current.catch(() => undefined);
      while (epoch === storeEpochRef.current && Object.keys(pending.current).length > 0) {
        const patch = pending.current; pending.current = {};
        try {
          const saved = preferences(await request('settings.update', patch));
          if (epoch !== storeEpochRef.current) return;
          const merged = preferences({ ...saved, ...pending.current });
          current.current = merged; setValue(merged); setLoaded(true);
        } catch (failure) {
          if (epoch !== storeEpochRef.current) return;
          pending.current = { ...patch, ...pending.current };
          setError(message(failure)); throw failure;
        }
      }
    };
    const task = save().finally(() => { if (work.current === task) work.current = null; });
    work.current = task; return task;
  }, []);
  const zoom = useCallback((step: -1 | 0 | 1) => {
    const previous = Math.round(current.current.zoomScale * 100);
    const proposed = Math.max(70, Math.min(200, previous + step * 10));
    const percent = step === 0 || (previous - 100) * (proposed - 100) < 0 ? 100 : proposed;
    return percent === previous ? Promise.resolve() : update({ zoomScale: percent / 100 });
  }, [update]);
  useEffect(() => registerWorkspaceFlush(() => {
    if (!loadWork.current && !work.current && Object.keys(pending.current).length === 0) return;
    return (async () => {
      if (loadWork.current) await loadWork.current;
      if (work.current) await work.current;
      if (Object.keys(pending.current).length > 0) await update({});
    })();
  }), [update]);
  useEffect(() => {
    applyPlatform();
    const root = document.documentElement;
    root.style.colorScheme = applyTheme(value.appearance);
    applyAccent(value.accentColorHex); applyTypography(value);
    const stop = watchSystemTheme((theme) => { root.style.colorScheme = theme; });
    root.style.setProperty('--ax-ui-scale', String(Math.max(.8, Math.min(1.5, value.zoomScale))));
    return stop;
  }, [value.appearance, value.accentColorHex, value.zoomScale, value.defaultFontSize]);
  useEffect(() => {
    if (!loaded) return;
    const english = getInterfaceLanguage(value.language) === 'en';
    document.documentElement.lang = english ? 'en' : 'zh-CN';
    void setNativeMenuLanguage(english ? 'en' : 'zhHans').catch((failure: unknown) => setError(message(failure)));
  }, [loaded, value.language]);
  return { value, error, loaded, update, zoom, reload: load };
}
