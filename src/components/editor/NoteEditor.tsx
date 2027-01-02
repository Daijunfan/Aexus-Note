import { Fragment, startTransition, useCallback, useEffect, useMemo, useRef, useState } from "react";
import type { ClipboardEvent as ReactClipboardEvent, CSSProperties, KeyboardEvent as ReactKeyboardEvent, MouseEvent as ReactMouseEvent, PointerEvent as ReactPointerEvent } from "react";
import type { OpenEntity, PadElementActions } from "../../types/cross-links";
import { resolveTypography } from "../../styles/theme";
import type { Editor } from "@tiptap/core";
import { TextSelection } from "@tiptap/pm/state";
import { ArrowDown, ArrowUp, Copy, Scissors, Trash2, Workflow } from "lucide-react";
import { Dialog } from "../common/Dialog";
import { SidebarMenu } from "../sidebar/ui";
import type { SidebarMenuItem } from "../sidebar/ui";
import { parseMarkdownDocument } from "./markdown";
import { registerWorkspaceCommand, registerWorkspaceFlush, useWorkspaceStore, withWorkspaceWriteBarrier } from "../../store";
import { notifyNoteEditorSettled, registerNoteEditorProbe } from "../../store/workspace";
import { makeBlock } from "../workspace/domain";
import { LinkPicker, LinkProvider } from "./VisualLinks";
import { attachmentMetadata, BlockSegment } from "./BlockSegments";
import { headingFoldLevel, NATIVE_EDITOR_MENU_COMMANDS, runEditorCommand, selectedParagraphs } from "./commands";
import { insertSegmentsAtSelection, mergeAdjacentRichText, rememberInsertion, segmentKey } from "./documentEditing";
import { FindBar } from "./FindBar";
import { FormatPanel, LinkPanel, TaskPanel } from "./EditorPanels";
import { RichTextSegment } from "./RichTextSegment";
import type { SegmentFlushHandle } from "./RichTextSegment";
import { array, changeSegment, jsonKey, makeRichText, makeSegment, newId, paragraphText, readDocument, readSegment, record, text } from "./model";
import { useLanguage } from "../common/useLanguage";
import { isImeEvent, isModKey } from "../common/keyboard";
import { isMac, modifierLabel } from "../common/models";
import { editorText } from "./localization";
import {
  cloneSegmentWithFreshIds,
  collectDomImageAttachments,
  extractCopiedBundle,
  materializeCopiedBundle,
  NOTE_SEGMENTS_CLIPBOARD_TYPE,
  preloadAttachmentsForSegments,
  serializeNoteSegmentsForClipboard,
} from "./noteClipboard";
import type { CopiedNoteBundle, EmbeddedAttachmentData } from "./noteClipboard";
import { useAudioRequests } from "./useAudioRequests";
import { useEditorRegistry } from "./useEditorRegistry";
import type { DecodedDocument } from "./model";
import { arrivalKey, type TaskTarget } from "./extensions";
import type { EditorCommandDetail, EditorCommandName, EditorScrollDetail, FormatAnchor, NoteEditorProps } from "./types";
import "./editor.css";

interface Panel { kind: "format" | "link"; editor: Editor; anchor: DOMRect; trigger?: FormatAnchor }
interface AudioDraft { segment: unknown; target: ReturnType<typeof rememberInsertion>; }
interface SavedSelection { segmentId: string; from: number; to: number }
interface HistoryEntry { doc: DecodedDocument; selection?: SavedSelection }
interface History { undo: HistoryEntry[]; redo: HistoryEntry[]; group: string; time: number }
const EMPTY_NOTES: NonNullable<NoteEditorProps["availableNotes"]> = [];
const EMPTY_TAGS: readonly string[] = [];
const EMPTY_CATEGORIES: NonNullable<NoteEditorProps["taskCategories"]> = [];
const editorFocusOrder = new WeakMap<HTMLElement, number>();
let nextEditorFocusOrder = 0;

function isVisibleEditorHost(element: HTMLElement): boolean {
  return !element.closest("[hidden], [inert]") && element.getClientRects().length > 0;
}
let pendingNewNoteFocusId: string | null = null;
if (typeof window !== 'undefined') {
  window.addEventListener('aexus:store-replaced', () => { pendingNewNoteFocusId = null; });
}
export function requestNewNoteFocus(noteId: string): void {
  pendingNewNoteFocusId = noteId;
  window.dispatchEvent(new CustomEvent('aexus:focus-new-note', { detail: { id: noteId } }));
}

function commandOwner(noteId: string, ownerDocument: Document): HTMLElement | null {
  const candidates = Array.from(ownerDocument.querySelectorAll<HTMLElement>(".ax-note-editor[data-note-id]"))
    .filter(element => element.dataset.noteId === noteId && isVisibleEditorHost(element));
  const focused = ownerDocument.activeElement?.closest<HTMLElement>(".ax-note-editor");
  if (focused && candidates.includes(focused)) return focused;
  // Toolbar focus leaves the text selection in the last focused copy of a shared note.
  return candidates.reduce<HTMLElement | null>((owner, candidate) => !owner || (editorFocusOrder.get(candidate) ?? 0) > (editorFocusOrder.get(owner) ?? 0) ? candidate : owner, null);
}

function deriveTitleFromSegments(segments: readonly unknown[]): string {
  for (const entry of segments) {
    const seg = readSegment(entry);
    if (seg.kind !== "richText") continue;
    for (const para of array(seg.data.paragraphs)) {
      const p = record(para);
      const line = array(p.runs).map(run => {
        const r = record(run);
        const expr = text(r.latexExpression);
        return expr ? `$${expr}$` : text(r.text);
      }).join("").trim();
      if (line) return line;
    }
  }
  return "";
}

function initialDocument(value: unknown): DecodedDocument {
  const document = readDocument(value);
  return document.valid && !document.segments.length ? { ...document, segments: [makeRichText()] } : document;
}
type LinkedEditorProps = NoteEditorProps & PadElementActions & { onOpenEntity?: OpenEntity };

const pulseTimers = new WeakMap<HTMLElement | Editor, number>();
function revealElement(element: HTMLElement, editor?: Editor) {
  if (!element.isConnected) return;
  const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  element.scrollIntoView({ block: "center", behavior: reduced ? "auto" : "smooth" });
  const target = editor ?? element;
  window.clearTimeout(pulseTimers.get(target));
  if (!editor) element.dataset.linkPulse = "true";
  pulseTimers.set(target, window.setTimeout(() => {
    if (!editor) delete element.dataset.linkPulse;
    else if (!editor.isDestroyed) editor.view.dispatch(editor.state.tr.setMeta(arrivalKey, null));
    pulseTimers.delete(target);
  }, 1500));
}

function NoteEditorSession(props: LinkedEditorProps) {
  const t = useLanguage();
  const latest = useRef(props); latest.current = props;
  const host = useRef<HTMLDivElement>(null), fileInput = useRef<HTMLInputElement>(null);
  const [document, setDocument] = useState(() => initialDocument(props.document));
  const [syncVersion, setSyncVersion] = useState(0);
  const current = useRef(document);
  const activeId = useRef<string | null>(null);
  const focusAfterMount = useRef<{ segmentId: string; paragraphIndex: number; edge?: "start" | "end" } | null>(null);
  const lastScrollTarget = useRef({ requested: "", resolved: false });
  const lastReceivedDoc = useRef<unknown>(props.document);
  const forceResyncRef = useRef(false);
  const currentKeyCache = useRef<string | null>(null);
  const currentDocKey = () => currentKeyCache.current ?? (currentKeyCache.current = jsonKey({ ...current.current.root, segments: current.current.segments }));
  const flushers = useRef(new Map<string, SegmentFlushHandle>());
  const registerFlusher = useCallback((id: string, handle: SegmentFlushHandle) => {
    flushers.current.set(id, handle);
    return () => { if (flushers.current.get(id) === handle) flushers.current.delete(id); };
  }, []);
  const blockFlushers = useRef(new Set<(() => void) & { isComposing?: () => boolean }>());
  const isAnySegmentComposing = useCallback(() => (
    composing.current
    || Array.from(flushers.current.values()).some(handle => handle.isComposing())
    || Array.from(registry.current.values()).some(editor => !editor.isDestroyed && editor.view.composing)
    || Array.from(blockFlushers.current).some(flush => flush.isComposing?.() === true)
  ), []);
  const flushAllSegments = useCallback((): boolean => {
    for (const flush of blockFlushers.current) flush();
    let flushed = false;
    for (const handle of flushers.current.values()) flushed = handle.flush() || flushed;
    return flushed;
  }, []);
  const discardAllPendingSegments = useCallback(() => {
    forceResyncRef.current = true;
    for (const handle of flushers.current.values()) handle.discard();
  }, []);
  useEffect(() => registerNoteEditorProbe(props.noteId, {
    flushIfSettled: () => isAnySegmentComposing() ? "composing" : (flushAllSegments() ? "flushed" : "clean"),
    discardPending: discardAllPendingSegments,
  }), [props.noteId, isAnySegmentComposing, flushAllSegments, discardAllPendingSegments]);
  const publishedDocuments = useRef(new WeakSet<object>());
  const composing = useRef(false), pendingImports = useRef(0), mounted = useRef(true);
  const compositionWaiters = useRef<(() => void)[]>([]);
  const waitForComposition = () => isAnySegmentComposing() ? new Promise<void>(resolve => compositionWaiters.current.push(resolve)) : Promise.resolve();
  const history = useRef<History>({ undo: [], redo: [], group: "", time: 0 });
  const replacing = useRef(false);
  const replaceMatches = (edit: () => void) => {
    if (isAnySegmentComposing()) return;
    flushAllSegments();
    replacing.current = true;
    try { edit(); flushAllSegments(); }
    finally { replacing.current = false; history.current.group = ""; }
  };
  const [picker, setPicker] = useState<{ kind: unknown; target: NonNullable<ReturnType<typeof rememberInsertion>> } | null>(null);
  const closePicker = useCallback(() => setPicker(null), []);
  useEffect(() => () => picker?.target.dispose(), [picker]);
  const [panel, setPanel] = useState<Panel | null>(null), [task, setTask] = useState<TaskTarget | null>(null);
  const [findFocusRequest, setFindFocusRequest] = useState(0), [importing, setImporting] = useState(false);
  const [selectedRange, setSelectedRange] = useState<{ start: number; end: number } | null>(null);
  const selectedRangeRef = useRef<{ start: number; end: number } | null>(null);
  const updateSelectedRange = useCallback((next: { start: number; end: number } | null) => {
    selectedRangeRef.current = next;
    setSelectedRange(next);
  }, []);
  const allSelected = selectedRange !== null && selectedRange.start === 0 && selectedRange.end >= document.segments.length - 1;
  const hasRangeSelection = selectedRange !== null;
  const dragSelectAnchorRef = useRef<number | null>(null);
  const justDragSelectedUntilRef = useRef<number>(0);
  const lastClickedSegIdxRef = useRef<number | null>(null);
  const [blockMenu, setBlockMenu] = useState<{ x: number; y: number; blockId: string; index: number; imageLabel?: string } | null>(null);
  const [pendingDeleteDb, setPendingDeleteDb] = useState<{ id: string; title?: string } | null>(null);
  const [autoFocusSegmentId, setAutoFocusSegmentId] = useState<string | null>(null);
  const [resolvedImages, setResolvedImages] = useState(() => new Map<string, string>());
  const onImageResolved = useCallback((id: string, name: string) => {
    setResolvedImages(previous => previous.get(id) === name ? previous : new Map(previous).set(id, name));
  }, []);
  const attachmentCacheRef = useRef<Map<string, EmbeddedAttachmentData>>(new Map());
  const failedAttachmentPreloadsRef = useRef<Set<string>>(new Set());
  const { registry, editors } = useEditorRegistry(findFocusRequest !== 0 || !!props.scrollTargetId);
  const [audioDraft, setAudioDraft] = useState<AudioDraft | null>(null);
  const audioDraftRef = useRef<AudioDraft | null>(null);
  const audioRequests = useAudioRequests(props.noteId, document.segments, audioDraft?.segment);
  const report = useCallback((message: string) => latest.current.onError?.(message), []);
  const visible = useCallback(() => !!host.current && isVisibleEditorHost(host.current), []);
  const captureSelection = (): SavedSelection | undefined => {
    const activeEl = window.document.activeElement;
    if (activeEl?.closest(".ax-note-blocks, .ax-rich-table-cell")) return undefined;
    const id = activeId.current;
    if (!id) return undefined;
    const editor = registry.current.get(id);
    if (!editor || editor.isDestroyed || (activeEl && !editor.view.dom.contains(activeEl))) return undefined;
    return { segmentId: id, from: editor.state.selection.from, to: editor.state.selection.to };
  };
  const pendingSelection = useRef<SavedSelection | null>(null);
  const restoreSelection = useCallback((selection?: SavedSelection) => {
    focusAfterMount.current = null;
    pendingSelection.current = selection ?? null;
    if (!selection) return;
    activeId.current = selection.segmentId;
    requestAnimationFrame(() => {
      if (!mounted.current || pendingSelection.current !== selection) return;
      const editor = registry.current.get(selection.segmentId);
      // Undo can recreate a segment. Its ready callback will retry once mounted.
      if (!editor || editor.isDestroyed) return;
      pendingSelection.current = null;
      if (!editor.isEditable || !visible() || isAnySegmentComposing() || activeId.current !== selection.segmentId) return;
      const max = Math.max(1, editor.state.doc.content.size - 1);
      const from = Math.max(1, Math.min(max, selection.from));
      const to = Math.max(1, Math.min(max, selection.to));
      editor.chain().focus().setTextSelection({ from, to }).run();
    });
  }, [registry, isAnySegmentComposing]);
  const apply = (next: DecodedDocument, group = "", recordHistory = true, beforeSelection?: SavedSelection) => {
    if (latest.current.readOnly || !current.current.valid) return;
    let nextKey: string | null = null;
    const isProseMirrorStreaming = group.startsWith("text:") || group === "color-preview";
    const isStreaming = isProseMirrorStreaming || group.startsWith("block-text:");
    if (!isStreaming) {
      nextKey = jsonKey({ ...next.root, segments: next.segments });
      if (nextKey === currentDocKey()) return;
    }
    const previous = current.current;
    if (recordHistory) {
      const journal = history.current, now = Date.now();
      if (replacing.current) group = "replace";
      const shouldPush = !group || journal.group !== group || (!replacing.current && group !== "color-preview" && now - journal.time > 700);
      if (shouldPush) {
        nextKey ??= jsonKey({ ...next.root, segments: next.segments });
        if (nextKey === currentDocKey()) return;
        journal.undo.push({ doc: previous, selection: beforeSelection ?? captureSelection() });
        if (journal.undo.length > 100) journal.undo.shift();
      }
      journal.redo = []; journal.group = group; journal.time = now;
    }
    current.current = next; currentKeyCache.current = nextKey;
    const derivedTitle = deriveTitleFromSegments(next.segments);
    useWorkspaceStore.getState().setLiveNoteTitle(latest.current.noteId, derivedTitle);
    const payload = { ...next.root, segments: next.segments };
    publishedDocuments.current.add(payload);
    latest.current.onChange(payload);
    if (isProseMirrorStreaming) startTransition(() => setDocument(() => current.current));
    else setDocument(() => current.current);
  };
  const patch = (id: string, changes: Record<string, unknown>, group = "", beforeSelection?: SavedSelection) => {
    const value = current.current;
    apply({ ...value, segments: value.segments.map((segment, index) => segmentKey(segment, index) === id ? changeSegment(segment, changes) : segment) }, group, true, beforeSelection);
  };
  const activeEditor = () => {
    const chosen = activeId.current ? registry.current.get(activeId.current) : null;
    return chosen && !chosen.isDestroyed ? chosen : Array.from(registry.current.values()).find(editor => !editor.isDestroyed) ?? null;
  };
  const anchorFor = (editor: Editor): DOMRect => {
    try { const coordinates = editor.view.coordsAtPos(editor.state.selection.from); return new DOMRect(coordinates.left, coordinates.bottom, 1, 1); }
    catch { return host.current?.getBoundingClientRect() ?? new DOMRect(16, 64, 1, 1); }
  };
  const focusSegmentTarget = useCallback((id: string, editor: Editor, paragraphIndex: number, edge: "start" | "end" = "start") => {
    if (!mounted.current || registry.current.get(id) !== editor || activeId.current !== id
      || editor.isDestroyed || !editor.isEditable || !visible()) return;
    const count = editor.state.doc.childCount;
    if (count <= 0) { editor.commands.focus(edge); return; }
    const targetIdx = Math.max(0, Math.min(count - 1, paragraphIndex));
    let pos = 0;
    for (let i = 0; i < targetIdx; i += 1) pos += editor.state.doc.child(i).nodeSize;
    const child = editor.state.doc.child(targetIdx);
    const caret = edge === "end" ? pos + Math.max(1, child.nodeSize - 1) : pos + 1;
    editor.chain().focus().setTextSelection(caret).run();
  }, []);
  const insert = (segments: unknown[], editor = activeEditor(), focusTrailing = false, spliceAtParagraphBoundary = false): boolean => {
    if (latest.current.readOnly || isAnySegmentComposing()) return false;
    flushAllSegments();
    let id = activeId.current;
    if (editor) id = Array.from(registry.current).find(([, instance]) => instance === editor)?.[0] ?? id;
    const beforeSelection = captureSelection();
    const next = insertSegmentsAtSelection(current.current.segments, id, editor, segments, spliceAtParagraphBoundary);
    if (focusTrailing && next.focusId) {
      const target = { segmentId: next.focusId, paragraphIndex: next.focusParagraphIndex, edge: next.focusEdge };
      focusAfterMount.current = target;
      activeId.current = target.segmentId;
      requestAnimationFrame(() => {
        const currentTarget = focusAfterMount.current;
        if (!currentTarget || currentTarget.segmentId !== target.segmentId) return;
        const existing = registry.current.get(target.segmentId);
        if (existing) {
          focusAfterMount.current = null;
          focusSegmentTarget(target.segmentId, existing, target.paragraphIndex, target.edge);
        }
      });
    }
    apply({ ...current.current, segments: next.segments }, "", true, beforeSelection);
    return true;
  };
  const importFiles = async (files: File[]) => {
    if (!files.length || latest.current.readOnly) return;
    const create = latest.current.onCreateAttachment;
    if (!create) { report(t("附件保存服务不可用。", "Attachment saving is unavailable.")); return; }
    const target = rememberInsertion(activeEditor());
    try {
      await withWorkspaceWriteBarrier(async () => {
        pendingImports.current += 1; setImporting(true);
        const uploaded: unknown[] = [];
        try {
          for (const file of files) {
            const attachment = await create(file);
            uploaded.push(makeSegment("attachment", {
              attachmentId: attachment.id, displaySize: "large",
              filename: attachment.name || file.name, mimeType: attachment.mimeType || file.type,
            }));
            if (!mounted.current) return;
          }
        } finally {
          try {
            await waitForComposition();
            if (uploaded.length && mounted.current) {
              const editor = target?.restore() ? target.editor : null;
              insert(uploaded, editor, true);
            }
          } finally {
            pendingImports.current -= 1; if (mounted.current) setImporting(pendingImports.current > 0);
          }
        }
      });
    } catch (failure) { report(failure instanceof Error ? failure.message : String(failure)); }
    finally { target?.dispose(); }
  };
  const insertDatabase = async (value: unknown, editor: Editor | null) => {
    const handler = latest.current.onRequestInsertBlock;
    if (!handler) { report(t("关联工作区不可用。", "The linked workspace is unavailable.")); return; }
    const target = rememberInsertion(editor);
    try {
      await withWorkspaceWriteBarrier(async () => {
        const segment = await handler("database", { preferredViewType: typeof value === "string" ? value : "table" });
        await waitForComposition();
        if (segment !== null && segment !== undefined && mounted.current) insert([segment], target?.restore() ? target.editor : null);
      });
    } catch (failure) { report(failure instanceof Error ? failure.message : String(failure)); }
    finally { target?.dispose(); }
  };
  const pasteCopiedBundle = async (bundle: CopiedNoteBundle, editor: Editor | null, replaceAll = false) => {
    if (latest.current.readOnly) return;
    const target = !replaceAll && editor ? rememberInsertion(editor) : null;
    try {
      await withWorkspaceWriteBarrier(async () => {
        pendingImports.current += 1; setImporting(true);
        try {
          const materialized = await materializeCopiedBundle(bundle, latest.current.onCreateAttachment);
          await waitForComposition();
          if (!mounted.current || !materialized.length) return;
          if (replaceAll) {
            flushAllSegments();
            const range = selectedRangeRef.current;
            updateSelectedRange(null);
            const currentSegs = current.current.segments;
            const replaced = range
              ? [...currentSegs.slice(0, range.start), ...materialized, ...currentSegs.slice(range.end + 1)]
              : materialized;
            const merged = mergeAdjacentRichText(replaced);
            const lastIdx = merged.length - 1;
            const lastSeg = readSegment(merged[lastIdx]);
            if (lastSeg.kind === "richText") {
              focusAfterMount.current = { segmentId: segmentKey(merged[lastIdx], lastIdx), paragraphIndex: Math.max(0, array(lastSeg.data.paragraphs).length - 1), edge: "end" };
            }
            apply({ ...current.current, segments: merged });
          } else {
            const restored = target?.restore() ? target.editor : editor;
            insert(materialized, restored, true, true);
          }
        } finally {
          pendingImports.current -= 1; if (mounted.current) setImporting(pendingImports.current > 0);
        }
      });
    } catch (failure) { report(failure instanceof Error ? failure.message : String(failure)); }
    finally { target?.dispose(); }
  };
  const selectSegmentSpan = useCallback((a: number, b: number) => {
    const segs = current.current.segments;
    if (!segs.length) return;
    const start = Math.max(0, Math.min(segs.length - 1, Math.min(a, b)));
    const end = Math.max(0, Math.min(segs.length - 1, Math.max(a, b)));
    flushAllSegments();
    window.getSelection()?.removeAllRanges();
    updateSelectedRange({ start, end });
    host.current?.focus({ preventScroll: true });
    void preloadAttachmentsForSegments(
      segs.slice(start, end + 1),
      latest.current.resolveAttachment,
      attachmentCacheRef.current,
      failedAttachmentPreloadsRef.current,
    ).then(updated => { if (mounted.current) attachmentCacheRef.current = updated; });
  }, [flushAllSegments, updateSelectedRange]);
  const selectAllSegments = useCallback((): boolean => {
    const segs = current.current.segments;
    const isMultiOrBlock = segs.length > 1 || (segs.length === 1 && readSegment(segs[0]).kind !== "richText");
    if (!isMultiOrBlock) return false;
    selectSegmentSpan(0, segs.length - 1);
    return true;
  }, [selectSegmentSpan]);
  const scheduleFocusRich = useCallback((segId: string, paragraphIndex: number, edge: "start" | "end") => {
    const target = { segmentId: segId, paragraphIndex, edge };
    focusAfterMount.current = target;
    activeId.current = segId;
    requestAnimationFrame(() => {
      if (!mounted.current || focusAfterMount.current !== target) return;
      const existing = registry.current.get(segId);
      if (existing && !existing.isDestroyed) {
        focusAfterMount.current = null;
        focusSegmentTarget(segId, existing, paragraphIndex, edge);
      }
    });
  }, [focusSegmentTarget, registry]);
  const deleteSegmentSpan = useCallback((start: number, end: number, initialText = "") => {
    if (latest.current.readOnly) return;
    flushAllSegments();
    updateSelectedRange(null);
    const before = current.current.segments;
    const clampedStart = Math.max(0, Math.min(before.length - 1, start));
    const clampedEnd = Math.max(clampedStart, Math.min(before.length - 1, end));
    const head = before.slice(0, clampedStart);
    const tail = before.slice(clampedEnd + 1);
    if (initialText) {
      const fresh = makeRichText(initialText);
      const freshId = readSegment(fresh).id;
      const merged = mergeAdjacentRichText([...head, fresh, ...tail]);
      const headRich = head.length > 0 && readSegment(head[head.length - 1]).kind === "richText" ? head[head.length - 1] : null;
      if (headRich) {
        const headId = segmentKey(headRich, head.length - 1);
        const paraIdx = array(readSegment(headRich).data.paragraphs).length;
        scheduleFocusRich(headId, paraIdx, "end");
      } else {
        scheduleFocusRich(freshId, 0, "end");
      }
      apply({ ...current.current, segments: merged });
      return;
    }
    const prevIsRich = head.length > 0 && readSegment(head[head.length - 1]).kind === "richText";
    const nextIsRich = tail.length > 0 && readSegment(tail[0]).kind === "richText";
    if (prevIsRich) {
      const prevSeg = head[head.length - 1];
      const prevId = segmentKey(prevSeg, head.length - 1);
      const prevParas = array(readSegment(prevSeg).data.paragraphs).length;
      const merged = mergeAdjacentRichText([...head, ...tail]);
      scheduleFocusRich(prevId, Math.max(0, prevParas - 1), "end");
      apply({ ...current.current, segments: merged });
    } else if (nextIsRich) {
      const nextSeg = tail[0];
      const nextId = segmentKey(nextSeg, clampedEnd + 1);
      const merged = mergeAdjacentRichText([...head, ...tail]);
      scheduleFocusRich(nextId, 0, "start");
      apply({ ...current.current, segments: merged });
    } else {
      const fresh = makeRichText();
      const freshId = readSegment(fresh).id;
      const nextSegments = [...head, fresh, ...tail];
      scheduleFocusRich(freshId, 0, "start");
      apply({ ...current.current, segments: nextSegments });
    }
  }, [flushAllSegments, scheduleFocusRich, updateSelectedRange]);
  const execute = (name: EditorCommandName, value?: unknown, supplied?: Editor): boolean => {
    if (!visible() || !current.current.valid || composing.current || isAnySegmentComposing()) return false;
    const inNestedSurface = !supplied && !!window.document.activeElement?.closest(".ax-note-blocks, .ax-rich-table-cell")
      && !!host.current?.contains(window.document.activeElement);
    if (inNestedSurface && !["undo", "redo", "find", "focus", "attachment", "table", "divider", "latex", "sketch", "audio", "database", "bookmark", "noteBlocks", "visualLink"].includes(name)) {
      return false;
    }
    const editor = supplied ?? activeEditor();
    if (name === "find") { setFindFocusRequest(value => value + 1); setPanel(null); return true; }
    if (latest.current.readOnly) return name === "focus" ? !!editor?.commands.focus() : false;
    if (name === "undo") history.current.group = "";
    if (name !== "focus" && name !== "redo") flushAllSegments();
    if (name === "undo" || name === "redo") {
      if (host.current?.querySelector('[data-audio-busy="true"]')) { report(t("请先停止并保存录音。", "Stop and save the recording first.")); return true; }
      const journal = history.current, source = name === "undo" ? journal.undo : journal.redo, target = name === "undo" ? journal.redo : journal.undo;
      const previous = source.pop();
      if (!previous) return true;
      target.push({ doc: current.current, selection: captureSelection() });
      journal.group = "";
      apply(previous.doc, "", false);
      setSyncVersion(version => version + 1);
      const hasSelectionSegment = previous.selection
        ? previous.doc.segments.some((seg, idx) => segmentKey(seg, idx) === previous.selection!.segmentId)
        : false;
      if (previous.selection && hasSelectionSegment) {
        restoreSelection(previous.selection);
      } else if (!inNestedSurface) {
        pendingSelection.current = null;
        for (let idx = previous.doc.segments.length - 1; idx >= 0; idx -= 1) {
          const seg = previous.doc.segments[idx];
          if (readSegment(seg).kind === "richText") {
            const lastPara = Math.max(0, array(readSegment(seg).data.paragraphs).length - 1);
            scheduleFocusRich(segmentKey(seg, idx), lastPara, "end");
            break;
          }
        }
      }
      return true;
    }
    if (name === "visualLink") {
      const target = rememberInsertion(editor);
      if (!target) return false;
      setPanel(null);
      setPicker({ kind: value, target });
      return true;
    }
    if (name === "bookmark") return insert([makeSegment("bookmark", { title: "", url: "", descriptionText: "" })], editor);
    if (name === "noteBlocks") {
      const type = value === "3col" ? "columnList" : value;
      if (type !== "toggle" && type !== "callout" && type !== "columnList" && type !== "syncedBlock" && type !== "tableOfContents" && type !== "codeBlock") return false;
      const block = makeBlock(type);
      if (value === "3col") {
        block.columns.push({ id: newId(), widthRatio: 1 / 3, blocks: [makeBlock()] });
        block.columns.forEach(column => { column.widthRatio = 1 / 3; });
      }
      const kind = type === "columnList" ? "columns" : type === "tableOfContents" ? "toc" : type;
      const segment = kind === "syncedBlock" || kind === "codeBlock"
        ? makeSegment("noteBlocks", { blocks: [block] })
        : { type: kind, id: newId(), blocks: [block] };
      const inserted = insert([segment], editor);
      if (inserted && (type === "callout" || type === "toggle" || type === "columnList" || type === "codeBlock")) {
        setAutoFocusSegmentId(readSegment(segment).id);
      }
      return inserted;
    }
    if (name === "attachment") { fileInput.current?.click(); return true; }
    if (name === "table") { insert([makeSegment("table", { data: { rows: [["", "", ""], ["", "", ""]], hasHeaderRow: true } })], editor); return true; }
    if (name === "divider") { insert([makeSegment("divider")], editor); return true; }
    if (name === "latex") {
      const segment = makeSegment("latex", { expression: typeof value === "string" ? value : "" });
      const inserted = insert([segment], editor);
      if (inserted && !(typeof value === "string" && value.trim())) {
        setAutoFocusSegmentId(readSegment(segment).id);
      }
      return inserted;
    }
    if (name === "sketch") { insert([makeSegment("sketch", { sketchData: { strokes: [], paperStyle: "blank", canvasHeight: 240 } })], editor); return true; }
    if (name === "audio") {
      if (!audioDraftRef.current) {
        const draft = { segment: makeSegment("audio", { attachmentId: "", duration: 0 }), target: rememberInsertion(editor) };
        audioDraftRef.current = draft; setAudioDraft(draft);
      }
      return true;
    }
    if (name === "database") { void insertDatabase(value, editor); return true; }
    if (!editor) return false;
    if (name === "format" || name === "link") {
      const trigger = name === "format" ? value as FormatAnchor | undefined : undefined;
      setTask(null);
      setPanel(open => open?.kind === "format" && name === "format" && open.trigger?.element === trigger?.element
        ? null : { kind: name, editor, anchor: trigger?.element.getBoundingClientRect() ?? anchorFor(editor), trigger });
      return true;
    }
    if (name === "task") {
      const selected = selectedParagraphs(editor)[0];
      if (!selected || selected.node.attrs.style !== "checklist") return false;
      setPanel(null); setTask({ editor, paragraphId: String(selected.node.attrs.id), position: selected.pos, anchor: anchorFor(editor) }); return true;
    }
    if (["checkAll", "uncheckAll", "deleteChecked"].includes(name)) {
      if (runEditorCommand(editor, name, "activeGroupOnly")) return true;
      let applied = false;
      for (const instance of registry.current.values()) applied = runEditorCommand(instance, name, value) || applied;
      return applied;
    }
    if (["collapseAll", "expandAll"].includes(name)) {
      let applied = false;
      for (const instance of registry.current.values()) applied = runEditorCommand(instance, name, value) || applied;
      return applied;
    }
    if (name === "fontIncrease" || name === "fontDecrease" || name === "fontReset") {
      const previousGroup = history.current.group;
      history.current.group = "";
      const changed = runEditorCommand(editor, name, value, latest.current.fontSize);
      history.current.group = changed ? "" : previousGroup;
      return changed;
    }
    if (name === "textColor" || name === "highlight") {
      const changed = runEditorCommand(editor, name, value);
      history.current.group = "";
      return changed;
    }
    return runEditorCommand(editor, name, value);
  };
  const executeRef = useRef(execute); executeRef.current = execute;
  const receive = useCallback(() => {
    const incoming = latest.current.document;
    const forced = forceResyncRef.current;
    // Skip the already-processed prop instance (e.g. IME settlement before the new transition commits).
    if (!forced && incoming === lastReceivedDoc.current) return;
    // A parent may commit an earlier controlled echo after another keystroke.
    if (!forced && incoming && typeof incoming === "object" && publishedDocuments.current.has(incoming)) {
      lastReceivedDoc.current = incoming;
      return;
    }
    if (isAnySegmentComposing()) return;
    forceResyncRef.current = false;
    lastReceivedDoc.current = incoming;
    const next = initialDocument(incoming);
    const key = jsonKey({ ...next.root, segments: next.segments });
    if (!forced && key === currentDocKey()) return;
    const prev = current.current;
    currentKeyCache.current = key;
    current.current = next; setDocument(next);
    setSyncVersion(version => version + 1);
    if (forced) {
      history.current = { undo: [], redo: [], group: "", time: 0 };
    } else if (prev.valid) {
      const journal = history.current;
      journal.undo = [...journal.undo.slice(-99), { doc: prev, selection: captureSelection() }];
      journal.redo = [];
      journal.group = "";
      journal.time = 0;
    }
  }, [isAnySegmentComposing]);
  const handleCompositionSettled = useCallback((committed = false) => {
    if (isAnySegmentComposing()) return;
    if (committed) lastReceivedDoc.current = latest.current.document;
    notifyNoteEditorSettled(latest.current.noteId);
    if (!committed) receive();
    queueMicrotask(() => {
      if (!isAnySegmentComposing()) compositionWaiters.current.splice(0).forEach(resolve => resolve());
    });
  }, [isAnySegmentComposing, receive]);
  const isCurrentParagraphs = useCallback((id: string, paragraphs: unknown) =>
    current.current.segments.some((value, index) => segmentKey(value, index) === id && readSegment(value).data.paragraphs === paragraphs), []);
  useEffect(receive, [props.document, receive]);
  useEffect(() => {
    mounted.current = true;
    return () => {
      audioDraftRef.current?.target?.dispose();
      mounted.current = false;
      if (composing.current) {
        composing.current = false;
        useWorkspaceStore.getState().setComposing(false);
      }
      compositionWaiters.current.splice(0).forEach(resolve => resolve());
    };
  }, []);
  useEffect(() => registerWorkspaceFlush(() => {
    const finalize = () => {
      if (isAnySegmentComposing()) throw new Error(editorText("输入法正在组合文字，请完成输入后重试。", "Finish the current text composition before continuing."));
      if (pendingImports.current) throw new Error(editorText("附件正在保存，请完成后重试。", "Wait for the attachment to finish saving."));
      if (audioDraftRef.current) throw new Error(editorText("请先完成或取消新录音，再切换或关闭笔记。", "Finish or cancel the new recording before switching or closing the note."));
      flushAllSegments();
    };
    if (isAnySegmentComposing() && !host.current?.contains(window.document.activeElement)) {
      return Promise.race([
        waitForComposition(),
        new Promise<void>(resolve => window.setTimeout(resolve, 200)),
      ]).then(() => {
        if (!mounted.current) return;
        finalize();
      });
    }
    finalize();
  }, { priority: -10 }), [flushAllSegments, isAnySegmentComposing]);
  const ready = useCallback((id: string, editor: Editor) => {
    const unregister = registry.register(id, editor);
    if (pendingSelection.current?.segmentId === id) {
      restoreSelection(pendingSelection.current);
    } else if (focusAfterMount.current?.segmentId === id) {
      const target = focusAfterMount.current;
      focusAfterMount.current = null; activeId.current = id;
      requestAnimationFrame(() => focusSegmentTarget(id, editor, target.paragraphIndex, target.edge));
    } else if (pendingNewNoteFocusId && pendingNewNoteFocusId === latest.current.noteId && !latest.current.readOnly && visible()) {
      pendingNewNoteFocusId = null;
      activeId.current = id;
      requestAnimationFrame(() => {
        if (!editor.isDestroyed && visible()) editor.commands.focus('start');
      });
    }
    return unregister;
  }, [registry, focusSegmentTarget, restoreSelection, visible]);
  useEffect(() => {
    const onFocusNewNote = (event: Event) => {
      const targetId = (event as CustomEvent<{ id?: string }>).detail?.id;
      if (!targetId || targetId !== props.noteId || props.readOnly || !visible()) return;
      const first = registry.current.values().next().value as Editor | undefined;
      if (first && !first.isDestroyed) {
        pendingNewNoteFocusId = null;
        requestAnimationFrame(() => { if (!first.isDestroyed && visible()) first.commands.focus('start'); });
      }
    };
    window.addEventListener('aexus:focus-new-note', onFocusNewNote);
    if (pendingNewNoteFocusId && pendingNewNoteFocusId === props.noteId && !props.readOnly && visible()) {
      const first = registry.current.values().next().value as Editor | undefined;
      if (first && !first.isDestroyed) {
        pendingNewNoteFocusId = null;
        requestAnimationFrame(() => { if (!first.isDestroyed && visible()) first.commands.focus('start'); });
      }
    }
    return () => window.removeEventListener('aexus:focus-new-note', onFocusNewNote);
  }, [props.noteId, props.readOnly, registry, visible]);
  const scrollToTarget = useCallback((targetId: string): boolean => {
    if (!targetId || !visible()) return false;
    const upperId = targetId.toUpperCase();
    const segment = Array.from(host.current?.querySelectorAll<HTMLElement>("[data-segment-id]") ?? []).find(element =>
      element.dataset.segmentId?.toUpperCase() === upperId || element.dataset.attachmentId?.toUpperCase() === upperId);
    if (segment) {
      requestAnimationFrame(() => revealElement(segment));
      return true;
    }
    for (const editor of registry.current.values()) {
      if (editor.isDestroyed) continue;
      const ancestors: { level: number; pos: number }[] = [];
      let start = 0;
      editor.state.doc.forEach((node, pos) => {
        if (start) return;
        const level = headingFoldLevel(node.attrs.style);
        if (level) while (ancestors.length && ancestors[ancestors.length - 1].level >= level) ancestors.pop();
        if (node.attrs.id === targetId) start = pos + 1;
        else if (level && node.attrs.isCollapsed) ancestors.push({ level, pos });
      });
      if (!start) continue;
      const tr = editor.state.tr.setMeta(arrivalKey, start - 1).setMeta("addToHistory", false);
      const focus = editor.isEditable && !editor.view.composing;
      if (focus) {
        for (const { pos } of ancestors) tr.setNodeAttribute(pos, "isCollapsed", false);
        tr.setSelection(TextSelection.create(tr.doc, start));
      }
      editor.view.dispatch(tr);
      if (focus) editor.view.focus();
      requestAnimationFrame(() => {
        if (editor.isDestroyed) return;
        const element = Array.from(editor.view.dom.querySelectorAll<HTMLElement>("[data-paragraph-id]")).find(node => node.dataset.paragraphId === targetId);
        if (element) revealElement(element, editor);
      });
      return true;
    }
    return false;
  }, [registry, visible]);
  useEffect(() => {
    const target = props.scrollTargetId ?? "";
    if (lastScrollTarget.current.requested !== target) lastScrollTarget.current = { requested: target, resolved: false };
    if (target && !lastScrollTarget.current.resolved) lastScrollTarget.current.resolved = scrollToTarget(target);
  }, [props.scrollTargetId, editors, document.segments, scrollToTarget]);
  const mediaAttachmentKey = useMemo(() => {
    const ids: string[] = [];
    for (const seg of document.segments) {
      const { kind, data } = readSegment(seg);
      if (kind === "attachment" || kind === "audio") {
        const id = text(data.attachmentId);
        if (id) ids.push(id);
      }
    }
    return ids.join("|");
  }, [document.segments]);
  useEffect(() => {
    failedAttachmentPreloadsRef.current.clear();
  }, [props.noteId]);
  useEffect(() => {
    if (!mediaAttachmentKey) return;
    let active = true;
    void preloadAttachmentsForSegments(
      current.current.segments,
      latest.current.resolveAttachment,
      attachmentCacheRef.current,
      failedAttachmentPreloadsRef.current,
    ).then(updated => { if (active && mounted.current) attachmentCacheRef.current = updated; });
    return () => { active = false; };
  }, [props.noteId, mediaAttachmentKey]);
  useEffect(() => {
    if (!hasRangeSelection) return;
    const onOutsidePointer = (event: PointerEvent) => {
      if (event.target instanceof Node && !host.current?.contains(event.target)) updateSelectedRange(null);
    };
    window.addEventListener("pointerdown", onOutsidePointer, true);
    return () => window.removeEventListener("pointerdown", onOutsidePointer, true);
  }, [hasRangeSelection, updateSelectedRange]);
  useEffect(() => {
    const resolveSegmentIndexAtPoint = (clientX: number, clientY: number): number | null => {
      const root = host.current;
      if (!root) return null;
      const el = window.document.elementFromPoint(clientX, clientY) as HTMLElement | null;
      const segEl = el?.closest<HTMLElement>("[data-segment-index]");
      if (segEl && root.contains(segEl)) {
        const idx = Number(segEl.dataset.segmentIndex);
        if (Number.isInteger(idx)) return idx;
      }
      // Also resolve by vertical coordinate when dragging across blank space beside a resized image.
      const segNodes = root.querySelectorAll<HTMLElement>(".ax-editor-segments > [data-segment-index]");
      for (const node of segNodes) {
        const rect = node.getBoundingClientRect();
        if (clientY >= rect.top - 6 && clientY <= rect.bottom + 6) {
          const idx = Number(node.dataset.segmentIndex);
          if (Number.isInteger(idx)) return idx;
        }
      }
      return null;
    };
    const onPointerMove = (event: PointerEvent) => {
      const anchor = dragSelectAnchorRef.current;
      if (anchor === null || (event.buttons & 1) === 0) return;
      const idx = resolveSegmentIndexAtPoint(event.clientX, event.clientY);
      if (idx === null) return;
      if (idx !== anchor) {
        event.preventDefault();
        justDragSelectedUntilRef.current = performance.now() + 260;
        selectSegmentSpan(anchor, idx);
      } else if (selectedRangeRef.current) {
        updateSelectedRange(null);
      }
    };
    const onPointerUp = () => {
      if (dragSelectAnchorRef.current !== null && selectedRangeRef.current) {
        justDragSelectedUntilRef.current = performance.now() + 260;
      }
      dragSelectAnchorRef.current = null;
    };
    window.addEventListener("pointermove", onPointerMove, true);
    window.addEventListener("pointerup", onPointerUp, true);
    window.addEventListener("pointercancel", onPointerUp, true);
    return () => {
      window.removeEventListener("pointermove", onPointerMove, true);
      window.removeEventListener("pointerup", onPointerUp, true);
      window.removeEventListener("pointercancel", onPointerUp, true);
    };
  }, [selectSegmentSpan, updateSelectedRange]);
  useEffect(() => {
    const onCommand = (event: Event) => {
      const detail = (event as CustomEvent<EditorCommandDetail>).detail;
      const element = host.current;
      if (detail?.noteId !== latest.current.noteId || !element || commandOwner(detail.noteId, element.ownerDocument) !== element) return;
      if (executeRef.current(detail.command, detail.value)) event.stopImmediatePropagation();
    };
    const onScroll = (event: Event) => {
      const detail = (event as CustomEvent<EditorScrollDetail>).detail;
      if (detail?.noteId !== latest.current.noteId) return;
      if (scrollToTarget(detail.paragraphId)) { event.preventDefault(); event.stopImmediatePropagation(); }
    };
    window.addEventListener("aexus:editor-command", onCommand); window.addEventListener("aexus:editor-scroll", onScroll);
    const whenEditorScope = () => {
      const active = window.document.activeElement;
      if (!visible() || active?.closest(".ax-note-editor") !== host.current) return false;
      return !(active instanceof HTMLInputElement || active instanceof HTMLTextAreaElement);
    };
    const whenHost = () => visible() && window.document.activeElement?.closest(".ax-note-editor") === host.current && !!(window.document.activeElement?.closest(".ProseMirror, .ax-rich-table-cell"));
    const whenRichText = () => whenHost() && !window.document.activeElement?.closest(".ax-note-blocks, .ax-rich-table-cell");
    const stop = Object.entries(NATIVE_EDITOR_MENU_COMMANDS).map(([id, name]) => registerWorkspaceCommand(
      id,
      () => executeRef.current(name),
      { priority: 40, when: id === "edit.undo" || id === "edit.redo" ? whenEditorScope : id === "edit.find" ? () => visible() && window.document.activeElement?.closest(".ax-note-editor") === host.current : whenRichText },
    ));
    for (const [id, name] of [["view.zoomIn", "fontIncrease"], ["view.zoomOut", "fontDecrease"], ["view.actualSize", "fontReset"]] as const) {
      stop.push(registerWorkspaceCommand(id, () => {
        const editor = activeEditor();
        if (!editor || editor.state.selection.empty || !editor.isEditable || latest.current.readOnly) return false;
        if (composing.current || editor.view.composing) return true;
        const changed = executeRef.current(name, undefined, editor);
        return name !== "fontReset" || changed;
      }, { priority: 40, when: whenRichText }));
    }
    stop.push(registerWorkspaceCommand("edit.link", () => {
      const editor = activeEditor(); if (!editor || editor.state.selection.empty || !editor.isEditable || latest.current.readOnly) return false; return executeRef.current("link", undefined, editor);
    }, { priority: 40, when: whenRichText }));
    stop.push(registerWorkspaceCommand("edit.selectAll", () => {
      if (!visible() || window.document.activeElement?.closest(".ax-note-editor") !== host.current) return false;
      const target = window.document.activeElement;
      if (target instanceof HTMLInputElement || target instanceof HTMLTextAreaElement || target?.closest(".ax-rich-table-cell")) return false;
      return selectAllSegments();
    }, { priority: 50, when: () => visible() && window.document.activeElement?.closest(".ax-note-editor") === host.current }));
    return () => { window.removeEventListener("aexus:editor-command", onCommand); window.removeEventListener("aexus:editor-scroll", onScroll); stop.forEach(dispose => dispose()); };
  }, [scrollToTarget, selectAllSegments]);
  const linesBefore = useMemo(() => {
    const all: string[] = [], result = new Map<string, string[]>();
    if (props.enableMathNotes === false) return result;
    // Only assignments influence subsequent math segments. Avoid reading the
    // final segment (the entire document for ordinary text-only notes).
    const rich = document.segments.flatMap((value, index) => {
      const segment = readSegment(value);
      return segment.kind === "richText" ? [{ id: segmentKey(value, index), paragraphs: segment.data.paragraphs }] : [];
    });
    rich.forEach(({ id, paragraphs }, index) => {
      if (all.length) result.set(id, all.slice());
      if (index === rich.length - 1) return;
      for (const paragraph of array(paragraphs)) {
        const line = paragraphText(paragraph);
        if (line.includes("=")) all.push(line);
      }
    });
    return result;
  }, [document.segments, props.enableMathNotes]);
  const metrics = resolveTypography({ defaultFontSize: props.fontSize, zoomScale: props.zoom });
  const pixel = (value: number) => value + "px";
  const style = {
    "--ax-editor-body-size": pixel(metrics.body), "--ax-editor-title-size": pixel(metrics.title), "--ax-editor-heading-size": pixel(metrics.heading),
    "--ax-editor-subheading-size": pixel(metrics.subheading), "--ax-editor-mono-size": pixel(metrics.mono),
    "--ax-editor-zoom": metrics.zoomScale, "--ax-editor-scale": metrics.scale,
    "--ax-editor-indent": pixel(metrics.indentStep), "--ax-editor-mono-indent": pixel(metrics.monoIndentStep),
    "--ax-editor-check-leading": pixel(metrics.checklistLeading), "--ax-editor-checkbox": pixel(metrics.checkboxSize), "--ax-editor-marker-gap": pixel(metrics.markerGap),
    "--ax-editor-checklist-inset": pixel(metrics.checklistIndent), "--ax-editor-bullet-inset": pixel(metrics.bulletIndent),
    "--ax-editor-number-inset": pixel(metrics.numberedIndent), "--ax-editor-quote-inset": pixel(metrics.quoteIndent), "--ax-editor-mono-inset": pixel(metrics.monoIndent),
    "--ax-editor-line-space": pixel(metrics.lineSpacing), "--ax-editor-heading-space": pixel(metrics.headingLineSpacing), "--ax-editor-mono-space": pixel(metrics.monoLineSpacing),
  } as CSSProperties;
  const reorder = (id: string, delta: number) => {
    flushAllSegments();
    const segments = [...current.current.segments], index = segments.findIndex((segment, index) => segmentKey(segment, index) === id), next = index + delta;
    if (index < 0 || next < 0 || next >= segments.length) return;
    const [segment] = segments.splice(index, 1); segments.splice(next, 0, segment);
    const normalized = segments.length > 0 && readSegment(segments[0]).kind !== "richText"
      ? mergeAdjacentRichText([makeRichText(), ...segments])
      : mergeAdjacentRichText(segments);
    apply({ ...current.current, segments: normalized });
  };
  const remove = (id: string, confirmed = false) => {
    const block = Array.from(host.current?.querySelectorAll<HTMLElement>("[data-segment-id]") ?? []).find(element => element.dataset.segmentId === id);
    if (block?.querySelector('[data-audio-busy="true"]')) { report(t("请先停止并保存录音。", "Stop and save the recording first.")); return; }
    const index = current.current.segments.findIndex((segment, idx) => segmentKey(segment, idx) === id);
    if (index < 0) return;
    const targetSeg = readSegment(current.current.segments[index]);
    if (!confirmed && targetSeg.kind === "database") {
      setPendingDeleteDb({ id, title: text(targetSeg.data.title) || undefined });
      return;
    }
    deleteSegmentSpan(index, index);
  };
  const duplicate = (id: string) => {
    flushAllSegments();
    const segments = [...current.current.segments], index = segments.findIndex((segment, index) => segmentKey(segment, index) === id);
    if (index < 0) return;
    segments.splice(index + 1, 0, cloneSegmentWithFreshIds(segments[index]));
    apply({ ...current.current, segments });
  };
  const cancelAudio = () => {
    audioDraftRef.current?.target?.dispose(); audioDraftRef.current = null; setAudioDraft(null);
  };
  const changeAudioDraft = async (changes: Record<string, unknown>) => {
    const pending = audioDraftRef.current; if (!pending) return;
    const next = { ...pending, segment: changeSegment(pending.segment, changes) };
    audioDraftRef.current = next; setAudioDraft(next);
    if (!text(readSegment(next.segment).data.attachmentId)) return;
    while (isAnySegmentComposing()) {
      await waitForComposition();
      if (!mounted.current || audioDraftRef.current !== next) return;
    }
    if (insert([next.segment], next.target?.restore() ? next.target.editor : null)) {
      cancelAudio();
    }
  };
  const append = () => {
    flushAllSegments();
    updateSelectedRange(null);
    const tail = current.current.segments[current.current.segments.length - 1];
    if (readSegment(tail).kind === "richText") { registry.current.get(segmentKey(tail, current.current.segments.length - 1))?.commands.focus("end"); return; }
    const segment = makeRichText(); focusAfterMount.current = { segmentId: readSegment(segment).id, paragraphIndex: 0, edge: "start" };
    apply({ ...current.current, segments: [...current.current.segments, segment] });
  };
  const focusBlockElement = (id: string): boolean => {
    const el = host.current?.querySelector<HTMLElement>(`.ax-editor-block-segment[data-segment-id="${CSS.escape(id)}"]`);
    if (!el) return false;
    el.focus({ preventScroll: true });
    el.scrollIntoView({ block: "nearest" });
    return true;
  };
  const prependParagraph = (initialText = "") => {
    if (latest.current.readOnly) return;
    flushAllSegments();
    updateSelectedRange(null);
    const first = current.current.segments[0];
    if (first && readSegment(first).kind === "richText" && !initialText) {
      registry.current.get(segmentKey(first, 0))?.commands.focus("start");
      return;
    }
    const segment = makeRichText(initialText);
    const segId = readSegment(segment).id;
    const merged = mergeAdjacentRichText([segment, ...current.current.segments]);
    scheduleFocusRich(merged.length && readSegment(merged[0]).kind === "richText" ? segmentKey(merged[0], 0) : segId, 0, "end");
    apply({ ...current.current, segments: merged });
  };
  const insertRichBeforeBlock = (blockId: string, initialText = "") => {
    if (latest.current.readOnly) return;
    flushAllSegments();
    updateSelectedRange(null);
    const segments = [...current.current.segments];
    const index = segments.findIndex((seg, idx) => segmentKey(seg, idx) === blockId);
    if (index < 0) return;
    if (index > 0 && readSegment(segments[index - 1]).kind === "richText" && !initialText) {
      const prevId = segmentKey(segments[index - 1], index - 1);
      const prevEditor = registry.current.get(prevId);
      if (prevEditor && !prevEditor.isDestroyed) {
        activeId.current = prevId;
        prevEditor.commands.focus("end");
        return;
      }
    }
    const segment = makeRichText(initialText);
    const segId = readSegment(segment).id;
    segments.splice(index, 0, segment);
    const merged = mergeAdjacentRichText(segments);
    const mergedIdx = merged.findIndex((seg, idx) => segmentKey(seg, idx) === segId);
    if (mergedIdx >= 0) {
      scheduleFocusRich(segId, 0, "end");
    } else if (index > 0 && readSegment(segments[index - 1]).kind === "richText") {
      const prevSegId = segmentKey(segments[index - 1], index - 1);
      const prevTarget = merged.find(seg => readSegment(seg).id === prevSegId);
      const paraCount = prevTarget ? array(readSegment(prevTarget).data.paragraphs).length : 1;
      scheduleFocusRich(prevSegId, Math.max(0, paraCount - 1), "end");
    }
    apply({ ...current.current, segments: merged });
  };
  const focusAfterBlock = (blockId: string) => {
    const segments = current.current.segments;
    const index = segments.findIndex((seg, idx) => segmentKey(seg, idx) === blockId);
    if (index < 0) return;
    if (index + 1 < segments.length) {
      const nextSeg = segments[index + 1];
      const nextId = segmentKey(nextSeg, index + 1);
      if (readSegment(nextSeg).kind === "richText") {
        const nextEditor = registry.current.get(nextId);
        if (nextEditor && !nextEditor.isDestroyed) {
          activeId.current = nextId;
          nextEditor.commands.focus("start");
          return;
        }
      } else {
        focusBlockElement(nextId);
        return;
      }
    }
    append();
  };
  const handleRichEdgeNavigation = (richId: string, direction: "up" | "down"): boolean => {
    const segments = current.current.segments;
    const index = segments.findIndex((seg, idx) => segmentKey(seg, idx) === richId);
    if (index < 0) return false;
    const neighborIdx = direction === "up" ? index - 1 : index + 1;
    if (neighborIdx < 0 || neighborIdx >= segments.length) return false;
    const neighbor = segments[neighborIdx];
    const neighborId = segmentKey(neighbor, neighborIdx);
    if (readSegment(neighbor).kind === "richText") {
      const neighborEditor = registry.current.get(neighborId);
      if (neighborEditor && !neighborEditor.isDestroyed) {
        activeId.current = neighborId;
        neighborEditor.commands.focus(direction === "up" ? "end" : "start");
        return true;
      }
      return false;
    }
    return focusBlockElement(neighborId);
  };
  const handleRichExtendSelectEdge = (richId: string, direction: "up" | "down"): boolean => {
    const segments = current.current.segments;
    const index = segments.findIndex((seg, idx) => segmentKey(seg, idx) === richId);
    if (index < 0) return false;
    const neighborIdx = direction === "up" ? index - 1 : index + 1;
    if (neighborIdx < 0 || neighborIdx >= segments.length) return false;
    selectSegmentSpan(index, neighborIdx);
    return true;
  };
  const handleRichDeleteAtEdge = (richId: string, edge: "backspace-empty" | "backspace-start" | "delete-empty"): boolean => {
    if (latest.current.readOnly) return false;
    const segments = current.current.segments;
    const index = segments.findIndex((seg, idx) => segmentKey(seg, idx) === richId);
    if (index < 0) return false;
    if (edge === "backspace-empty" || edge === "delete-empty") {
      if (segments.length <= 1) return false;
      flushAllSegments();
      const next = [...segments.slice(0, index), ...segments.slice(index + 1)];
      const merged = mergeAdjacentRichText(next);
      apply({ ...current.current, segments: merged });
      requestAnimationFrame(() => {
        if (!mounted.current) return;
        const targetIdx = edge === "backspace-empty" ? Math.max(0, index - 1) : Math.min(merged.length - 1, index);
        const targetSeg = merged[targetIdx];
        if (!targetSeg) return;
        const targetId = segmentKey(targetSeg, targetIdx);
        if (readSegment(targetSeg).kind === "richText") {
          const ed = registry.current.get(targetId);
          if (ed && !ed.isDestroyed) {
            activeId.current = targetId;
            ed.commands.focus(edge === "backspace-empty" ? "end" : "start");
          }
        } else {
          focusBlockElement(targetId);
        }
      });
      return true;
    }
    if (edge === "backspace-start" && index > 0 && readSegment(segments[index - 1]).kind !== "richText") {
      return focusBlockElement(segmentKey(segments[index - 1], index - 1));
    }
    return false;
  };
  const focusedBlockIndex = (): number => {
    const active = window.document.activeElement as HTMLElement | null;
    if (!active || !host.current?.contains(active)) return -1;
    if (!active.classList.contains("ax-editor-block-segment")) return -1;
    const blockId = active.dataset.segmentId;
    if (!blockId) return -1;
    return current.current.segments.findIndex((seg, idx) => segmentKey(seg, idx) === blockId);
  };
  const handleHostKeyDownCapture = (event: ReactKeyboardEvent<HTMLDivElement>) => {
    const target = event.target as HTMLElement | null;
    if (target?.closest(".ax-note-blocks, .ax-rich-table-cell")) {
      if (!isImeEvent(event) && !isAnySegmentComposing()
        && !(target instanceof HTMLInputElement || target instanceof HTMLTextAreaElement)) {
        const modPressed = isModKey(event);
        const lowerKey = event.key.toLowerCase();
        if (modPressed && !event.altKey && !event.shiftKey && lowerKey === "a" && target.closest(".ax-note-blocks")) {
          const domSel = window.getSelection();
          const blockEl = target.closest<HTMLElement>("[data-block-input], .ProseMirror");
          const blockText = blockEl?.textContent ?? "";
          const selText = domSel?.toString() ?? "";
          if (!blockEl || !blockText || (selText.length >= blockText.length && blockText.length > 0)) {
            if (selectAllSegments()) {
              event.preventDefault();
              event.stopPropagation();
              return;
            }
          }
        }
        if (modPressed && !event.altKey && (lowerKey === "z" || (!isMac() && !event.shiftKey && lowerKey === "y"))) {
          const isRedo = lowerKey === "y" || event.shiftKey;
          event.preventDefault();
          event.stopPropagation();
          execute(isRedo ? "redo" : "undo");
        }
      }
      return;
    }
    if (target?.closest(".ax-editor-live-embed")) return;
    if (isImeEvent(event) || isAnySegmentComposing()) return;
    if (target instanceof HTMLInputElement || target instanceof HTMLTextAreaElement) return;
    const modPressed = isMac() ? event.metaKey && !event.ctrlKey : event.ctrlKey && !event.metaKey;
    const lowerKey = event.key.toLowerCase();
    if (modPressed && !event.altKey && (lowerKey === "z" || (!isMac() && !event.shiftKey && lowerKey === "y"))) {
      if (focusedBlockIndex() >= 0 || Boolean(target?.closest(".ax-editor-block-segment")) || selectedRangeRef.current || target === host.current) {
        const isRedo = lowerKey === "y" || event.shiftKey;
        event.preventDefault();
        event.stopPropagation();
        execute(isRedo ? "redo" : "undo");
        return;
      }
    }
    if (modPressed && event.shiftKey && !event.altKey && event.key.toLowerCase() === "k" && execute("visualLink", "all")) {
      event.preventDefault(); event.stopPropagation(); return;
    }
    if (modPressed && !event.altKey && !event.shiftKey && event.key.toLowerCase() === "a") {
      if (selectAllSegments()) {
        event.preventDefault();
        event.stopPropagation();
      }
      return;
    }
    const range = selectedRangeRef.current;
    if (!range) return;
    if (event.key === "Escape") {
      event.preventDefault();
      updateSelectedRange(null);
      return;
    }
    if (event.shiftKey && (event.key === "ArrowDown" || event.key === "ArrowUp")) {
      event.preventDefault();
      event.stopPropagation();
      const maxIdx = Math.max(0, current.current.segments.length - 1);
      if (event.key === "ArrowDown") updateSelectedRange({ start: range.start, end: Math.min(maxIdx, range.end + 1) });
      else updateSelectedRange({ start: Math.max(0, range.start - 1), end: range.end });
      return;
    }
    if (event.key === "ArrowUp" || event.key === "ArrowDown" || event.key === "ArrowLeft" || event.key === "ArrowRight") {
      updateSelectedRange(null);
      return;
    }
    if ((event.key === "Backspace" || event.key === "Delete") && !props.readOnly) {
      event.preventDefault();
      event.stopPropagation();
      deleteSegmentSpan(range.start, range.end);
      return;
    }
    if (!event.metaKey && !event.ctrlKey && !event.altKey && event.key.length === 1 && !props.readOnly) {
      event.preventDefault();
      event.stopPropagation();
      deleteSegmentSpan(range.start, range.end, event.key);
    }
  };
  const writeSegmentsToClipboard = (segments: readonly unknown[], clipboardData: DataTransfer): boolean => {
    if (!segments.length) return false;
    const attachments = collectDomImageAttachments(host.current, segments, attachmentCacheRef.current);
    const { json, html, plain } = serializeNoteSegmentsForClipboard(segments, attachments);
    clipboardData.setData(NOTE_SEGMENTS_CLIPBOARD_TYPE, json);
    clipboardData.setData("text/html", html);
    clipboardData.setData("text/plain", plain);
    return true;
  };
  const copySegmentsProgrammatically = (start: number, end: number, cut: boolean) => {
    const segs = current.current.segments.slice(start, end + 1);
    if (!segs.length) return;
    const attachments = collectDomImageAttachments(host.current, segs, attachmentCacheRef.current);
    const { json, html, plain } = serializeNoteSegmentsForClipboard(segs, attachments);
    let wrote = false;
    const listener = (ev: ClipboardEvent) => {
      if (!ev.clipboardData) return;
      ev.clipboardData.setData(NOTE_SEGMENTS_CLIPBOARD_TYPE, json);
      ev.clipboardData.setData("text/html", html);
      ev.clipboardData.setData("text/plain", plain);
      ev.preventDefault();
      wrote = true;
    };
    window.document.addEventListener("copy", listener, { once: true });
    try {
      if (typeof window.document.execCommand === "function") window.document.execCommand("copy");
    } finally {
      window.document.removeEventListener("copy", listener);
    }
    const hasNonTextMedia = segs.some(seg => {
      const k = readSegment(seg).kind;
      return k === "attachment" || k === "audio" || k === "sketch" || k === "table" || k === "noteBlocks";
    });
    if (wrote) {
      if (cut && !props.readOnly) deleteSegmentSpan(start, end);
      return;
    }
    if (typeof ClipboardItem !== "undefined" && navigator.clipboard?.write) {
      const item = new ClipboardItem({
        "text/html": new Blob([html], { type: "text/html" }),
        "text/plain": new Blob([plain], { type: "text/plain" }),
      });
      void navigator.clipboard.write([item]).then(() => {
        if (cut && !props.readOnly && mounted.current) deleteSegmentSpan(start, end);
      }, () => {
        if (cut && hasNonTextMedia) {
          if (mounted.current) report(t("剪贴板无法写入图片或富内容块，已保留原内容以防丢失。", "Clipboard could not write rich blocks/images. Original content was preserved to prevent data loss."));
          return;
        }
        if (navigator.clipboard?.writeText) {
          void navigator.clipboard.writeText(plain).then(() => {
            if (cut && !props.readOnly && mounted.current) deleteSegmentSpan(start, end);
          }, () => {
            if (cut && mounted.current) report(t("剪贴板写入失败，已取消剪切以防止内容丢失。", "Clipboard write failed. Cut was cancelled to protect your content."));
          });
        } else if (cut && mounted.current) {
          report(t("剪贴板写入失败，已取消剪切以防止内容丢失。", "Clipboard write failed. Cut was cancelled to protect your content."));
        }
      });
      return;
    }
    if (navigator.clipboard?.writeText) {
      void navigator.clipboard.writeText(plain).then(() => {
        if (cut && !props.readOnly && mounted.current) {
          if (hasNonTextMedia) {
            report(t("当前环境仅支持纯文本剪贴板，已复制文本并保留原图片/富内容块以防丢失。", "Clipboard only accepted plain text. Text was copied and original images/blocks were kept to prevent data loss."));
          } else {
            deleteSegmentSpan(start, end);
          }
        }
      }, () => {
        if (cut && mounted.current) report(t("剪贴板写入失败，已取消剪切以防止内容丢失。", "Clipboard write failed. Cut was cancelled to protect your content."));
      });
    } else if (cut) {
      report(t("剪贴板不可用，已取消剪切以防止内容丢失。", "Clipboard is unavailable. Cut was cancelled to protect your content."));
    }
  };
  const handleHostCopy = (event: ReactClipboardEvent<HTMLDivElement>) => {
    if ((event.target as HTMLElement).closest(".ax-editor-live-embed, .ax-note-blocks, .ax-rich-table-cell")) return;
    if (!event.clipboardData) return;
    const range = selectedRangeRef.current;
    if (range) {
      writeSegmentsToClipboard(current.current.segments.slice(range.start, range.end + 1), event.clipboardData);
      event.preventDefault();
      event.stopPropagation();
      return;
    }
    const blockIdx = focusedBlockIndex();
    if (blockIdx >= 0) {
      writeSegmentsToClipboard([current.current.segments[blockIdx]], event.clipboardData);
      event.preventDefault();
      event.stopPropagation();
    }
  };
  const handleHostCut = (event: ReactClipboardEvent<HTMLDivElement>) => {
    if ((event.target as HTMLElement).closest(".ax-editor-live-embed, .ax-note-blocks, .ax-rich-table-cell")) return;
    if (!event.clipboardData || props.readOnly) return;
    const range = selectedRangeRef.current;
    if (range) {
      const ok = writeSegmentsToClipboard(current.current.segments.slice(range.start, range.end + 1), event.clipboardData);
      event.preventDefault();
      event.stopPropagation();
      if (ok) deleteSegmentSpan(range.start, range.end);
      return;
    }
    const blockIdx = focusedBlockIndex();
    if (blockIdx >= 0) {
      const ok = writeSegmentsToClipboard([current.current.segments[blockIdx]], event.clipboardData);
      event.preventDefault();
      event.stopPropagation();
      if (ok) deleteSegmentSpan(blockIdx, blockIdx);
    }
  };
  const handleHostPaste = (event: ReactClipboardEvent<HTMLDivElement>) => {
    if ((event.target as HTMLElement).closest(".ax-editor-live-embed, .ax-note-blocks, .ax-rich-table-cell")) return;
    if (props.readOnly || !event.clipboardData) return;
    const target = event.target as HTMLElement | null;
    if (target instanceof HTMLInputElement || target instanceof HTMLTextAreaElement) return;
    const inRich = Boolean(target?.closest(".ProseMirror"));
    const range = selectedRangeRef.current;
    if (!range && inRich) return;
    const bundle = extractCopiedBundle(event.clipboardData);
    if (bundle) {
      event.preventDefault();
      event.stopPropagation();
      void pasteCopiedBundle(bundle, null, Boolean(range));
      return;
    }
    if (event.clipboardData.files.length) {
      event.preventDefault();
      event.stopPropagation();
      if (range) deleteSegmentSpan(range.start, range.end);
      void importFiles(Array.from(event.clipboardData.files));
      return;
    }
    if (range) {
      const plain = event.clipboardData.getData("text/plain").replace(/\r\n?/g, "\n").replace(/\uFFFC/g, "");
      if (plain) {
        event.preventDefault();
        event.stopPropagation();
        const parsed = parseMarkdownDocument(plain, latest.current.availableNotes ?? EMPTY_NOTES);
        if (parsed.length > 0) {
          flushAllSegments();
          const segs = current.current.segments;
          const replaced = mergeAdjacentRichText([...segs.slice(0, range.start), ...parsed, ...segs.slice(range.end + 1)]);
          updateSelectedRange(null);
          apply({ ...current.current, segments: replaced });
        } else {
          deleteSegmentSpan(range.start, range.end, plain);
        }
      }
    }
  };
  const handleSegmentsPointerDown = (event: ReactPointerEvent<HTMLDivElement>) => {
    if (event.button !== 0 || !event.isPrimary) return;
    const target = event.target as HTMLElement | null;
    if (!target || target.closest(".ax-editor-live-embed, .ax-note-blocks, .ax-rich-table-cell, .ax-visual-link, button, input, textarea, .ax-image-edge, .ax-editor-segment-actions")) return;
    // Allow dragging an <img> directly out of the app (to QQ / Chrome / Finder) without triggering text+image range select.
    if (target.tagName === "IMG") return;
    const segEl = target.closest<HTMLElement>("[data-segment-index]");
    if (!segEl) return;
    const idx = Number(segEl.dataset.segmentIndex);
    if (!Number.isInteger(idx)) return;
    if (event.shiftKey && lastClickedSegIdxRef.current !== null && lastClickedSegIdxRef.current !== idx) {
      event.preventDefault();
      selectSegmentSpan(lastClickedSegIdxRef.current, idx);
      return;
    }
    lastClickedSegIdxRef.current = idx;
    dragSelectAnchorRef.current = idx;
  };
  const handleBlockKeyDown = (event: ReactKeyboardEvent<HTMLDivElement>, blockId: string, index: number) => {
    if (props.readOnly || event.target !== event.currentTarget || event.nativeEvent.isComposing || event.keyCode === 229) return;
    if (event.shiftKey && (event.key === "ArrowUp" || event.key === "ArrowDown")) {
      event.preventDefault();
      event.stopPropagation();
      const targetIdx = event.key === "ArrowUp" ? Math.max(0, index - 1) : Math.min(current.current.segments.length - 1, index + 1);
      selectSegmentSpan(index, targetIdx);
      return;
    }
    if (event.key === "Enter") {
      event.preventDefault();
      event.stopPropagation();
      if (event.shiftKey) insertRichBeforeBlock(blockId);
      else focusAfterBlock(blockId);
    } else if (event.key === "ArrowUp") {
      event.preventDefault();
      event.stopPropagation();
      if (index === 0 || readSegment(current.current.segments[index - 1]).kind !== "richText") {
        insertRichBeforeBlock(blockId);
      } else {
        const prevId = segmentKey(current.current.segments[index - 1], index - 1);
        const prevEditor = registry.current.get(prevId);
        if (prevEditor && !prevEditor.isDestroyed) {
          activeId.current = prevId;
          prevEditor.commands.focus("end");
        }
      }
    } else if (event.key === "ArrowDown") {
      event.preventDefault();
      event.stopPropagation();
      focusAfterBlock(blockId);
    } else if (event.key === "Backspace" || event.key === "Delete") {
      event.preventDefault();
      event.stopPropagation();
      remove(blockId);
    } else if (!event.metaKey && !event.ctrlKey && !event.altKey && event.key.length === 1) {
      event.preventDefault();
      event.stopPropagation();
      insertRichBeforeBlock(blockId, event.key);
    }
  };
  const hasLeadingBlock = document.valid && document.segments.length > 0 && readSegment(document.segments[0]).kind !== "richText";
  const mod = modifierLabel();
  const padActions: PadElementActions = {
    pairedPad: props.pairedPad, elementBindings: props.elementBindings, onOpenPadCell: props.onOpenPadCell,
    onUnbindElement: props.readOnly ? undefined : props.onUnbindElement,
    onBindElement: props.readOnly ? undefined : props.onBindElement,
  };
  const bindLabel = t("绑定画板节点", "Bind to Pad Node");
  const menuImageLabel = blockMenu?.imageLabel;
  const blockMenuItems: SidebarMenuItem[] = blockMenu ? [
    ...(menuImageLabel && padActions.onBindElement ? [{
      label: bindLabel, icon: <Workflow size={14} />,
      onSelect: () => padActions.onBindElement?.({ elementKind: "image", elementId: blockMenu.blockId,
        elementLabel: menuImageLabel }, new DOMRect(blockMenu.x, blockMenu.y, 1, 1)),
    }] : []),
    { label: t("剪切", "Cut"), icon: <Scissors size={14} />, shortcut: `${mod}X`, disabled: props.readOnly === true, onSelect: () => copySegmentsProgrammatically(blockMenu.index, blockMenu.index, true) },
    { label: t("拷贝", "Copy"), icon: <Copy size={14} />, shortcut: `${mod}C`, onSelect: () => copySegmentsProgrammatically(blockMenu.index, blockMenu.index, false) },
    { label: t("复制一份", "Duplicate"), icon: <Copy size={14} />, disabled: props.readOnly === true, onSelect: () => duplicate(blockMenu.blockId) },
    { type: "separator" },
    { label: t("删除", "Delete"), icon: <Trash2 size={14} />, shortcut: "⌫", destructive: true, disabled: props.readOnly === true, onSelect: () => remove(blockMenu.blockId) },
  ] : [];
  return <LinkProvider segments={document.segments} revision={props.revision} onOpenNote={props.onOpenNote} onOpenEntity={props.onOpenEntity}>
    {picker && !props.readOnly && <LinkPicker noteId={props.noteId} initial={picker.kind} onClose={closePicker} onCatalogChange={props.onCatalogChange}
      onPick={raw => {
        if (!mounted.current || latest.current.readOnly) return;
        const { target } = picker;
        if (target.restore()) {
          target.editor.chain().focus().insertContent({ type: "aexusVisualLink", attrs: { raw } }).run();
          flushAllSegments();
        }
        else report(t("请重新选择插入位置。", "Choose the insertion point again."));
        closePicker();
      }} />}
    <div ref={host} tabIndex={-1} className={"ax-note-editor " + (allSelected ? "is-all-selected " : "") + (hasRangeSelection ? "has-range-selection " : "") + (props.className ?? "")} style={style} data-note-id={props.noteId} data-readonly={props.readOnly === true} data-workspace-focus="editor"
    onKeyDownCapture={handleHostKeyDownCapture}
    onCopy={handleHostCopy}
    onCut={handleHostCut}
    onPaste={handleHostPaste}
    onMouseDown={event => {
      if (event.button === 0 && !event.shiftKey && selectedRangeRef.current && !(event.target as HTMLElement | null)?.closest(".ax-editor-all-selected-bar")) {
        updateSelectedRange(null);
      }
    }}
    onFocusCapture={event => { editorFocusOrder.set(event.currentTarget, ++nextEditorFocusOrder); }}
    onCompositionStart={() => { composing.current = true; useWorkspaceStore.getState().setComposing(true); }}
    onCompositionEnd={() => { composing.current = false; useWorkspaceStore.getState().setComposing(false); requestAnimationFrame(() => handleCompositionSettled(false)); }}>
    <input ref={fileInput} type="file" multiple hidden onChange={event => { const files = Array.from(event.target.files ?? []); event.target.value = ""; void importFiles(files); }} />
    <FindBar editors={editors} segments={document.segments} focusRequest={findFocusRequest} readOnly={props.readOnly === true} onReplace={replaceMatches}
      onClose={() => { setFindFocusRequest(0); activeEditor()?.commands.focus(); }} />
    {hasRangeSelection && (
      <div className="ax-editor-all-selected-bar" role="status">
        <span>{allSelected
          ? t(`已全选全部内容（含图片与附件）· ${mod}C 拷贝 · ${mod}X 剪切`, `All content selected (including images) · ${mod}C Copy · ${mod}X Cut`)
          : t(`已选中 ${selectedRange.end - selectedRange.start + 1} 个连续内容块（含文字与图片）· ${mod}C 拷贝 · ${mod}X 剪切`, `Selected ${selectedRange.end - selectedRange.start + 1} segments (text & images) · ${mod}C Copy · ${mod}X Cut`)}</span>
        <div className="ax-editor-all-selected-actions">
          <button type="button" onClick={() => copySegmentsProgrammatically(selectedRange.start, selectedRange.end, false)}>{t("拷贝", "Copy")}</button>
          {!props.readOnly && <button type="button" onClick={() => copySegmentsProgrammatically(selectedRange.start, selectedRange.end, true)}>{t("剪切", "Cut")}</button>}
          <button type="button" onClick={() => updateSelectedRange(null)}>{t("取消", "Done")}</button>
        </div>
      </div>
    )}
    {!document.valid ? <div className="ax-editor-invalid" role="alert">{document.error}</div> : <div className="ax-editor-segments" onPointerDown={handleSegmentsPointerDown}>
      {hasLeadingBlock && !props.readOnly && (
        <div
          className="ax-editor-leading-space"
          role="button"
          tabIndex={-1}
          aria-label={t("在图片上方输入文字", "Click to type above")}
          onMouseDown={event => { event.preventDefault(); prependParagraph(); }}
        >
          <span>{t("点击此处在上方输入文字…", "Click here to type above…")}</span>
        </div>
      )}
      {document.segments.map((value, index) => {
        const segment = readSegment(value), id = segmentKey(value, index);
        const isInRange = selectedRange !== null && index >= selectedRange.start && index <= selectedRange.end;
        const prevIsBlock = index > 0 && readSegment(document.segments[index - 1]).kind !== "richText";
        if (segment.kind === "richText") return <div key={id} data-segment-index={index} className={"ax-editor-segment-slot" + (isInRange ? " is-range-selected" : "")}>
          <RichTextSegment {...padActions} onOpenEntity={props.onOpenEntity} firstSegment={index === 0} noteId={props.noteId} segmentId={id} paragraphs={segment.data.paragraphs} syncVersion={syncVersion}
            isCurrentParagraphs={isCurrentParagraphs}
            onHistoryBoundary={() => { history.current.group = ""; }}
            readOnly={props.readOnly === true} markdown={props.enableMarkdownShortcuts !== false} mathNotes={props.enableMathNotes !== false} sortChecked={props.sortCheckedItemsToBottom === true}
            linesBefore={linesBefore.get(id) ?? []} notes={props.availableNotes ?? EMPTY_NOTES} tags={props.availableTags ?? EMPTY_TAGS} categories={props.taskCategories ?? EMPTY_CATEGORIES}
            onChange={(paragraphs, options) => patch(id, { paragraphs }, options?.historyGroup ?? (options?.breakHistory ? "" : "text:" + id), options?.beforeSelection ? { segmentId: id, ...options.beforeSelection } : undefined)} onReady={ready} onFlushRegister={registerFlusher} onCompositionSettled={handleCompositionSettled} onFocus={id => { activeId.current = id; lastClickedSegIdxRef.current = index; if (selectedRangeRef.current && performance.now() >= justDragSelectedUntilRef.current) updateSelectedRange(null); }}
            onCommand={execute} onTask={target => { setPanel(null); setTask(target); }} onOpenNote={(id, subId) => latest.current.onOpenNote?.(id, subId)}
            onSelectTag={tag => latest.current.onSelectTag?.(tag)} onFiles={files => void importFiles(files)} onPasteSegments={(segments, editor) => { insert(segments, editor, true, true); }}
            onPasteBundle={(bundle, editor) => { void pasteCopiedBundle(bundle, editor, false); }}
            onNavigateEdge={direction => handleRichEdgeNavigation(id, direction)}
            onExtendSelectEdge={direction => handleRichExtendSelectEdge(id, direction)}
            onDeleteAtEdge={edge => handleRichDeleteAtEdge(id, edge)}
            onSelectAllNote={selectAllSegments}
            suppressSelectionBar={hasRangeSelection || panel !== null || task !== null || picker !== null || blockMenu !== null}
            onCreateNote={props.onCreateNote} onCreateTaskCategory={props.onCreateTaskCategory} onError={report} />
        </div>;
        const attachment = segment.kind === "attachment" ? attachmentMetadata(segment.data) : undefined;
        const imageLabel = attachment?.isImage ? attachment.name || t("图片", "Image")
          : attachment && !attachment.mimeType ? resolvedImages.get(attachment.attachmentId) : undefined;
        const openBlockMenu = (event: ReactMouseEvent) => {
          event.preventDefault();
          event.stopPropagation();
          focusBlockElement(id);
          setBlockMenu({ x: event.clientX, y: event.clientY, blockId: id, index, imageLabel });
        };
        return <Fragment key={id}>
          {prevIsBlock && !props.readOnly && (
            <div
              className="ax-editor-between-space"
              role="button"
              tabIndex={-1}
              aria-label={t("在两张图片之间插入文字", "Click to insert text between blocks")}
              onMouseDown={event => { event.preventDefault(); insertRichBeforeBlock(id); }}
            >
              <span>{t("点击此处插入文字…", "Click here to insert text…")}</span>
            </div>
          )}
          <div className={"ax-editor-block-segment" + (isInRange ? " is-range-selected" : "")} data-segment-id={id} data-segment-index={index} tabIndex={props.readOnly ? undefined : 0}
            data-attachment-id={attachment?.attachmentId}
            onKeyDown={event => handleBlockKeyDown(event, id, index)}
            onContextMenu={event => {
              if ((event.target as HTMLElement).closest(".ax-editor-live-embed, .ax-note-blocks") || segment.kind === "table" || segment.kind === "bookmark" || segment.kind === "latex") return;
              openBlockMenu(event);
            }}>
            {!props.readOnly && segment.kind !== "latex" && <div className="ax-editor-segment-actions">
              {imageLabel && padActions.onBindElement &&
                <button type="button" className="ax-bind-image" title={bindLabel} aria-label={bindLabel}
                  onClick={event => padActions.onBindElement?.({ elementKind: "image", elementId: id, elementLabel: imageLabel },
                    event.currentTarget.getBoundingClientRect())}><Workflow size={13} /></button>}
              <button type="button" title={t("上移", "Move Up")} aria-label={t("上移内容块", "Move Block Up")} disabled={index === 0} onClick={() => reorder(id, -1)}><ArrowUp size={12} /></button>
              <button type="button" title={t("下移", "Move Down")} aria-label={t("下移内容块", "Move Block Down")} disabled={index === document.segments.length - 1} onClick={() => reorder(id, 1)}><ArrowDown size={12} /></button>
              <button type="button" title={t("剪切", "Cut")} aria-label={t("剪切内容块", "Cut Block")} onClick={() => copySegmentsProgrammatically(index, index, true)}><Scissors size={12} /></button>
              <button type="button" title={t("复制", "Duplicate")} aria-label={t("复制内容块", "Duplicate Block")} onClick={() => duplicate(id)}><Copy size={12} /></button>
              <button type="button" title={t("删除", "Delete")} aria-label={t("删除内容块", "Delete Block")} onClick={() => remove(id)}><Trash2 size={12} /></button>
            </div>}
            <BlockSegment {...padActions} noteId={props.noteId} segments={document.segments} notes={props.availableNotes ?? EMPTY_NOTES} onOpenEntity={props.onOpenEntity} onCatalogChange={props.onCatalogChange} beforeFlush={blockFlushers.current} onCompositionSettled={handleCompositionSettled} autoFocusBlock={id === autoFocusSegmentId} onAutoFocusConsumed={() => setAutoFocusSegmentId(prev => prev === id ? null : prev)} segment={value} autoTranscription={audioRequests.requests.get(segment.id)} onAutoTranscribe={audioRequests.enqueue} onAutoConsumed={audioRequests.consume}
              readOnly={props.readOnly === true} onChange={(changes, streaming, groupSuffix) => patch(id, changes, streaming ? "block-text:" + id + (groupSuffix ? ":" + groupSuffix : "") : "")} onReplace={replacement => {
              if (replacement === null) { remove(id); return; }
              flushAllSegments();
              apply({ ...current.current, segments: current.current.segments.map((entry, idx) => segmentKey(entry, idx) === id ? replacement : entry) });
            }} onError={report} onCreateAttachment={props.onCreateAttachment} resolveAttachment={props.resolveAttachment} renderEmbed={props.renderEmbed} onOpenEmbed={props.onOpenEmbed} onOpenNote={props.onOpenNote}
              onSelectBlock={(event: ReactMouseEvent) => {
                if (performance.now() < justDragSelectedUntilRef.current) return;
                if (event.shiftKey && lastClickedSegIdxRef.current !== null && lastClickedSegIdxRef.current !== index) {
                  event.preventDefault();
                  selectSegmentSpan(lastClickedSegIdxRef.current, index);
                  return;
                }
                lastClickedSegIdxRef.current = index;
                updateSelectedRange(null);
                focusBlockElement(id);
              }}
              onImageResolved={onImageResolved} onBlockContextMenu={openBlockMenu} />
          </div>
        </Fragment>;
      })}
      {audioDraft && !props.readOnly && <div className="ax-editor-block-segment ax-editor-recording-draft">
        <div className="ax-editor-media-heading"><strong>{t("新录音", "New Recording")}</strong><button type="button" onClick={cancelAudio}>{t("取消录音", "Cancel Recording")}</button></div>
        <BlockSegment noteId={props.noteId} segment={audioDraft.segment} onAutoTranscribe={audioRequests.enqueue} onAutoConsumed={audioRequests.consume}
          readOnly={false} onChange={changes => void changeAudioDraft(changes).catch(failure => report(String(failure)))}
          onReplace={segment => void changeAudioDraft(readSegment(segment).data).catch(failure => report(String(failure)))} onError={report} onCreateAttachment={props.onCreateAttachment} resolveAttachment={props.resolveAttachment} />
      </div>}
      {!props.readOnly && <div className="ax-editor-trailing-space" aria-hidden="true" onMouseDown={event => { event.preventDefault(); append(); }} />}
    </div>}
    {importing && <div className="ax-editor-import-status" role="status">{t("正在保存附件…", "Saving attachments…")}</div>}
    {panel?.kind === "format" && !panel.editor.isDestroyed && <FormatPanel editor={panel.editor} anchor={panel.anchor} trigger={panel.trigger}
      onClose={() => setPanel(null)} onCommand={(name, value) => execute(name, value, panel.editor)} onHistoryBoundary={() => { history.current.group = ""; }} />}
    {panel?.kind === "link" && !panel.editor.isDestroyed && <LinkPanel editor={panel.editor} anchor={panel.anchor} notes={props.availableNotes ?? EMPTY_NOTES} noteId={props.noteId} onClose={() => setPanel(null)} onCreateNote={props.onCreateNote} onError={report} />}
    {task && !task.editor.isDestroyed && <TaskPanel key={task.paragraphId} target={task} categories={props.taskCategories ?? EMPTY_CATEGORIES} onCreateCategory={props.onCreateTaskCategory} onClose={() => setTask(null)} />}
    {blockMenu && <SidebarMenu anchor={{ left: blockMenu.x, top: blockMenu.y, bottom: blockMenu.y }} items={blockMenuItems} onClose={() => setBlockMenu(null)} width={196} />}
    {pendingDeleteDb && <Dialog title={t("删除内嵌数据库块？", "Delete embedded database block?")} onClose={() => setPendingDeleteDb(null)}
      footer={<>
        <button type="button" data-autofocus onClick={() => setPendingDeleteDb(null)}>{t("取消", "Cancel")}</button>
        <button type="button" className="is-danger" onClick={() => { const id = pendingDeleteDb.id; setPendingDeleteDb(null); remove(id, true); }}>{t("删除", "Delete")}</button>
      </>}>
      <p>{pendingDeleteDb.title
        ? t(`确定从当前笔记中移除内嵌数据库「${pendingDeleteDb.title}」？`, `Remove embedded database "${pendingDeleteDb.title}" from this note?`)
        : t("确定从当前笔记中移除此内嵌数据库块？", "Remove this embedded database block from the note?")}</p>
    </Dialog>}
    </div>
  </LinkProvider>;
}
export function NoteEditor(props: LinkedEditorProps) { return <NoteEditorSession key={props.noteId} {...props} />; }
export default NoteEditor;
