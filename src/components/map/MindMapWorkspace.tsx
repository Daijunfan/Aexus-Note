import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import {
  ChevronDown, ChevronRight, ChevronsDownUp, ChevronsUpDown, CodeXml, Download, FilePlus2, FileText, GitBranch,
  LayoutGrid, Link, Link2Off, MessageSquare, Minus, MoreHorizontal, Palette,
  Pencil, Plus, Redo2, SquareDashed, StickyNote, Trash2, Undo2, Waypoints, X,
} from 'lucide-react';
import { downloadTextFile, saveBinaryFile } from '../common/studioUtils';
import { formatForDisplay } from '../common/formulaDisplay';
import type { NoteActionTarget } from '../common/models';
import { ResizableSplit } from '../workspace/ResizableSplit';
import { MapBindingPopover } from './MapBindingPopover';
import type { BindingChoice } from './MapBindingPopover';
import { MapConfirmDialog, MapDialog } from './MapDialog';
import { MapInlineField } from './MapObjects';
import { MapNotePane } from './MapNotePane';
import { MapPopover } from './MapPopover';
import type { PopoverAnchor } from './MapPopover';
import { MapFitSymbol, MindMapSymbol } from './MapSymbols';
import { MindMapCanvas } from './MindMapCanvas';
import type { MindAnnotationSelection, MindMapCanvasHandle } from './MindMapCanvas';
import { errorText, mapApi } from './mapApi';
import {
  addChildTopicToSheet, addSiblingTopicToSheet, countSheetTopics, createDefaultMindSheet,
  findTopic, findTopicInSheet, findTopicIdByNoteId, getTopicBinding, mapSheetTopics, walkSheetTopics, MIND_SKELETON_GROUPS, MIND_STARTERS, withMindPreset, layoutSheet,
  MIND_THEME_PRESETS, removeTopicFromSheet, reparentTopicInSheet, updateTopicInSheet,
  walkTopics, withTopicBinding,
} from './mindmapTypes';
import type { MindSheet, MindSheetLayout, MindPreset, MindTopic } from './mindmapTypes';
import { acknowledgeMapFocus, subscribeMapFocus, useMapArrival } from './navigation';
import { bindingId, NODE_COLORS } from './types';
import type { DetachedNote, MapDocument, MapNode, NoteBinding, NoteSummary, Point, Translate } from './types';
import { mapVisibility, projectMap, projectNoteSummary } from './mapVisibility';
import { useMapStoreLease } from './storeLifetime';
import { useWorkspaceStore } from '../../store';
import { registerWorkspaceCommand } from '../../store/commands';
import { registerWorkspaceFlush } from '../../store/transitions';
import { isTextInput } from './platform';
import './mindmap.css';

interface MindMapWorkspaceProps {
  map: MapDocument;
  state: {
    loading: boolean;
    saving: boolean;
    error: string | null;
    conflict?: { entity?: string } | null;
    recovery?: { map: MapDocument } | null;
    canUndo: boolean;
    canRedo: boolean;
    notes: DetachedNote[];
    unlockedNoteTitles?: ReadonlyMap<string, string>;
    mutate: (recipe: (current: MapDocument) => MapDocument) => Promise<unknown>;
    replace: (next: MapDocument, recordHistory?: boolean, baselineToken?: number) => Promise<unknown>;
    undo: () => Promise<unknown>;
    redo: () => Promise<unknown>;
    current: () => MapDocument | null;
    registerDetached: (note: DetachedNote) => void;
    discardCreated: (note: DetachedNote) => Promise<void>;
    retry: () => Promise<unknown>;
    reload: (preserveDraft?: boolean) => Promise<unknown>;
  };
  notes: NoteSummary[];
  catalogReady: boolean;
  onNotesChange: (updater: (current: NoteSummary[]) => NoteSummary[]) => void;
  revision: number;
  visibility: number;
  masked: boolean;
  splitWidth: number;
  maximumSplit: number;
  onSplitWidthCommit: (width: number) => void;
  translate: Translate;
  onOpenNote: (noteId: string) => void;
  onActionNoteChange?: (note: NoteActionTarget | null) => void;
  flush: () => Promise<void>;
  onSaveRecoveryDraft?: () => void;
}

type PopoverState =
  | { kind: 'structure'; anchor: PopoverAnchor; branchOnly?: boolean }
  | { kind: 'theme'; anchor: PopoverAnchor }
  | { kind: 'binding'; anchor: PopoverAnchor; topicId: string }
  | { kind: 'color'; anchor: PopoverAnchor; topicId: string }
  | { kind: 'annotate'; anchor: PopoverAnchor; topicId: string }
  | { kind: 'overflow'; anchor: PopoverAnchor }
  | { kind: 'context'; anchor: Point; topicId: string };

function topicAsMapNode(topic: MindTopic): MapNode {
  return {
    id: topic.id,
    code: topic.id.slice(0, 6),
    title: topic.title,
    x: 0,
    y: 0,
    colorHex: topic.style?.fill ?? null,
    noteBinding: getTopicBinding(topic),
    isRedacted: topic.isRedacted,
  };
}

export function MindMapWorkspace({
  map, state, notes, catalogReady, onNotesChange, revision, visibility, masked,
  splitWidth, maximumSplit, onSplitWidthCommit, translate: t,
  onOpenNote, onActionNoteChange, flush, onSaveRecoveryDraft,
}: MindMapWorkspaceProps) {
  const store = useMapStoreLease();
  const isChinese = t('中文', 'EN') === '中文';
  const [isDark, setIsDark] = useState(
    () => typeof document !== 'undefined' && document.documentElement.dataset.resolvedTheme === 'dark',
  );
  useEffect(() => {
    if (typeof document === 'undefined') return;
    const el = document.documentElement;
    const sync = () => setIsDark(el.dataset.resolvedTheme === 'dark');
    sync();
    const obs = new MutationObserver(sync);
    obs.observe(el, { attributes: true, attributeFilter: ['data-resolved-theme'] });
    return () => obs.disconnect();
  }, []);
  const canvasRef = useRef<MindMapCanvasHandle>(null);

  const fallbackSheet = useMemo(
    () => createDefaultMindSheet(map.title, isChinese),
    // Keep fallback sheet topic IDs stable per map.id even if title/language re-renders
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [map.id],
  );
  const sheet: MindSheet = useMemo(
    () => (map.mindmap && map.mindmap.root ? map.mindmap : fallbackSheet),
    [map.mindmap, fallbackSheet],
  );

  const [revealId, setRevealId] = useState<string | null>(null);
  const [layout, setLayout] = useState<MindSheetLayout | null>(null);
  const [selectedTopicId, setSelectedTopicId] = useState<string | null>(null);
  const [selectedAnnotation, setSelectedAnnotation] = useState<MindAnnotationSelection | null>(null);
  const [editingAnnotation, setEditingAnnotation] = useState<{ target: MindAnnotationSelection; draft: string } | null>(null);
  const [editingTopicId, setEditingTopicId] = useState<string | null>(null);
  const [editingInitialText, setEditingInitialText] = useState<string | null>(null);
  const [openTopicId, setOpenTopicId] = useState<string | null>(null);
  const [renamingMap, setRenamingMap] = useState(false);
  const [popover, setPopover] = useState<PopoverState | null>(null);
  const [linkingFromId, setLinkingFromId] = useState<string | null>(null);
  const [confirmDelete, setConfirmDelete] = useState<{ topicId: string; linked: number; local: number; signature: string } | null>(null);
  const [confirmUnbind, setConfirmUnbind] = useState<{ topic: MindTopic; choice: BindingChoice } | null>(null);
  const [calloutTarget, setCalloutTarget] = useState<{ topicId: string; draft: string } | null>(null);
  const [codeDialog, setCodeDialog] = useState<{ format: 'markdown' | 'mermaid'; text: string; error?: string | null; baselineToken?: number } | null>(null);
  const [zoomPct, setZoomPct] = useState(100);
  const [busy, setBusy] = useState(false);
  const busyRef = useRef(false);
  const [message, setMessage] = useState<string | null>(null);
  const layoutSeq = useRef(0);

  const run = useCallback((task: Promise<unknown>) => {
    void task.catch((cause: unknown) => {
      if (store.current()) setMessage(errorText(cause));
    });
  }, [store]);

  // Commit any in-progress inline topic edit BEFORE useMapDocument's priority-0 flush awaits tail.current.
  // Use useLayoutEffect cleanup so commitEdit() runs BEFORE React 19 clears useImperativeHandle refs on unmount.
  const visibilityRef = useRef(visibility);
  visibilityRef.current = visibility;
  useEffect(() => registerWorkspaceFlush(() => {
    if (!maskedRef.current && visibilityRef.current === mapVisibility()) {
      canvasRef.current?.commitEdit();
    }
  }, { priority: -10 }), []);
  useLayoutEffect(() => () => {
    if (!maskedRef.current && visibilityRef.current === mapVisibility()) {
      canvasRef.current?.commitEdit();
    }
  }, [map.id]);

  // Reset UI selection and stale layout immediately when switching MindMaps
  useEffect(() => {
    setLayout(null);
    setSelectedTopicId(sheet.root.id);
    setSelectedAnnotation(null);
    setEditingAnnotation(null);
    setRevealId(null);
    setConfirmDelete(null);
    setConfirmUnbind(null);
    setEditingTopicId(null);
    setOpenTopicId(null);
    setPopover(null);
    setLinkingFromId(null);
    setRenamingMap(false);
    setCodeDialog(null);
    setCalloutTarget(null);
  }, [map.id]);

  const isMapActive = useWorkspaceStore(s => s.section === 'map');
  const [arrival, setArrival] = useMapArrival(map.id, isMapActive && !masked && !state.loading);
  // Reveal hidden ancestors for navigation without writing an edit to the sheet.
  const displaySheet = useMemo(() => revealId ? mapSheetTopics(sheet, topic =>
    topic.collapsed && topic.id !== revealId && findTopic(topic, revealId) ? { ...topic, collapsed: false } : topic
  ) : sheet, [sheet, revealId]);
  useEffect(() => {
    if (!arrival || !findTopicInSheet(sheet, arrival.nodeId)) return;
    setSelectedTopicId(arrival.nodeId);
    if (!layout?.nodes.some(node => node.id === arrival.nodeId)) {
      setRevealId(arrival.nodeId);
      return;
    }
    const frame = requestAnimationFrame(() => {
      canvasRef.current?.focusTopic(arrival.nodeId);
      setArrival(null);
    });
    return () => cancelAnimationFrame(frame);
  }, [arrival, sheet, layout, setArrival]);

  // Compute native Rust layout whenever sheet or theme changes
  useEffect(() => {
    let active = true;
    const seq = ++layoutSeq.current;
    const hostPaper = isDark ? '#1c1b18' : '#FAF8F4';
    const hostInk = isDark ? '#F3EFE6' : '#1F1D19';
    const formattedSheet = mapSheetTopics(layoutSheet(displaySheet), topic => {
      const displayTitle = formatForDisplay(topic.title);
      const displayCallout = topic.callout ? formatForDisplay(topic.callout) : topic.callout;
      if (displayTitle === topic.title && displayCallout === topic.callout) return topic;
      return { ...topic, title: displayTitle, callout: displayCallout };
    });
    void mapApi.mindLayout(formattedSheet, { dark: isDark, hostPaper, hostInk })
      .then(result => {
        if (active && seq === layoutSeq.current) setLayout(result);
      })
      .catch((cause: unknown) => {
        if (active && seq === layoutSeq.current) setMessage(errorText(cause));
      });
    return () => { active = false; };
  }, [displaySheet, isDark]);

  // Support "Focus Note in Map" navigation for MindMap topics too
  useEffect(() => {
    if (!isMapActive || masked || state.loading) return;
    let active = true;
    const unsubscribe = subscribeMapFocus(noteId => {
      const matchedId = findTopicIdByNoteId(sheet, noteId);
      if (matchedId) {
        run(flush().then(() => {
          if (!active) return;
          setSelectedTopicId(matchedId);
          setOpenTopicId(matchedId);
          acknowledgeMapFocus(noteId);
          setArrival({ mapId: map.id, nodeId: matchedId });
        }));
      }
    });
    return () => { active = false; unsubscribe(); };
  }, [isMapActive, masked, state.loading, sheet, flush, run, map.id, setArrival]);

  const mutateSheet = useCallback((recipe: (prev: MindSheet) => MindSheet) => {
    return state.mutate(doc => {
      const base = doc.mindmap && doc.mindmap.root ? doc.mindmap : createDefaultMindSheet(doc.title, isChinese);
      const nextSheet = recipe(base);
      if (nextSheet === base) return doc;
      return { ...doc, mapKind: 'mindmap', mindmap: nextSheet };
    });
  }, [state, isChinese]);

  const selectedTopic = useMemo(
    () => (selectedTopicId ? findTopicInSheet(sheet, selectedTopicId) : null),
    [sheet, selectedTopicId],
  );
  const openTopic = useMemo(() => {
    if (!openTopicId) return null;
    const topic = findTopicInSheet(sheet, openTopicId);
    if (!topic || getTopicBinding(topic).kind === 'none') return null;
    return topic;
  }, [sheet, openTopicId]);
  const paneNode = useMemo(() => (openTopic ? topicAsMapNode(openTopic) : null), [openTopic]);

  const noteTitlesByTopicId = useMemo(() => {
    const byNoteId = new Map(notes.map(n => [n.id.toUpperCase(), n]));
    const byDetached = new Map(state.notes.map(n => [n.id.toUpperCase(), n]));
    const out = new Map<string, { label: string; isDetached: boolean; isRedacted?: boolean }>();
    walkSheetTopics(sheet, topic => {
      const b = getTopicBinding(topic);
      if (b.kind === 'linkedNote') {
        const note = byNoteId.get(b.noteId.toUpperCase());
        out.set(topic.id, {
          label: note?.title || t('已绑定笔记', 'Linked Note'),
          isDetached: false,
          isRedacted: Boolean(topic.isRedacted || note?.isRedacted),
        });
      } else if (b.kind === 'detachedMapNote') {
        const detached = byDetached.get(b.mapNoteId.toUpperCase());
        out.set(topic.id, {
          label: detached?.title || t('独立笔记', 'Map Note'),
          isDetached: true,
        });
      }
    });
    return out;
  }, [sheet, notes, state.notes, t]);

  const stats = useMemo(() => countSheetTopics(sheet), [sheet]);
  const hasOpenPane = Boolean(paneNode);

  const handleAddChild = useCallback((parentId: string) => {
    const newId = crypto.randomUUID().toUpperCase();
    const label = t('分支主题', 'Subtopic');
    run(mutateSheet(prev => addChildTopicToSheet(prev, parentId, label, newId).sheet));
    setSelectedTopicId(newId);
    setEditingInitialText(null);
    setEditingTopicId(newId);
  }, [mutateSheet, run, t]);

  const handleAddSibling = useCallback((targetId: string, before = false) => {
    const newId = crypto.randomUUID().toUpperCase();
    const label = t('同级主题', 'Topic');
    run(mutateSheet(prev => addSiblingTopicToSheet(prev, targetId, label, before, newId)?.sheet ?? prev));
    setSelectedTopicId(newId);
    setEditingInitialText(null);
    setEditingTopicId(newId);
  }, [mutateSheet, run, t]);

  const handleDeleteTopic = useCallback((topicId: string, confirmed?: string) => {
    if (topicId === sheet.root.id || masked || busyRef.current) return;
    setEditingTopicId(null);
    setEditingInitialText(null);
    setPopover(null);
    run(flush().then(async () => {
      const current = state.current();
      if (current?.id !== map.id || visibility !== mapVisibility() || !current.mindmap) return;
      const target = findTopicInSheet(current.mindmap, topicId);
      if (!target) return;
      const local = new Set<string>(), linked = new Set<string>();
      let closesPane = false;
      walkTopics(target, topic => {
        if (topic.id === openTopicId) closesPane = true;
        const binding = getTopicBinding(topic);
        if (binding.kind === 'detachedMapNote') local.add(binding.mapNoteId);
        if (binding.kind === 'linkedNote') linked.add(binding.noteId);
      });
      const signature = JSON.stringify([[...local], [...linked]]);
      if ((local.size || linked.size) && signature !== confirmed) {
        setConfirmDelete({ topicId, local: local.size, linked: linked.size, signature });
        return;
      }
      setConfirmDelete(null);
      const result = removeTopicFromSheet(current.mindmap, topicId);
      if (!result) return;
      await mutateSheet(() => result.sheet);
      if (!store.current() || state.current()?.id !== map.id) return;
      if (closesPane) setOpenTopicId(null);
      setSelectedTopicId(result.fallbackId);
    }));
  }, [sheet.root.id, masked, flush, state, map.id, visibility, openTopicId, mutateSheet, run, store]);

  const handleCommitEdit = useCallback((topicId: string, title: string) => {
    setEditingTopicId(null);
    setEditingInitialText(null);
    if (masked || visibility !== mapVisibility()) return;
    const trimmed = title.trim();
    if (!trimmed) return;
    const existing = findTopicInSheet(sheet, topicId);
    if (existing?.isRedacted) return;
    if (existing && existing.title === trimmed) return;
    run(mutateSheet(prev => {
      const curr = findTopicInSheet(prev, topicId);
      if (!curr || curr.isRedacted || curr.title === trimmed) return prev;
      return updateTopicInSheet(prev, topicId, topic => ({ ...topic, title: trimmed }));
    }));
  }, [masked, visibility, sheet, mutateSheet, run]);

  const handleCancelEdit = useCallback(() => {
    setEditingTopicId(null);
    setEditingInitialText(null);
  }, []);

  const handleToggleCollapse = useCallback((topicId: string) => {
    if (revealId && findTopicInSheet(sheet, topicId)?.collapsed && !findTopicInSheet(displaySheet, topicId)?.collapsed) {
      setRevealId(null);
      return;
    }
    run(mutateSheet(prev => updateTopicInSheet(prev, topicId, topic => ({ ...topic, collapsed: !topic.collapsed }))));
  }, [mutateSheet, run, revealId, sheet, displaySheet]);

  const handleReparent = useCallback((sourceId: string, targetId: string, placement: 'child' | 'before' | 'after') => {
    run(mutateSheet(prev => reparentTopicInSheet(prev, sourceId, targetId, placement) ?? prev));
  }, [mutateSheet, run]);

  const bindTopic = async (topicId: string, choice: BindingChoice, confirmed = false) => {
    if (busyRef.current) return;
    const topic = findTopicInSheet(sheet, topicId);
    if (!topic) return;
    const existing = getTopicBinding(topic);
    if (choice.kind === 'existing' && existing.kind === 'linkedNote' && existing.noteId === choice.noteId) {
      setPopover(null); return;
    }
    if (existing.kind !== 'none' && !confirmed) {
      setConfirmUnbind({ topic, choice });
      setPopover(null);
      return;
    }
    busyRef.current = true;
    setBusy(true); setMessage(null);
    let createdDetached: DetachedNote | null = null;
    let committedDetached = false;
    try {
      await flush();
      if (visibility !== mapVisibility()) return;
      const safeTitle = topic.isRedacted ? '' : topic.title;
      let noteBinding: NoteBinding = { kind: 'none' };
      if (choice.kind === 'existing') noteBinding = { kind: 'linkedNote', noteId: choice.noteId };
      if (choice.kind === 'notes') {
        const created = await mapApi.createNote(safeTitle || t('未命名笔记', 'Untitled Note'));
        if (visibility !== mapVisibility()) return;
        onNotesChange(current => [...current, projectNoteSummary(created)]);
        noteBinding = { kind: 'linkedNote', noteId: created.id };
      }
      if (choice.kind === 'detached') {
        const created = await mapApi.createDetached(map.id, safeTitle || t('独立笔记', 'Map Note'));
        createdDetached = created;
        if (visibility !== mapVisibility()) return;
        state.registerDetached(created);
        noteBinding = { kind: 'detachedMapNote', mapNoteId: created.id };
      }
      if (state.current()?.id !== map.id) return;
      const wasRedacted = Boolean(topic.isRedacted);
      const fallbackUnboundTitle = t('已解除绑定的主题', 'Unbound Topic');
      await state.mutate(doc => {
        const base = doc.mindmap && doc.mindmap.root ? doc.mindmap : createDefaultMindSheet(doc.title, isChinese);
        if (!findTopicInSheet(base, topicId)) throw new Error(t('主题已删除。', 'Topic was removed.'));
        // Inspect projection ONLY for target topicId when catalog is ready; never persist projected copies of untouched topics.
        const projectedTarget = catalogReady && doc.mindmap?.root
          ? findTopicInSheet(projectMap(doc, notes, state.unlockedNoteTitles).mindmap ?? doc.mindmap, topicId)
          : null;
        const shouldSanitize = wasRedacted || Boolean(projectedTarget?.isRedacted);
        const nextSheet = updateTopicInSheet(base, topicId, item => {
          const next = withTopicBinding(item, noteBinding);
          if (shouldSanitize || item.isRedacted) {
            return {
              ...next,
              title: fallbackUnboundTitle,
              callout: null,
              notes: '',
              equation: null,
              link: null,
              labels: [],
              markers: [],
              isRedacted: false,
            };
          }
          return next;
        });
        return { ...doc, mapKind: 'mindmap', mindmap: nextSheet };
      });
      committedDetached = true;
      setPopover(null);
      setConfirmUnbind(null);
      if (noteBinding.kind !== 'none') setOpenTopicId(topicId);
      else if (openTopicId === topicId) setOpenTopicId(null);
      useWorkspaceStore.getState().refresh();
    } catch (cause) {
      if (store.current()) setMessage(errorText(cause));
    } finally {
      if (createdDetached && !committedDetached) {
        await state.discardCreated(createdDetached).catch(cause => { if (store.current()) setMessage(errorText(cause)); });
      }
      busyRef.current = false;
      if (store.current()) setBusy(false);
    }
  };

  const bindTopicRef = useRef(bindTopic);
  bindTopicRef.current = bindTopic;

  const handleOpenOrBindTopicNote = useCallback((topicId: string) => {
    canvasRef.current?.commitEdit();
    setEditingTopicId(null);
    setEditingInitialText(null);
    const topic = findTopicInSheet(sheet, topicId);
    if (!topic) return;
    const binding = getTopicBinding(topic);
    if (binding.kind !== 'none') {
      run(flush().then(() => setOpenTopicId(curr => curr === topicId ? null : topicId)));
    } else {
      // Never silently create a detached note on ⌘O / click; open the explicit binding popover instead.
      const hudBtn = document.querySelector<HTMLElement>('.mind-bottom-hud .mind-hud-btn.is-accent');
      const anchor = hudBtn ?? { x: Math.round(window.innerWidth / 2), y: Math.round(window.innerHeight / 2) };
      setPopover({ kind: 'binding', anchor, topicId });
    }
  }, [sheet, flush, run]);

  // Commit & close inline topic editor whenever a toolbar popover opens or global structure/theme changes
  useEffect(() => {
    if (popover !== null) {
      canvasRef.current?.commitEdit();
      setEditingTopicId(null);
      setEditingInitialText(null);
    }
  }, [popover]);

  useEffect(() => {
    canvasRef.current?.commitEdit();
    setEditingTopicId(null);
    setEditingInitialText(null);
  }, [sheet.skeleton, sheet.skeletonKey, sheet.theme]);

  const hasRedactedTopics = useCallback((target: MindSheet) => {
    let found = false;
    const visit = (topic: MindTopic) => {
      if (topic.isRedacted) found = true;
    };
    walkSheetTopics(target, visit);
    return found;
  }, []);

  const exportSvg = async () => {
    if (masked || visibility !== mapVisibility()) return;
    const startVis = mapVisibility();
    const { svg } = await mapApi.mindExportSvg(layoutSheet(sheet), isDark);
    if (!store.current() || maskedRef.current || startVis !== mapVisibility()) return;
    await downloadTextFile(`${map.title || 'mindmap'}.svg`, svg, 'image/svg+xml;charset=utf-8');
  };

  const exportXmind = async () => {
    if (masked || visibility !== mapVisibility()) return;
    const startVis = mapVisibility();
    const { base64 } = await mapApi.mindExportXmind(layoutSheet(sheet));
    if (!store.current() || maskedRef.current || startVis !== mapVisibility()) return;
    const bin = atob(base64);
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i += 1) bytes[i] = bin.charCodeAt(i);
    await saveBinaryFile(`${map.title || 'mindmap'}.xmind`, bytes, 'application/octet-stream');
  };

  const openLiveCode = async (format: 'markdown' | 'mermaid' = 'markdown') => {
    if (masked || visibility !== mapVisibility()) return;
    if (hasRedactedTopics(sheet)) {
      setMessage(t('此脑图包含已锁定笔记关联的主题，请先在设置中解锁隐私空间后再进行实时代码编辑。', 'This mind map contains locked-note topics. Unlock private notes in Settings before editing live code.'));
      return;
    }
    canvasRef.current?.commitEdit();
    const baselineToken = state.current()?.updatedAt ?? map.updatedAt;
    const { text } = await mapApi.mindSerializeCode(sheet, format);
    if (visibility !== mapVisibility()) return;
    setCodeDialog({ format, text, error: null, baselineToken });
  };

  const applyLiveCode = async () => {
    if (!codeDialog || busyRef.current || masked || visibility !== mapVisibility()) return;
    if (!codeDialog.text.trim()) {
      setCodeDialog(prev => (prev ? { ...prev, error: t('请输入有效的 Markdown 或 Mermaid 脑图代码。', 'Please enter valid Markdown or Mermaid mind map code.') } : null));
      return;
    }
    if (hasRedactedTopics(sheet)) {
      setCodeDialog(prev => (prev ? { ...prev, error: t('包含已锁定主题时无法覆盖脑图结构。', 'Cannot overwrite a mind map containing locked topics.') } : null));
      return;
    }
    busyRef.current = true;
    setBusy(true);
    try {
      await flush();
      if (visibility !== mapVisibility()) return;
      const { sheet: parsed } = await mapApi.mindParseCode(codeDialog.text, codeDialog.format, sheet);
      if (visibility !== mapVisibility()) return;
      const currentDoc = state.current();
      if (!currentDoc || currentDoc.id !== map.id) return;
      await state.replace({ ...currentDoc, mapKind: 'mindmap', mindmap: parsed }, true, codeDialog.baselineToken);
      if (store.current()) setCodeDialog(null);
    } catch (cause) {
      if (store.current()) {
        setCodeDialog(prev => (prev ? { ...prev, error: errorText(cause) } : null));
      }
    } finally {
      busyRef.current = false;
      if (store.current()) setBusy(false);
    }
  };

  // Clear open modal/inline drafts whenever visibility epoch advances or map is masked to prevent leaking/applying stale pre-lock plaintext.
  useEffect(() => {
    if (masked) {
      setEditingTopicId(null);
      setEditingInitialText(null);
      setCalloutTarget(null);
      setCodeDialog(null);
      setPopover(null);
      setConfirmUnbind(null);
    }
  }, [masked]);

  useEffect(() => {
    if (visibility > 0) {
      setEditingTopicId(null);
      setEditingInitialText(null);
      setCalloutTarget(null);
      setCodeDialog(null);
      setPopover(null);
      setConfirmUnbind(null);
    }
  }, [visibility]);

  const toggleBoundary = (topicId: string) => {
    run(mutateSheet(prev => {
      const idsOf = (b: { topics?: string[]; topicIds?: string[] }) => b.topics ?? b.topicIds ?? [];
      const exists = (prev.boundaries ?? []).some(b => idsOf(b).includes(topicId));
      const boundaries = exists
        ? (prev.boundaries ?? []).filter(b => !idsOf(b).includes(topicId))
        : [...(prev.boundaries ?? []), { id: crypto.randomUUID().toUpperCase(), title: '', topics: [topicId], shape: 'rounded', lineStyle: 'dashed' }];
      return { ...prev, boundaries };
    }));
  };

  const addSummary = (topicId: string) => {
    run(mutateSheet(prev => ({
      ...prev,
      summaries: [...(prev.summaries ?? []), {
        id: crypto.randomUUID().toUpperCase(),
        title: t('概要', 'Summary'),
        topics: [topicId],
        braceShape: 'curly',
      }],
    })));
  };

  const deleteAnnotation = useCallback((target: MindAnnotationSelection) => {
    setSelectedAnnotation(null);
    setEditingAnnotation(null);
    run(mutateSheet(prev => {
      if (target.kind === 'summary') return { ...prev, summaries: (prev.summaries ?? []).filter(s => s.id !== target.id) };
      if (target.kind === 'boundary') return { ...prev, boundaries: (prev.boundaries ?? []).filter(b => b.id !== target.id) };
      return { ...prev, relationships: (prev.relationships ?? []).filter(r => r.id !== target.id) };
    }));
  }, [mutateSheet, run]);

  const updateAnnotationTitle = useCallback((target: MindAnnotationSelection, nextTitle: string) => {
    const trimmed = nextTitle.trim();
    run(mutateSheet(prev => {
      if (target.kind === 'summary') {
        return { ...prev, summaries: (prev.summaries ?? []).map(s => s.id === target.id ? { ...s, title: trimmed || t('概要', 'Summary') } : s) };
      }
      if (target.kind === 'boundary') {
        return { ...prev, boundaries: (prev.boundaries ?? []).map(b => b.id === target.id ? { ...b, title: trimmed } : b) };
      }
      return { ...prev, relationships: (prev.relationships ?? []).map(r => r.id === target.id ? { ...r, title: trimmed } : r) };
    }));
  }, [mutateSheet, run, t]);

  const updateAnnotationColor = useCallback((target: MindAnnotationSelection, hex: string) => {
    run(mutateSheet(prev => {
      if (target.kind === 'boundary') {
        return { ...prev, boundaries: (prev.boundaries ?? []).map(b => b.id === target.id ? { ...b, borderColor: hex } : b) };
      }
      if (target.kind === 'relationship') {
        return { ...prev, relationships: (prev.relationships ?? []).map(r => r.id === target.id ? { ...r, lineColor: hex } : r) };
      }
      return { ...prev, summaries: (prev.summaries ?? []).map(s => s.id === target.id ? { ...s, lineColor: hex } : s) };
    }));
  }, [mutateSheet, run]);

  const completeRelationship = (sourceId: string, targetId: string) => {
    setLinkingFromId(null);
    if (sourceId === targetId) return;
    run(mutateSheet(prev => ({
      ...prev,
      relationships: [...(prev.relationships ?? []), {
        id: crypto.randomUUID().toUpperCase(),
        source: sourceId,
        target: targetId,
        title: '',
        lineStyle: 'dashed',
        endArrow: 'arrow',
      }],
    })));
  };

  const handleUndo = useCallback(() => {
    run(flush().then(() => state.undo()));
  }, [flush, run, state]);

  const handleRedo = useCallback(() => {
    run(flush().then(() => state.redo()));
  }, [flush, run, state]);

  const handleZoomChange = useCallback((z: number) => {
    setZoomPct(Math.round(z * 100));
  }, []);

  const togglePopover = useCallback((next: PopoverState) => {
    setPopover(prev => {
      if (!prev || prev.kind !== next.kind) return next;
      if (prev.kind === 'structure' && next.kind === 'structure' && Boolean(prev.branchOnly) !== Boolean(next.branchOnly)) {
        return next;
      }
      if ('topicId' in prev && 'topicId' in next && prev.topicId !== next.topicId) {
        return next;
      }
      return null;
    });
  }, []);

  const mindActionsRef = useRef({
    undo: handleUndo,
    redo: handleRedo,
    addChild: () => handleAddChild(selectedTopicId ?? sheet.root.id),
    remove: () => { if (selectedTopicId && selectedTopicId !== sheet.root.id) handleDeleteTopic(selectedTopicId); },
  });
  mindActionsRef.current = {
    undo: handleUndo,
    redo: handleRedo,
    addChild: () => handleAddChild(selectedTopicId ?? sheet.root.id),
    remove: () => { if (selectedTopicId && selectedTopicId !== sheet.root.id) handleDeleteTopic(selectedTopicId); },
  };
  const maskedRef = useRef(masked);
  maskedRef.current = masked;
  const editingRef = useRef(editingTopicId);
  editingRef.current = editingTopicId;

  useEffect(() => {
    const when = () => !maskedRef.current && !editingRef.current && store.current()
      && useWorkspaceStore.getState().section === 'map'
      && !useWorkspaceStore.getState().isComposing
      && useWorkspaceStore.getState().focusContext !== 'editor'
      && !isTextInput(document.activeElement)
      && !document.querySelector('[role="dialog"][aria-modal="true"]');
    const canvasFocused = () => when() && useWorkspaceStore.getState().focusContext === 'canvas';
    const registrations = [
      registerWorkspaceCommand('edit.undo', () => mindActionsRef.current.undo(), { when }),
      registerWorkspaceCommand('edit.redo', () => mindActionsRef.current.redo(), { when }),
      registerWorkspaceCommand('map.addNode', () => mindActionsRef.current.addChild(), { when }),
      registerWorkspaceCommand('map.deleteSelection', () => mindActionsRef.current.remove(), { when }),
      registerWorkspaceCommand('file.delete', () => mindActionsRef.current.remove(), { when: canvasFocused }),
      registerWorkspaceCommand('view.zoomIn', () => canvasRef.current?.zoomBy(1.15), { when }),
      registerWorkspaceCommand('view.zoomOut', () => canvasRef.current?.zoomBy(1 / 1.15), { when }),
      registerWorkspaceCommand('view.actualSize', () => canvasRef.current?.fit(), { when }),
    ];
    return () => registrations.forEach(unregister => unregister());
  }, [store]);

  const bindingTopic = popover?.kind === 'binding' ? findTopicInSheet(sheet, popover.topicId) : null;
  const bindingNodes = useMemo(() => {
    if (!bindingTopic) return [];
    const nodes = [...map.nodes];
    const collect = (topic: MindTopic) => { if (getTopicBinding(topic).kind === 'linkedNote') nodes.push(topicAsMapNode(topic)); };
    walkSheetTopics(sheet, collect);
    return nodes;
  }, [bindingTopic, map.nodes, sheet]);
  const contextTopic = popover?.kind === 'context' ? findTopicInSheet(sheet, popover.topicId) : null;
  const activeSkeleton: MindPreset = popover?.kind === 'structure' && popover.branchOnly && selectedTopic
    ? (selectedTopic.skeleton ?? sheet.skeleton)
    : sheet.skeletonKey ?? sheet.skeleton;

  return <section className="aexus-map-theme mind-workspace" aria-label={t('思维导图工作区', 'Mind Map Workspace')}>
    {!masked && <header className="mind-header">
      <div className="mind-header-title-wrap">
        <MindMapSymbol size={16} className="mind-header-icon" strokeWidth={1.75} />
        {renamingMap
          ? <MapInlineField value={map.title} label={t('脑图名称', 'Mind Map Name')}
            onCommit={title => {
              setRenamingMap(false);
              if (title && title !== map.title) {
                run(state.mutate(doc => ({
                  ...doc,
                  title,
                  mindmap: doc.mindmap ? { ...doc.mindmap, title } : doc.mindmap,
                })));
              }
            }}
            onCancel={() => setRenamingMap(false)} />
          : <span className="mind-header-title" onDoubleClick={() => setRenamingMap(true)} onClick={() => setRenamingMap(true)} title={t('点击重命名', 'Click to rename')}>{formatForDisplay(map.title)}</span>}
        <span className="mind-header-stats">
          {t(
            `${stats.topics} 节点 · ${stats.bound} 笔记`,
            `${stats.topics} ${stats.topics === 1 ? 'topic' : 'topics'} · ${stats.bound} ${stats.bound === 1 ? 'note' : 'notes'}`,
          )}
        </span>
      </div>
      <div className="mind-header-actions">
        <button type="button" className="mind-pill-btn is-primary"
          onClick={() => handleAddChild(selectedTopicId ?? sheet.root.id)}
          title={t('添加子主题 (Tab)', 'Add Subtopic (Tab)')}>
          <Plus size={13} strokeWidth={2.3} /><span>{t('子主题', 'Subtopic')}</span>
        </button>
        <button type="button" className="mind-pill-btn"
          aria-expanded={popover?.kind === 'structure' && !popover.branchOnly}
          onClick={e => togglePopover({ kind: 'structure', anchor: e.currentTarget, branchOnly: false })}
          title={t('切换骨架结构', 'Switch Structure')}>
          <LayoutGrid size={13} /><span>{t('骨架', 'Structure')}</span>
        </button>
        <button type="button" className="mind-pill-btn"
          aria-expanded={popover?.kind === 'theme'}
          onClick={e => togglePopover({ kind: 'theme', anchor: e.currentTarget })}
          title={t('主题与分支样式', 'Theme & Branch Style')}>
          <Palette size={13} /><span>{t('风格', 'Style')}</span>
        </button>
        <button type="button" className="mind-pill-btn"
          aria-expanded={popover?.kind === 'overflow'}
          onClick={e => togglePopover({ kind: 'overflow', anchor: e.currentTarget })}
          aria-label={t('更多操作', 'More actions')}>
          <MoreHorizontal size={14} />
        </button>
      </div>
    </header>}

    {masked && (
      <div className="map-workspace-empty" role="status">
        <strong>{t('正在核对笔记访问权限…', 'Checking note access…')}</strong>
        <p>{t('为保护锁定笔记内容，脑图视图已暂时隐藏。', 'The mind map is temporarily hidden while verifying note visibility.')}</p>
      </div>
    )}

    {!masked && (message || state.error || state.recovery) && (
      <div className="map-error" role="alert" data-conflict-entity={state.conflict?.entity}>
        <span>
          {state.conflict ? t('脑图已有较新版本；本地草稿已保留。 ', 'A newer mind map version exists; your local draft is retained. ') : ''}
          {message || state.error || t('本地草稿已保留，可另存为新脑图。', 'Your local draft is retained and can be saved as a new mind map.')}
        </span>
        {state.error && <>
          <button onClick={() => run(state.retry())}>{t('重试保存', 'Retry Save')}</button>
          <button onClick={() => run(state.reload())}>{t('重新载入并保留草稿', 'Reload & Retain Draft')}</button>
        </>}
        {state.recovery && onSaveRecoveryDraft && (
          <button onClick={onSaveRecoveryDraft}>{t('草稿另存为新脑图', 'Save Draft as New Map')}</button>
        )}
        {message && <button className="map-icon-button" aria-label={t('关闭提示', 'Dismiss')} onClick={() => setMessage(null)}><X size={12} /></button>}
      </div>
    )}

    <div className="mind-stage-wrap" inert={masked} style={masked ? { display: 'none' } : undefined}>
      <div className="mind-canvas-stage">
        {linkingFromId && (
          <div className="mind-linking-banner">
            <span>{t('点击目标节点以建立联系线', 'Click a target topic to connect')}</span>
            <button type="button" onClick={() => setLinkingFromId(null)}>{t('取消', 'Cancel')}</button>
          </div>
        )}
        <MindMapCanvas
          ref={canvasRef}
          sheet={displaySheet}
          layout={layout}
          selectedTopicId={selectedTopicId}
          selectedAnnotation={selectedAnnotation}
          editingTopicId={editingTopicId}
          editingInitialText={editingInitialText}
          noteTitlesByTopicId={noteTitlesByTopicId}
          linkingFromId={linkingFromId}
          onSelectTopic={id => { setSelectedTopicId(id); if (id) setSelectedAnnotation(null); }}
          onSelectAnnotation={setSelectedAnnotation}
          onDeleteAnnotation={deleteAnnotation}
          onStartEdit={(topicId, initialChar) => {
            const topic = findTopicInSheet(sheet, topicId);
            if (topic?.isRedacted) return;
            setEditingInitialText(initialChar ?? null);
            setEditingTopicId(topicId);
          }}
          onCommitEdit={handleCommitEdit}
          onCancelEdit={handleCancelEdit}
          onAddChild={handleAddChild}
          onAddSibling={handleAddSibling}
          onDeleteTopic={handleDeleteTopic}
          onToggleCollapse={handleToggleCollapse}
          onReparent={handleReparent}
          onOpenNoteForTopic={handleOpenOrBindTopicNote}
          onContextMenuTopic={(topicId, point) => setPopover({ kind: 'context', anchor: point, topicId })}
          onCompleteLink={completeRelationship}
          onCancelLink={() => setLinkingFromId(null)}
          onUndo={handleUndo}
          onRedo={handleRedo}
          onZoomChange={handleZoomChange}
        />

        {/* Signature Aexus Note Floating Bottom Dock */}
        <div className={'mind-bottom-hud' + (hasOpenPane ? ' is-compact' : '')}>
          <div className="mind-hud-pill">
            <button type="button" className="mind-hud-btn" title={t('缩小', 'Zoom Out')} onClick={() => canvasRef.current?.zoomBy(1 / 1.15)}><Minus size={13} /></button>
            {!hasOpenPane && <button type="button" className="mind-zoom-label" title={t('重置缩放', 'Reset Zoom')} onClick={() => canvasRef.current?.resetZoom()}>{zoomPct}%</button>}
            <button type="button" className="mind-hud-btn" title={t('放大', 'Zoom In')} onClick={() => canvasRef.current?.zoomBy(1.15)}><Plus size={13} /></button>
            <div className="mind-hud-sep" />
            <button type="button" className="mind-hud-btn" title={t('适应画布 (⌘0)', 'Fit to View')} onClick={() => canvasRef.current?.fit()}><MapFitSymbol size={14} /></button>
          </div>

          {selectedTopic && (
            <div className="mind-hud-pill">
              <button type="button" className="mind-hud-btn is-accent" disabled={busy}
                aria-expanded={getTopicBinding(selectedTopic).kind === 'none' ? (popover?.kind === 'binding' && popover.topicId === selectedTopic.id) : undefined}
                onClick={e => {
                  if (getTopicBinding(selectedTopic).kind !== 'none') {
                    handleOpenOrBindTopicNote(selectedTopic.id);
                  } else {
                    togglePopover({ kind: 'binding', anchor: e.currentTarget, topicId: selectedTopic.id });
                  }
                }}
                title={t('打开或绑定笔记 (⌘O)', 'Open or Bind Note (⌘O)')}>
                <FileText size={13} />
                <span>{getTopicBinding(selectedTopic).kind !== 'none'
                  ? (openTopicId === selectedTopic.id ? t('收起笔记', 'Close') : t('打开笔记', 'Open Note'))
                  : t('绑定笔记', 'Bind Note')}</span>
              </button>
              {getTopicBinding(selectedTopic).kind !== 'none' && (
                <button type="button" className="mind-hud-btn"
                  aria-expanded={popover?.kind === 'binding' && popover.topicId === selectedTopic.id}
                  onClick={e => togglePopover({ kind: 'binding', anchor: e.currentTarget, topicId: selectedTopic.id })}
                  title={t('更换或解除绑定', 'Change or Unbind Note')}>
                  <Link size={13} />
                </button>
              )}
              <div className="mind-hud-sep" />
              <button type="button" className="mind-hud-btn" onClick={() => handleAddChild(selectedTopic.id)} title={t('添加子主题 (Tab)', 'Add Subtopic (Tab)')}>
                <GitBranch size={13} />{!hasOpenPane && <span>{t('子主题', 'Child')}</span>}
              </button>
              {selectedTopic.id !== sheet.root.id && (
                <button type="button" className="mind-hud-btn" onClick={() => handleAddSibling(selectedTopic.id)} title={t('添加同级主题 (Enter)', 'Add Sibling (Enter)')}>
                  <Plus size={13} />{!hasOpenPane && <span>{t('同级', 'Sibling')}</span>}
                </button>
              )}
              <button type="button" className="mind-hud-btn"
                aria-expanded={popover?.kind === 'structure' && Boolean(popover.branchOnly)}
                onClick={e => togglePopover({ kind: 'structure', anchor: e.currentTarget, branchOnly: true })}
                title={t('分支局部骨架', 'Branch Structure')}>
                <LayoutGrid size={13} />
              </button>
              <button type="button" className="mind-hud-btn"
                aria-expanded={popover?.kind === 'annotate' && popover.topicId === selectedTopic.id}
                onClick={e => togglePopover({ kind: 'annotate', anchor: e.currentTarget, topicId: selectedTopic.id })}
                title={t('标注：外框 / 概要 / 标注 / 联系线', 'Annotate: Boundary / Summary / Callout / Link')}>
                <SquareDashed size={13} />
              </button>
              <button type="button" className="mind-hud-btn"
                aria-expanded={popover?.kind === 'color' && popover.topicId === selectedTopic.id}
                onClick={e => togglePopover({ kind: 'color', anchor: e.currentTarget, topicId: selectedTopic.id })}
                title={t('节点颜色', 'Topic Color')}>
                <span className="mind-hud-color-dot" style={{ width: 12, height: 12, borderRadius: '50%', background: selectedTopic.style?.fill || '#E5A900', border: '1px solid rgba(0,0,0,0.2)' }} />
              </button>
              {(selectedTopic.children?.length ?? 0) > 0 && (
                <button type="button" className="mind-hud-btn" onClick={() => handleToggleCollapse(selectedTopic.id)} title={t('折叠/展开分支 (⌘/)', 'Fold/Unfold Branch')}>
                  {selectedTopic.collapsed ? <ChevronRight size={14} /> : <ChevronDown size={14} />}
                </button>
              )}
              {selectedTopic.id !== sheet.root.id && (
                <button type="button" className="mind-hud-btn is-danger" onClick={() => handleDeleteTopic(selectedTopic.id)} title={t('删除节点', 'Delete Topic')}>
                  <Trash2 size={13} />
                </button>
              )}
            </div>
          )}

          {!selectedTopic && selectedAnnotation && (() => {
            const curTitle = selectedAnnotation.kind === 'summary'
              ? (sheet.summaries ?? []).find(s => s.id === selectedAnnotation.id)?.title ?? ''
              : selectedAnnotation.kind === 'boundary'
                ? (sheet.boundaries ?? []).find(b => b.id === selectedAnnotation.id)?.title ?? ''
                : (sheet.relationships ?? []).find(r => r.id === selectedAnnotation.id)?.title ?? '';
            const kindLabel = selectedAnnotation.kind === 'summary'
              ? t('概要', 'Summary')
              : selectedAnnotation.kind === 'boundary'
                ? t('外框', 'Boundary')
                : t('联系线', 'Relationship');
            return (
              <div className="mind-hud-pill">
                <span style={{ fontSize: 11.5, fontWeight: 600, padding: '0 6px', opacity: 0.8 }}>{kindLabel}</span>
                <button type="button" className="mind-hud-btn is-accent"
                  onClick={() => setEditingAnnotation({ target: selectedAnnotation, draft: curTitle })}
                  title={t('编辑标注文案', 'Edit Annotation Label')}>
                  <Pencil size={13} /><span>{t('编辑文案', 'Edit')}</span>
                </button>
                {['#D99B00', '#2563EB', '#059669', '#DC2626', '#7C3AED'].map(hex => (
                  <button key={hex} type="button" className="mind-hud-btn" title={hex} aria-label={hex}
                    onClick={() => updateAnnotationColor(selectedAnnotation, hex)}>
                    <span style={{ width: 11, height: 11, borderRadius: '50%', background: hex, display: 'inline-block' }} />
                  </button>
                ))}
                <div className="mind-hud-sep" />
                <button type="button" className="mind-hud-btn is-danger"
                  onClick={() => deleteAnnotation(selectedAnnotation)}
                  title={t('删除标注 (Delete)', 'Delete Annotation (Delete)')}>
                  <Trash2 size={13} /><span>{t('删除', 'Delete')}</span>
                </button>
              </div>
            );
          })()}

          <div className="mind-hud-pill">
            <button type="button" className="mind-hud-btn" disabled={!state.canUndo} onClick={handleUndo} title={t('撤销 (⌘Z)', 'Undo')}><Undo2 size={13} /></button>
            <button type="button" className="mind-hud-btn" disabled={!state.canRedo} onClick={handleRedo} title={t('重做 (⇧⌘Z)', 'Redo')}><Redo2 size={13} /></button>
          </div>
        </div>
      </div>

      {isMapActive && paneNode && (
        <ResizableSplit handleClass="map-split-handle" paneClass="map-note-container"
          label={t('调整笔记面板宽度', 'Resize note pane')} minimum={280} maximum={maximumSplit} savedWidth={splitWidth}
          onCommit={onSplitWidthCommit}>
          <MapNotePane
            key={bindingId(paneNode.noteBinding)}
            mapId={map.id}
            node={paneNode}
            notes={notes}
            revision={revision}
            translate={t}
            masked={masked}
            onActionNoteChange={onActionNoteChange}
            onClose={() => setOpenTopicId(null)}
            onOpenNote={onOpenNote}
            onDetachedSaved={state.registerDetached}
            onPromoteToNote={async promoted => {
              if (!openTopicId || state.current()?.id !== map.id || visibility !== mapVisibility()) return;
              onNotesChange(current => [
                ...current.filter(n => n.id.toUpperCase() !== promoted.note.id.toUpperCase()),
                projectNoteSummary(promoted.note, state.unlockedNoteTitles),
              ]);
              await state.reload(false);
            }}
            onNoteSaved={saved => {
              if (visibility === mapVisibility()) {
                onNotesChange(current => {
                  const prev = current.find(note => note.id.toUpperCase() === saved.id.toUpperCase());
                  const merged = projectNoteSummary({ ...saved, path: saved.path ?? prev?.path }, state.unlockedNoteTitles);
                  return prev
                    ? current.map(note => note.id.toUpperCase() === saved.id.toUpperCase() ? merged : note)
                    : [...current, merged];
                });
              }
            }}
          />
        </ResizableSplit>
      )}
    </div>

    {/* Structure Popover (Sheet-wide or Per-Branch Mixed Skeleton) */}
    {!masked && popover?.kind === 'structure' && (
      <MapPopover anchor={popover.anchor} onClose={() => setPopover(null)} label={t('骨架结构', 'Structure')}>
        <div className="mind-popover-grid">
          <div className="mind-popover-section">
            {popover.branchOnly ? t('当前分支骨架（混排）', 'Selected Branch Structure') : t('全局骨架结构', 'Sheet Structure')}
          </div>
          {(popover.branchOnly ? MIND_SKELETON_GROUPS : [
            ...MIND_STARTERS, ...MIND_SKELETON_GROUPS.filter(item => !MIND_STARTERS.some(start => start.key === item.key)),
          ]).map(item => (
            <button key={item.key} type="button"
              className={'mind-struct-card' + (activeSkeleton === item.key ? ' is-active' : '')}
              onClick={() => {
                const key = item.key;
                if (key !== 'block' && popover.branchOnly && selectedTopicId && selectedTopicId !== sheet.root.id) {
                  run(mutateSheet(prev => updateTopicInSheet(prev, selectedTopicId, topic => ({ ...topic, skeleton: key }))));
                } else {
                  run(mutateSheet(prev => withMindPreset(prev, key)));
                }
                setPopover(null);
              }}>
              <span>{t(item.zh, item.en)}</span>
            </button>
          ))}
          {popover.branchOnly && selectedTopic?.skeleton && (
            <button type="button" className="mind-struct-card" style={{ gridColumn: '1 / -1', justifyContent: 'center' }}
              onClick={() => {
                if (selectedTopicId) run(mutateSheet(prev => updateTopicInSheet(prev, selectedTopicId, topic => ({ ...topic, skeleton: null }))));
                setPopover(null);
              }}>
              {t('恢复跟随全局骨架', 'Inherit Sheet Structure')}
            </button>
          )}
        </div>
      </MapPopover>
    )}

    {/* Theme & Branch Style Popover */}
    {!masked && popover?.kind === 'theme' && (
      <MapPopover anchor={popover.anchor} onClose={() => setPopover(null)} label={t('主题风格', 'Theme')}>
        <div className="mind-theme-grid">
          {MIND_THEME_PRESETS.map(theme => (
            <button key={theme.id} type="button"
              className={'mind-theme-card' + (sheet.theme === theme.id ? ' is-active' : '')}
              style={{ background: theme.bg, color: theme.id === 'midnight' ? '#F8FAFC' : '#1F1D19' }}
              onClick={() => { run(mutateSheet(prev => ({ ...prev, theme: theme.id }))); setPopover(null); }}>
              <span className="mind-theme-dot" style={{ background: theme.swatch }} />
              <span>{t(theme.zh, theme.en)}</span>
            </button>
          ))}
        </div>
        <label className="mind-toggle-row">
          <span>{t('渐细有机分支', 'Tapered Branches')}</span>
          <input type="checkbox" checked={Boolean(sheet.options?.taperedBranches ?? sheet.taperedDefault)}
            onChange={e => run(mutateSheet(prev => ({
              ...prev,
              taperedDefault: e.target.checked,
              options: { ...prev.options, taperedBranches: e.target.checked },
            })))} />
        </label>
        <label className="mind-toggle-row">
          <span>{t('彩虹分支配色', 'Rainbow Branches')}</span>
          <input type="checkbox" checked={Boolean(sheet.options?.rainbow ?? sheet.options?.rainbowBranches ?? true)}
            onChange={e => run(mutateSheet(prev => {
              const { rainbowBranches: _legacy, ...rest } = prev.options ?? {};
              return { ...prev, options: { ...rest, rainbow: e.target.checked } };
            }))} />
        </label>
      </MapPopover>
    )}

    {/* Annotate Popover */}
    {!masked && popover?.kind === 'annotate' && (
      <MapPopover anchor={popover.anchor} onClose={() => setPopover(null)} label={t('标注', 'Annotate')}>
        <button className="map-menu-row" onClick={() => { toggleBoundary(popover.topicId); setPopover(null); }}>
          <SquareDashed size={14} /><span>{t('切换外框（Boundary）', 'Toggle Boundary')}</span>
        </button>
        <button className="map-menu-row" onClick={() => { addSummary(popover.topicId); setPopover(null); }}>
          <GitBranch size={14} /><span>{t('添加概要（Summary）', 'Add Summary')}</span>
        </button>
        <button className="map-menu-row" onClick={() => {
          const cur = findTopicInSheet(sheet, popover.topicId);
          setCalloutTarget({ topicId: popover.topicId, draft: cur?.callout ?? '' });
          setPopover(null);
        }}>
          <MessageSquare size={14} /><span>{t('编辑标注气泡（Callout）…', 'Edit Callout…')}</span>
        </button>
        <button className="map-menu-row" onClick={() => { setLinkingFromId(popover.topicId); setPopover(null); }}>
          <Waypoints size={14} /><span>{t('连接到其他节点（联系线）', 'Connect Relationship')}</span>
        </button>
      </MapPopover>
    )}

    {/* Color Popover */}
    {!masked && popover?.kind === 'color' && (
      <MapPopover anchor={popover.anchor} onClose={() => setPopover(null)} label={t('节点颜色', 'Topic Color')} className="map-color-popover">
        {[null, ...NODE_COLORS.map(c => c.hex)].map(hex => (
          <button key={hex || 'none'} className="map-color-swatch" title={hex || t('默认颜色', 'Default')}
            onClick={() => {
              run(mutateSheet(prev => updateTopicInSheet(prev, popover.topicId, topic => ({
                ...topic,
                style: { ...(topic.style ?? {}), fill: hex, border: hex },
              }))));
              setPopover(null);
            }}>
            {hex ? <span style={{ background: hex }} /> : <X size={15} />}
          </button>
        ))}
      </MapPopover>
    )}

    {/* Note Binding Popover (reuses MapBindingPopover identically!) */}
    {!masked && popover?.kind === 'binding' && bindingTopic && (
      <MapBindingPopover
        anchor={popover.anchor}
        node={topicAsMapNode(bindingTopic)} nodes={bindingNodes}
        notes={notes}
        busy={busy}
        translate={t}
        onChoose={choice => { void bindTopic(bindingTopic.id, choice); }}
        onClose={() => setPopover(null)}
      />
    )}

    {/* Topic Right-Click Context Menu */}
    {!masked && popover?.kind === 'context' && contextTopic && (
      <MapPopover anchor={popover.anchor} onClose={() => setPopover(null)} label={t('节点操作', 'Topic Actions')}>
        {!contextTopic.isRedacted && (
          <button className="map-menu-row" onClick={() => { setEditingTopicId(contextTopic.id); setPopover(null); }}><Pencil size={14} /><span>{t('编辑标题', 'Rename Topic')}</span></button>
        )}
        <button className="map-menu-row" onClick={() => { handleAddChild(contextTopic.id); setPopover(null); }}><Plus size={14} /><span>{t('添加子主题 (Tab)', 'Add Subtopic')}</span></button>
        {contextTopic.id !== sheet.root.id && (
          <button className="map-menu-row" onClick={() => { handleAddSibling(contextTopic.id); setPopover(null); }}><Plus size={14} /><span>{t('添加同级主题 (Enter)', 'Add Sibling')}</span></button>
        )}
        <div className="map-menu-divider" />
        {getTopicBinding(contextTopic).kind === 'none' ? <>
          <button className="map-menu-row" disabled={busy} onClick={() => { setPopover(null); void bindTopic(contextTopic.id, { kind: 'detached' }); }}><StickyNote size={14} /><span>{t('创建独立脑图笔记', 'Create Decoupled Note')}</span></button>
          <button className="map-menu-row" disabled={busy} onClick={() => { setPopover(null); void bindTopic(contextTopic.id, { kind: 'notes' }); }}><FilePlus2 size={14} /><span>{t('在 Notes 中新建笔记并绑定', 'Create & Bind Note in Notes')}</span></button>
          <button className="map-menu-row" onClick={() => setPopover({ kind: 'binding', anchor: popover.anchor, topicId: contextTopic.id })}><Link size={14} /><span>{t('绑定已有 Notes 笔记…', 'Bind Existing Note…')}</span></button>
        </> : <>
          <button className="map-menu-row" onClick={() => { setPopover(null); run(flush().then(() => setOpenTopicId(contextTopic.id))); }}><FileText size={14} /><span>{t('打开绑定笔记', 'Open Bound Note')}</span></button>
          <button className="map-menu-row is-destructive" disabled={busy} onClick={() => { setPopover(null); void bindTopic(contextTopic.id, { kind: 'none' }); }}><Link2Off size={14} /><span>{t('解除笔记绑定', 'Unbind Note')}</span></button>
        </>}
        <div className="map-menu-divider" />
        <button className="map-menu-row" onClick={() => { setLinkingFromId(contextTopic.id); setPopover(null); }}><Waypoints size={14} /><span>{t('连接到其他节点…', 'Connect Relationship…')}</span></button>
        <button className="map-menu-row" onClick={() => { toggleBoundary(contextTopic.id); setPopover(null); }}><SquareDashed size={14} /><span>{t('切换外框', 'Toggle Boundary')}</span></button>
        {contextTopic.id !== sheet.root.id && <>
          <div className="map-menu-divider" />
          <button className="map-menu-row is-destructive" onClick={() => handleDeleteTopic(contextTopic.id)}><Trash2 size={14} /><span>{t('删除节点', 'Delete Topic')}</span></button>
        </>}
      </MapPopover>
    )}

    {/* Header Overflow Menu */}
    {!masked && popover?.kind === 'overflow' && (
      <MapPopover anchor={popover.anchor} onClose={() => setPopover(null)} label={t('脑图菜单', 'Mind Map Menu')}>
        <button className="map-menu-row" onClick={() => { setPopover(null); run(openLiveCode('markdown')); }}><CodeXml size={14} /><span>{t('实时代码编辑 (Markdown / Mermaid)…', 'Live Code (Markdown / Mermaid)…')}</span></button>
        <div className="map-menu-divider" />
        <button className="map-menu-row" onClick={() => { setPopover(null); run(exportXmind()); }}><Download size={14} /><span>{t('导出为 .xmind 文件', 'Export .xmind')}</span></button>
        <button className="map-menu-row" onClick={() => { setPopover(null); run(exportSvg()); }}><Download size={14} /><span>{t('导出为 .svg 矢量图', 'Export .svg')}</span></button>
        <div className="map-menu-divider" />
        <button className="map-menu-row" onClick={() => {
          run(mutateSheet(prev => mapSheetTopics(prev, item => ({ ...item, collapsed: false }))));
          setPopover(null);
        }}><ChevronsUpDown size={14} /><span>{t('展开全部分支', 'Expand All')}</span></button>
        <button className="map-menu-row" onClick={() => {
          run(mutateSheet(prev => ({
            ...prev,
            root: {
              ...prev.root,
              collapsed: false,
              children: prev.root.children.map(c => ({ ...c, collapsed: c.children.length > 0 })),
            },
          })));
          setPopover(null);
        }}><ChevronsDownUp size={14} /><span>{t('折叠至一级分支', 'Collapse to Level 1')}</span></button>
        <button className="map-menu-row" onClick={() => { canvasRef.current?.fit(); setPopover(null); }}><MapFitSymbol size={14} /><span>{t('适应画布', 'Fit to View')}</span></button>
      </MapPopover>
    )}

    {/* Annotation Label Editor Dialog */}
    {!masked && editingAnnotation && (
      <MapDialog title={t('编辑标注', 'Edit Annotation')} className="mind-callout-dialog" onClose={() => setEditingAnnotation(null)} busy={busy}>
        <h2>{editingAnnotation.target.kind === 'summary' ? t('编辑概要文案', 'Edit Summary') : editingAnnotation.target.kind === 'boundary' ? t('编辑外框标题', 'Edit Boundary') : t('编辑联系线标签', 'Edit Relationship')}</h2>
        <div className="mind-dialog-body">
          <input data-autofocus="true" className="mind-callout-input"
            value={editingAnnotation.draft} placeholder={t('输入标注文字', 'Annotation label')}
            onChange={e => setEditingAnnotation({ ...editingAnnotation, draft: e.target.value })}
            onKeyDown={e => {
              if (e.nativeEvent.isComposing || e.keyCode === 229) return;
              if (e.key === 'Enter') {
                e.preventDefault();
                updateAnnotationTitle(editingAnnotation.target, editingAnnotation.draft);
                setEditingAnnotation(null);
              }
            }} />
        </div>
        <footer>
          <button className="map-button" disabled={busy} onClick={() => setEditingAnnotation(null)}>{t('取消', 'Cancel')}</button>
          <button className="map-button is-primary" disabled={busy} onClick={() => {
            updateAnnotationTitle(editingAnnotation.target, editingAnnotation.draft);
            setEditingAnnotation(null);
          }}>{t('保存', 'Save')}</button>
        </footer>
      </MapDialog>
    )}

    {/* Callout Editor Dialog */}
    {!masked && calloutTarget && (
      <MapDialog title={t('编辑标注气泡', 'Edit Callout')} className="mind-callout-dialog" onClose={() => setCalloutTarget(null)} busy={busy}>
        <h2>{t('编辑标注气泡', 'Edit Callout')}</h2>
        <div className="mind-dialog-body">
          <input data-autofocus="true" className="mind-callout-input"
            value={calloutTarget.draft} placeholder={t('输入简短标注（留空则移除）', 'Short callout note (leave empty to remove)')}
            onChange={e => setCalloutTarget({ ...calloutTarget, draft: e.target.value })}
            onKeyDown={e => {
              if (e.nativeEvent.isComposing || e.keyCode === 229) return;
              if (e.key === 'Enter') {
                e.preventDefault();
                const text = calloutTarget.draft.trim();
                run(mutateSheet(prev => updateTopicInSheet(prev, calloutTarget.topicId, item => ({ ...item, callout: text || null }))));
                setCalloutTarget(null);
              }
            }} />
        </div>
        <footer>
          <button className="map-button" disabled={busy} onClick={() => setCalloutTarget(null)}>{t('取消', 'Cancel')}</button>
          <button className="map-button is-primary" disabled={busy} onClick={() => {
            const text = calloutTarget.draft.trim();
            run(mutateSheet(prev => updateTopicInSheet(prev, calloutTarget.topicId, item => ({ ...item, callout: text || null }))));
            setCalloutTarget(null);
          }}>{t('保存', 'Save')}</button>
        </footer>
      </MapDialog>
    )}

    {/* Live Code (Markdown / Mermaid) Dialog */}
    {!masked && codeDialog && (
      <MapDialog title={t('脑图实时代码（Markdown / Mermaid）', 'Mind Map Live Code')} className="mind-code-dialog" onClose={() => setCodeDialog(null)} busy={busy}>
        <h2>{t('脑图实时代码（Markdown / Mermaid）', 'Mind Map Live Code')}</h2>
        <div className="mind-dialog-body mind-code-modal-body">
          <div style={{ display: 'flex', gap: 6 }}>
            <button type="button" className={'mind-pill-btn' + (codeDialog.format === 'markdown' ? ' is-primary' : '')}
              onClick={() => run(openLiveCode('markdown'))}>Markdown</button>
            <button type="button" className={'mind-pill-btn' + (codeDialog.format === 'mermaid' ? ' is-primary' : '')}
              onClick={() => run(openLiveCode('mermaid'))}>Mermaid</button>
          </div>
          <textarea data-autofocus="true" className="mind-code-textarea" value={codeDialog.text}
            onChange={e => setCodeDialog({ ...codeDialog, text: e.target.value, error: null })} />
          {codeDialog.error && <div className="mind-code-error" role="alert">{codeDialog.error}</div>}
        </div>
        <footer>
          <button className="map-button" disabled={busy} onClick={() => setCodeDialog(null)}>{t('取消', 'Cancel')}</button>
          <button className="map-button is-primary" disabled={busy} onClick={() => { void applyLiveCode(); }}>{t('应用代码', 'Apply Code')}</button>
        </footer>
      </MapDialog>
    )}

    {/* Confirm Unbind Detached Note */}
    {!masked && confirmDelete && <MapConfirmDialog
      title={t('删除主题及其全部子主题？', 'Delete this topic and its descendants?')}
      message={t(
        `将解除 ${confirmDelete.linked} 篇笔记库笔记的关联，原笔记会保留。将删除 ${confirmDelete.local} 篇 Map 独立笔记及其附件。`,
        `Notes to unlink: ${confirmDelete.linked}. Originals stay in Notes. Map-local notes to delete with attachments: ${confirmDelete.local}.`)}
      confirmLabel={t('删除主题', 'Delete topic')} translate={t} busy={busy}
      onConfirm={() => handleDeleteTopic(confirmDelete.topicId, confirmDelete.signature)}
      onClose={() => setConfirmDelete(null)} />}
    {!masked && confirmUnbind && (
      <MapConfirmDialog
        title={confirmUnbind.choice.kind === 'none' ? t('解除笔记绑定？', 'Unbind note?') : t('更改笔记绑定？', 'Change note binding?')}
        message={getTopicBinding(confirmUnbind.topic).kind === 'detachedMapNote'
          ? t('原 Map 独立笔记在失去最后一个引用时会随附件一起删除。', 'The previous Map-local note and its attachments will be deleted after the last reference is removed.')
          : t('仅解除主题关联，笔记库中的原笔记会保留。', 'Only the link will be removed. The original note stays in Notes.')}
        confirmLabel={confirmUnbind.choice.kind === 'none' ? t('解除绑定', 'Unbind') : t('替换绑定', 'Replace Binding')}
        translate={t}
        busy={busy}
        onConfirm={() => { void bindTopic(confirmUnbind.topic.id, confirmUnbind.choice, true); }}
        onClose={() => setConfirmUnbind(null)}
      />
    )}
  </section>;
}
