import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import type { InputHTMLAttributes, Ref, TextareaHTMLAttributes } from 'react';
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
    unregister.current ??= registerWorkspaceFlush(() => { composing.current = false; commit(); }, { priority: -10 });
    if (!composing.current) timer.current = setTimeout(commit, 350);
  };
  const mergedClass = [className, invalid ? 'is-invalid' : ''].filter(Boolean).join(' ') || undefined;
  return <input {...input} className={mergedClass} aria-invalid={invalid || undefined} value={draft ?? value}
    onChange={event => {
      if ((event.nativeEvent as InputEvent).isComposing) composing.current = true;
      change(event.currentTarget.value);
    }}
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
        event.preventDefault();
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

function useImeField(
  value: string,
  onCommit: (next: string) => void,
  readOnly: boolean | undefined,
  beforeFlush?: Set<() => void>,
) {
  const [composingText, setComposingText] = useState<string | null>(null);
  const composingRef = useRef(false);
  const pendingRef = useRef<string | null>(null);
  const mountedRef = useRef(true);
  const latestRef = useRef({ value, onCommit, readOnly });
  latestRef.current = { value, onCommit, readOnly };

  const flushComposing = () => {
    if (!composingRef.current) return;
    composingRef.current = false;
    const raw = pendingRef.current;
    pendingRef.current = null;
    if (mountedRef.current) setComposingText(null);
    if (raw !== null && !latestRef.current.readOnly && raw !== latestRef.current.value) {
      latestRef.current.onCommit(raw);
    }
  };

  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
      flushComposing();
    };
  }, []);

  useEffect(() => registerWorkspaceFlush(() => { flushComposing(); }, { priority: -5 }), []);

  useEffect(() => {
    if (!beforeFlush) return;
    const handler = () => { flushComposing(); };
    beforeFlush.add(handler);
    return () => { beforeFlush.delete(handler); };
  }, [beforeFlush]);

  return {
    displayValue: composingText ?? value,
    onCompositionStart: (current: string) => {
      composingRef.current = true;
      pendingRef.current = current;
      setComposingText(current);
    },
    onCompositionEnd: (current: string) => {
      composingRef.current = false;
      pendingRef.current = null;
      setComposingText(null);
      if (!latestRef.current.readOnly && current !== latestRef.current.value) latestRef.current.onCommit(current);
    },
    onChange: (current: string, nativeIsComposing: boolean) => {
      if (composingRef.current || nativeIsComposing) {
        composingRef.current = true;
        pendingRef.current = current;
        setComposingText(current);
        return;
      }
      if (!latestRef.current.readOnly && current !== latestRef.current.value) latestRef.current.onCommit(current);
    },
    onBlur: (current: string) => {
      if (!composingRef.current) return;
      composingRef.current = false;
      pendingRef.current = null;
      setComposingText(null);
      if (!latestRef.current.readOnly && current !== latestRef.current.value) latestRef.current.onCommit(current);
    },
  };
}

export function ImeInput({ value, onValueChange, beforeFlush, inputRef, onBlur, ...props }: Omit<InputHTMLAttributes<HTMLInputElement>, 'value' | 'onChange'> & {
  value: string;
  onValueChange: (value: string) => void;
  beforeFlush?: Set<() => void>;
  inputRef?: Ref<HTMLInputElement>;
}) {
  const ime = useImeField(value, onValueChange, props.readOnly || props.disabled, beforeFlush);
  return <input {...props} ref={inputRef} value={ime.displayValue}
    onCompositionStart={event => ime.onCompositionStart(event.currentTarget.value)}
    onCompositionEnd={event => ime.onCompositionEnd(event.currentTarget.value)}
    onChange={event => ime.onChange(event.currentTarget.value, Boolean((event.nativeEvent as InputEvent).isComposing))}
    onBlur={event => { ime.onBlur(event.currentTarget.value); onBlur?.(event); }} />;
}

export function ImeTextarea({ value, onValueChange, beforeFlush, textareaRef, onBlur, ...props }: Omit<TextareaHTMLAttributes<HTMLTextAreaElement>, 'value' | 'onChange'> & {
  value: string;
  onValueChange: (value: string) => void;
  beforeFlush?: Set<() => void>;
  textareaRef?: Ref<HTMLTextAreaElement>;
}) {
  const ime = useImeField(value, onValueChange, props.readOnly || props.disabled, beforeFlush);
  return <textarea {...props} ref={textareaRef} value={ime.displayValue}
    onCompositionStart={event => ime.onCompositionStart(event.currentTarget.value)}
    onCompositionEnd={event => ime.onCompositionEnd(event.currentTarget.value)}
    onChange={event => ime.onChange(event.currentTarget.value, Boolean((event.nativeEvent as InputEvent).isComposing))}
    onBlur={event => { ime.onBlur(event.currentTarget.value); onBlur?.(event); }} />;
}
