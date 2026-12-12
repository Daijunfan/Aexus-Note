import { useLayoutEffect, useRef, useState } from 'react';
import type { InputHTMLAttributes } from 'react';
import { registerWorkspaceFlush } from '../../store';
import { workspaceGeneration } from './lifecycle';

type Props = Omit<InputHTMLAttributes<HTMLInputElement>, 'value' | 'onChange'> & {
  value: string;
  onCommit: (value: string) => void;
};

// A grid can contain thousands of inputs. Only register dirty fields, ahead of
// the database's write barrier so navigation also drains their queued saves.
export function DeferredField({ value, onCommit, ...input }: Props) {
  const [draft, setDraft] = useState<string | null>(null);
  const pending = useRef<string | null>(null), composing = useRef(false);
  const owner = useRef(workspaceGeneration());
  const timer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const unregister = useRef<(() => void) | undefined>(undefined);
  const latest = useRef({ value, onCommit });
  useLayoutEffect(() => { latest.current = { value, onCommit }; }, [value, onCommit]);

  const clear = () => {
    clearTimeout(timer.current);
    unregister.current?.();
    unregister.current = undefined;
    pending.current = null;
  };
  const commit = () => {
    const text = pending.current;
    if (composing.current || text === null) return;
    clear();
    if (text !== latest.current.value && owner.current === workspaceGeneration()) latest.current.onCommit(text);
  };
  useLayoutEffect(() => () => { commit(); clear(); }, []);
  const change = (text: string) => {
    setDraft(text);
    pending.current = text;
    clearTimeout(timer.current);
    unregister.current ??= registerWorkspaceFlush(commit, { priority: -10 });
    if (!composing.current) timer.current = setTimeout(commit, 350);
  };
  return <input {...input} value={draft ?? value}
    onChange={event => change(event.currentTarget.value)}
    onCompositionStart={() => { composing.current = true; clearTimeout(timer.current); }}
    onCompositionEnd={event => { composing.current = false; change(event.currentTarget.value); }}
    onBlur={event => {
      composing.current = false;
      if (pending.current !== null) pending.current = event.currentTarget.value;
      commit();
      setDraft(null);
    }}
    onKeyDown={event => {
      if (composing.current || event.nativeEvent.isComposing || event.keyCode === 229) return;
      if (event.key === 'Enter') { event.preventDefault(); event.currentTarget.blur(); }
    }} />;
}
