import { lazy, Suspense, useEffect, useLayoutEffect, useRef, useState } from "react";
import type { DragEvent as ReactDragEvent, MouseEvent as ReactMouseEvent, PointerEvent as ReactPointerEvent } from "react";
import { isTauri } from "@tauri-apps/api/core";
import { Check, Copy, ExternalLink, File, Link2, Maximize2, Minimize2, RotateCcw, Sigma, SlidersHorizontal, Trash2, Workflow } from "lucide-react";
import { revealAttachment, startAttachmentDrag } from "../../api/attachment-output";
import { VisualLink } from "./VisualLinks";
import { AudioBlock } from "./AudioBlock";
import { MathPreview } from "./MathView";
import { entityLinkDestination, readSegment, record, safeURL, text } from "./model";
import { SketchBlock } from "./SketchBlock";
import { TableBlock, tableData } from "./TableBlock";
import { writeClipboardText } from "../common/clipboard";
import { isImeEvent, isModKey } from "../common/keyboard";
import { formatForDisplay } from "../common/formulaDisplay";
import { useLanguage } from "../common/useLanguage";
import { editorText } from "./localization";
import type { OpenEntity, PadElementActions } from "../../types/cross-links";
import type { AttachmentReference, JsonRecord, NoteEditorProps, NoteReference } from "./types";
import type { AudioTranscriptionRequest } from "./useAudioRequests";

const DatabaseEmbed = lazy(() => import("../workspace/DatabaseEmbed"));
const NoteBlocks = lazy(() => import("../workspace/NoteBlocks"));

export interface BlockSegmentProps extends PadElementActions {
  segments?: unknown[];
  notes?: readonly NoteReference[];
  beforeFlush?: Set<() => void>;
  onCompositionSettled?: (committed?: boolean) => void;
  autoFocusBlock?: boolean;
  onAutoFocusConsumed?: () => void;
  onOpenEntity?: OpenEntity;
  onCatalogChange?: NoteEditorProps["onCatalogChange"];
  noteId: string;
  segment: unknown;
  autoTranscription?: AudioTranscriptionRequest;
  onAutoTranscribe: (segmentId: string, attachmentId: string, file: File) => void;
  onAutoConsumed: (segmentId: string, requestId: string) => void;
  readOnly: boolean;
  onChange: (patch: JsonRecord, streaming?: boolean, groupSuffix?: string) => void;
  onReplace: (segment: unknown) => void;
  onError: (message: string) => void;
  onCreateAttachment?: NoteEditorProps["onCreateAttachment"];
  resolveAttachment?: NoteEditorProps["resolveAttachment"];
  renderEmbed?: NoteEditorProps["renderEmbed"];
  onOpenEmbed?: NoteEditorProps["onOpenEmbed"];
  onOpenNote?: NoteEditorProps["onOpenNote"];
  onSelectBlock?: (event: ReactMouseEvent) => void;
  onBlockContextMenu?: (event: ReactMouseEvent) => void;
  onImageResolved?: (attachmentId: string, name: string) => void;
}

export function attachmentMetadata(data: JsonRecord) {
  const nested = record(data.attachment);
  const attachmentId = text(data.attachmentId) || text(nested.id);
  const mimeType = (text(nested.mimeType) || text(data.mimeType)).toLowerCase();
  const isImage = nested.kind === "image" || data.kind === "image" || mimeType.startsWith("image/");
  const name = [nested.filename, nested.fileName, data.filename, data.fileName, data.title, data.alt, nested.title, nested.alt]
    .map(value => text(value).trim()).find(Boolean);
  return { attachmentId, mimeType, isImage, name };
}

function useAttachment(id: string, resolve: NoteEditorProps["resolveAttachment"], onError: (message: string) => void) {
  const [source, setSource] = useState<AttachmentReference | null>(null);
  const [loading, setLoading] = useState(false);
  const [failure, setFailure] = useState("");
  const resolveRef = useRef(resolve);
  resolveRef.current = resolve;
  const onErrorRef = useRef(onError);
  onErrorRef.current = onError;
  const hasResolve = Boolean(resolve);
  useEffect(() => {
    let active = true;
    setSource(null); setFailure("");
    if (!id || !resolveRef.current) { setLoading(false); return; }
    setLoading(true);
    resolveRef.current(id).then(value => {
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
        setFailure(message); onErrorRef.current(message);
      }).finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [id, hasResolve]);
  return { source: source?.id === id ? source : null, loading, failure };
}

const IMAGE_MIN_WIDTH = 120;
const IMAGE_MIN_SNAP_WIDTH = 180;

function MediaBlock(props: BlockSegmentProps) {
  const t = useLanguage();
  const { kind, data } = readSegment(props.segment);
  const metadata = attachmentMetadata(data);
  const id = metadata.attachmentId;
  const { source, loading, failure } = useAttachment(id, props.resolveAttachment, props.onError);
  const cardRef = useRef<HTMLDivElement>(null);
  const imgRef = useRef<HTMLImageElement>(null);
  const [maxWidth, setMaxWidth] = useState(680);
  const [currentWidth, setCurrentWidth] = useState(0);
  const [dragWidth, setDragWidth] = useState<number | null>(null);
  const resizeRef = useRef<{
    mode: "right" | "bottom" | "corner";
    pointerId: number;
    startX: number;
    startY: number;
    startWidth: number;
    aspect: number;
    maxWidth: number;
  } | null>(null);

  const resolvedImage = source?.mimeType?.toLowerCase().startsWith("image/");
  const isImage = metadata.isImage || resolvedImage || /\.(png|jpe?g|gif|webp|svg|avif|heic)$/i.test(source?.name ?? "");
  const { onImageResolved } = props;
  // Older notes store only an attachment ID. Reuse the existing metadata request.
  useEffect(() => {
    if (kind === "attachment" && !metadata.isImage && !metadata.mimeType && resolvedImage) {
      onImageResolved?.(id, source?.name?.trim() || editorText("图片", "Image"));
    }
  }, [kind, id, metadata.isImage, metadata.mimeType, resolvedImage, source?.name, onImageResolved]);

  useLayoutEffect(() => {
    const card = cardRef.current;
    if (!isImage || !card) return;
    const container = card.closest(".ax-editor-segments");
    const measureContainer = (width: number) => {
      // Reserve the block's 26px + 22px gutters inside the editor content box.
      if (width > 0) setMaxWidth(Math.max(IMAGE_MIN_WIDTH, Math.floor(width - 48)));
    };
    if (container) {
      const style = getComputedStyle(container);
      measureContainer(container.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight));
    }
    setCurrentWidth(card.offsetWidth);
    if (typeof ResizeObserver === "undefined") return;
    const observer = new ResizeObserver(entries => {
      for (const entry of entries) {
        if (entry.target === container) measureContainer(entry.contentRect.width);
      }
      if (!resizeRef.current) setCurrentWidth(card.offsetWidth);
    });
    if (container) observer.observe(container);
    observer.observe(card);
    return () => observer.disconnect();
  }, [isImage]);

  useEffect(() => {
    if (props.readOnly) {
      resizeRef.current = null;
      setDragWidth(null);
    }
  }, [props.readOnly]);

  if (kind === "audio") return <AudioBlock noteId={props.noteId} data={data} source={source} sourceLoading={loading} sourceError={failure} readOnly={props.readOnly}
    onChange={props.onChange} onCreateAttachment={props.onCreateAttachment} onError={props.onError}
    autoRequest={props.autoTranscription} onAutoTranscribe={props.onAutoTranscribe} onAutoConsumed={props.onAutoConsumed} />;
  const small = data.displaySize === "small";
  const savedWidth = typeof data.displayWidth === "number" && Number.isFinite(data.displayWidth) && data.displayWidth >= IMAGE_MIN_WIDTH
    ? Math.round(data.displayWidth)
    : null;
  const activeWidth = dragWidth ?? savedWidth ?? (small ? IMAGE_MIN_SNAP_WIDTH : null);
  const visibleWidth = activeWidth === null ? currentWidth : Math.min(activeWidth, maxWidth);
  const isVideo = source?.mimeType?.startsWith("video/");

  const commitWidth = (nextWidth: number | null) => {
    const width = nextWidth === null ? null : Math.max(IMAGE_MIN_WIDTH, Math.min(maxWidth, Math.round(nextWidth)));
    props.onChange({ displayWidth: width, displaySize: width !== null && width <= IMAGE_MIN_SNAP_WIDTH + 6 ? "small" : "large" });
  };

  const computeDragWidth = (
    state: NonNullable<typeof resizeRef.current>,
    clientX: number,
    clientY: number,
  ): number => {
    const dx = clientX - state.startX;
    const dy = clientY - state.startY;
    const aspect = state.aspect;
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
    const card = cardRef.current, image = imgRef.current;
    if (!card || !image || props.readOnly || event.button !== 0 || resizeRef.current) return;
    const startWidth = card.offsetWidth;
    const rect = image.getBoundingClientRect();
    if (startWidth <= 0 || rect.width <= 0 || rect.height <= 0) return;
    event.preventDefault();
    event.stopPropagation();
    resizeRef.current = {
      mode,
      pointerId: event.pointerId,
      startX: event.clientX,
      startY: event.clientY,
      startWidth,
      aspect: rect.width / rect.height,
      maxWidth,
    };
    setDragWidth(startWidth);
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
    if (finalWidth !== state.startWidth) commitWidth(finalWidth);
  };

  const onResizePointerCancel = (event: ReactPointerEvent<HTMLElement>) => {
    if (event.pointerId !== resizeRef.current?.pointerId) return;
    resizeRef.current = null;
    setDragWidth(null);
  };

  const onImageDragStart = (event: ReactDragEvent<HTMLImageElement>) => {
    if (!source || resizeRef.current) {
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

  const handles = [
    ["right", t("左右拖拽调整图片宽度", "Drag right edge to resize width")],
    ["bottom", t("上下拖拽调整图片高度", "Drag bottom edge to resize height")],
    ["corner", t("拖拽外部右下角自由缩放（双击恢复默认）", "Drag outer bottom-right corner to resize freely (double-click to reset)")],
  ] as const;
  const segmentId = text(data.id).toUpperCase(), attachmentId = id.toUpperCase();
  const bindings = props.elementBindings?.filter(binding => {
    if (binding.elementKind !== "image" || binding.noteLocked || !binding.elementExists) return false;
    const target = binding.elementId.toUpperCase();
    return target && (target === segmentId || target === attachmentId);
  });
  const shrink = t("缩小到最小尺寸", "Shrink to Minimum");
  const expand = t("放大到最大尺寸", "Expand to Maximum");
  const reset = t("恢复默认尺寸", "Reset image size");

  return <div className={"ax-editor-attachment-outer" + (isImage ? " is-image-outer" : "")}>
    <div
      ref={cardRef}
      className={"ax-editor-attachment" + (isImage ? " is-image" : "") + (isImage && visibleWidth > 0 && visibleWidth <= 176 ? " is-narrow-image" : "") + (small && !activeWidth ? " is-small" : "") + (dragWidth !== null ? " is-resizing" : "")}
      style={isImage && activeWidth ? { width: visibleWidth } : undefined}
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
          />
        </div>
      )}
      {isImage && !props.readOnly && handles.map(([mode, label]) => (
        <div
          key={mode}
          className={`ax-image-edge ax-image-edge-${mode}`}
          role="separator"
          aria-orientation={mode === "right" ? "vertical" : "horizontal"}
          title={label}
          aria-label={label}
          onClick={event => event.stopPropagation()}
          onPointerDown={event => startResize(mode, event)}
          onPointerMove={onResizePointerMove}
          onPointerUp={onResizePointerUp}
          onPointerCancel={onResizePointerCancel}
          onLostPointerCapture={onResizePointerCancel}
          onDoubleClick={mode === "corner" ? event => { event.stopPropagation(); commitWidth(null); } : undefined}
        />
      ))}
      {source && isVideo && <video src={source.url} controls preload="metadata" />}
      <div className="ax-editor-media-heading">
        <File size={17} />
        {dragWidth !== null
          ? <span className="ax-image-size-badge" aria-live="polite">{dragWidth}px</span>
          : <strong title={source?.name}>{source?.name || t("附件", "Attachment")}</strong>}
        {isImage && !props.readOnly && <>
          {dragWidth === null && savedWidth !== null && <button type="button" className="ax-image-reset" title={reset} aria-label={reset}
            onClick={() => commitWidth(null)}><RotateCcw size={14} /></button>}
          <button type="button" title={shrink} aria-label={shrink} disabled={visibleWidth > 0 && visibleWidth <= IMAGE_MIN_WIDTH}
            onClick={() => commitWidth(IMAGE_MIN_WIDTH)}><Minimize2 size={14} /></button>
          <button type="button" title={expand} aria-label={expand} disabled={visibleWidth >= maxWidth}
            onClick={() => commitWidth(maxWidth)}><Maximize2 size={14} /></button>
        </>}
        {source && <button type="button" className="ax-editor-icon-button" onClick={() => void openAttachment()} aria-label={t("打开附件", "Open Attachment")} title={t("打开附件", "Open Attachment")}><ExternalLink size={14} /></button>}
        {!props.readOnly && !isImage && <button type="button" title={small ? t("以大图显示", "View as Large") : t("以小图显示", "View as Small")} aria-label={small ? t("以大图显示", "View as Large") : t("以小图显示", "View as Small")}
          onClick={() => props.onChange({ displaySize: small ? "large" : "small" })}>{small ? <Maximize2 size={13} /> : <Minimize2 size={13} />}</button>}
      </div>
      {isImage && !!bindings?.length && <div className="ax-image-bindings">
        {bindings.map(binding => {
          const label = formatForDisplay(binding.subDiagramTitle || binding.cellLabel) || binding.cellId;
          return <span key={binding.id} className="ax-pad-binding">
            <button type="button" className="ax-xview-chip" title={label}
              onClick={() => props.onOpenPadCell?.(binding)}><span>{label}</span></button>
            {props.onUnbindElement && <button type="button" className="ax-pad-unbind" aria-label={t("解除绑定", "Unbind")}
              title={t("解除绑定", "Unbind")} onClick={() => props.onUnbindElement?.(binding)}>×</button>}
          </span>;
        })}
      </div>}
      {!source && <p className="ax-editor-muted">{loading ? t("正在载入附件…", "Loading attachment…") : failure || t("附件暂不可预览", "Attachment preview unavailable")}</p>}
    </div>
  </div>;
}

function LatexBlock({ data, readOnly, autoFocusBlock, onAutoFocusConsumed, onChange, onDelete, onError }: {
  data: JsonRecord; readOnly: boolean; autoFocusBlock?: boolean; onAutoFocusConsumed?: () => void; onChange: (patch: JsonRecord, streaming?: boolean) => void; onDelete: () => void; onError: (message: string) => void;
}) {
  const t = useLanguage();
  const expression = text(data.expression);
  const [editing, setEditing] = useState(() => Boolean(autoFocusBlock) && !readOnly);
  const [copied, setCopied] = useState(false);
  const input = useRef<HTMLTextAreaElement>(null), preview = useRef<HTMLDivElement>(null);
  const copyTimer = useRef<number>(undefined);
  const expanded = editing && !readOnly;
  useEffect(() => {
    if (autoFocusBlock && !readOnly) {
      setEditing(true);
      onAutoFocusConsumed?.();
    }
  }, [autoFocusBlock, readOnly, onAutoFocusConsumed]);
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
      {readOnly ? <div className="ax-editor-display-math" style={{ overflowX: "auto", maxWidth: "100%" }}>{rendered}</div> :
        <div
          ref={preview}
          role="button"
          tabIndex={0}
          className="ax-editor-display-math"
          style={{ overflowX: "auto", maxWidth: "100%" }}
          aria-label={t("双击编辑公式", "Double-click to edit equation")}
          aria-expanded={expanded}
          onClick={() => { if (!expression.trim()) toggle(); }}
          onDoubleClick={toggle}
          onKeyDown={event => {
            if (event.key === "Enter" || event.key === " ") {
              event.preventDefault();
              toggle();
            }
          }}
        >{rendered}</div>}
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
              if (isImeEvent(event)) return;
              if (event.key === "Escape" || (event.key === "Enter" && isModKey(event))) {
                event.preventDefault();
                event.stopPropagation();
                toggle();
              }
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
    case "table": return <TableBlock data={tableData(data)} readOnly={props.readOnly} notes={props.notes} beforeFlush={props.beforeFlush} onCompositionSettled={props.onCompositionSettled} onOpenNote={props.onOpenNote} onOpenEntity={props.onOpenEntity} onChange={(value, streaming, groupSuffix) => props.onChange({ data: value }, streaming, groupSuffix)} />;
    case "sketch": return <SketchBlock data={record(data.sketchData)} readOnly={props.readOnly} onChange={(value, streaming) => props.onChange({ sketchData: value }, streaming)} />;
    case "attachment": case "audio": return <MediaBlock {...props} />;
    case "divider": return <hr className="ax-editor-divider" />;
    case "latex": return <LatexBlock data={data} readOnly={props.readOnly} autoFocusBlock={props.autoFocusBlock} onAutoFocusConsumed={props.onAutoFocusConsumed} onChange={props.onChange} onDelete={() => props.onReplace(null)} onError={props.onError} />;
    case "bookmark": {
      const url = safeURL(data.url), entity = entityLinkDestination(url);
      return <div className="ax-editor-bookmark-block">
        <div className="ax-editor-media-heading"><Link2 size={16} />
          {props.readOnly ? <strong>{text(data.title, text(data.url))}</strong>
            : <input aria-label={t("书签标题", "Bookmark Title")} value={text(data.title)} placeholder={t("书签标题", "Bookmark Title")} onChange={event => props.onChange({ title: event.target.value }, true)} />}
          {entity ? <button type="button" disabled={!props.onOpenEntity && !(entity.kind === "notes" && props.onOpenNote)}
            title={url} aria-label={t("打开链接", "Open Link")} onClick={() => {
              if (props.onOpenEntity) props.onOpenEntity(entity.id, entity.kind, entity.subId);
              else if (entity.kind === "notes") props.onOpenNote?.(entity.id, entity.subId);
            }}><ExternalLink size={14} /></button>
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
        {!props.renderEmbed && <p className="ax-editor-muted">{t("关联内容已保留，可打开对应工作区查看。", "Open the linked workspace to view this content.")}</p>}
      </div>;
    }
    default: return <div className="ax-editor-unknown-block" role="note"><File size={17} /><span>{t("此内容暂不支持编辑，原始内容已完整保留。", "Editing this content is not supported. Its original data is preserved.")}</span></div>;
  }
}
