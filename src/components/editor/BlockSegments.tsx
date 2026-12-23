import { lazy, Suspense, useEffect, useLayoutEffect, useRef, useState } from "react";
import type { DragEvent as ReactDragEvent, MouseEvent as ReactMouseEvent, PointerEvent as ReactPointerEvent } from "react";
import { isTauri } from "@tauri-apps/api/core";
import { Check, Copy, ExternalLink, File, Link2, Maximize2, Minimize2, Sigma, SlidersHorizontal, Trash2, Workflow } from "lucide-react";
import { revealAttachment, startAttachmentDrag } from "../../api/attachment-output";
import { VisualLink } from "./VisualLinks";
import { AudioBlock } from "./AudioBlock";
import { MathPreview } from "./MathView";
import { noteDestination, readSegment, record, safeURL, text } from "./model";
import { SketchBlock } from "./SketchBlock";
import { TableBlock, tableData } from "./TableBlock";
import { writeClipboardText } from "../common/clipboard";
import { useLanguage } from "../common/useLanguage";
import { editorText } from "./localization";
import type { AttachmentReference, JsonRecord, NoteEditorProps } from "./types";
import type { AudioTranscriptionRequest } from "./useAudioRequests";

const DatabaseEmbed = lazy(() => import("../workspace/DatabaseEmbed"));
const NoteBlocks = lazy(() => import("../workspace/NoteBlocks"));

export interface BlockSegmentProps {
  segments?: unknown[];
  beforeFlush?: Set<() => void>;
  onOpenEntity?: NoteEditorProps["onOpenEntity"];
  onCatalogChange?: NoteEditorProps["onCatalogChange"];
  noteId: string;
  segment: unknown;
  autoTranscription?: AudioTranscriptionRequest;
  onAutoTranscribe: (segmentId: string, attachmentId: string, file: File) => void;
  onAutoConsumed: (segmentId: string, requestId: string) => void;
  readOnly: boolean;
  onChange: (patch: JsonRecord, streaming?: boolean) => void;
  onReplace: (segment: unknown) => void;
  onError: (message: string) => void;
  onCreateAttachment?: NoteEditorProps["onCreateAttachment"];
  resolveAttachment?: NoteEditorProps["resolveAttachment"];
  renderEmbed?: NoteEditorProps["renderEmbed"];
  onOpenEmbed?: NoteEditorProps["onOpenEmbed"];
  onOpenNote?: NoteEditorProps["onOpenNote"];
  onSelectBlock?: (event: ReactMouseEvent) => void;
  onBlockContextMenu?: (event: ReactMouseEvent) => void;
}

function useAttachment(id: string, resolve: NoteEditorProps["resolveAttachment"], onError: (message: string) => void) {
  const [source, setSource] = useState<AttachmentReference | null>(null);
  const [loading, setLoading] = useState(false);
  const [failure, setFailure] = useState("");
  useEffect(() => {
    let active = true;
    setSource(null); setFailure("");
    if (!id || !resolve) { setLoading(false); return; }
    setLoading(true);
    resolve(id).then(value => {
      if (!active) return;
      if (!value || (value.id !== undefined && value.id.toLowerCase() !== id.toLowerCase())) {
        setFailure(editorText("附件不可用", "Attachment Unavailable"));
        return;
      }
      setSource({ ...value, id });
    })
      .catch(error => {
        if (!active) return;
        const message = error instanceof Error ? error.message : editorText("无法读取附件", "Unable to load the attachment");
        setFailure(message); onError(message);
      }).finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [id, resolve, onError]);
  return { source: source?.id === id ? source : null, loading, failure };
}

const IMAGE_MIN_WIDTH = 120;
const IMAGE_MIN_SNAP_WIDTH = 180;

function MediaBlock(props: BlockSegmentProps) {
  const t = useLanguage();
  const { kind, data } = readSegment(props.segment);
  const id = text(data.attachmentId);
  const { source, loading, failure } = useAttachment(id, props.resolveAttachment, props.onError);
  const outerRef = useRef<HTMLDivElement>(null);
  const imgRef = useRef<HTMLImageElement>(null);
  const [outerWidth, setOuterWidth] = useState<number>(680);
  const [measuredWidth, setMeasuredWidth] = useState<number | null>(null);
  const [dragWidth, setDragWidth] = useState<number | null>(null);
  const resizeRef = useRef<{
    mode: "right" | "bottom" | "corner";
    pointerId: number;
    startX: number;
    startY: number;
    startWidth: number;
    startHeight: number;
    maxWidth: number;
  } | null>(null);

  const measureContainerWidth = () => {
    const el = outerRef.current;
    if (!el) return outerWidth;
    const container = el.closest<HTMLElement>(".ax-editor-segments");
    if (container && container.clientWidth > 0) {
      return Math.max(240, Math.floor(container.clientWidth - 76));
    }
    return Math.max(240, Math.floor(el.clientWidth || outerWidth));
  };

  useEffect(() => {
    const el = outerRef.current;
    if (!el || typeof ResizeObserver === "undefined") return;
    const target = el.closest<HTMLElement>(".ax-editor-segments") ?? el;
    const update = () => {
      const w = target === el ? Math.floor(el.clientWidth) : Math.floor(target.clientWidth - 76);
      if (w > 0) setOuterWidth(Math.max(240, w));
    };
    update();
    const ro = new ResizeObserver(update);
    ro.observe(target);
    return () => ro.disconnect();
  }, []);

  if (kind === "audio") return <AudioBlock noteId={props.noteId} data={data} source={source} sourceLoading={loading} sourceError={failure} readOnly={props.readOnly}
    onChange={props.onChange} onCreateAttachment={props.onCreateAttachment} onError={props.onError}
    autoRequest={props.autoTranscription} onAutoTranscribe={props.onAutoTranscribe} onAutoConsumed={props.onAutoConsumed} />;
  const small = data.displaySize === "small";
  const savedWidth = typeof data.displayWidth === "number" && Number.isFinite(data.displayWidth) && data.displayWidth >= IMAGE_MIN_WIDTH
    ? Math.round(data.displayWidth)
    : null;
  const maxWidth = Math.max(240, outerWidth);
  const effectiveDefaultWidth = small ? IMAGE_MIN_SNAP_WIDTH : null;
  const activeWidth = dragWidth ?? savedWidth ?? effectiveDefaultWidth;
  const currentWidth = Math.min(maxWidth, activeWidth ?? measuredWidth ?? Math.min(maxWidth, 420));
  const isAtMin = currentWidth <= IMAGE_MIN_SNAP_WIDTH + 6;
  const isAtMax = currentWidth >= maxWidth - 12;
  const isImage = source?.mimeType?.startsWith("image/") || /\.(png|jpe?g|gif|webp|svg|avif|heic)$/i.test(source?.name ?? "");
  const isVideo = source?.mimeType?.startsWith("video/");

  const getBounds = () => {
    const containerWidth = measureContainerWidth();
    const rect = imgRef.current?.getBoundingClientRect();
    const renderedWidth = Math.max(IMAGE_MIN_WIDTH, Math.round(rect?.width ?? currentWidth));
    const renderedHeight = Math.max(48, Math.round(rect?.height ?? Math.round(renderedWidth * 0.6)));
    return { minWidth: IMAGE_MIN_WIDTH, maxWidth: containerWidth, renderedWidth, renderedHeight };
  };

  const commitWidth = (nextWidth: number | null) => {
    if (nextWidth === null) {
      props.onChange({ displayWidth: null, displaySize: "large" });
      return;
    }
    const { minWidth, maxWidth: limit } = getBounds();
    const clamped = Math.max(minWidth, Math.min(limit, Math.round(nextWidth)));
    props.onChange({ displayWidth: clamped, displaySize: clamped <= IMAGE_MIN_SNAP_WIDTH + 6 ? "small" : "large" });
  };

  const computeDragWidth = (
    state: NonNullable<typeof resizeRef.current>,
    clientX: number,
    clientY: number,
  ): number => {
    const dx = clientX - state.startX;
    const dy = clientY - state.startY;
    const aspect = state.startWidth / Math.max(1, state.startHeight);
    let delta: number;
    if (state.mode === "right") {
      delta = dx;
    } else if (state.mode === "bottom") {
      delta = dy * aspect;
    } else {
      delta = Math.abs(dx) >= Math.abs(dy * aspect) ? dx : dy * aspect;
    }
    return Math.max(IMAGE_MIN_WIDTH, Math.min(state.maxWidth, Math.round(state.startWidth + delta)));
  };

  const startResize = (mode: "right" | "bottom" | "corner", event: ReactPointerEvent<HTMLElement>) => {
    if (props.readOnly || event.button !== 0) return;
    event.preventDefault();
    event.stopPropagation();
    const { renderedWidth, renderedHeight, maxWidth: limit } = getBounds();
    resizeRef.current = {
      mode,
      pointerId: event.pointerId,
      startX: event.clientX,
      startY: event.clientY,
      startWidth: activeWidth ?? renderedWidth,
      startHeight: renderedHeight,
      maxWidth: limit,
    };
    setDragWidth(activeWidth ?? renderedWidth);
    event.currentTarget.setPointerCapture(event.pointerId);
  };

  const onResizePointerMove = (event: ReactPointerEvent<HTMLElement>) => {
    const state = resizeRef.current;
    if (!state || event.pointerId !== state.pointerId) return;
    event.preventDefault();
    event.stopPropagation();
    setDragWidth(computeDragWidth(state, event.clientX, event.clientY));
  };

  const onResizePointerUp = (event: ReactPointerEvent<HTMLElement>) => {
    const state = resizeRef.current;
    if (!state || event.pointerId !== state.pointerId) return;
    event.stopPropagation();
    resizeRef.current = null;
    if (event.currentTarget.hasPointerCapture(event.pointerId)) {
      event.currentTarget.releasePointerCapture(event.pointerId);
    }
    const finalWidth = computeDragWidth(state, event.clientX, event.clientY);
    setDragWidth(null);
    commitWidth(finalWidth);
  };

  const onResizePointerCancel = () => {
    resizeRef.current = null;
    setDragWidth(null);
  };

  const onImageDragStart = (event: ReactDragEvent<HTMLImageElement>) => {
    if (!source || dragWidth !== null) {
      event.preventDefault();
      return;
    }
    if (id && isTauri()) {
      event.preventDefault();
      void startAttachmentDrag(id).catch(err => {
        props.onError(err instanceof Error ? err.message : String(err));
      });
      return;
    }
    // Browser / web drag fallback for dropping into web apps or saving out
    const mime = source.mimeType || "image/png";
    const filename = source.name || "image.png";
    event.dataTransfer.effectAllowed = "copy";
    try {
      event.dataTransfer.setData("DownloadURL", `${mime}:${filename}:${source.url}`);
      event.dataTransfer.setData("text/uri-list", source.url);
      event.dataTransfer.setData("text/html", `<img src="${source.url}" alt="${filename.replace(/"/g, "&quot;")}" />`);
    } catch { /* Ignore browser restrictions on custom drag MIME types */ }
  };

  const openAttachment = async () => {
    if (!source) return;
    if (id && isTauri()) {
      try { await revealAttachment(id); return; }
      catch (err) { props.onError(err instanceof Error ? err.message : String(err)); return; }
    }
    if (source.url.startsWith("data:")) {
      try {
        const comma = source.url.indexOf(",");
        if (comma < 0) throw new Error("Invalid data URL");
        const meta = source.url.slice(5, comma);
        const body = source.url.slice(comma + 1);
        const mime = meta.split(";")[0] || source.mimeType || "application/octet-stream";
        const bytes = meta.split(";").includes("base64")
          ? Uint8Array.from(atob(body.replace(/\s+/g, "")), ch => ch.charCodeAt(0))
          : new TextEncoder().encode(decodeURIComponent(body));
        const blobUrl = URL.createObjectURL(new Blob([bytes], { type: mime }));
        window.open(blobUrl, "_blank", "noopener,noreferrer");
        window.setTimeout(() => URL.revokeObjectURL(blobUrl), 60_000);
      } catch (err) { props.onError(err instanceof Error ? err.message : String(err)); }
      return;
    }
    window.open(source.url, "_blank", "noopener,noreferrer");
  };

  return <div ref={outerRef} className={"ax-editor-attachment-outer" + (isImage ? " is-image-outer" : "")}>
    <div
      className={"ax-editor-attachment" + (isImage ? " is-image" : "") + (small && !activeWidth ? " is-small" : "") + (dragWidth !== null ? " is-resizing" : "")}
      style={isImage && activeWidth ? { width: `${Math.min(maxWidth, activeWidth)}px` } : undefined}
      onContextMenu={props.onBlockContextMenu}
    >
      {source && isImage && (
        <div
          className="ax-editor-image-frame"
          onClick={event => {
            if (props.onSelectBlock) props.onSelectBlock(event);
            else event.currentTarget.closest<HTMLElement>(".ax-editor-block-segment")?.focus({ preventScroll: true });
          }}
          onDoubleClick={() => void openAttachment()}
        >
          <img
            ref={imgRef}
            src={source.url}
            alt={source.name || t("图片附件", "Image Attachment")}
            loading="lazy"
            draggable={!props.readOnly && dragWidth === null}
            onDragStart={onImageDragStart}
            onLoad={event => {
              const rect = event.currentTarget.getBoundingClientRect();
              if (rect.width > 0) setMeasuredWidth(Math.round(rect.width));
            }}
          />
          {dragWidth !== null && (
            <span className="ax-image-size-badge" aria-live="polite">{dragWidth}px</span>
          )}
          {!props.readOnly && (
            <div className="ax-image-corner-controls" onClick={event => event.stopPropagation()} onDoubleClick={event => event.stopPropagation()}>
              {!isAtMin && (
                <button
                  type="button"
                  className="ax-image-corner-btn"
                  title={t("缩放到最小", "Shrink to Minimum")}
                  aria-label={t("缩放到最小", "Shrink to Minimum")}
                  onMouseDown={event => event.preventDefault()}
                  onClick={() => commitWidth(IMAGE_MIN_SNAP_WIDTH)}
                >
                  <Minimize2 size={13} />
                </button>
              )}
              {!isAtMax && (
                <button
                  type="button"
                  className="ax-image-corner-btn"
                  title={t("缩放到最大", "Expand to Maximum")}
                  aria-label={t("缩放到最大", "Expand to Maximum")}
                  onMouseDown={event => event.preventDefault()}
                  onClick={() => commitWidth(maxWidth)}
                >
                  <Maximize2 size={13} />
                </button>
              )}
              <button
                type="button"
                className="ax-image-resize-handle"
                title={t("拖拽右下角自由缩放（双击恢复默认）", "Drag to resize freely (double-click to reset)")}
                aria-label={t("拖拽调整图片大小", "Drag to resize image")}
                onPointerDown={event => startResize("corner", event)}
                onPointerMove={onResizePointerMove}
                onPointerUp={onResizePointerUp}
                onPointerCancel={onResizePointerCancel}
                onDoubleClick={event => { event.stopPropagation(); commitWidth(null); }}
              >
                <span className="ax-image-resize-grip" aria-hidden="true" />
              </button>
            </div>
          )}
        </div>
      )}
      {source && isImage && !props.readOnly && (
        <>
          <div
            className="ax-image-edge-right"
            title={t("左右拖拽调整图片宽度", "Drag right edge to resize width")}
            onPointerDown={event => startResize("right", event)}
            onPointerMove={onResizePointerMove}
            onPointerUp={onResizePointerUp}
            onPointerCancel={onResizePointerCancel}
          />
          <div
            className="ax-image-edge-bottom"
            title={t("上下拖拽调整图片高度", "Drag bottom edge to resize height")}
            onPointerDown={event => startResize("bottom", event)}
            onPointerMove={onResizePointerMove}
            onPointerUp={onResizePointerUp}
            onPointerCancel={onResizePointerCancel}
          />
          <div
            className="ax-image-edge-corner"
            title={t("拖拽右下角自由缩放（双击恢复默认）", "Drag corner to resize freely (double-click to reset)")}
            onPointerDown={event => startResize("corner", event)}
            onPointerMove={onResizePointerMove}
            onPointerUp={onResizePointerUp}
            onPointerCancel={onResizePointerCancel}
            onDoubleClick={event => { event.stopPropagation(); commitWidth(null); }}
          />
        </>
      )}
      {source && isVideo && <video src={source.url} controls preload="metadata" />}
      <div className="ax-editor-media-heading"><File size={17} /><strong>{source?.name || t("附件", "Attachment")}</strong>
        {source && <button type="button" className="ax-editor-icon-button" onClick={() => void openAttachment()} aria-label={t("打开附件", "Open Attachment")} title={t("打开附件", "Open Attachment")}><ExternalLink size={14} /></button>}
        {!props.readOnly && !isImage && <button type="button" title={small ? t("以大图显示", "View as Large") : t("以小图显示", "View as Small")} aria-label={small ? t("以大图显示", "View as Large") : t("以小图显示", "View as Small")}
          onClick={() => props.onChange({ displaySize: small ? "large" : "small" })}>{small ? <Maximize2 size={13} /> : <Minimize2 size={13} />}</button>}
      </div>
      {!source && <p className="ax-editor-muted">{loading ? t("正在载入附件…", "Loading attachment…") : failure || t("附件暂不可预览", "Attachment preview unavailable")}</p>}
    </div>
  </div>;
}

function LatexBlock({ data, readOnly, onChange, onDelete, onError }: {
  data: JsonRecord; readOnly: boolean; onChange: (patch: JsonRecord, streaming?: boolean) => void; onDelete: () => void; onError: (message: string) => void;
}) {
  const t = useLanguage();
  const expression = text(data.expression);
  const [editing, setEditing] = useState(() => !expression.trim() && !readOnly);
  const [copied, setCopied] = useState(false);
  const input = useRef<HTMLTextAreaElement>(null), preview = useRef<HTMLButtonElement>(null);
  const copyTimer = useRef<number>(undefined);
  const expanded = editing && !readOnly;
  useLayoutEffect(() => { if (expanded) input.current?.focus(); }, [expanded]);
  useEffect(() => () => window.clearTimeout(copyTimer.current), []);
  const toggle = () => {
    if (expanded) preview.current?.focus();
    setEditing(!expanded);
  };
  const copy = async () => {
    try {
      await writeClipboardText(expression);
      setCopied(true);
      window.clearTimeout(copyTimer.current);
      copyTimer.current = window.setTimeout(() => setCopied(false), 1400);
    } catch (failure) { onError(failure instanceof Error ? failure.message : String(failure)); }
  };
  const rendered = expression.trim() ? <MathPreview expression={expression} display /> :
    <span className="ax-editor-equation-placeholder"><i><Sigma size={14} /></i>{t(
      "点击输入 LaTeX 公式（例如 \\int_0^\\infty e^{-x^2}\\,dx = \\frac{\\sqrt{\\pi}}{2}）",
      "Click to write a LaTeX equation (e.g. \\int_0^\\infty e^{-x^2}\\,dx = \\frac{\\sqrt{\\pi}}{2})",
    )}</span>;
  return <div className="ax-editor-latex-block" data-editing={expanded}>
    <div className="ax-editor-latex-preview">
      {readOnly ? <div className="ax-editor-display-math">{rendered}</div> :
        <button ref={preview} type="button" className="ax-editor-display-math" aria-label={t("切换公式编辑", "Toggle equation editing")}
          aria-expanded={expanded} onClick={toggle}>{rendered}</button>}
      <div className="ax-editor-latex-actions" data-copied={copied}>
        {!readOnly && <button type="button" className="ax-editor-edit-tex" aria-expanded={expanded} onClick={toggle}>
          {expanded ? <Check size={11} /> : <SlidersHorizontal size={11} />}{expanded ? t("完成", "Done") : t("编辑公式", "Edit TeX")}
        </button>}
        <button type="button" title={t("拷贝 LaTeX 源码", "Copy LaTeX source")} aria-label={t("拷贝 LaTeX 源码", "Copy LaTeX source")}
          onClick={() => void copy()}>{copied ? <><Check size={11} />{t("已拷贝", "Copied")}</> : <Copy size={11} />}</button>
        {!readOnly && <button type="button" title={t("删除公式块", "Delete equation block")} aria-label={t("删除公式块", "Delete equation block")}
          onClick={onDelete}><Trash2 size={11} /></button>}
      </div>
    </div>
    <div className="ax-editor-collapse" data-open={expanded} inert={!expanded} aria-hidden={!expanded}>
      <div className="ax-editor-collapse-clip">
        <div className="ax-editor-equation-input">
          <span aria-hidden="true">$$</span>
          <textarea ref={input} className="ax-editor-equation-source" value={expression} aria-label={t("LaTeX 公式源代码", "LaTeX Equation Source")}
            rows={Math.min(6, expression.split("\n").length)} placeholder={String.raw`E = mc^2, \frac{-b \pm \sqrt{b^2-4ac}}{2a}, \sum_{i=1}^n i`}
            spellCheck={false} onChange={event => onChange({ expression: event.target.value }, true)} onKeyDown={event => {
              if (event.key === "Escape" && !event.nativeEvent.isComposing && event.nativeEvent.keyCode !== 229) { event.preventDefault(); event.stopPropagation(); toggle(); }
            }} />
          <span aria-hidden="true">$$</span><kbd aria-hidden="true">esc</kbd>
        </div>
      </div>
    </div>
  </div>;
}

export function BlockSegment(props: BlockSegmentProps) {
  const t = useLanguage();
  const { kind, data } = readSegment(props.segment);
  switch (kind) {
    case "visualLink": return <VisualLink value={data} change={props.readOnly ? undefined : displayMode => props.onChange({ displayMode })} />;
    case "toggle": case "callout": case "columns": case "toc":
    case "noteBlocks": return <Suspense><NoteBlocks {...props} /></Suspense>;
    case "table": return <TableBlock data={tableData(data)} readOnly={props.readOnly} onChange={(value, streaming) => props.onChange({ data: value }, streaming)} />;
    case "sketch": return <SketchBlock data={record(data.sketchData)} readOnly={props.readOnly} onChange={(value, streaming) => props.onChange({ sketchData: value }, streaming)} />;
    case "attachment": case "audio": return <MediaBlock {...props} />;
    case "divider": return <hr className="ax-editor-divider" />;
    case "latex": return <LatexBlock data={data} readOnly={props.readOnly} onChange={props.onChange} onDelete={() => props.onReplace(null)} onError={props.onError} />;
    case "bookmark": {
      const url = safeURL(data.url), note = noteDestination(url);
      return <div className="ax-editor-bookmark-block">
        <div className="ax-editor-media-heading"><Link2 size={16} />
          {props.readOnly ? <strong>{text(data.title, text(data.url))}</strong>
            : <input aria-label={t("书签标题", "Bookmark Title")} value={text(data.title)} placeholder={t("书签标题", "Bookmark Title")} onChange={event => props.onChange({ title: event.target.value }, true)} />}
          {note ? <button type="button" disabled={!props.onOpenNote} title={url} aria-label={t("打开笔记", "Open Note")}
            onClick={() => props.onOpenNote?.(note.id, note.subId)}><ExternalLink size={14} /></button>
            : url && <a href={url} target="_blank" rel="noopener noreferrer" aria-label={t("打开网页", "Open Webpage")}><ExternalLink size={14} /></a>}
        </div>
        {props.readOnly ? <p>{text(data.descriptionText)}</p> : <textarea aria-label={t("书签描述", "Bookmark Description")} rows={2}
          value={text(data.descriptionText)} placeholder={t("描述…", "Description…")} onChange={event => props.onChange({ descriptionText: event.target.value }, true)} />}
        <input readOnly={props.readOnly} aria-label={t("书签网址", "Bookmark URL")} value={text(data.url)} placeholder="https://example.com"
          onChange={event => props.onChange({ url: event.target.value }, true)} />
      </div>;
    }
    case "database": case "drawioDiagram": {
      const id = text(data[kind === "database" ? "databaseId" : "diagramId"]);
      const supplied = props.renderEmbed?.({ kind, id, segment: props.segment, readOnly: props.readOnly, onChange: props.onReplace });
      if (supplied !== undefined && supplied !== null) return <div className="ax-editor-live-embed">{supplied}</div>;
      if (kind === "database") return <div className="ax-editor-live-embed"><Suspense>
        <DatabaseEmbed databaseId={id} readOnly={props.readOnly} onOpenNote={props.onOpenNote}
          onOpenDatabase={props.onOpenEmbed && (key => props.onOpenEmbed?.("database", key))} />
      </Suspense></div>;
      return <div className="ax-editor-embedded-block">
        <div className="ax-editor-media-heading"><Workflow size={19} /><strong>{text(data.caption, t("节点流图", "Node Flow"))}</strong>
          {props.onOpenEmbed && <button type="button" onClick={() => props.onOpenEmbed?.(kind, id)}><ExternalLink size={13} />{t("打开", "Open")}</button>}
        </div>
        {kind === "drawioDiagram" && !props.readOnly && <input aria-label={t("节点流图说明", "Node Flow Caption")} placeholder={t("添加说明…", "Add a caption…")} value={text(data.caption)}
          onChange={event => props.onChange({ caption: event.target.value }, true)} />}
        {!props.renderEmbed && <p className="ax-editor-muted">{t("关联内容已保留，可打开对应工作区查看。", "Open the linked workspace to view this content.")}</p>}
      </div>;
    }
    default: return <div className="ax-editor-unknown-block" role="note"><File size={17} /><span>{t("此内容暂不支持编辑，原始内容已完整保留。", "Editing this content is not supported. Its original data is preserved.")}</span></div>;
  }
}
