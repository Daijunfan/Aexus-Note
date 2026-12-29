/// <reference types="vite/client" />
import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import DOMPurify from 'dompurify';
import { mountHtmlPreview, openExternalUrl } from '../../api/html-preview';
import { useLanguage } from '../common/useLanguage';
import guardSource from './previewGuard.js?raw';
import { parseSvgIntrinsicSize } from '../common/studioUtils';

export function previewDocument(source: string) {
  const doc = new DOMParser().parseFromString(source, 'text/html');
  doc.querySelectorAll('base,meta[http-equiv]').forEach(node => node.remove());
  const guard = doc.createElement('script');
  guard.textContent = guardSource;
  doc.head.prepend(guard);
  // mountHtmlPreview installs CSP ahead of the guard for srcdoc. Native previews use headers.
  return '<!DOCTYPE html>' + doc.documentElement.outerHTML;
}

export function HtmlPreview({ source, title, maxWidth }: { source: string; title: string; maxWidth: string }) {
  const t = useLanguage();
  const frame = useRef<HTMLIFrameElement>(null);
  const [link, setLink] = useState('');
  const [error, setError] = useState('');
  useEffect(() => {
    setLink(''); setError('');
    return mountHtmlPreview(frame.current!, previewDocument(source), reason => setError(reason.message));
  }, [source]);
  useEffect(() => {
    const receive = (event: MessageEvent) => {
      if (event.origin !== 'null' || event.source !== frame.current?.contentWindow || event.data?.type !== 'aexus-preview-open-url') return;
      const { url } = event.data;
      if (typeof url !== 'string' || !/^https?:\/\//i.test(url)) return;
      let target: URL;
      try { target = new URL(url); } catch { return; }
      if (!target.username && !target.password) setLink(target.href);
    };
    window.addEventListener('message', receive);
    return () => window.removeEventListener('message', receive);
  }, []);
  return <>
    <iframe ref={frame} title={title} className="ax-studio-html-iframe" style={{ maxWidth }}
      sandbox="allow-scripts" referrerPolicy="no-referrer" />
    {(link || error) && <div className="ax-preview-link" role="status">
      <span title={link}>{error || link}</span>
      {link && <button type="button" className="ax-studio-btn" onClick={() => {
        void openExternalUrl(link).catch(reason => setError(String(reason))); setLink('');
      }}>{t('在浏览器打开', 'Open in browser')}</button>}
      <button type="button" className="ax-studio-btn" onClick={() => { setLink(''); setError(''); }}>{t('关闭', 'Close')}</button>
    </div>}
  </>;
}

export function cleanSvg(source: string) {
  const clean = DOMPurify.sanitize(source, {
    USE_PROFILES: { svg: true, svgFilters: true }, RETURN_DOM_FRAGMENT: true,
    FORBID_TAGS: ['script', 'foreignObject', 'foreignobject', 'animate', 'set', 'animateTransform', 'a'],
    FORBID_ATTR: ['onload', 'onerror', 'onclick'],
  });
  const root = clean?.querySelector('svg');
  if (!root) return '';
  // HTML serialization can emit &nbsp; and other entities that fail XML sizing and PNG export.
  const xml = new XMLSerializer();
  const size = parseSvgIntrinsicSize(xml.serializeToString(root)) ?? { width: 640, height: 360 };
  if (!root.hasAttribute('viewBox')) root.setAttribute('viewBox', `0 0 ${size.width} ${size.height}`);
  // The stage controls scaling. Relative root styles otherwise override its intrinsic bounds.
  root.style.removeProperty('width');
  root.style.removeProperty('height');
  root.style.removeProperty('max-width');
  root.style.removeProperty('max-height');
  root.setAttribute('width', String(size.width));
  root.setAttribute('height', String(size.height));
  return xml.serializeToString(root);
}

// Keep SVG styles and ids local to the surface. The parent handles pan and zoom.
export function SvgSurface({ svg, zoom, x, y }: { svg: string; zoom: number; x: number; y: number }) {
  const ref = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    const el = ref.current!;
    const shadow = el.shadowRoot ?? el.attachShadow({ mode: 'open' });
    shadow.innerHTML = svg;
  }, [svg]);
  return <div ref={ref} className="ax-studio-svg-surface" inert style={{ transform: `translate(${x}px, ${y}px) scale(${zoom})` }} />;
}
