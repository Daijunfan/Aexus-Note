import { useEffect, useRef, useState } from 'react';
import { Aperture } from 'lucide-react';
import { request } from '../../api';
import { withWorkspaceWriteBarrier } from '../../store';
import { loadVersions } from './data';
import { diffFromResponse, textDiff } from './document';
import { errorMessage } from './models';
import type { DiffResult, NoteVersion } from './models';
import { InspectorLoadState } from './InspectorSection';
import { useInspectorResource } from './useInspectorResource';

const NO_VERSIONS: NoteVersion[] = [];
interface DiffState { text: string; result?: DiffResult; error?: string; }

// SwiftUI's .relative emits a duration without an "ago" or "in" prefix.
function relativeDate(seconds: number, now: number, language: string): string {
  const amount = Math.floor(Math.abs(seconds - now));
  const unit = amount < 60 ? 'second' : amount < 3600 ? 'minute' : amount < 86400 ? 'hour' : 'day';
  const divisor = unit === 'second' ? 1 : unit === 'minute' ? 60 : unit === 'hour' ? 3600 : 86400;
  return new Intl.NumberFormat(language, {
    style: 'unit', unit, unitDisplay: language.startsWith('zh') ? 'short' : 'long',
  }).format(Math.floor(amount / divisor));
}

function useSnapshotClock(latest: number | undefined): number {
  const [now, setNow] = useState(() => Date.now() / 1000);
  useEffect(() => {
    if (latest === undefined) return;
    let timer: number | undefined;
    const tick = () => {
      window.clearTimeout(timer);
      if (document.hidden) return;
      const seconds = Date.now() / 1000;
      setNow(seconds);
      timer = window.setTimeout(tick, Math.abs(latest - seconds) < 60 ? 1000 : 60000);
    };
    tick();
    document.addEventListener('visibilitychange', tick);
    return () => {
      window.clearTimeout(timer);
      document.removeEventListener('visibilitychange', tick);
    };
  }, [latest]);
  return now;
}

export function HistorySection({ noteId, revision, currentText, language, t, onChanged, onError }: {
  noteId: string; revision: number; currentText: string; language: string;
  t: (zh: string, en: string) => string; onChanged?: () => void; onError?: (message: string) => void;
}) {
  const history = useInspectorResource(`${noteId}:${revision}`, true, NO_VERSIONS, () => loadVersions(noteId), noteId);
  const now = useSnapshotClock(history.value[0]?.createdAt);
  const [expanded, setExpanded] = useState<Set<string>>(() => new Set());
  const [diffs, setDiffs] = useState<Record<string, DiffState>>({});
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const mounted = useRef(true);
  useEffect(() => { mounted.current = true; return () => { mounted.current = false; }; }, []);

  const mutation = async (operation: string, versionId?: string) => {
    if (busy) return;
    setBusy(versionId ?? 'snapshot');
    setError(null);
    try {
      await withWorkspaceWriteBarrier(async () => {
        if (!mounted.current) return;
        await request<unknown>(operation, versionId ? { id: noteId, versionId } : { id: noteId, reason: 'Manual Snapshot' });
      });
      if (!mounted.current) return;
      setDiffs({});
      setExpanded(new Set());
      history.reload();
      onChanged?.();
    } catch (cause: unknown) {
      if (!mounted.current) return;
      const message = errorMessage(cause);
      setError(message);
      onError?.(message);
    } finally { if (mounted.current) setBusy(null); }
  };

  const showDiff = async (version: NoteVersion) => {
    if (expanded.has(version.id)) {
      setExpanded((value) => { const next = new Set(value); next.delete(version.id); return next; });
      return;
    }
    setExpanded((value) => new Set(value).add(version.id));
    if (diffs[version.id]?.result) return;
    setDiffs((value) => ({ ...value, [version.id]: { text: currentText } }));
    try {
      const raw = await request<unknown>('note.history.diff', { id: noteId, versionId: version.id });
      if (mounted.current) setDiffs((value) => ({ ...value, [version.id]: {
        text: currentText, result: diffFromResponse(raw, version.plainText, currentText),
      } }));
    } catch (cause: unknown) {
      if (mounted.current) setDiffs((value) => ({ ...value, [version.id]: { text: currentText, error: errorMessage(cause) } }));
    }
  };

  return <div className="ax-inspector-history" aria-busy={busy !== null}>
    <button className="ax-inspector-text-button" type="button" disabled={busy !== null}
      onClick={() => void mutation('note.history.snapshot')}>
      <Aperture size={12} aria-hidden="true" />{t('保存当前快照', 'Save Snapshot')}
    </button>
    {error && <p className="ax-inspector-action-error" role="alert">{error}</p>}
    <InspectorLoadState loading={history.loading} error={history.error} onRetry={history.reload} t={t}>
      {history.value.length === 0 ? <p className="ax-inspector-empty">{t('暂无历史快照', 'No snapshots yet')}</p>
        : history.value.slice(0, 12).map((version) => {
          const isExpanded = expanded.has(version.id);
          const state = diffs[version.id];
          const difference = isExpanded && state?.result && state.text !== currentText ? textDiff(version.plainText, currentText) : state?.result;
          const validDate = version.createdAt > 0 && Number.isFinite(version.createdAt);
          const createdDate = validDate ? new Date(version.createdAt * 1000) : null;
          const hasValidTime = createdDate !== null && Number.isFinite(createdDate.getTime());
          return <article className="ax-inspector-version" key={version.id}>
            <div className="ax-inspector-version-toolbar">
              <time dateTime={hasValidTime ? createdDate.toISOString() : undefined}
                title={hasValidTime ? createdDate.toLocaleString(language) : undefined}>{hasValidTime ? relativeDate(version.createdAt, now, language) : '—'}</time>
              <button className="ax-inspector-text-button" type="button" disabled={busy !== null}
                aria-expanded={isExpanded} onClick={() => void showDiff(version)}>{isExpanded ? t('收起', 'Hide') : t('对比', 'Diff')}</button>
              <button className="ax-inspector-mini-button" type="button" disabled={busy !== null}
                onClick={() => void mutation('note.history.restore', version.id)}>{t('恢复', 'Restore')}</button>
            </div>
            {isExpanded && <div className="ax-inspector-diff" aria-label={t('版本差异', 'Version differences')}>
              {!state?.error && !difference && <span role="status">{t('正在对比…', 'Comparing…')}</span>}
              {state?.error && <span role="alert">{state.error}</span>}
              {difference && difference.lines.slice(0, 24).map((line) => <div key={line.id}
                className={`ax-inspector-diff-line is-${line.kind}`}>
                <span aria-hidden="true">{line.kind === 'added' ? '+' : line.kind === 'removed' ? '−' : ' '}</span>
                <span>{line.text || '\u00a0'}</span>
              </div>)}
              {difference && difference.lines.length === 0 && <span>{t('没有差异', 'No changes')}</span>}
            </div>}
          </article>;
        })}
    </InspectorLoadState>
  </div>;
}
