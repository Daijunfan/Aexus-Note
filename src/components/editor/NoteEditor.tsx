import { startTransition, useCallback, useEffect, useMemo, useRef, useState } from "react";
import type { CSSProperties } from "react";
import { resolveTypography } from "../../styles/theme";
import type { Editor } from "@tiptap/core";
import { TextSelection } from "@tiptap/pm/state";
import { ArrowDown, ArrowUp, Copy, Trash2 } from "lucide-react";
import { registerWorkspaceCommand, registerWorkspaceFlush, useWorkspaceStore, withWorkspaceWriteBarrier } from "../../store";
import { notifyNoteEditorSettled, registerNoteEditorProbe } from "../../store/workspace";
import { BlockSegment } from "./BlockSegments";
import { headingFoldLevel, runEditorCommand, selectedParagraphs } from "./commands";
import { insertSegmentsAtSelection, mergeAdjacentRichText, rememberInsertion, segmentKey } from "./documentEditing";
import { FindBar } from "./FindBar";
import { FormatPanel, LinkPanel, TaskPanel } from "./EditorPanels";
import { RichTextSegment } from "./RichTextSegment";
import type { SegmentFlushHandle } from "./RichTextSegment";
import { array, changeSegment, jsonKey, makeRichText, makeSegment, newId, paragraphText, readDocument, readSegment, text } from "./model";
import { useLanguage } from "../common/useLanguage";
import { editorText } from "./localization";
import { useAudioRequests } from "./useAudioRequests";
import { useEditorRegistry } from "./useEditorRegistry";
import type { DecodedDocument } from "./model";
import type { TaskTarget } from "./extensions";
import type { EditorCommandDetail, EditorCommandName, EditorScrollDetail, FormatAnchor, NoteEditorProps } from "./types";
import "./editor.css";

interface Panel { kind: "format" | "link"; editor: Editor; anchor: DOMRect; trigger?: FormatAnchor }
interface AudioDraft { segment: unknown; target: ReturnType<typeof rememberInsertion>; }
interface SavedSelection { segmentId: string; from: number; to: number }
interface HistoryEntry { doc: DecodedDocument; selection?: SavedSelection }
interface History { undo: HistoryEntry[]; redo: HistoryEntry[]; group: string; time: number }
const nativeCommands: Readonly<Record<string, EditorCommandName>> = {
  "edit.undo": "undo", "edit.redo": "redo", "edit.find": "find", "format.insertLink": "link", "file.attach": "attachment",
  "view.back": "outdent", "view.forward": "indent", "format.indent": "indent", "format.outdent": "outdent",
  "format.title": "title", "format.heading": "heading", "format.subheading": "subheading", "format.body": "body",
  "format.monostyled": "monostyled", "format.quote": "quote", "format.bold": "bold", "format.italic": "italic", "format.underline": "underline",
  "format.strikethrough": "strike", "format.inlineCode": "inlineCode", "format.checklist": "checklist", "format.bulletList": "bullet",
  "format.dashedList": "dashed", "format.numberedList": "numbered", "format.table": "table", "format.sketch": "sketch",
  "format.audio": "audio", "format.latex": "latex", "format.divider": "divider", "format.clearFormatting": "clearFormatting",
  "format.increaseFontSize": "fontIncrease", "format.decreaseFontSize": "fontDecrease", "format.resetFontSize": "fontReset",
  "format.checkAll": "checkAll", "format.uncheckAll": "uncheckAll", "format.deleteChecked": "deleteChecked",
  "format.collapseAll": "collapseAll", "format.expandAll": "expandAll", "format.moveLineUp": "moveLineUp", "format.moveLineDown": "moveLineDown",
};
const EMPTY_NOTES: NonNullable<NoteEditorProps["availableNotes"]> = [];
const EMPTY_TAGS: readonly string[] = [];
const EMPTY_CATEGORIES: NonNullable<NoteEditorProps["taskCategories"]> = [];
const editorFocusOrder = new WeakMap<HTMLElement, number>();
let nextEditorFocusOrder = 0;

function isVisibleEditorHost(element: HTMLElement): boolean {
  return !element.closest("[hidden], [inert]") && element.getClientRects().length > 0;
}
function commandOwner(noteId: string, ownerDocument: Document): HTMLElement | null {
  const candidates = Array.from(ownerDocument.querySelectorAll<HTMLElement>(".ax-note-editor[data-note-id]"))
    .filter(element => element.dataset.noteId === noteId && isVisibleEditorHost(element));
  const focused = ownerDocument.activeElement?.closest<HTMLElement>(".ax-note-editor");
  if (focused && candidates.includes(focused)) return focused;
  // Toolbar focus leaves the text selection in the last focused copy of a shared note.
  return candidates.reduce<HTMLElement | null>((owner, candidate) => !owner || (editorFocusOrder.get(candidate) ?? 0) > (editorFocusOrder.get(owner) ?? 0) ? candidate : owner, null);
}

function initialDocument(value: unknown): DecodedDocument {
  const document = readDocument(value);
  return document.valid && !document.segments.length ? { ...document, segments: [makeRichText()] } : document;
}
function NoteEditorSession(props: NoteEditorProps) {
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
  const isAnySegmentComposing = useCallback(() => (
    composing.current
    || Array.from(flushers.current.values()).some(handle => handle.isComposing())
    || Array.from(registry.current.values()).some(editor => !editor.isDestroyed && editor.view.composing)
  ), []);
  const flushAllSegments = useCallback((): boolean => {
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
  const [panel, setPanel] = useState<Panel | null>(null), [task, setTask] = useState<TaskTarget | null>(null);
  const [findFocusRequest, setFindFocusRequest] = useState(0), [importing, setImporting] = useState(false);
  const { registry, editors } = useEditorRegistry(findFocusRequest !== 0 || !!props.scrollTargetId);
  const [audioDraft, setAudioDraft] = useState<AudioDraft | null>(null);
  const audioDraftRef = useRef<AudioDraft | null>(null);
  const audioRequests = useAudioRequests(props.noteId, document.segments, audioDraft?.segment);
  const report = useCallback((message: string) => latest.current.onError?.(message), []);
  const visible = () => !!host.current && isVisibleEditorHost(host.current);
  const captureSelection = (): SavedSelection | undefined => {
    const id = activeId.current;
    if (!id) return undefined;
    const editor = registry.current.get(id);
    if (!editor || editor.isDestroyed) return undefined;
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
    if (!group.startsWith("text:")) {
      nextKey = jsonKey({ ...next.root, segments: next.segments });
      if (nextKey === currentDocKey()) return;
    }
    const previous = current.current;
    if (recordHistory) {
      const journal = history.current, now = Date.now();
      if (replacing.current) group = "replace";
      if (!group || journal.group !== group || (!replacing.current && now - journal.time > 700)) {
        journal.undo.push({ doc: previous, selection: beforeSelection ?? captureSelection() });
        if (journal.undo.length > 100) journal.undo.shift();
      }
      journal.redo = []; journal.group = group; journal.time = now;
    }
    current.current = next; currentKeyCache.current = nextKey;
    const payload = { ...next.root, segments: next.segments };
    publishedDocuments.current.add(payload);
    latest.current.onChange(payload);
    if (group.startsWith("text:")) startTransition(() => setDocument(() => current.current));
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
            uploaded.push(makeSegment("attachment", { attachmentId: attachment.id, displaySize: "large" }));
            if (!mounted.current) return;
          }
        } finally {
          try {
            await waitForComposition();
            if (uploaded.length && mounted.current) {
              const editor = target?.restore() ? target.editor : null;
              insert(uploaded, editor);
            }
          } finally {
            pendingImports.current -= 1; if (mounted.current) setImporting(pendingImports.current > 0);
          }
        }
      });
    } catch (failure) { report(failure instanceof Error ? failure.message : String(failure)); }
    finally { target?.dispose(); }
  };
  const insertExternal = async (kind: "database" | "drawioDiagram", value: unknown) => {
    const handler = latest.current.onRequestInsertBlock;
    if (!handler) { report(t("关联工作区不可用。", "The linked workspace is unavailable.")); return; }
    const target = rememberInsertion(activeEditor());
    try {
      await withWorkspaceWriteBarrier(async () => {
        const segment = await handler(kind, kind === "database" ? { preferredViewType: typeof value === "string" ? value : "table" } : undefined);
        await waitForComposition();
        if (segment !== null && segment !== undefined && mounted.current) insert([segment], target?.restore() ? target.editor : null);
      });
    } catch (failure) { report(failure instanceof Error ? failure.message : String(failure)); }
    finally { target?.dispose(); }
  };
  const execute = (name: EditorCommandName, value?: unknown, supplied?: Editor): boolean => {
    if (!visible() || !current.current.valid || composing.current) return false;
    const editor = supplied ?? activeEditor();
    if (name === "find") { setFindFocusRequest(value => value + 1); setPanel(null); return true; }
    if (latest.current.readOnly) return name === "focus" ? !!editor?.commands.focus() : false;
    if (name !== "focus") flushAllSegments();
    if (name === "undo" || name === "redo") {
      if (host.current?.querySelector('[data-audio-busy="true"]')) { report(t("请先停止并保存录音。", "Stop and save the recording first.")); return true; }
      const journal = history.current, source = name === "undo" ? journal.undo : journal.redo, target = name === "undo" ? journal.redo : journal.undo;
      const previous = source.pop();
      if (!previous) return true;
      target.push({ doc: current.current, selection: captureSelection() });
      journal.group = "";
      apply(previous.doc, "", false);
      setSyncVersion(version => version + 1);
      restoreSelection(previous.selection);
      return true;
    }
    if (name === "attachment") { fileInput.current?.click(); return true; }
    if (name === "table") { insert([makeSegment("table", { data: { rows: [["", "", ""], ["", "", ""]], hasHeaderRow: true } })], editor); return true; }
    if (name === "divider") { insert([makeSegment("divider")], editor); return true; }
    if (name === "latex") { insert([makeSegment("latex", { expression: typeof value === "string" ? value : "" })], editor); return true; }
    if (name === "sketch") { insert([makeSegment("sketch", { sketchData: { strokes: [], paperStyle: "blank", canvasHeight: 240 } })], editor); return true; }
    if (name === "audio") {
      if (!audioDraftRef.current) {
        const draft = { segment: makeSegment("audio", { attachmentId: "", duration: 0 }), target: rememberInsertion(editor) };
        audioDraftRef.current = draft; setAudioDraft(draft);
      }
      return true;
    }
    if (name === "database" || name === "drawioDiagram") { void insertExternal(name, value); return true; }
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
    const key = jsonKey(incoming);
    if (!forced && key === currentDocKey()) return;
    const next = initialDocument(incoming);
    currentKeyCache.current = key;
    current.current = next; setDocument(next);
    setSyncVersion(version => version + 1);
    history.current = { undo: [], redo: [], group: "", time: 0 };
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
    if (isAnySegmentComposing()) throw new Error(editorText("输入法正在组合文字，请完成输入后重试。", "Finish the current text composition before continuing."));
    if (pendingImports.current) throw new Error(editorText("附件正在保存，请完成后重试。", "Wait for the attachment to finish saving."));
    if (audioDraftRef.current) throw new Error(editorText("请先完成或取消新录音，再切换或关闭笔记。", "Finish or cancel the new recording before switching or closing the note."));
    flushAllSegments();
  }, { priority: -10 }), [flushAllSegments, isAnySegmentComposing]);
  const ready = useCallback((id: string, editor: Editor) => {
    const unregister = registry.register(id, editor);
    if (pendingSelection.current?.segmentId === id) {
      restoreSelection(pendingSelection.current);
    } else if (focusAfterMount.current?.segmentId === id) {
      const target = focusAfterMount.current;
      focusAfterMount.current = null; activeId.current = id;
      requestAnimationFrame(() => focusSegmentTarget(id, editor, target.paragraphIndex, target.edge));
    }
    return unregister;
  }, [registry, focusSegmentTarget, restoreSelection]);
  const scrollToTarget = useCallback((targetId: string): boolean => {
    if (!targetId || !visible()) return false;
    const segment = Array.from(host.current?.querySelectorAll<HTMLElement>("[data-segment-id]") ?? []).find(element => element.dataset.segmentId === targetId);
    if (segment) {
      requestAnimationFrame(() => { if (segment.isConnected) segment.scrollIntoView({ block: "center", behavior: "smooth" }); });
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
      if (editor.isEditable && !editor.view.composing) {
        const tr = editor.state.tr;
        for (const { pos } of ancestors) tr.setNodeAttribute(pos, "isCollapsed", false);
        tr.setSelection(TextSelection.create(tr.doc, start));
        editor.view.dispatch(tr.setMeta("addToHistory", false));
        editor.view.focus();
      }
      requestAnimationFrame(() => {
        if (editor.isDestroyed) return;
        const element = Array.from(editor.view.dom.querySelectorAll<HTMLElement>("[data-paragraph-id]")).find(node => node.dataset.paragraphId === targetId);
        element?.scrollIntoView({ block: "center", behavior: "smooth" });
      });
      return true;
    }
    return false;
  }, []);
  useEffect(() => {
    const target = props.scrollTargetId ?? "";
    if (lastScrollTarget.current.requested !== target) lastScrollTarget.current = { requested: target, resolved: false };
    if (target && !lastScrollTarget.current.resolved) lastScrollTarget.current.resolved = scrollToTarget(target);
  }, [props.scrollTargetId, editors, document.segments, scrollToTarget]);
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
    const when = () => visible() && window.document.activeElement?.closest(".ax-note-editor") === host.current && !!window.document.activeElement?.closest(".ProseMirror");
    const stop = Object.entries(nativeCommands).map(([id, name]) => registerWorkspaceCommand(id, () => executeRef.current(name), { priority: 40, when }));
    for (const [id, name] of [["view.zoomIn", "fontIncrease"], ["view.zoomOut", "fontDecrease"], ["view.actualSize", "fontReset"]] as const) {
      stop.push(registerWorkspaceCommand(id, () => {
        const editor = activeEditor();
        if (!editor || editor.state.selection.empty || !editor.isEditable || latest.current.readOnly) return false;
        if (composing.current || editor.view.composing) return true;
        const changed = executeRef.current(name, undefined, editor);
        return name !== "fontReset" || changed;
      }, { priority: 40, when }));
    }
    stop.push(registerWorkspaceCommand("edit.link", () => {
      const editor = activeEditor(); if (!editor || editor.state.selection.empty || !editor.isEditable || latest.current.readOnly) return false; return executeRef.current("link", undefined, editor);
    }, { priority: 40, when }));
    return () => { window.removeEventListener("aexus:editor-command", onCommand); window.removeEventListener("aexus:editor-scroll", onScroll); stop.forEach(dispose => dispose()); };
  }, [scrollToTarget]);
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
    const [segment] = segments.splice(index, 1); segments.splice(next, 0, segment); apply({ ...current.current, segments });
  };
  const remove = (id: string) => {
    const block = Array.from(host.current?.querySelectorAll<HTMLElement>("[data-segment-id]") ?? []).find(element => element.dataset.segmentId === id);
    if (block?.querySelector('[data-audio-busy="true"]')) { report(t("请先停止并保存录音。", "Stop and save the recording first.")); return; }
    flushAllSegments();
    const segments = current.current.segments.filter((segment, index) => segmentKey(segment, index) !== id);
    apply({ ...current.current, segments: mergeAdjacentRichText(segments) });
  };
  const duplicate = (id: string) => {
    flushAllSegments();
    const segments = [...current.current.segments], index = segments.findIndex((segment, index) => segmentKey(segment, index) === id);
    if (index < 0) return;
    const segment = readSegment(segments[index]); segments.splice(index + 1, 0, { ...segment.wrapper, [segment.kind]: { ...segment.data, id: newId() } });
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
    const tail = current.current.segments[current.current.segments.length - 1];
    if (readSegment(tail).kind === "richText") { registry.current.get(segmentKey(tail, current.current.segments.length - 1))?.commands.focus("end"); return; }
    const segment = makeRichText(); focusAfterMount.current = { segmentId: readSegment(segment).id, paragraphIndex: 0, edge: "start" };
    apply({ ...current.current, segments: [...current.current.segments, segment] });
  };
  return <div ref={host} className={"ax-note-editor " + (props.className ?? "")} style={style} data-note-id={props.noteId} data-readonly={props.readOnly === true} data-workspace-focus="editor"
    onFocusCapture={event => { editorFocusOrder.set(event.currentTarget, ++nextEditorFocusOrder); }}
    onCompositionStart={() => { composing.current = true; useWorkspaceStore.getState().setComposing(true); }}
    onCompositionEnd={() => { composing.current = false; useWorkspaceStore.getState().setComposing(false); requestAnimationFrame(() => handleCompositionSettled(false)); }}>
    <input ref={fileInput} type="file" multiple hidden onChange={event => { const files = Array.from(event.target.files ?? []); event.target.value = ""; void importFiles(files); }} />
    <FindBar editors={editors} segments={document.segments} focusRequest={findFocusRequest} readOnly={props.readOnly === true} onReplace={replaceMatches}
      onClose={() => { setFindFocusRequest(0); activeEditor()?.commands.focus(); }} />
    {!document.valid ? <div className="ax-editor-invalid" role="alert">{document.error}</div> : <div className="ax-editor-segments">
      {document.segments.map((value, index) => {
        const segment = readSegment(value), id = segmentKey(value, index);
        if (segment.kind === "richText") return <RichTextSegment key={id} noteId={props.noteId} segmentId={id} paragraphs={segment.data.paragraphs} syncVersion={syncVersion}
          isCurrentParagraphs={isCurrentParagraphs}
          onHistoryBoundary={() => { history.current.group = ""; }}
          readOnly={props.readOnly === true} markdown={props.enableMarkdownShortcuts !== false} mathNotes={props.enableMathNotes !== false} sortChecked={props.sortCheckedItemsToBottom === true}
          linesBefore={linesBefore.get(id) ?? []} notes={props.availableNotes ?? EMPTY_NOTES} tags={props.availableTags ?? EMPTY_TAGS} categories={props.taskCategories ?? EMPTY_CATEGORIES}
          onChange={(paragraphs, options) => patch(id, { paragraphs }, options?.breakHistory ? "" : "text:" + id, options?.beforeSelection ? { segmentId: id, ...options.beforeSelection } : undefined)} onReady={ready} onFlushRegister={registerFlusher} onCompositionSettled={handleCompositionSettled} onFocus={id => { activeId.current = id; }}
          onCommand={execute} onTask={target => { setPanel(null); setTask(target); }} onOpenNote={(id, subId) => latest.current.onOpenNote?.(id, subId)}
          onSelectTag={tag => latest.current.onSelectTag?.(tag)} onFiles={files => void importFiles(files)} onPasteSegments={(segments, editor) => { insert(segments, editor, true, true); }}
          onCreateNote={props.onCreateNote} onCreateTaskCategory={props.onCreateTaskCategory} onError={report} />;
        return <div className="ax-editor-block-segment" data-segment-id={id} key={id}>
          {!props.readOnly && segment.kind !== "latex" && <div className="ax-editor-segment-actions">
            <button type="button" title={t("上移", "Move Up")} aria-label={t("上移内容块", "Move Block Up")} disabled={index === 0} onClick={() => reorder(id, -1)}><ArrowUp size={12} /></button>
            <button type="button" title={t("下移", "Move Down")} aria-label={t("下移内容块", "Move Block Down")} disabled={index === document.segments.length - 1} onClick={() => reorder(id, 1)}><ArrowDown size={12} /></button>
            <button type="button" title={t("复制", "Duplicate")} aria-label={t("复制内容块", "Duplicate Block")} onClick={() => duplicate(id)}><Copy size={12} /></button>
            <button type="button" title={t("删除", "Delete")} aria-label={t("删除内容块", "Delete Block")} onClick={() => remove(id)}><Trash2 size={12} /></button>
          </div>}
          <BlockSegment noteId={props.noteId} segment={value} autoTranscription={audioRequests.requests.get(segment.id)} onAutoTranscribe={audioRequests.enqueue} onAutoConsumed={audioRequests.consume}
            readOnly={props.readOnly === true} onChange={changes => patch(id, changes)} onReplace={replacement => {
            if (replacement === null) { remove(id); return; }
            flushAllSegments();
            apply({ ...current.current, segments: current.current.segments.map((entry, index) => segmentKey(entry, index) === id ? replacement : entry) });
          }} onError={report} onCreateAttachment={props.onCreateAttachment} resolveAttachment={props.resolveAttachment} renderEmbed={props.renderEmbed} onOpenEmbed={props.onOpenEmbed} onOpenNote={props.onOpenNote} />
        </div>;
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
      onClose={() => setPanel(null)} onCommand={(name, value) => execute(name, value, panel.editor)} />}
    {panel?.kind === "link" && !panel.editor.isDestroyed && <LinkPanel editor={panel.editor} anchor={panel.anchor} notes={props.availableNotes ?? EMPTY_NOTES} noteId={props.noteId} onClose={() => setPanel(null)} onCreateNote={props.onCreateNote} onError={report} />}
    {task && !task.editor.isDestroyed && <TaskPanel key={task.paragraphId} target={task} categories={props.taskCategories ?? EMPTY_CATEGORIES} onCreateCategory={props.onCreateTaskCategory} onClose={() => setTask(null)} />}
  </div>;
}
export function NoteEditor(props: NoteEditorProps) { return <NoteEditorSession key={props.noteId} {...props} />; }
export default NoteEditor;
