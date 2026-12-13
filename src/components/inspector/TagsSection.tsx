import { useEffect, useRef, useState } from 'react';
import type { FormEvent } from 'react';
import { Plus, X } from 'lucide-react';
import { request } from '../../api';
import { withWorkspaceWriteBarrier } from '../../store';
import { normalizeTagsResult } from './data';
import { errorMessage, object, redacted } from './models';

export function TagsSection({ noteId, initialTags, onChanged, onError, t }: {
  noteId: string; initialTags: string[]; onChanged?: () => void; onError?: (message: string) => void;
  t: (zh: string, en: string) => string;
}) {
  const [tags, setTags] = useState(initialTags);
  const [adding, setAdding] = useState(false);
  const [draft, setDraft] = useState('');
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const current = useRef(true);
  const composing = useRef(false);
  const signature = initialTags.join('\u0000');
  useEffect(() => { current.current = true; return () => { current.current = false; }; }, []);
  useEffect(() => { setTags(signature ? signature.split('\u0000') : []); }, [signature]);

  const save = async (change: { add?: string; remove?: string }) => {
    if (saving) return;
    setSaving(true);
    setError(null);
    try {
      const result = await withWorkspaceWriteBarrier(async () => {
        if (!current.current) return null;
        const latest = object(await request<unknown>('note.get', { id: noteId }));
        if (!current.current) return null;
        if (redacted(latest)) throw new Error(t('笔记已锁定或删除，无法修改标签', 'This note is locked or deleted; its tags cannot be changed.'));
        const expectedUpdatedAt = latest.updatedAt;
        if (typeof expectedUpdatedAt !== 'number' || !Number.isFinite(expectedUpdatedAt)) {
          throw new Error(t('笔记响应缺少有效版本标记。', 'The note response has no valid revision token.'));
        }
        const latestTags = normalizeTagsResult(latest);
        const next = change.remove !== undefined ? latestTags.filter((tag) => tag !== change.remove)
          : [...new Set([...latestTags, ...(change.add ? [change.add] : [])])];
        return request<unknown>('note.tags', { id: noteId, tags: next, expectedUpdatedAt });
      });
      if (!current.current || result === null) return;
      setTags(normalizeTagsResult(result));
      setDraft('');
      setAdding(false);
      onChanged?.();
    } catch (cause: unknown) {
      if (!current.current) return;
      const message = errorMessage(cause);
      setError(message);
      onError?.(message);
    } finally { if (current.current) setSaving(false); }
  };
  const submit = (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (composing.current) return;
    const entered = new FormData(event.currentTarget).get('tag');
    const cleaned = typeof entered === 'string' ? entered.trim().replaceAll('#', '') : '';
    if (!cleaned) { setDraft(''); setAdding(false); return; }
    if (tags.includes(cleaned)) { setDraft(''); setAdding(false); return; }
    void save({ add: cleaned });
  };
  return <div className="ax-inspector-tags-body" aria-busy={saving}>
    {tags.length > 0 && <div className="ax-inspector-tags">
      {tags.map((tag) => <span className="ax-inspector-tag" key={tag}>
        <span title={`#${tag}`}>#{tag}</span>
        <button type="button" disabled={saving} aria-label={`${t('移除标签', 'Remove tag')} ${tag}`}
          onClick={() => void save({ remove: tag })}><X size={9} strokeWidth={2.5} aria-hidden="true" /></button>
      </span>)}
    </div>}
    {adding ? <form className="ax-inspector-tag-form" onSubmit={submit}>
      <input autoFocus name="tag" value={draft} disabled={saving} aria-label={t('输入标签', 'Add tag')}
        placeholder={t('输入标签…', 'Add tag…')}
        onCompositionStart={() => { composing.current = true; }} onCompositionEnd={() => { composing.current = false; }}
        onChange={(event) => setDraft(event.currentTarget.value)}
        onKeyDown={(event) => {
          if (event.nativeEvent.isComposing || event.nativeEvent.keyCode === 229 || composing.current) return;
          if (event.key === 'Enter') {
            event.preventDefault(); event.currentTarget.form?.requestSubmit();
          } else if (event.key === 'Escape') {
            event.stopPropagation(); setDraft(''); setAdding(false);
          }
        }} />
      <button className="ax-inspector-mini-button" type="submit" disabled={saving || !draft.trim()}>{t('添加', 'Add')}</button>
    </form> : <button className="ax-inspector-text-button" type="button" disabled={saving} onClick={() => setAdding(true)}>
      <Plus size={12} aria-hidden="true" />{t('添加标签', 'Add Tag')}
    </button>}
    {error && <p className="ax-inspector-action-error" role="alert">{error}</p>}
  </div>;
}
