import { createContext, useContext, useEffect, useState } from 'react';
import type { FormulaSpec, WorkspaceItem } from './domain';
import { object } from './domain';
import { workspaceApi } from './api';
import { toDateInput } from './dates';
import { onWorkspaceReplacement } from './lifecycle';

const results = new Map<string, Promise<unknown>>();
onWorkspaceReplacement(() => { results.clear(); });
const ComputedValues = createContext<Record<string, Record<string, unknown>>>({});
export const ComputedValuesProvider = ComputedValues.Provider;
export function computedValue(result: unknown): string | number | boolean | null {
  if (result == null) return null;
  if (typeof result === 'string' || typeof result === 'number' || typeof result === 'boolean') return result;
  if (Array.isArray(result)) return result.map(value => computedValue(value) ?? '').join(', ');
  const raw = object(result);
  if (raw.type === 'error' || raw.kind === 'error') return '#ERROR: ' + String(raw.value ?? raw.displayText ?? '');
  if ('value' in raw) return computedValue(raw.value);
  if (raw.formattedValue != null) return String(raw.formattedValue);
  if (raw.error != null) return String(raw.error);
  for (const key of ['number', 'text', 'boolean', 'date', 'list']) {
    if (key in raw) { const value = raw[key]; return computedValue(value !== null && typeof value === 'object' ? object(value)._0 : value); }
  }
  if (raw.displayText != null) return String(raw.displayText);
  return null;
}
export function ComputedCell({ item, expression, format = { automatic: {} }, revision = 0, fieldKey }: {
  item: WorkspaceItem; expression: string; format?: FormulaSpec['format']; revision?: number; fieldKey?: string;
}) {
  const projection = useContext(ComputedValues), supplied = fieldKey ? projection[item.id]?.[fieldKey] : undefined;
  const [result, setResult] = useState<unknown>(null), [error, setError] = useState('');
  useEffect(() => {
    if (supplied !== undefined) { setResult(supplied); setError(''); return; }
    let cancelled = false;
    const key = [item.databaseId, item.id, item.updatedAt, revision, expression].join('|');
    let task = results.get(key);
    if (!task) { task = workspaceApi.formula(expression, item); results.set(key, task);
      if (results.size > 512) { const oldest = results.keys().next().value; if (oldest) results.delete(oldest); }
      void task.catch(() => { if (results.get(key) === task) results.delete(key); });
    }
    setError('');
    void task.then(value => { if (!cancelled) setResult(value); }).catch(value => { if (!cancelled) setError(String(value)); });
    return () => { cancelled = true; };
  }, [item.id, item.updatedAt, item.databaseId, expression, revision, supplied]);
  const raw = object(supplied ?? result), value = computedValue(supplied ?? result);
  if (error || raw.isError || raw.kind === 'error' || raw.type === 'error') return <span className="ax-computed-error" title={error || String(raw.value ?? raw.displayText)}>#ERROR</span>;
  if (value == null) return <span className="ax-muted">—</span>;
  const key = typeof format === 'string' ? format : Object.keys(format)[0] ?? 'automatic';
  if (key === 'progressBar' && typeof value === 'number') {
    const percent = Math.min(100, Math.max(0, Math.abs(value) <= 1 ? value * 100 : value));
    return <span className="ax-formula-progress"><progress value={percent} max={100} /><span>{Math.round(percent)}%</span></span>;
  }
  if (supplied !== undefined && typeof raw.formatted === 'string') return <span title={raw.formatted}>{raw.formatted || '—'}</span>;
  if (raw.type === 'date' || key === 'isoDate') return <span>{typeof value === 'number' ? toDateInput(value) : String(value)}</span>;
  if (typeof value === 'number') {
    if (key === 'percent') return <span>{(Math.abs(value) <= 1 ? value * 100 : value).toFixed(1)}%</span>;
    if (key === 'number') {
      const configured = typeof format === 'string' ? 2 : Number(object(format.number).decimals ?? 2);
      const digits = Number.isFinite(configured) ? Math.max(0, Math.min(6, Math.trunc(configured))) : 2;
      return <span>{value.toFixed(digits)}</span>;
    }
    if (key === 'currency') return <span>{typeof format === 'string' ? '$' : String(object(format.currency).symbol ?? '$')}{value.toFixed(2)}</span>;
    return <span>{Number(value.toFixed(2)).toString()}</span>;
  }
  return <span title={String(value)}>{typeof value === 'boolean' ? String(value) : value}</span>;
}
