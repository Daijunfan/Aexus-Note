import { useEffect, useRef, useState } from 'react';
import { AlertTriangle, Check, Code2, Copy, Download, X } from 'lucide-react';
import { MapDialog } from './MapDialog';
import { mapVisibility, useMapVisibility } from './mapVisibility';
import { errorText, mapApi } from './mapApi';
import { copyMapText, exportMapText } from './platform';
import type { MapDocument, NoteSummary, Translate } from './types';

const SAMPLE = 'map "System Architecture"\n\nnode client "Client" [color: #007AFF]\nnode api "API Gateway" [color: #34C759, map-note]\nnode auth "Auth Service" [color: #AF52DE]\nnode db "Database" [color: #FF9500]\n\nclient -> api : "HTTPS"\napi <-> auth : "JWT"\napi -.-> db : "Async I/O"';
interface Props {
  map: MapDocument; notes: NoteSummary[]; translate: Translate; onClose: () => void;
  masked: boolean; openedAt: number; onReload: () => void;
  onApply: (code: string, createNew: boolean) => Promise<void>;
}
export function MapCodeDialog({ map, notes, translate: t, onClose, onApply, masked, openedAt, onReload }: Props) {
  const visibility = useMapVisibility();
  const [code, setCode] = useState('');
  const [busy, setBusy] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);
  const textareaRef = useRef<HTMLTextAreaElement>(null);
  const wasBusyRef = useRef(true);
  useEffect(() => {
    if (wasBusyRef.current && !busy) {
      textareaRef.current?.focus({ preventScroll: true });
    }
    wasBusyRef.current = busy;
  }, [busy]);
  useEffect(() => {
    let active = true;
    if (openedAt !== mapVisibility()) return;
    void mapApi.serializeCode(map, notes).then(result => { if (active && openedAt === mapVisibility()) setCode(result.code); })
      .catch((cause: unknown) => { if (active && openedAt === mapVisibility()) setError(errorText(cause)); })
      .finally(() => { if (active && openedAt === mapVisibility()) setBusy(false); });
    return () => { active = false; };
    // The opening snapshot must not overwrite an in-progress code draft.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);
  useEffect(() => {
    if (!copied) return;
    const timeout = window.setTimeout(() => setCopied(false), 1500);
    return () => window.clearTimeout(timeout);
  }, [copied]);
  // Keep the private draft in memory. A stale buffer is never reused as a new export.
  if (masked) return null;
  if (openedAt !== visibility) return <MapDialog title={t('拓扑代码已隐藏', 'Topology Code Hidden')} onClose={onClose} className="map-confirm">
    <h2>{t('拓扑代码已隐藏', 'Topology Code Hidden')}</h2>
    <p>{t('笔记访问权限已变化。关闭或重新读取会放弃旧代码草稿。', 'Note access has changed. Closing or reloading will discard the previous code draft.')}</p>
    <footer><button className="map-button" onClick={onClose}>{t('关闭', 'Close')}</button>
      <button className="map-button is-primary" onClick={onReload}>{t('重新读取', 'Reload')}</button></footer>
  </MapDialog>;
  const apply = async (createNew: boolean) => {
    if (openedAt !== mapVisibility()) return;
    setBusy(true); setError(null);
    try { await onApply(code, createNew); if (openedAt === mapVisibility()) onClose(); }
    catch (cause) { setError(errorText(cause)); }
    finally { setBusy(false); }
  };
  return <MapDialog title={t('拓扑代码 · 导出与渲染', 'Topology Code · Export & Render')} onClose={onClose} busy={busy} className="map-code-dialog">
    <header><Code2 size={17} className="map-accent" /><div className="map-code-heading">
      <h2>{t('拓扑代码 · 导出与渲染', 'Topology Code · Export & Render')}</h2>
      <p>{t('支持单向、双向、虚线与节点笔记绑定', 'Directed, bidirectional, dashed edges and note bindings')}</p>
    </div>
      <button className="map-button" disabled={busy} onClick={() => { setCode(SAMPLE); setError(null); }}>{t('示例', 'Sample')}</button>
      <button className="map-button" disabled={busy} onClick={() => { void copyMapText(code).then(() => setCopied(true)).catch((cause: unknown) => setError(errorText(cause))); }}>
        {copied ? <Check size={13} /> : <Copy size={13} />}<span>{copied ? t('已复制', 'Copied') : t('复制', 'Copy')}</span>
      </button>
      <button className="map-button" disabled={busy} onClick={() => { void exportMapText(map.title, code, () => openedAt === mapVisibility()).catch((cause: unknown) => setError(errorText(cause))); }}><Download size={13} /><span>{t('导出文件', 'Save File')}</span></button>
      <button className="map-icon-button" disabled={busy} onClick={onClose} aria-label={t('关闭', 'Close')}><X size={15} /></button>
    </header>
    <textarea ref={textareaRef} aria-label={t('拓扑代码', 'Topology code')} spellCheck={false} value={code} disabled={busy}
      onChange={event => { setCode(event.target.value); setError(null); }} />
    {error && <div className="map-code-error" role="alert"><AlertTriangle size={14} /><pre>{error}</pre></div>}
    <footer><span className="map-code-syntax">{'A -> B : "label"  |  A <-> B  |  A -.-> B'}</span>
      <button className="map-button" disabled={busy} onClick={onClose}>{t('取消', 'Cancel')}</button>
      <button className="map-button" disabled={busy || !code.trim()} onClick={() => { void apply(true); }}>{t('渲染为新图谱', 'Render as New Map')}</button>
      <button className="map-button is-primary" disabled={busy || !code.trim()} onClick={() => { void apply(false); }}>{t('渲染到当前图谱', 'Render to Current Map')}</button>
    </footer>
  </MapDialog>;
}
