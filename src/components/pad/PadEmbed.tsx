import { useCallback, useLayoutEffect, useRef, useState } from 'react';
import { flushSync } from 'react-dom';
import { ArrowUpRight, ChevronDown, LoaderCircle, Shapes, Trash2 } from 'lucide-react';
import { assertPadStore, padRequest as request, padStoreVersion } from './padStore';
import { useWorkspaceStore, withWorkspaceWriteBarrier } from '../../store';
import { PadMenu, PadMenuItem } from './PadMenu';
import { padApi } from './padApi';
import { usePadEnvironment } from './usePadEnvironment';
import { errorMessage, isPadUnavailable, record, stringValue } from './types';
import type { PadDiagram } from './types';
import './pad.css';

export interface PadEmbedProps {
  diagramId: string;
  caption?: string | null;
  revision?: number;
  /** Native inline thumbnail is 190 px; host may constrain it between 120 and 600. */
  height?: number;
  readOnly?: boolean;
  onOpen?: (diagramId: string) => void;
  onChange?: (diagramId: string, caption: string) => void;
  onDelete?: () => void;
}

/** Native InlineDrawioDiagramBlockView: live saved projection, one studio write owner. */
export function PadEmbed(props: PadEmbedProps) {
  const [generation, setGeneration] = useState(0);
  useLayoutEffect(() => {
    // The embedded preview can contain any bound Note. Retire the image and
    // all outstanding reads before the host schedules its revision refresh.
    const replace = () => flushSync(() => setGeneration((value) => value + 1));
    window.addEventListener('aexus:note-visibility-invalidated', replace);
    window.addEventListener('aexus:store-replaced', replace);
    return () => {
      window.removeEventListener('aexus:note-visibility-invalidated', replace);
      window.removeEventListener('aexus:store-replaced', replace);
    };
  }, []);
  return <PadEmbedContent key={generation + ':' + props.diagramId} {...props}/>;
}

function PadEmbedContent({ diagramId, caption, revision: suppliedRevision, height = 190, readOnly = false, onOpen, onChange, onDelete }: PadEmbedProps) {
  const [storeVersion] = useState(padStoreVersion);
  const { t, dark } = usePadEnvironment();
  const storeRevision = useWorkspaceStore((state) => state.revision);
  const revision = suppliedRevision ?? storeRevision;
  const [diagram, setDiagram] = useState<PadDiagram | null>(null);
  const [choices, setChoices] = useState<Array<Pick<PadDiagram, 'id' | 'title'>>>([]);
  const [preview, setPreview] = useState('');
  const [error, setError] = useState('');
  const [verified, setVerified] = useState({ id: '', revision: -1 });
  const svgCacheRef = useRef<{ key: string; xml: string; svg: string } | null>(null);
  const loadChoices = useCallback(() => {
    void padApi.list().then((value) => {
      if (storeVersion === padStoreVersion()) setChoices(value.map(({ id, title }) => ({ id, title })));
    }).catch(() => { if (storeVersion === padStoreVersion()) setChoices([]); });
  }, [storeVersion]);
  useLayoutEffect(() => {
    let cancelled = false;
    const current = () => !cancelled && storeVersion === padStoreVersion();
    void padApi.get(diagramId).then(async (value) => {
      if (!current()) return;
      if (value.id.toUpperCase() !== diagramId.toUpperCase() || isPadUnavailable(value)) {
        throw new Error(t('此画布无法读取，原始内容已保留。', 'This canvas cannot be read. The original is preserved.'));
      }
      // The core removes stored SVG for private bindings. Render only from
      // this generation's protected XML when no approved preview is returned.
      const cacheKey = `${value.id}:${value.updatedAt}:${value.svgPreview ? 'stored' : dark ? 'dark' : 'light'}`;
      let svg = value.svgPreview ?? '';
      if (!svg) {
        if (svgCacheRef.current?.key === cacheKey && svgCacheRef.current.xml === value.xmlContent) {
          svg = svgCacheRef.current.svg;
        } else {
          const document = await request('canvas.xml.decode', { xml: value.xmlContent });
          if (!current()) return;
          const rendered = await request('canvas.dsl.svg', { document, isDark: dark });
          if (!current()) return;
          svg = stringValue(record(rendered).svg);
          if (!svg.trim()) throw new Error(t('画布预览不可用。', 'Canvas preview unavailable.'));
          svgCacheRef.current = { key: cacheKey, xml: value.xmlContent, svg };
        }
      } else {
        svgCacheRef.current = { key: cacheKey, xml: value.xmlContent, svg };
      }
      setDiagram(value); setPreview(svg); setVerified({ id: diagramId, revision }); setError('');
    }).catch((reason: unknown) => {
      if (!current()) return;
      setDiagram(null); setPreview(''); setError(errorMessage(reason)); setVerified({ id: diagramId, revision });
    });
    return () => { cancelled = true; };
  }, [diagramId, revision, dark, t, storeVersion]);
  const initialLoading = verified.id !== diagramId;
  const open = () => {
    if (storeVersion !== padStoreVersion()) return;
    if (onOpen) { onOpen(diagramId); return; }
    void withWorkspaceWriteBarrier(() => {
      assertPadStore(storeVersion); useWorkspaceStore.getState().navigateTo('pad', diagramId);
    }).catch((reason: unknown) => setError(errorMessage(reason)));
  };
  const title = initialLoading || error ? t('节点流图', 'Node Flow') : diagram?.title || caption || t('节点流图不可用', 'Node Flow unavailable');
  return <section className="pad-embed" aria-label={title} contentEditable={false}>
    <header><Shapes size={13} style={{ color: diagram?.accentHex || 'var(--pad-accent)' }}/>
      {!readOnly && onChange ? <PadMenu allowOutsidePad onPresent={loadChoices} title={t('选择节点流图', 'Choose Node Flow')} label={<><strong>{title}</strong><ChevronDown size={10}/></>} width={280}>
        {(close) => <>{choices.map((choice) => <PadMenuItem key={choice.id} checked={choice.id === diagramId} onClick={() => { onChange(choice.id, choice.title); close(); }}>{choice.title || t('未命名节点流图', 'Untitled Node Flow')}</PadMenuItem>)}</>}
      </PadMenu> : <strong>{title}</strong>}
      <span className="pad-header-spacer"/>
      {diagram && <button type="button" className="pad-icon-button" aria-label={t('在节点流图中打开', 'Open in Node Flow')} onClick={open}><ArrowUpRight size={15}/></button>}
      {!readOnly && onDelete && <button type="button" className="pad-icon-button" aria-label={t('移除内嵌卡片', 'Remove embedded card')} onClick={onDelete}><Trash2 size={13}/></button>}
    </header>
    <div className="pad-embed-preview" style={{ height: Math.min(600, Math.max(120, height)) }} onDoubleClick={() => { if (diagram && !initialLoading) open(); }}>
      {initialLoading ? <LoaderCircle size={20} className="pad-spinner" aria-label={t('正在读取画布…', 'Loading canvas…')}/> : error ? <p role="alert">{error}</p> : preview ? <img src={`data:image/svg+xml;charset=utf-8,${encodeURIComponent(preview)}`} alt={title} draggable={false}/> : <Shapes size={30}/>}
    </div>
  </section>;
}
