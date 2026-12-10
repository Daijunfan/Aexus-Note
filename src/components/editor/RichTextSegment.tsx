import { useEffect, useMemo, useRef, useState } from "react";
import { EditorContent, useEditor } from "@tiptap/react";
import type { Editor, JSONContent } from "@tiptap/core";
import { withWorkspaceWriteBarrier } from "../../store";
import StarterKit from "@tiptap/starter-kit";
import Code from "@tiptap/extension-code";
import { paragraphsToTipTap, tipTapToParagraphs } from "./codec";
import { AexusInteractions, AexusLink, AexusMath, AexusOpaqueInline, AexusParagraph, AexusRun, AexusStyle } from "./extensions";
import type { TaskTarget } from "./extensions";
import { FindHighlights } from "./find";
import { SyntaxHighlighting, syntaxKey } from "./syntax";
import { MathNotes, mathNotesKey } from "./mathNotes";
import { array, isRecord, jsonKey, makeParagraph, newId, noteDestination, readSegment, record, safeColor, text } from "./model";
import { insertInlineLink, updateParagraphs } from "./commands";
import { parseMarkdownDocument } from "./markdown";
import { matchSmartTrigger } from "./smartInput";
import type { SmartTrigger } from "./smartInput";
import { matchingSlashItems, SmartMenu } from "./SmartMenu";
import { useLanguage } from "../common/useLanguage";
import { editorText } from "./localization";
import { categoryIcon } from "./taskCategories";
import type { SmartMenuItem } from "./SmartMenu";
import type { EditorCommandName, NoteEditorProps } from "./types";

const CLIPBOARD_TYPE = "com.aexus.notes.paragraphs";
export interface RichTextSegmentProps {
  noteId: string;
  segmentId: string;
  paragraphs: unknown;
  isCurrentParagraphs: (id: string, paragraphs: unknown) => boolean;
  readOnly: boolean;
  markdown: boolean;
  mathNotes: boolean;
  sortChecked: boolean;
  linesBefore: readonly string[];
  notes: NonNullable<NoteEditorProps["availableNotes"]>;
  tags: readonly string[];
  categories: NonNullable<NoteEditorProps["taskCategories"]>;
  onChange: (paragraphs: unknown[]) => void;
  onReady: (id: string, editor: Editor) => () => void;
  onFocus: (id: string) => void;
  onCommand: (command: EditorCommandName, value?: unknown, editor?: Editor) => void;
  onTask: (target: TaskTarget) => void;
  onOpenNote: NonNullable<NoteEditorProps["onOpenNote"]>;
  onSelectTag: (tag: string) => void;
  onFiles: (files: File[]) => void;
  onPasteSegments: (segments: unknown[], editor: Editor) => void;
  onCreateNote?: NoteEditorProps["onCreateNote"];
  onCreateTaskCategory?: NoteEditorProps["onCreateTaskCategory"];
  onError: (message: string) => void;
}

function freshParagraphIds(paragraphs: unknown[]): unknown[] {
  return paragraphs.map(value => {
    if (!isRecord(value)) return value;
    return { ...value, id: newId(), runs: array(value.runs).map(run => isRecord(run) ? { ...run, id: newId() } : run) };
  });
}

function caretBounds(editor: Editor, position: number): DOMRect | null {
  if (editor.isDestroyed) return null;
  try {
    const caret = editor.view.coordsAtPos(position);
    return new DOMRect(caret.left, caret.bottom, 1, 1);
  } catch {
    return null;
  }
}

function currentTrigger(editor: Editor, expected: SmartTrigger): SmartTrigger | null {
  if (editor.isDestroyed) return null;
  const live = matchSmartTrigger(editor.view);
  return live?.kind === expected.kind && live.query === expected.query ? live : null;
}

export function RichTextSegment(props: RichTextSegmentProps) {
  const t = useLanguage();
  const latest = useRef(props); latest.current = props;
  const editorRef = useRef<Editor | null>(null);
  const lastEmitted = useRef(jsonKey(props.paragraphs));
  const lastProp = useRef(jsonKey(props.paragraphs));
  const [trigger, setTrigger] = useState<SmartTrigger | null>(null);
  const [anchor, setAnchor] = useState<DOMRect | null>(null);
  const [selected, setSelected] = useState(0);
  const triggerRef = useRef<SmartTrigger | null>(null);
  const selectedRef = useRef(0);
  const itemsRef = useRef<SmartMenuItem[]>([]);
  const closeTrigger = () => { triggerRef.current = null; setTrigger(null); setAnchor(null); };
  const updateTrigger = (editor: Editor, allowOpening: boolean) => {
    if (!allowOpening && !triggerRef.current) return;
    const next = matchSmartTrigger(editor.view);
    if (!next) { closeTrigger(); return; }
    if (next.kind !== triggerRef.current?.kind || next.query !== triggerRef.current?.query) {
      setSelected(0); selectedRef.current = 0;
    }
    triggerRef.current = next;
    setTrigger(next);
    setAnchor(caretBounds(editor, next.to));
  };
  const emit = (editor: Editor) => {
    if (editor.isDestroyed || editor.view.composing || !editor.isEditable) return;
    const paragraphs = tipTapToParagraphs(editor.getJSON());
    const key = jsonKey(paragraphs);
    if (key !== lastEmitted.current) { lastEmitted.current = key; latest.current.onChange(paragraphs); }
  };
  const applyNote = (noteId: string, title: string, target: SmartTrigger) => {
    const active = editorRef.current;
    if (!active || active.isDestroyed || !active.isEditable) return;
    const range = currentTrigger(active, target);
    if (!range) { closeTrigger(); return; }
    active.chain().focus().deleteRange(range).run();
    insertInlineLink(active, { note: { noteId, title } }, title || editorText("无标题笔记", "Untitled Note"));
    closeTrigger();
  };
  const extensions = useMemo(() => [
    StarterKit.configure({
      paragraph: false, heading: false, bulletList: false, orderedList: false, listItem: false, listKeymap: false,
      blockquote: false, codeBlock: false, horizontalRule: false, hardBreak: false, trailingNode: false, link: false, code: false,
    }),
    Code.extend({ excludes: "" }), AexusParagraph, AexusRun, AexusStyle, AexusLink, AexusMath, AexusOpaqueInline, FindHighlights, SyntaxHighlighting,
    AexusInteractions.configure({
      categories: () => latest.current.categories, markdown: props.markdown, sortChecked: props.sortChecked,
      onFind: () => latest.current.onCommand("find", undefined, editorRef.current ?? undefined),
      onLink: () => latest.current.onCommand("link", undefined, editorRef.current ?? undefined),
      onOpenNote: (id, subId) => latest.current.onOpenNote(id, subId),
      onSelectTag: tag => latest.current.onSelectTag(tag),
      onTask: target => latest.current.onTask(target),
      onBlock: (command, value) => latest.current.onCommand(command, value, editorRef.current ?? undefined),
    }),
    MathNotes.configure({ enabled: props.mathNotes, linesBefore: () => latest.current.linesBefore }),
  ], [props.noteId, props.segmentId, props.markdown, props.mathNotes, props.sortChecked]);

  const editor = useEditor({
    extensions, content: paragraphsToTipTap(props.paragraphs), editable: !props.readOnly,
    immediatelyRender: false, shouldRerenderOnTransaction: false, enableInputRules: false, enablePasteRules: false,
    onCreate: ({ editor: instance }) => { editorRef.current = instance; },
    onFocus: () => latest.current.onFocus(latest.current.segmentId),
    onUpdate: ({ editor: instance }) => { emit(instance); updateTrigger(instance, true); },
    onSelectionUpdate: ({ editor: instance }) => updateTrigger(instance, false),
    editorProps: {
      attributes: { class: "ax-editor-prosemirror", role: "textbox", "aria-label": editorText("笔记正文", "Note Body"), "aria-multiline": "true", spellcheck: "false" },
      handleKeyDown: (view, event) => {
        if (view.composing || event.isComposing || !triggerRef.current) return false;
        const items = itemsRef.current;
        if (event.key === "Escape") { event.preventDefault(); closeTrigger(); return true; }
        if ((event.key === "ArrowDown" || event.key === "ArrowUp") && items.length) {
          const index = (selectedRef.current + (event.key === "ArrowDown" ? 1 : -1) + items.length) % items.length;
          selectedRef.current = index; setSelected(index); event.preventDefault(); return true;
        }
        if ((event.key === "Enter" || event.key === "Tab") && items.length) {
          event.preventDefault(); items[Math.min(selectedRef.current, items.length - 1)].activate(); return true;
        }
        return false;
      },
      handleDOMEvents: {
        compositionend: () => {
          queueMicrotask(() => {
            const instance = editorRef.current;
            if (instance && !instance.isDestroyed) {
              instance.view.dispatch(instance.state.tr.setMeta(syntaxKey, true).setMeta(mathNotesKey, true).setMeta("addToHistory", false));
              emit(instance); updateTrigger(instance, true);
            }
          });
          return false;
        },
        copy: (view, event) => {
          if (view.state.selection.empty || !event.clipboardData) return false;
          const content = view.state.selection.content().content.toJSON() as JSONContent[] | null;
          const paragraphs = tipTapToParagraphs({ type: "doc", content: content ?? [] });
          const plain = view.state.doc.textBetween(view.state.selection.from, view.state.selection.to, "\n", node => text(record(node.attrs.raw).text));
          event.clipboardData.setData("text/plain", plain);
          event.clipboardData.setData(CLIPBOARD_TYPE, JSON.stringify({ paragraphs, isInlineFragment: paragraphs.length === 1, endsWithNewline: plain.endsWith("\n") }));
          event.preventDefault();
          return true;
        },
        cut: (view, event) => {
          if (!view.editable || view.state.selection.empty || !event.clipboardData) return false;
          const content = view.state.selection.content().content.toJSON() as JSONContent[] | null;
          const paragraphs = tipTapToParagraphs({ type: "doc", content: content ?? [] });
          const plain = view.state.doc.textBetween(view.state.selection.from, view.state.selection.to, "\n");
          event.clipboardData.setData("text/plain", plain);
          event.clipboardData.setData(CLIPBOARD_TYPE, JSON.stringify({ paragraphs, isInlineFragment: paragraphs.length === 1, endsWithNewline: plain.endsWith("\n") }));
          event.preventDefault(); view.dispatch(view.state.tr.deleteSelection().scrollIntoView()); return true;
        },
      },
      handlePaste: (view, event) => {
        if (!view.editable || view.composing) return false;
        const instance = editorRef.current, clipboard = event.clipboardData;
        if (!instance || !clipboard) return false;
        const internal = clipboard.getData(CLIPBOARD_TYPE);
        if (internal) {
          try {
            const payload = record(JSON.parse(internal) as unknown);
            const paragraphs = freshParagraphIds(array(payload.paragraphs));
            if (paragraphs.length) {
              const content = paragraphsToTipTap(paragraphs).content ?? [];
              if (view.state.selection.$from.parent.attrs.style === "monostyled") {
                view.dispatch(view.state.tr.insertText(paragraphs.map(paragraph => array(record(paragraph).runs).map(run => text(record(run).text)).join("")).join("\n")));
              } else instance.commands.insertContent(payload.isInlineFragment === true && content.length === 1 ? content[0].content ?? [] : content);
              event.preventDefault(); return true;
            }
          } catch { /* A foreign or old clipboard payload falls through to clean text. */ }
        }
        if (clipboard.files.length) { latest.current.onFiles(Array.from(clipboard.files)); event.preventDefault(); return true; }
        let plain = clipboard.getData("text/plain");
        if (!plain && clipboard.getData("text/html")) plain = new DOMParser().parseFromString(clipboard.getData("text/html"), "text/html").body.textContent ?? "";
        if (!plain) return false;
        plain = plain.replace(/\r\n?/g, "\n").replace(/\uFFFC/g, "");
        if (plain.endsWith("\n") && plain !== "\n" && !plain.slice(0, -1).includes("\n")) plain = plain.slice(0, -1);
        if (view.state.selection.$from.parent.attrs.style === "monostyled") {
          view.dispatch(view.state.tr.insertText(plain)); event.preventDefault(); return true;
        }
        // Preserve a copied note URL (or the label of one complete HTML link) without importing foreign markup.
        let noteURL = noteDestination(plain) ? plain.trim() : "";
        const html = clipboard.getData("text/html");
        if (!noteURL && html && /aexus(?:-notes?|-cross)?:\/\//i.test(html)) {
          const body = new DOMParser().parseFromString(html, "text/html").body;
          const anchors = body.querySelectorAll("a[href]");
          if (anchors.length === 1 && anchors[0].textContent?.trim() === plain.trim() && body.textContent?.trim() === plain.trim()) {
            const href = anchors[0].getAttribute("href");
            if (href && noteDestination(href)) noteURL = href.trim();
          }
        }
        if (noteURL) {
          instance.commands.insertContent({ type: "text", text: plain, marks: [{ type: "aexusLink", attrs: { target: { url: { _0: noteURL } } } }] });
          event.preventDefault(); return true;
        }
        const segments = latest.current.markdown ? parseMarkdownDocument(plain, latest.current.notes)
          : [{ richText: { id: newId(), paragraphs: plain.split("\n").map(line => makeParagraph("body", line)) } }];
        const nonRich = segments.some(segment => readSegment(segment).kind !== "richText");
        if (nonRich) {
          instance.commands.deleteSelection();
          latest.current.onPasteSegments(segments, instance);
        } else {
          const paragraphs = segments.flatMap(segment => array(readSegment(segment).data.paragraphs));
          const content = paragraphsToTipTap(paragraphs).content ?? [];
          const single = !plain.includes("\n") && content.length === 1;
          if (single && view.state.selection.$from.parent.textContent.trim()
            && text(record(paragraphs[0]).style) !== "body") instance.commands.insertContent({ type: "text", text: plain });
          else instance.commands.insertContent(single && text(record(paragraphs[0]).style) === "body" ? content[0].content ?? [] : content);
        }
        event.preventDefault(); return true;
      },
      handleDrop: (_view, event) => {
        if (latest.current.readOnly || !event.dataTransfer?.files.length) return false;
        latest.current.onFiles(Array.from(event.dataTransfer.files)); event.preventDefault(); return true;
      },
    },
  }, [props.noteId, props.segmentId, props.markdown, props.mathNotes, props.sortChecked]);

  useEffect(() => {
    if (!editor || editor.isDestroyed) return;
    editorRef.current = editor;
    const unregister = props.onReady(props.segmentId, editor);
    return () => {
      unregister();
      if (editorRef.current === editor) editorRef.current = null;
    };
  }, [editor, props.segmentId, props.onReady]);
  useEffect(() => {
    if (editor && !editor.isDestroyed && editor.isEditable !== !props.readOnly) editor.setEditable(!props.readOnly, false);
  }, [editor, props.readOnly]);
  const presentation = jsonKey([props.categories, t("中文", "English")]);
  useEffect(() => {
    if (!editor || editor.isDestroyed || editor.view.composing) return;
    editor.setOptions({ editorProps: { ...editor.options.editorProps, attributes: { class: "ax-editor-prosemirror", role: "textbox", "aria-label": editorText("笔记正文", "Note Body"), "aria-multiline": "true", spellcheck: "false" } } });
    editor.view.dispatch(editor.state.tr.setMeta("aexus-task-presentation", true).setMeta("addToHistory", false));
  }, [editor, presentation]);
  const mathContext = jsonKey(props.linesBefore);
  useEffect(() => {
    if (editor && !editor.isDestroyed && props.mathNotes && !props.readOnly) {
      editor.view.dispatch(editor.state.tr.setMeta(mathNotesKey, true));
    }
  }, [editor, mathContext, props.mathNotes, props.readOnly]);
  useEffect(() => {
    const key = jsonKey(props.paragraphs);
    if (!editor || editor.isDestroyed || key === lastProp.current || editor.view.composing
        || !props.isCurrentParagraphs(props.segmentId, props.paragraphs)) return;
    lastProp.current = key;
    if (key === lastEmitted.current) return;
    editor.commands.setContent(paragraphsToTipTap(props.paragraphs), { emitUpdate: false });
    lastEmitted.current = key;
  }, [editor, props.isCurrentParagraphs, props.paragraphs, props.segmentId]);

  const items: SmartMenuItem[] = [];
  if (trigger && editor) {
    const target = trigger, query = target.query.trim().toLowerCase();
    if (target.kind === "slash") {
      for (const item of matchingSlashItems(query)) {
        items.push({ id: item.key, title: t(item.label, item.labelEn), shortcut: "/" + item.key, subtitle: t(item.description, item.descriptionEn), icon: item.icon, activate: () => {
          const range = currentTrigger(editor, target);
          closeTrigger();
          if (!range) return;
          editor.chain().focus().deleteRange(range).run();
          latest.current.onCommand(item.command, item.value, editor);
        } });
      }
    } else if (target.kind === "note") {
      const matches = props.notes.filter(note => note.id !== props.noteId && (!query || note.title.toLowerCase().includes(query) || note.folderName?.toLowerCase().includes(query))).slice(0, 8);
      for (const note of matches) items.push({ id: note.id, title: note.title || t("无标题笔记", "Untitled Note"), subtitle: note.folderName, activate: () => applyNote(note.id, note.title, target) });
      if (query && props.onCreateNote && !matches.some(note => note.title.toLowerCase() === query)) {
        items.push({ id: "create-note", title: t("新建笔记“" + target.query.trim() + "”", "Create new note \"" + target.query.trim() + "\""), activate: () => {
          if (!currentTrigger(editor, target)) { closeTrigger(); return; }
          const captured = latest.current, before = editor.state.doc;
          void withWorkspaceWriteBarrier(async () => {
            const id = await captured.onCreateNote?.(target.query.trim());
            if (id && latest.current.noteId === captured.noteId && !editor.isDestroyed) {
              if (editor.state.doc.eq(before)) applyNote(id, target.query.trim(), target);
              else captured.onError(editorText("笔记已创建，请重新选择插入链接的位置。", "Note created. Choose where to insert its link."));
            }
          }).catch(error => captured.onError(error instanceof Error ? error.message : editorText("无法创建链接笔记", "Unable to create the linked note")));
        } });
      }
    } else if (target.kind === "tag") {
      const matches = props.tags.filter(tag => !query || tag.toLowerCase().includes(query)).slice(0, 8);
      if (query && !matches.some(tag => tag.toLowerCase() === query)) matches.push(target.query.trim());
      for (const tag of matches) items.push({ id: tag, title: "#" + tag,
        badge: props.tags.some(value => value.toLowerCase() === tag.toLowerCase()) ? undefined : t("新标签", "New tag"), activate: () => {
        const range = currentTrigger(editor, target);
        closeTrigger();
        if (!range) return;
        editor.chain().focus().deleteRange(range).insertContent([
          { type: "text", text: "#" + tag, marks: [{ type: "aexusStyle", attrs: { tagName: tag } }] },
          { type: "text", text: " ", marks: [] },
        ]).unsetMark("aexusStyle").run();
      } });
    } else {
      const matches = props.categories.filter(item => !query || item.name.toLowerCase().includes(query)).slice(0, 10);
      for (const category of matches) {
        items.push({ id: category.id, title: category.name, icon: categoryIcon(category.icon), color: safeColor(category.colorHex), activate: () => {
          const range = currentTrigger(editor, target);
          closeTrigger();
          if (!range) return;
          editor.chain().focus().deleteRange(range).run();
          updateParagraphs(editor, attrs => ({ taskMeta: { ...record(attrs.taskMeta), categoryId: category.id } }));
        } });
      }
      if (query && props.onCreateTaskCategory && !matches.some(category => category.name.toLowerCase() === query)) {
        items.push({ id: "create-category", title: t("创建“" + target.query.trim() + "”", "Create \"" + target.query.trim() + "\""), activate: () => {
          if (!currentTrigger(editor, target)) { closeTrigger(); return; }
          const captured = latest.current, before = editor.state.doc;
          void withWorkspaceWriteBarrier(async () => {
            const category = await captured.onCreateTaskCategory?.(target.query.trim(), "folder.badge.gearshape", "#007AFF");
            if (!category || editor.isDestroyed || latest.current.noteId !== captured.noteId) return;
            const range = editor.state.doc.eq(before) ? currentTrigger(editor, target) : null;
            if (!range) { captured.onError(editorText("分类已创建，请重新选择要分类的任务。", "Category created. Select the task to categorize again.")); return; }
            closeTrigger();
            editor.chain().focus().deleteRange(range).run();
            updateParagraphs(editor, attrs => ({ taskMeta: { ...record(attrs.taskMeta), categoryId: category.id } }));
          }).catch(error => captured.onError(error instanceof Error ? error.message : editorText("分类未能创建。", "The category could not be created.")));
        } });
      }
    }
  }
  itemsRef.current = items;
  return <div className="ax-editor-rich-segment" data-segment-id={props.segmentId}>
    <EditorContent editor={editor} />
    {trigger && editor && !editor.isDestroyed && !props.readOnly && <SmartMenu anchor={anchor}
      contextElement={editor.view.dom} getCaret={() => caretBounds(editor, trigger.to)} kind={trigger.kind} query={trigger.query} items={items} selected={selected}
      onSelect={index => { selectedRef.current = index; setSelected(index); }} onClose={closeTrigger} />}
  </div>;
}
