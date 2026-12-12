import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { AlertCircle, Check, ChevronDown, Code2, Copy, Download, LockKeyhole, Play, RefreshCw, Sparkles, X } from 'lucide-react';
import { PadMenu, PadMenuDivider, PadMenuItem } from './PadMenu';
import { padApi } from './padApi';
import { padStoreVersion } from './padStore';
import { errorMessage, isPrivateNote, record, stringValue } from './types';
import type { PadCodeDiagnostic, PadTemplate, Translate } from './types';

interface Props {
  diagramId: string;
  xml: string;
  title: string;
  visibilityRevision: number;
  disabled: boolean;
  t: Translate;
  onClose: () => void;
  onApply: (source: string) => Promise<void>;
  onExport: (filename: string, content: string, mime: string, base64?: boolean, isCurrent?: () => boolean) => Promise<void>;
  onCopy: (text: string) => Promise<void>;
}

interface Draft { diagramId: string; text: string }
interface SealedDraft extends Draft { revoked: Set<string> | null }
interface AccessState { epoch: number; blockedAt: number | null }

/** A replacement editor drops the old textarea's DOM undo stack and all diagnostic state. */
export function PadCodePanel(props: Props) {
  const { diagramId, visibilityRevision, disabled, t } = props;
  const root = useRef<HTMLElement>(null), live = useRef<Draft | null>(null);
  const sealed = useRef(new Map<string, SealedDraft>());
  const version = useRef(padStoreVersion()).current;
  const token = useMemo(() => ({ diagramId, visibilityRevision }), [diagramId, visibilityRevision]);
  const owner = useRef(token), inactive = useRef(disabled), epoch = useRef(0);
  const mounted = useRef(true);
  const [access, setAccess] = useState<AccessState>({ epoch: 0, blockedAt: null });
  const [checking, setChecking] = useState(false), [failed, setFailed] = useState(false);
  useLayoutEffect(() => {
    if (owner.current !== token) {
      if (owner.current.diagramId !== token.diagramId) live.current = null;
      setChecking(false); setFailed(false);
    }
    owner.current = token; inactive.current = disabled;
  }, [token, disabled]);

  useLayoutEffect(() => {
    mounted.current = true;
    const conceal = (event: Event) => {
      const next = ++epoch.current;
      // The synchronous event runs before React's next commit. Hide and clear the
      // old DOM immediately, while retaining any unapplied text only in memory.
      if (root.current) {
        root.current.inert = true; root.current.style.visibility = 'hidden';
        const field = root.current.querySelector('textarea');
        if (field) { field.blur(); field.value = ''; field.defaultValue = ''; }
      }
      const ids = record((event as CustomEvent<unknown>).detail).noteIds;
      const targeted = Array.isArray(ids) && ids.length > 0 && ids.every(id => typeof id === 'string' && id.trim());
      const revoked = targeted ? new Set<string>(ids.map(id => String(id).trim().toUpperCase())) : null;
      const draft = live.current;
      if (draft) sealed.current.set(draft.diagramId, { ...draft, revoked: new Set<string>() });
      live.current = null;
      for (const saved of sealed.current.values()) {
        if (!revoked) saved.revoked = null;
        else if (saved.revoked) for (const id of revoked) saved.revoked.add(id);
      }
      if (event.type === 'aexus:store-replaced') sealed.current.clear();
      setChecking(false); setFailed(false);
      setAccess({ epoch: next, blockedAt: owner.current.visibilityRevision });
    };
    window.addEventListener('aexus:note-visibility-invalidated', conceal);
    window.addEventListener('aexus:store-replaced', conceal);
    return () => {
      mounted.current = false;
      window.removeEventListener('aexus:note-visibility-invalidated', conceal);
      window.removeEventListener('aexus:store-replaced', conceal);
    };
  }, []);

  const blocked = access.blockedAt !== null && visibilityRevision <= access.blockedAt;
  const saved = sealed.current.get(diagramId);
  const isCurrent = useCallback(() => mounted.current && version === padStoreVersion() && epoch.current === access.epoch
    && owner.current === token,
  [version, access.epoch, token]);
  const canAct = () => isCurrent() && !inactive.current && !blocked;
  const discard = () => {
    if (!canAct() || checking) return;
    sealed.current.delete(diagramId); live.current = null;
    setFailed(false); setAccess({ epoch: ++epoch.current, blockedAt: null });
  };
  const restore = async () => {
    if (!canAct() || checking || !saved?.revoked?.size) return;
    setChecking(true); setFailed(false);
    try {
      for (const id of saved.revoked) {
        const note = await padApi.note(id);
        if (!canAct() || sealed.current.get(diagramId) !== saved) return;
        if (note.id.toUpperCase() !== id || isPrivateNote(note) || note.document == null) { setFailed(true); return; }
      }
      if (!canAct() || sealed.current.get(diagramId) !== saved) return;
      live.current = { diagramId, text: saved.text }; sealed.current.delete(diagramId);
      setChecking(false); setAccess({ epoch: ++epoch.current, blockedAt: null });
    } catch { if (isCurrent()) setFailed(true); }
    finally { if (isCurrent()) setChecking(false); }
  };

  return <aside key={diagramId + ':' + access.epoch + ':' + visibilityRevision} ref={root} className="pad-code-panel" data-workspace-focus="editor" aria-label="Canvas DSL">
    {blocked || saved ? <div className="pad-pane-loading" role="status">
      <LockKeyhole size={22} />
      {blocked ? <span>{t('正在重新核对笔记访问权限…', 'Checking note access…')}</span> : <>
        <strong>{t('代码草稿已封存', 'Code draft protected')}</strong>
        <span>{saved?.revoked
          ? t('请先解锁相关笔记，再验证并恢复草稿。', 'Unlock the affected notes before verifying and restoring this draft.')
          : t('无法确认此前所有笔记的访问权限，草稿将保持隐藏。', 'Access to all previous notes cannot be verified. This draft will stay hidden.')}</span>
        {saved?.revoked && <button type="button" className="pad-primary-button" disabled={checking || disabled} onClick={() => void restore()}>
          {checking ? t('正在验证…', 'Verifying…') : t('验证并恢复草稿', 'Verify and restore draft')}</button>}
        {failed && <span role="alert">{t('仍有相关笔记不可读取，草稿继续封存。', 'Some affected notes are still unavailable. The draft remains protected.')}</span>}
        <button type="button" className="pad-text-button" disabled={checking || disabled} onClick={discard}>
          {t('放弃旧草稿并从当前画布重新生成', 'Discard old draft and regenerate from current canvas')}</button>
      </>}
    </div> : <CodeEditor {...props} live={live} isCurrent={isCurrent} />}
  </aside>;
}

interface EditorProps extends Props {
  live: { current: Draft | null };
  isCurrent: () => boolean;
}

function CodeEditor({ diagramId, xml, title, disabled, t, onClose, onApply, onExport, onCopy, live, isCurrent }: EditorProps) {
  const restored = live.current?.diagramId === diagramId ? live.current : null;
  const [source, setSource] = useState(restored?.text ?? '');
  const [composing, setComposing] = useState(false);
  const [dirty, setDirty] = useState(!!restored);
  const [newerCanvas, setNewerCanvas] = useState(!!restored);
  const [diagnostics, setDiagnostics] = useState<PadCodeDiagnostic[]>([]);
  const [templates, setTemplates] = useState<PadTemplate[]>([]);
  const [acting, setActing] = useState(false), [refreshing, setRefreshing] = useState(false);
  const busy = acting || refreshing;
  const [validating, setValidating] = useState(false);
  const [validatedSource, setValidatedSource] = useState<string | null>(null);
  const [valid, setValid] = useState(false);
  const [error, setError] = useState('');
  const [copied, setCopied] = useState(false);
  const dirtyRef = useRef(!!restored);
  const seen = useRef<string | null>(restored ? xml : null);
  const generation = useRef(0);
  const validationGeneration = useRef(0);
  const editRevision = useRef(0);
  const composingRef = useRef(false);
  const editor = useRef<HTMLTextAreaElement>(null);

  const refresh = useCallback(async () => {
    if (!isCurrent() || disabled || composingRef.current) return;
    const current = ++generation.current;
    const validRequest = () => current === generation.current && isCurrent();
    setRefreshing(true); setError('');
    try {
      const text = await padApi.toDSL(xml, validRequest);
      if (!validRequest()) return;
      seen.current = xml;
      live.current = null; dirtyRef.current = false;
      setSource(text); setDirty(false); setNewerCanvas(false);
    } catch (reason) { if (validRequest()) setError(errorMessage(reason)); }
    finally { if (validRequest()) setRefreshing(false); }
  }, [xml, disabled, live, isCurrent]);

  useEffect(() => {
    if (!isCurrent()) return;
    setRefreshing(false);
    if (!disabled && !composingRef.current && seen.current !== xml) {
      if (dirtyRef.current) setNewerCanvas(true);
      else void refresh();
    }
    return () => { generation.current += 1; };
  }, [xml, disabled, dirty, composing, refresh, isCurrent]);

  useEffect(() => {
    if (!isCurrent()) return;
    let active = true;
    void padApi.templates().then((value) => {
      if (active && isCurrent()) setTemplates(value);
    }).catch((reason: unknown) => { if (active && isCurrent()) setError(errorMessage(reason)); });
    return () => { active = false; };
  }, [isCurrent]);

  useEffect(() => {
    if (!isCurrent()) return;
    const current = ++validationGeneration.current;
    const validRequest = () => current === validationGeneration.current && isCurrent();
    setValid(false); setValidatedSource(null); setDiagnostics([]);
    if (composing || !source.trim()) { setValidating(false); return; }
    setValidating(true);
    const timer = window.setTimeout(() => {
      if (!validRequest()) return;
      void padApi.validate(source).then((result) => {
        if (!validRequest()) return;
        setDiagnostics(result.diagnostics ?? []);
        setValid(result.valid === true); setValidatedSource(source);
        if (result.valid === false && !(result.diagnostics?.length)) setError(t('代码未通过验证。', 'The code did not pass validation.'));
      }).catch((reason: unknown) => { if (validRequest()) setError(errorMessage(reason)); })
        .finally(() => { if (validRequest()) setValidating(false); });
    }, 140);
    return () => { window.clearTimeout(timer); validationGeneration.current += 1; };
  }, [source, composing, t, isCurrent]);

  // A late XML projection must not replace a keystroke between React commits.
  // Invalidate synchronously, including when a draft is already dirty.
  const cancelProjection = () => {
    generation.current += 1;
    editRevision.current += 1;
    setRefreshing(false);
  };
  const endComposition = () => { composingRef.current = false; setComposing(false); };
  const change = (next: string) => {
    if (disabled || !isCurrent()) return;
    cancelProjection();
    live.current = { diagramId, text: next };
    dirtyRef.current = true; setDirty(true); setSource(next); setError('');
  };
  const act = async (action: () => Promise<void>) => {
    if (disabled || busy || !isCurrent()) return;
    setActing(true); setError('');
    try { await action(); } catch (reason) { if (isCurrent()) setError(errorMessage(reason)); }
    finally { if (isCurrent()) setActing(false); }
  };
  const apply = async () => {
    const revision = editRevision.current;
    await onApply(source);
    if (!isCurrent() || revision !== editRevision.current) return;
    live.current = null; dirtyRef.current = false; setDirty(false); setNewerCanvas(false);
  };
  const copy = async (text: string) => {
    if (!isCurrent()) return;
    await onCopy(text);
    if (!isCurrent()) return;
    setCopied(true);
    window.setTimeout(() => { if (isCurrent()) setCopied(false); }, 1500);
  };
  const loadTemplate = async (id: string) => {
    const revision = editRevision.current;
    const result = await padApi.template(id);
    if (!isCurrent() || revision !== editRevision.current) return;
    const text = typeof result === 'string' ? result : stringValue(record(result).dsl);
    if (!text) throw new Error(t('模板未返回代码。', 'The template did not return code.'));
    change(text);
  };
  const safeTitle = (title.trim() || 'canvas').replace(/[\\/:*?"<>|]/g, '-');
  const errors = diagnostics.filter((item) => item.severity === 'error');
  const renderSvg = async (toClipboard: boolean) => {
    const result = await padApi.svg(source);
    if (!isCurrent()) return;
    const svg = typeof result === 'string' ? result : stringValue(record(result).svg);
    if (!svg) throw new Error(t('未返回 SVG。', 'No SVG was returned.'));
    if (toClipboard) await copy(svg);
    else await onExport(safeTitle + '.svg', svg, 'image/svg+xml', false, isCurrent);
  };
  return <>
    <header className="pad-code-header"><Code2 size={13}/><strong>Canvas DSL</strong>{dirty && <span className="pad-dirty-dot" title={t('代码已修改', 'Unapplied changes')}/>}
      <div className="pad-header-spacer"/>
      <PadMenu title={t('内置模板', 'Built-in templates')} label={<><Sparkles size={12}/><span>{t('模板', 'Templates')} ({templates.length})</span><ChevronDown size={9}/></>} disabled={busy || disabled}>{(close) => <>
        {templates.map((template) => <PadMenuItem key={template.id} onClick={() => { close(); void act(() => loadTemplate(template.id)); }}>{template.name}</PadMenuItem>)}
        {templates.length === 0 && <div className="pad-menu-section">{t('正在读取模板…', 'Loading templates…')}</div>}
      </>}</PadMenu>
      <button type="button" className="pad-icon-button" title={t('刷新画布代码', 'Refresh from canvas')} aria-label={t('刷新画布代码', 'Refresh from canvas')} disabled={busy || disabled} onClick={() => void refresh()}><RefreshCw size={13}/></button>
      <button type="button" className="pad-icon-button" title={t('关闭代码', 'Close code')} aria-label={t('关闭代码', 'Close code')} onClick={() => { if (isCurrent()) onClose(); }}><X size={13}/></button>
    </header>
    {newerCanvas && <div className="pad-code-update"><span>{t('画布有新更改', 'Canvas has new changes')}</span><button type="button" disabled={busy || disabled} onClick={() => void refresh()}>{t('刷新', 'Refresh')}</button></div>}
    <textarea ref={editor} wrap="soft" className="pad-code-editor" value={source} readOnly={acting || disabled || (refreshing && seen.current === null)} spellCheck={false} autoCapitalize="off" autoCorrect="off" aria-label={t('画布 DSL 代码', 'Canvas DSL source')} onChange={(event) => change(event.target.value)}
      onCompositionStart={() => { composingRef.current = true; cancelProjection(); setComposing(true); }}
      onCompositionEnd={endComposition} onBlur={endComposition}
      onCopy={(event) => { if (disabled || !isCurrent()) event.preventDefault(); }}
      onCut={(event) => { if (disabled || busy || !isCurrent()) event.preventDefault(); }}
      onKeyDown={(event) => {
        if (disabled || busy || !isCurrent() || composing || event.nativeEvent.isComposing || event.keyCode === 229) return;
        if (event.key === 'Tab') {
          event.preventDefault(); const target = event.currentTarget; const start = target.selectionStart; const end = target.selectionEnd;
          change(`${source.slice(0, start)}  ${source.slice(end)}`);
          requestAnimationFrame(() => { if (isCurrent()) editor.current?.setSelectionRange(start + 2, start + 2); });
        }
      }}/>
    {diagnostics.length > 0 && <div className="pad-code-diagnostics" aria-live="polite">{diagnostics.slice(0, 8).map((item, index) => <button key={`${item.line}:${item.column}:${index}`} type="button" className={item.severity} onClick={() => { if (!isCurrent()) return; const lines = source.split('\n'); const offset = lines.slice(0, Math.max(0, item.line - 1)).reduce((sum, line) => sum + line.length + 1, 0) + Math.max(0, item.column - 1); editor.current?.focus(); editor.current?.setSelectionRange(offset, offset); }}><AlertCircle size={12}/><span>{item.line}:{item.column} {item.message}</span></button>)}</div>}
    {error && <div className="pad-inline-error" role="alert">{error}</div>}
    <footer className="pad-code-footer">
      <button type="button" className="pad-primary-button" disabled={disabled || busy || validating || !valid || validatedSource !== source || errors.length > 0 || !source.trim()} onClick={() => void act(apply)}><Play size={11} fill="currentColor"/>{t('应用到画布', 'Apply to Canvas')}</button>
      <span className="pad-code-validity" role="status">{copied ? t('已复制', 'Copied') : validating ? t('检查中…', 'Checking…') : ''}</span>
      <PadMenu title={t('导出代码', 'Export code')} label={<><Download size={13}/>{t('导出', 'Export')}</>} disabled={disabled || busy || !source}>{(close) => <>
        <PadMenuItem icon={<Copy size={14}/>} onClick={() => { close(); void act(() => copy(source)); }}>{t('复制 DSL 代码', 'Copy DSL Code')}</PadMenuItem>
        <PadMenuItem icon={<Check size={14}/>} disabled={!valid || validatedSource !== source} onClick={() => { close(); void act(() => renderSvg(true)); }}>{t('复制渲染 SVG', 'Copy Rendered SVG')}</PadMenuItem>
        <PadMenuDivider/>
        <PadMenuItem onClick={() => { close(); void act(() => onExport(safeTitle + '.aexuscanvas', source, 'text/plain', false, isCurrent)); }}>{t('导出 .aexuscanvas 文件…', 'Export .aexuscanvas File…')}</PadMenuItem>
        <PadMenuItem disabled={!valid || validatedSource !== source} onClick={() => { close(); void act(() => renderSvg(false)); }}>{t('导出 SVG 文件…', 'Export SVG File…')}</PadMenuItem>
      </>}</PadMenu>
    </footer>
  </>;
}
