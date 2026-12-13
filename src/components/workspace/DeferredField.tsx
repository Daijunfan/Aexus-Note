import { useLayoutEffect, useRef, useState } from 'react';
import type { InputHTMLAttributes } from 'react';
import { registerWorkspaceFlush } from '../../store';
import { workspaceGeneration } from './lifecycle';

type Props = Omit<InputHTMLAttributes<HTMLInputElement>, 'value' | 'onChange'> & {
  value: string;
  onCommit: (value: string) => void;
  validate?: (value: string) => boolean;
};

// A grid can contain thousands of inputs. Only register dirty fields, ahead of
// the database's write barrier so navigation also drains their queued saves.
export function DeferredField({ value, onCommit, validate, className, ...input }: Props) {
  const [draft, setDraft] = useState<string | null>(null);
  const [invalid, setInvalid] = useState(false);
  const pending = useRef<string | null>(null), composing = useRef(false), cancelled = useRef(false);
  const owner = useRef(workspaceGeneration());
  const timer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const unregister = useRef<(() => void) | undefined>(undefined);
  const latest = useRef({ value, onCommit, validate });
  useLayoutEffect(() => { latest.current = { value, onCommit, validate }; }, [value, onCommit, validate]);

  const clear = () => {
    clearTimeout(timer.current);
    unregister.current?.();
    unregister.current = undefined;
    pending.current = null;
  };
  const commit = () => {
    const text = pending.current;
    if (composing.current || text === null) return;
    if (latest.current.validate && !latest.current.validate(text)) {
      setInvalid(true);
      clearTimeout(timer.current);
      return;
    }
    setInvalid(false);
    clear();
    if (text !== latest.current.value && owner.current === workspaceGeneration()) latest.current.onCommit(text);
  };
  useLayoutEffect(() => () => { composing.current = false; commit(); clear(); }, []);
  const change = (text: string) => {
    setDraft(text);
    const ok = !latest.current.validate || latest.current.validate(text);
    setInvalid(!ok);
    pending.current = text;
    clearTimeout(timer.current);
    if (!ok) {
      unregister.current?.();
      unregister.current = undefined;
      return;
    }
    unregister.current ??= registerWorkspaceFlush(commit, { priority: -10 });
    if (!composing.current) timer.current = setTimeout(commit, 350);
  };
  const mergedClass = [className, invalid ? 'is-invalid' : ''].filter(Boolean).join(' ') || undefined;
  return <input {...input} className={mergedClass} aria-invalid={invalid || undefined} value={draft ?? value}
    onChange={event => change(event.currentTarget.value)}
    onCompositionStart={() => { composing.current = true; clearTimeout(timer.current); }}
    onCompositionEnd={event => { composing.current = false; change(event.currentTarget.value); }}
    onBlur={event => {
      composing.current = false;
      if (cancelled.current) {
        cancelled.current = false;
        return;
      }
      const text = event.currentTarget.value;
      if (pending.current !== null) pending.current = text;
      if (latest.current.validate && !latest.current.validate(text)) {
        setInvalid(true);
        setDraft(text);
        return;
      }
      commit();
      setDraft(null);
      setInvalid(false);
    }}
    onKeyDown={event => {
      if (composing.current || event.nativeEvent.isComposing || event.keyCode === 229) return;
      if (event.key === 'Escape') {
        event.stopPropagation();
        cancelled.current = true;
        clear();
        setDraft(null);
        setInvalid(false);
        event.currentTarget.blur();
        return;
      }
      if (event.key === 'Enter') { event.preventDefault(); event.currentTarget.blur(); }
    }} />;
}
