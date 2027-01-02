import { freeNodePosition } from './geometry';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { CodeXml, Download, FilePlus2, FileText, Link, Link2Off, MoreHorizontal, Pencil, Plus, Redo2, Search, StickyNote, Trash2, Undo2, X } from 'lucide-react';
import { MapFitSymbol, MapLayoutSymbol, MindMapSymbol, TopologySymbol } from './MapSymbols';
import { MindMapWorkspace } from './MindMapWorkspace';
import { createDefaultMindSheet, findTopicIdByNoteId } from './mindmapTypes';
import type { KeyboardEvent as ReactKeyboardEvent } from 'react';
import { primaryModifier } from '../../api';
import { formatForDisplay } from '../common/formulaDisplay';
import { useWorkspaceStore } from '../../store';
import { registerWorkspaceCommand } from '../../store/commands';
import { flushWorkspaceChanges } from '../../store/transitions';
import { MapBindingPopover } from './MapBindingPopover';
import type { BindingChoice } from './MapBindingPopover';
import { MapCanvas } from './MapCanvas';
import { ResizableSplit } from '../workspace/ResizableSplit';
import type { MapCanvasHandle } from './MapCanvas';
import { MapCodeDialog } from './MapCodeDialog';
import { MapConfirmDialog, MapDialog } from './MapDialog';
import { MapInlineField } from './MapObjects';
import { MapNotePane } from './MapNotePane';
import { MapPopover } from './MapPopover';
import type { PopoverAnchor } from './MapPopover';
import { MapSelectionActions } from './MapSelectionActions';
import { errorText, mapApi } from './mapApi';
import { acknowledgeMapFocus, subscribeMapFocus, useMapArrival } from './navigation';
import { isTextInput, useMapLanguage } from './platform';
import { bindingId, canRenameNode, newMapEdge, newMapNode, NODE_COLORS } from './types';
import type { DetachedNote, MapDocument, MapEdge, MapNode, MapSummary, MapWorkspaceProps, NoteBinding, NoteSummary, Point, Selection } from './types';
import { useMapDocument } from './useMapDocument';
import { copyMapDraft } from './mapRecovery';
import { createMapFromCode, materializeCodeNotes } from './mapCode';
import { useMapStoreGeneration, useMapStoreLease } from './storeLifetime';
import { mapVisibility, projectMap, projectNoteSummary, useMapVisibility } from './mapVisibility';
import './map.css';

type Menu =
  | { kind: 'links'; anchor: Point; targets: MapSummary[] }
  | { kind: 'context'; anchor: Point; nodeId?: string }
  | { kind: 'binding'; anchor: PopoverAnchor; nodeId: string }
  | { kind: 'color'; anchor: PopoverAnchor; selection: NonNullable<Selection> }
  | { kind: 'overflow'; anchor: PopoverAnchor };
export function MapWorkspace(props: MapWorkspaceProps = {}) {
  const generation = useMapStoreGeneration();
  return <MapWorkspaceOwner key={generation} {...props} />;
}
function MapWorkspaceOwner({ selectedId, onSelect, onOpenNote, onActionNoteChange }: MapWorkspaceProps) {
  const store = useMapStoreLease();
  const request = store.request;
  const flush = useCallback(async () => { store.assert(); await flushWorkspaceChanges(); store.assert(); }, [store]);
  const sharedId = useWorkspaceStore(state => state.selectedBySection.map);
  const revision = useWorkspaceStore(state => state.revision);
  const id = selectedId === undefined ? sharedId : selectedId;
  const state = useMapDocument(id, revision);
  const visibility = useMapVisibility();
  const t = useMapLanguage();
  const [selection, setSelection] = useState<Selection>(null);
  const [editing, setEditing] = useState<Selection>(null);
  const [openNodeId, setOpenNodeId] = useState<string | null>(null);
  const [menu, setMenu] = useState<Menu | null>(null);
  const [codeTarget, setCodeTarget] = useState<MapDocument | null>(null);
  const [importNotesOpen, setImportNotesOpen] = useState(false);
  const [importQuery, setImportQuery] = useState('');
  const [selectedImportIds, setSelectedImportIds] = useState<Set<string>>(() => new Set());
  const [importingNotes, setImportingNotes] = useState(false);
  const [codeVisibility, setCodeVisibility] = useState(visibility);
  const [renamingMap, setRenamingMap] = useState(false);
  const [confirmUnbind, setConfirmUnbind] = useState<{ node: MapNode; choice: BindingChoice | null } | null>(null);
  const bindingBusy = useRef(false);
  const [notes, setNotes] = useState<NoteSummary[]>([]);
  const [catalogVisibility, setCatalogVisibility] = useState(-1);
  const catalogReady = catalogVisibility === visibility;
  const masked = state.checkingVisibility || (visibility > 0 && !catalogReady);
  const maskedRef = useRef(masked); maskedRef.current = masked;
  const projectedNotes = useMemo(
    () => notes.map(note => projectNoteSummary(note, state.unlockedNoteTitles)),
    [notes, state.unlockedNoteTitles, t],
  );
  const map = useMemo(
    () => state.map ? (catalogReady ? projectMap(state.map, projectedNotes, state.unlockedNoteTitles) : state.map) : null,
    [state.map, projectedNotes, state.unlockedNoteTitles, catalogReady, t],
  );
  const [message, setMessage] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [splitWidth, setSplitWidth] = useState(420);
  const splitWrite = useRef<Promise<unknown> | null>(null);
  const [workspaceWidth, setWorkspaceWidth] = useState(900);
  const workspace = useRef<HTMLDivElement>(null);
  const canvas = useRef<MapCanvasHandle>(null);
  const actions = useRef({ undo: state.undo, redo: state.redo, create: () => undefined as void, remove: () => undefined as void });
  const run = useCallback((task: Promise<unknown>) => { void task.catch((cause: unknown) => { if (store.current()) setMessage(errorText(cause)); }); }, [store]);
  const selectMap = useCallback((nextId: string | null) => {
    store.assert();
    if (onSelect) onSelect(nextId);
    else useWorkspaceStore.getState().navigateTo('map', nextId);
  }, [onSelect]);
  const openNote = useCallback((noteId: string) => {
    run(flush().then(() => {
      if (onOpenNote) onOpenNote(noteId);
      else {
        useWorkspaceStore.getState().navigateTo('notes', noteId);
      }
    }));
  }, [onOpenNote, run]);
  const isMapActive = useWorkspaceStore(state => state.section === 'map');
  const [arrival, setArrival] = useMapArrival(map?.id, isMapActive && !masked && !state.loading && map?.mapKind !== 'mindmap' && map?.id === id);
  useEffect(() => {
    if (!isMapActive) {
      setMenu(null); setConfirmUnbind(null); setEditing(null); setRenamingMap(false); setCodeTarget(null);
    }
  }, [isMapActive]);
  const notesDirtyRef = useRef(true);
  const lastNotesKeyRef = useRef('');
  useEffect(() => {
    const key = `${revision}:${visibility}`;
    if (lastNotesKeyRef.current !== key) {
      lastNotesKeyRef.current = key;
      notesDirtyRef.current = true;
    }
    if (!isMapActive) return;
    if (!notesDirtyRef.current) return;
    let active = true;
    void mapApi.notes().then(result => {
      if (!active || !store.current() || visibility !== mapVisibility()) return;
      notesDirtyRef.current = false;
      setNotes(result.map(note => projectNoteSummary(note))); setCatalogVisibility(visibility);
    }).catch((cause: unknown) => { if (active && store.current() && visibility === mapVisibility()) setMessage(errorText(cause)); });
    return () => { active = false; };
  }, [revision, visibility, isMapActive, store]);
  useEffect(() => {
    if (visibility === 0) return;
    setMenu(null); setEditing(null); setConfirmUnbind(null); setMessage(null);
  }, [visibility]);
  useEffect(() => {
    setSelection(null); setEditing(null); setOpenNodeId(null); setMenu(null); setConfirmUnbind(null); setMessage(null); setCodeTarget(null); setRenamingMap(false);
  }, [id]);
  const arrivalReady = arrival && map?.nodes.some(node => node.id === arrival.nodeId);
  useEffect(() => {
    if (!arrival || !arrivalReady) return;
    setEditing(null);
    setSelection({ kind: 'node', id: arrival.nodeId });
    const frame = requestAnimationFrame(() => {
      canvas.current?.focusNode(arrival.nodeId);
      setArrival(null);
    });
    return () => cancelAnimationFrame(frame);
  }, [arrival, arrivalReady, setArrival]);
  useEffect(() => {
    const element = workspace.current;
    if (!element) return;
    const observer = new ResizeObserver(() => {
      if (element.clientWidth > 0) setWorkspaceWidth(element.clientWidth);
    });
    if (element.clientWidth > 0) setWorkspaceWidth(element.clientWidth);
    observer.observe(element);
    return () => observer.disconnect();
  }, []);
  useEffect(() => {
    let active = true;
    void request<Record<string, unknown>>('settings.get').then(settings => {
      const width = settings['aexus.map.splitNoteWidth.v1'];
      if (active && !splitWrite.current && typeof width === 'number' && Number.isFinite(width)) setSplitWidth(width);
    }).catch(() => undefined);
    return () => { active = false; };
  }, []);
  useEffect(() => {
    let active = true;
    if (!isMapActive || masked || state.loading || (id && map?.id !== id)) return;
    const unsubscribe = subscribeMapFocus(noteId => {
      // MindMapWorkspace handles local topics. A different owner still needs
      // the same navigation path when the previous view was a mind map.
      if (map?.mapKind === 'mindmap' && findTopicIdByNoteId(map.mindmap, noteId)) return;
      const targetKey = noteId.toUpperCase();
      const node = map?.nodes.find(item => bindingId(item.noteBinding)?.toUpperCase() === targetKey);
      if (node) {
        run(flush().then(() => {
          if (!active) return;
          setSelection({ kind: 'node', id: node.id }); setOpenNodeId(node.id);
          acknowledgeMapFocus(noteId); setArrival({ mapId: map!.id, nodeId: node.id });
        }));
      } else {
        run(mapApi.findByNote(noteId).then(async owner => {
          if (!active) return;
          if (!owner || owner.id === id) {
            acknowledgeMapFocus(noteId);
            return;
          }
          await flush();
          if (active) selectMap(owner.id);
        }));
      }
    });
    return () => { active = false; unsubscribe(); };
  }, [id, map, masked, isMapActive, state.loading, run, selectMap, setArrival]);

  const editSelection = (next: Selection) => {
    if (next?.kind === 'node') {
      const node = map?.nodes.find(value => value.id === next.id);
      if (!node || !canRenameNode(node)) return;
    }
    setEditing(next);
    if (next) setSelection(next);
  };
  const commitNodeTitle = (nodeId: string, title: string) => {
    setEditing(null);
    if (!title || maskedRef.current || visibility !== mapVisibility() || !store.current()) return;
    const current = state.current();
    if (!current || current.id !== id) return;
    const node = projectMap(current, projectedNotes, state.unlockedNoteTitles).nodes.find(value => value.id === nodeId);
    // mutate records history and sends a versioned write even for an unchanged document.
    if (!node || !canRenameNode(node) || title === node.title) return;
    run(state.mutate(doc => ({
      ...doc, nodes: doc.nodes.map(item => item.id === nodeId ? { ...item, title } : item),
    })));
  };
  const updateNode = (nodeId: string, patch: Partial<Pick<MapNode, 'x' | 'y' | 'colorHex'>>) => state.mutate(current => ({
    ...current, nodes: current.nodes.map(node => node.id === nodeId ? { ...node, ...patch } : node),
  }));
  const updateEdge = (edgeId: string, patch: Partial<MapEdge>) => state.mutate(current => ({
    ...current, edges: current.edges.map(edge => edge.id === edgeId ? { ...edge, ...patch } : edge),
  }));
  const createMap = async (kind: 'topology' | 'mindmap' = 'topology') => {
    setBusy(true); setMessage(null);
    try {
      await flush();
      const isChinese = t('中文', 'EN') === '中文';
      const title = kind === 'mindmap' ? t('未命名脑图', 'Untitled Mind Map') : t('未命名图谱', 'Untitled Map');
      const created = await mapApi.create(title, null, {
        mapKind: kind,
        mindmap: kind === 'mindmap' ? createDefaultMindSheet(title, isChinese) : null,
      });
      selectMap(created.id); useWorkspaceStore.getState().refresh();
    } catch (cause) { setMessage(errorText(cause)); }
    finally { setBusy(false); }
  };
  const createNode = (point: Point, sourceId?: string, link?: MapSummary) => {
    if (!map || masked || map.id !== id) return;
    const title = link?.title ?? t('新节点', 'New Node');
    run((async () => {
      if (state.current()?.id !== map.id || visibility !== mapVisibility()) return;
      const created = newMapNode(state.current()!.nodes, title, point);
      created.noteBinding = { kind: 'none' };
      if (link) created.targetMapId = link.id;
      await state.mutate(current => {
        const edges = sourceId && current.nodes.some(node => node.id === sourceId)
          ? [...current.edges, newMapEdge(sourceId, created.id)] : current.edges;
        const position = link ? point : freeNodePosition(point, current.nodes);
        return { ...current, nodes: [...current.nodes, { ...created, ...position }], edges };
      });
      if (state.current()?.id !== map.id || visibility !== mapVisibility()) return;
      setSelection({ kind: 'node', id: created.id });
      if (!link) setEditing({ kind: 'node', id: created.id });
    })());
  };
  const showLinks = async (anchor: Point) => {
    const catalog = await mapApi.list();
    if (!map || state.current()?.id !== map.id || visibility !== mapVisibility()) return;
    const targets = catalog.filter(item => item.id !== map.id)
      .sort((a, b) => Number(b.parentMapId === map.id) - Number(a.parentMapId === map.id));
    setMenu({ kind: 'links', anchor, targets });
  };
  const openLink = async (target: string) => {
    await flush();
    if (!(await mapApi.list()).some(item => item.id === target)) throw new Error(t('链接目标已删除。', 'The linked map was deleted.'));
    if (state.current()?.id === map?.id) selectMap(target);
  };
  const addAtCenter = () => {
    if (canvas.current) createNode(canvas.current.newNodePoint());
  };
  const connectNodes = (sourceId: string, targetId: string) => {
    if (!map || sourceId === targetId) return;
    const existing = map.edges.find(edge => edge.sourceNodeId === sourceId && edge.targetNodeId === targetId);
    const edge = existing ?? newMapEdge(sourceId, targetId);
    if (!existing) run(state.mutate(current => ({ ...current, edges: [...current.edges, edge] })));
    setSelection({ kind: 'edge', id: edge.id }); setEditing(null);
  };
  const selectedNode = selection?.kind === 'node' ? map?.nodes.find(node => node.id === selection.id) ?? null : null;
  const selectedEdge = selection?.kind === 'edge' ? map?.edges.find(edge => edge.id === selection.id) ?? null : null;
  const openNode = map?.nodes.find(node => node.id === openNodeId && node.noteBinding.kind !== 'none') ?? null;
  const removeSelection = async (target = selection, confirmed?: MapNode) => {
    if (!target || !map) return;
    const node = target.kind === 'node' && map.nodes.find(item => item.id === target.id);
    if (node && node.noteBinding.kind !== 'none' && !confirmed) {
      setMenu(null); setConfirmUnbind({ node, choice: null }); return;
    }
    await flush();
    if (state.current()?.id !== map.id || visibility !== mapVisibility()) return;
    if (confirmed) {
      const current = state.current()?.nodes.find(item => item.id === confirmed.id);
      setConfirmUnbind(null);
      if (!current || bindingId(current.noteBinding) !== bindingId(confirmed.noteBinding)) return;
    }
    if (target.kind === 'node') {
      await state.mutate(current => ({ ...current, nodes: current.nodes.filter(node => node.id !== target.id),
        edges: current.edges.filter(edge => edge.sourceNodeId !== target.id && edge.targetNodeId !== target.id) }));
      if (openNodeId === target.id) setOpenNodeId(null);
    } else await state.mutate(current => ({ ...current, edges: current.edges.filter(edge => edge.id !== target.id) }));
    setSelection(null); setEditing(null); setMenu(null);
  };
  const toggleNote = (nodeId: string) => {
    run(flush().then(() => setOpenNodeId(current => current === nodeId ? null : nodeId)));
  };
  const revealBoundNote = (nodeId: string) => {
    run(flush().then(() => setOpenNodeId(nodeId)));
  };
  const bind = async (node: MapNode, choice: BindingChoice, confirmed = false) => {
    if (!map || bindingBusy.current) return;
    const nodeId = node.id;
    if (choice.kind === 'existing' && node.noteBinding.kind === 'linkedNote' && node.noteBinding.noteId === choice.noteId) {
      setMenu(null); return;
    }
    if (node.noteBinding.kind !== 'none' && !confirmed) {
      setConfirmUnbind({ node, choice }); setMenu(null); return;
    }
    const validate = (current: MapDocument | null) => {
      const target = current?.nodes.find(item => item.id === nodeId);
      if (current?.id !== map.id || !target || bindingId(target.noteBinding) !== bindingId(node.noteBinding) || visibility !== mapVisibility()) {
        throw new Error(t('节点绑定已变化，请重新选择。', 'The binding changed. Please select again.'));
      }
      if (choice.kind === 'existing' && current.nodes.some(item => item.id !== nodeId && item.noteBinding.kind === 'linkedNote'
        && item.noteBinding.noteId.toUpperCase() === choice.noteId.toUpperCase())) {
        throw new Error(t('此笔记已被本图其他节点绑定，请先解除原绑定。', 'Already bound to another node in this map. Unbind it first.'));
      }
    };
    bindingBusy.current = true;
    setBusy(true); setMessage(null);
    let createdDetached: DetachedNote | null = null;
    try {
      await flush();
      validate(state.current());
      const title = node.isRedacted ? t('未命名笔记', 'Untitled Note') : node.title;
      let noteBinding: NoteBinding = { kind: 'none' };
      if (choice.kind === 'existing') noteBinding = { kind: 'linkedNote', noteId: choice.noteId };
      if (choice.kind === 'notes') {
        const created = await mapApi.createNote(title);
        validate(state.current());
        setNotes(current => [...current, projectNoteSummary(created)]);
        noteBinding = { kind: 'linkedNote', noteId: created.id };
      }
      if (choice.kind === 'detached') {
        createdDetached = await mapApi.createDetached(map.id, title);
        validate(state.current());
        state.registerDetached(createdDetached);
        noteBinding = { kind: 'detachedMapNote', mapNoteId: createdDetached.id };
      }
      await state.mutate(current => {
        validate(current);
        const visible = projectMap(current, projectedNotes, state.unlockedNoteTitles).nodes.find(item => item.id === nodeId)!;
        const rebound = { ...visible, noteBinding };
        delete rebound.isRedacted;
        return { ...current, nodes: current.nodes.map(item => item.id === nodeId ? rebound : item) };
      });
      createdDetached = null;
      if (state.current()?.id !== map.id || visibility !== mapVisibility()) return;
      setOpenNodeId(noteBinding.kind === 'none' ? null : nodeId);
      useWorkspaceStore.getState().refresh();
    } catch (cause) {
      if (createdDetached) run(state.discardCreated(createdDetached));
      if (store.current()) setMessage(errorText(cause));
    } finally {
      bindingBusy.current = false;
      setBusy(false); setMenu(null); setConfirmUnbind(null);
    }
  };
  const travelHistory = (direction: 'undo' | 'redo') => flush().then(() => direction === 'undo' ? state.undo() : state.redo());
  const autoLayout = async () => {
    if (!map) return;
    await flush();
    const current = state.current();
    if (!current || current.id !== map.id || maskedRef.current || visibility !== mapVisibility()) return;
    const result = await mapApi.layout(current);
    // The user may have dragged a node, switched maps or lost access during layout.
    if (!store.current() || state.current() !== current || maskedRef.current || visibility !== mapVisibility()) return;
    const positions = new Map(result.nodes.map(node => [node.id, node]));
    await state.mutate(current => ({ ...current, nodes: current.nodes.map(node => {
      const position = positions.get(node.id);
      return position && Number.isFinite(position.x) && Number.isFinite(position.y) ? { ...node, x: position.x, y: position.y } : node;
    }) }));
    if (state.current()?.id !== current.id || visibility !== mapVisibility()) return;
    requestAnimationFrame(() => {
      if (store.current() && state.current()?.id === current.id && visibility === mapVisibility()) canvas.current?.fit();
    });
    setMenu(null);
  };
  const openCode = async () => {
    await flush();
    const current = state.current();
    if (current && visibility === mapVisibility() && !maskedRef.current) {
      setCodeVisibility(visibility); setCodeTarget(structuredClone(projectMap(current, projectedNotes, state.unlockedNoteTitles)));
    }
  };
  const importNotesIntoMap = async () => {
    if (!map || masked || importingNotes || selectedImportIds.size === 0) return;
    setImportingNotes(true);
    try {
      await flush();
      const current = state.current();
      if (!current || current.id !== map.id || visibility !== mapVisibility()) return;
      const chosenIds = [...selectedImportIds];
      const existingByNote = new Map<string, string>();
      for (const n of current.nodes) {
        if (n.noteBinding.kind === 'linkedNote') {
          existingByNote.set(n.noteBinding.noteId.toUpperCase(), n.id);
        }
      }
      const center = canvas.current?.newNodePoint() ?? { x: 240, y: 180 };
      const addedNodes: MapNode[] = [];
      let allNodes = [...current.nodes];
      const cols = Math.max(1, Math.ceil(Math.sqrt(chosenIds.length)));
      chosenIds.forEach((noteId, idx) => {
        if (existingByNote.has(noteId.toUpperCase())) return;
        const summary = projectedNotes.find(item => item.id.toUpperCase() === noteId.toUpperCase());
        if (!summary || summary.isDeleted || summary.isRedacted) return;
        const col = idx % cols;
        const row = Math.floor(idx / cols);
        const targetPt = { x: center.x + (col - (cols - 1) / 2) * 240, y: center.y + row * 120 };
        const placed = freeNodePosition(targetPt, allNodes);
        const node = newMapNode(allNodes, summary.title || t('无标题笔记', 'Untitled Note'), placed);
        node.noteBinding = { kind: 'linkedNote', noteId: summary.id };
        addedNodes.push(node);
        allNodes = [...allNodes, node];
        existingByNote.set(summary.id.toUpperCase(), node.id);
      });
      if (!addedNodes.length) {
        setImportNotesOpen(false);
        return;
      }
      // Fetch outgoing links / backlinks of imported notes to auto-connect existing bidirectional links
      const linkReads = await Promise.allSettled(
        addedNodes.map(n => request<{ outgoingLinks?: { targetNoteId?: string }[]; backlinks?: { sourceNoteId?: string }[] }>(
          'note.get', { id: (n.noteBinding as { kind: 'linkedNote'; noteId: string }).noteId },
        )),
      );
      if (state.current()?.id !== map.id || visibility !== mapVisibility()) return;
      const existingEdgeKeys = new Set(current.edges.map(e => `${e.sourceNodeId}->${e.targetNodeId}`));
      const addedEdges: MapEdge[] = [];
      const addEdgeOnce = (srcId: string, dstId: string) => {
        if (srcId === dstId) return;
        const key = `${srcId}->${dstId}`;
        if (existingEdgeKeys.has(key)) return;
        existingEdgeKeys.add(key);
        addedEdges.push(newMapEdge(srcId, dstId));
      };
      linkReads.forEach((res, idx) => {
        if (res.status !== 'fulfilled' || !res.value) return;
        const nodeId = addedNodes[idx].id;
        for (const out of res.value.outgoingLinks ?? []) {
          const targetNodeId = out.targetNoteId ? existingByNote.get(out.targetNoteId.toUpperCase()) : undefined;
          if (targetNodeId) addEdgeOnce(nodeId, targetNodeId);
        }
        for (const back of res.value.backlinks ?? []) {
          const sourceNodeId = back.sourceNoteId ? existingByNote.get(back.sourceNoteId.toUpperCase()) : undefined;
          if (sourceNodeId) addEdgeOnce(sourceNodeId, nodeId);
        }
      });
      await state.mutate(doc => {
        const latestBound = new Set(
          doc.nodes
            .filter(n => n.noteBinding.kind === 'linkedNote')
            .map(n => (n.noteBinding as { kind: 'linkedNote'; noteId: string }).noteId.toUpperCase()),
        );
        const dedupedNodes = addedNodes.filter(n => {
          if (n.noteBinding.kind !== 'linkedNote') return true;
          const key = n.noteBinding.noteId.toUpperCase();
          if (latestBound.has(key)) return false;
          latestBound.add(key);
          return true;
        });
        const keptNodeIds = new Set([...doc.nodes.map(n => n.id), ...dedupedNodes.map(n => n.id)]);
        const dedupedEdges = addedEdges.filter(e => keptNodeIds.has(e.sourceNodeId) && keptNodeIds.has(e.targetNodeId));
        return {
          ...doc,
          nodes: [...doc.nodes, ...dedupedNodes],
          edges: [...doc.edges, ...dedupedEdges],
        };
      });
      setImportNotesOpen(false);
      setSelectedImportIds(new Set());
      setImportQuery('');
      useWorkspaceStore.getState().refresh();
      requestAnimationFrame(() => canvas.current?.fit());
    } catch (cause) {
      if (store.current()) setMessage(errorText(cause));
    } finally {
      if (store.current()) setImportingNotes(false);
    }
  };
  useEffect(() => {
    setImportNotesOpen(false);
  }, [id, masked, visibility]);
  const promoteNodeNote = async (promoted: { note: NoteSummary; map: MapDocument }) => {
    if (!map || state.current()?.id !== map.id || visibility !== mapVisibility()) return;
    setNotes(current => [
      ...current.filter(n => n.id.toUpperCase() !== promoted.note.id.toUpperCase()),
      projectNoteSummary(promoted.note, state.unlockedNoteTitles),
    ]);
    await state.reload(false);
  };

  const applyCode = async (source: string, createNew: boolean) => {
    if (!codeTarget || masked || visibility !== mapVisibility()) return;
    await flush();
    if (visibility !== mapVisibility()) return;
    const parsed = await mapApi.parseCode(source, createNew ? null : codeTarget, projectedNotes.filter(note => !note.isRedacted));
    if (visibility !== mapVisibility()) return;
    const seen = new Set<string>();
    const prior = new Map(codeTarget.nodes.map(node => [node.id, node]));
    for (const node of parsed.nodes) {
      const key = bindingId(node.noteBinding)?.toUpperCase();
      if (key && seen.has(key)) throw new Error(t('同一笔记不能绑定多个节点。', 'A note can only belong to one node per map.'));
      if (key) seen.add(key);
      const previous = !createNew ? prior.get(node.id) : undefined;
      if (previous?.targetMapId) node.targetMapId = previous.targetMapId;
      if (!key && !previous) parsed.nodeIdsNeedingDetachedNote.push(node.id);
    }
    // Resolve explicit note-id and inherited bindings before any detached note is created.
    const projected = projectMap({ ...codeTarget, nodes: parsed.nodes }, projectedNotes, state.unlockedNoteTitles);
    if (projected.nodes.some((node, index) => !canRenameNode(node) && node.title !== parsed.nodes[index]?.title)) {
      throw new Error(t('受保护的关联节点无法重命名。请先解除绑定或恢复笔记访问权限。', 'A protected linked node cannot be renamed. Unbind it or restore access to the note first.'));
    }
    if (createNew) {
      const created = await createMapFromCode(parsed, codeTarget.folderId, t('未命名图谱', 'Untitled Map'));
      selectMap(created.id);
    } else {
      const created: DetachedNote[] = [];
      const next = await materializeCodeNotes(codeTarget, parsed, note => { created.push(note); state.registerDetached(note); });
      try {
        await state.replace(next, true, codeTarget.updatedAt);
      } catch (cause) {
        await Promise.all(created.map(state.discardCreated));
        throw cause;
      }
    }
    setSelection(null); setEditing(null); setOpenNodeId(null);
    useWorkspaceStore.getState().refresh(); requestAnimationFrame(() => canvas.current?.fit());
  };
  const onCanvasKey = (event: ReactKeyboardEvent<HTMLDivElement>) => {
    if (event.nativeEvent.isComposing || event.keyCode === 229 || isTextInput(event.target)) return;
    const modifier = primaryModifier(event), key = event.key.toLowerCase();
    if (modifier && key === 'z') { event.preventDefault(); event.stopPropagation(); run(travelHistory(event.shiftKey ? 'redo' : 'undo')); }
    else if (modifier && key === 'y') { event.preventDefault(); event.stopPropagation(); run(travelHistory('redo')); }
    else if (modifier && ['+', '=', '-','0'].includes(key)) {
      event.preventDefault(); event.stopPropagation();
      if (key === '0') canvas.current?.fit(); else canvas.current?.zoom(key === '-' ? -0.15 : 0.15);
    } else if (event.key === 'Delete' || event.key === 'Backspace') { event.preventDefault(); event.stopPropagation(); run(removeSelection()); }
    else if (event.key === 'Escape') {
      event.preventDefault(); event.stopPropagation();
      if (editing) setEditing(null); else if (openNodeId) run(flush().then(() => setOpenNodeId(null))); else setSelection(null);
    } else if ((event.key === 'F2' || (event.key === 'Enter' && event.target === event.currentTarget)) && selection) { event.preventDefault(); event.stopPropagation(); editSelection(selection); }
  };
  const isMindMapRef = useRef(false);
  isMindMapRef.current = map?.mapKind === 'mindmap';
  actions.current = { undo: () => travelHistory('undo'), redo: () => travelHistory('redo'), create: addAtCenter, remove: () => run(removeSelection()) };
  useEffect(() => {
    const when = () => !isMindMapRef.current && !maskedRef.current && store.current() && useWorkspaceStore.getState().section === 'map' && !useWorkspaceStore.getState().isComposing
      && useWorkspaceStore.getState().focusContext !== 'editor' && !isTextInput(document.activeElement) && !document.querySelector('[role="dialog"][aria-modal="true"]');
    const canvasFocused = () => when() && useWorkspaceStore.getState().focusContext === 'canvas';
    const registrations = [
      registerWorkspaceCommand('edit.undo', () => actions.current.undo(), { when }),
      registerWorkspaceCommand('edit.redo', () => actions.current.redo(), { when }),
      registerWorkspaceCommand('map.addNode', () => actions.current.create(), { when }),
      registerWorkspaceCommand('map.deleteSelection', () => actions.current.remove(), { when }),
      registerWorkspaceCommand('file.delete', () => actions.current.remove(), { when: canvasFocused }),
      registerWorkspaceCommand('view.zoomIn', () => canvas.current?.zoom(0.15), { when }),
      registerWorkspaceCommand('view.zoomOut', () => canvas.current?.zoom(-0.15), { when }),
      registerWorkspaceCommand('view.actualSize', () => canvas.current?.fit(), { when }),
    ];
    return () => registrations.forEach(unregister => unregister());
  }, []);
  const bindingTitles = useMemo(() => {
    const normal = new Map(projectedNotes.map(({ id, title, path }) => [id.toUpperCase(), { title, path }]));
    const detached = new Map(state.notes.map(({ id, title }) => [id.toUpperCase(), { title }]));
    return new Map((map?.nodes ?? []).map(({ id, noteBinding }) => [id,
      noteBinding.kind === 'linkedNote' ? normal.get(noteBinding.noteId.toUpperCase())
        : noteBinding.kind === 'detachedMapNote' ? detached.get(noteBinding.mapNoteId.toUpperCase()) : undefined]));
  }, [map, projectedNotes, state.notes]);
  const maximumSplit = Math.max(280, Math.min(680, workspaceWidth * .56, workspaceWidth - 320));
  const contextNode = menu?.kind === 'context' && menu.nodeId ? map?.nodes.find(node => node.id === menu.nodeId) ?? null : null;
  const bindingNode = menu?.kind === 'binding' ? map?.nodes.find(node => node.id === menu.nodeId) ?? null : null;
  const lastOpenNodeRef = useRef<{ mapId: string; node: NonNullable<typeof openNode> } | null>(null);
  if (openNode && map) lastOpenNodeRef.current = { mapId: map.id, node: openNode };
  else if (!openNodeId || (!state.loading && map)) lastOpenNodeRef.current = null;
  useEffect(() => {
    if (!state.loading && map && openNodeId && !openNode) {
      lastOpenNodeRef.current = null;
      setOpenNodeId(null);
    }
  }, [state.loading, map, openNodeId, openNode]);
  const paneNode = openNode ?? (state.loading && openNodeId && lastOpenNodeRef.current?.mapId === (map?.id ?? id)
    ? lastOpenNodeRef.current.node : null);

  if (map && map.mapKind === 'mindmap') {
    return <section ref={workspace} className="aexus-map-theme map-workspace" data-workspace-focus="canvas" aria-label={t('思维导图', 'Mind Map')}>
      <MindMapWorkspace
        map={map}
        state={state}
        notes={projectedNotes}
        catalogReady={catalogReady}
        onNotesChange={setNotes}
        revision={revision}
        visibility={visibility}
        masked={masked}
        splitWidth={splitWidth}
        maximumSplit={maximumSplit}
        onSplitWidthCommit={width => {
          setSplitWidth(width);
          const previous = splitWrite.current ?? Promise.resolve();
          const write = previous.catch(() => undefined).then(() =>
            request('settings.update', { settings: { 'aexus.map.splitNoteWidth.v1': width } }));
          splitWrite.current = write;
          run(write);
        }}
        translate={t}
        onOpenNote={openNote}
        onActionNoteChange={onActionNoteChange}
        flush={flush}
        onSaveRecoveryDraft={() => {
          const draft = state.recovery;
          if (!draft) return;
          const safeUnlocked = !maskedRef.current && visibility === mapVisibility() ? state.unlockedNoteTitles : undefined;
          run(copyMapDraft({ ...draft, map: projectMap(draft.map, projectedNotes, safeUnlocked) }, draft.map.title + t(' 恢复副本', ' Recovered Copy')).then(async created => {
            state.clearRecovered();
            await flush();
            selectMap(created.id);
            useWorkspaceStore.getState().refresh();
          }));
        }}
      />
    </section>;
  }

  return <section ref={workspace} className="aexus-map-theme map-workspace" data-workspace-focus="canvas" aria-label={t('图谱', 'Map')}>
    {masked && <div className="map-pane-status" role="status">
      <span>{message || (state.error && !state.recovery) ? t('暂时无法确认笔记访问权限。', 'Unable to verify note access.')
        : t('正在重新核对笔记访问权限。', 'Rechecking note access.')}</span>
      <button className="map-button" type="button" onClick={() => useWorkspaceStore.getState().refresh()}>{t('重试', 'Retry')}</button>
    </div>}
    <header hidden={masked} inert={masked} style={masked ? { display: 'none' } : undefined} className="map-header"
      onContextMenu={event => {
        if (!map || isTextInput(event.target)) return;
        event.preventDefault();
        setMenu({ kind: 'overflow', anchor: { x: event.clientX, y: event.clientY } });
      }}>
      <TopologySymbol size={15} strokeWidth={1.9} className="map-accent" />
      {renamingMap && map ? <MapInlineField value={map.title} label={t('图谱名称', 'Map title')} onCancel={() => setRenamingMap(false)}
        onCommit={title => { setRenamingMap(false); if (title && title !== map.title) run(state.mutate(current => ({ ...current, title })).then(() => useWorkspaceStore.getState().refresh())); }} />
        : <strong title={map ? formatForDisplay(map.title) : undefined} onDoubleClick={() => { if (map) setRenamingMap(true); }}>{map ? formatForDisplay(map.title) || t('图谱', 'Map') : t('图谱', 'Map')}</strong>}
      {map && <span className="map-header-count">{map.nodes.length} {t('节点', map.nodes.length === 1 ? 'node' : 'nodes')} · {map.edges.length} {t('连线', map.edges.length === 1 ? 'edge' : 'edges')}</span>}
      <span className="map-header-spacer" />
      {state.saving && <span className="map-save-dot" aria-label={t('正在保存', 'Saving')} />}
      {map && <>
        <button className="map-pill is-accent" onClick={addAtCenter} title={t('在画布中央快速新建节点（双击空白处也可新建）', 'Create a new node on canvas (or double-click empty space)')}
          aria-label={t('新建节点', 'New Node')}><Plus size={11} strokeWidth={2.8} /><span>{t('新建节点', 'New Node')}</span></button>
        <button className="map-pill" onClick={() => { setSelectedImportIds(new Set()); setImportQuery(''); setImportNotesOpen(true); }}
          title={t('从笔记库勾选导入为图谱节点并自动连接双链', 'Import notes from library as nodes and auto-connect wikilinks')}
          aria-label={t('导入笔记', 'Import Notes')}><Download size={12} strokeWidth={2} /><span>{t('导入笔记', 'Import Notes')}</span></button>
        <button className="map-icon-button" onClick={() => run(openCode())} title={t('拓扑代码', 'Topology Code')} aria-label={t('拓扑代码', 'Topology Code')}><CodeXml size={15} strokeWidth={1.75} /></button>
        <button className="map-icon-button" onClick={() => run(autoLayout())} title={t('自动整理布局', 'Auto Layout')} aria-label={t('自动整理布局', 'Auto Layout')}><MapLayoutSymbol size={16} strokeWidth={1.65} /></button>
        <button className="map-icon-button" onClick={() => canvas.current?.fit()} title={t('适应画布', 'Fit to View')} aria-label={t('适应画布', 'Fit to View')}><MapFitSymbol size={14} strokeWidth={1.65} /></button>
        <button className="map-icon-button" onClick={event => { const rect = event.currentTarget.getBoundingClientRect(); setMenu({ kind: 'overflow', anchor: { x: rect.right, y: rect.bottom + 6 } }); }}
          title={t('更多操作', 'More Actions')} aria-label={t('更多操作', 'More Actions')} aria-haspopup="menu"><MoreHorizontal size={15} strokeWidth={1.75} /></button>

      </>}
    </header>
    {!masked && (message || state.error || state.recovery) && <div className="map-error" role="alert" data-conflict-entity={state.conflict?.entity}><span>{state.conflict ? t('图谱已有较新版本；本地草稿已保留。 ', 'A newer map version exists; your local draft is retained. ') : ''}{message || state.error || t('本地草稿已保留，可另存为新图谱。', 'Your local draft is retained and can be saved as a new map.')}</span>
      {state.error && map && <>
        <button onClick={() => run(state.retry())}>{t('重试保存', 'Retry Save')}</button>
        <button onClick={() => run(state.reload())}>{t('重新载入并保留草稿', 'Reload & Retain Draft')}</button>
      </>}
      {state.recovery && <button onClick={() => {
        const draft = state.recovery;
        if (!draft) return;
        const safeUnlocked = !maskedRef.current && visibility === mapVisibility() ? state.unlockedNoteTitles : undefined;
        run(copyMapDraft({ ...draft, map: projectMap(draft.map, projectedNotes, safeUnlocked) }, draft.map.title + t(' 恢复副本', ' Recovered Copy')).then(async created => {
          state.clearRecovered(); await flush(); selectMap(created.id); useWorkspaceStore.getState().refresh();
        }));
      }}>{t('草稿另存为新图谱', 'Save Draft as New Map')}</button>}
      {message && <button className="map-icon-button" onClick={() => setMessage(null)} aria-label={t('关闭提示', 'Dismiss')}><X size={12} /></button>}
    </div>}
    {state.loading && !map ? (!masked && <div className="map-workspace-empty">{t('正在载入图谱…', 'Loading map…')}</div>) : map ? <div className="map-workspace-content" inert={masked} style={masked ? { display: 'none' } : undefined}>
      {state.loading ? (!masked && <div className="map-workspace-empty">{t('正在载入图谱…', 'Loading map…')}</div>) : !masked && <MapCanvas ref={canvas} map={map} selection={selection} editing={editing} openNoteNodeId={openNodeId} translate={t} bindingTitles={bindingTitles}
        onSelect={setSelection} onEdit={editSelection}
        onRenameNode={commitNodeTitle}
        onRenameEdge={(edgeId, label) => { setEditing(null); if (map.edges.find(edge => edge.id === edgeId)?.label !== label) run(updateEdge(edgeId, { label })); }}
        onMoveNode={(nodeId, point) => run(updateNode(nodeId, point))} onCreateNode={createNode} onConnect={connectNodes}
        onOpenLink={target => run(openLink(target))} onOpenNote={toggleNote} onContext={(point, nodeId) => { if (nodeId) setSelection({ kind: 'node', id: nodeId }); setMenu({ kind: 'context', anchor: point, nodeId }); }}
        onKeyDown={onCanvasKey}>
        <MapSelectionActions node={selectedNode} edge={selectedEdge} openNoteNodeId={openNodeId} translate={t}
          onOpenNote={() => { if (selectedNode) toggleNote(selectedNode.id); }}
          onBinding={anchor => { if (selectedNode) setMenu({ kind: 'binding', anchor, nodeId: selectedNode.id }); }}
          onColor={anchor => { if (selection) setMenu({ kind: 'color', anchor, selection }); }}
          onRename={() => editSelection(selection)} onDelete={() => run(removeSelection())}
          onEdgeChange={patch => { if (selectedEdge) run(updateEdge(selectedEdge.id, patch)); }}
          onReverse={() => { if (selectedEdge) run(updateEdge(selectedEdge.id, { sourceNodeId: selectedEdge.targetNodeId, targetNodeId: selectedEdge.sourceNodeId })); }} />
      </MapCanvas>}
      {isMapActive && paneNode && <ResizableSplit handleClass="map-split-handle" paneClass="map-note-container"
        label={t('调整笔记面板宽度', 'Resize note pane')} minimum={280} maximum={maximumSplit} savedWidth={splitWidth}
        onCommit={width => {
          setSplitWidth(width);
          const previous = splitWrite.current ?? Promise.resolve();
          const write = previous.catch(() => undefined).then(() =>
            request('settings.update', { settings: { 'aexus.map.splitNoteWidth.v1': width } }));
          splitWrite.current = write;
          run(write);
        }}>
        <MapNotePane key={bindingId(paneNode.noteBinding)} mapId={map.id} node={paneNode} notes={projectedNotes} revision={revision} translate={t} masked={masked} onActionNoteChange={onActionNoteChange}
          onClose={() => { lastOpenNodeRef.current = null; setOpenNodeId(null); }} onOpenNote={openNote} onDetachedSaved={state.registerDetached}
          onPromoteToNote={promoteNodeNote}
          onNoteSaved={saved => {
            if (visibility === mapVisibility()) setNotes(current => current.map(note =>
              note.id === saved.id ? projectNoteSummary({ ...saved, path: note.path }, state.unlockedNoteTitles) : note));
          }} />
      </ResizableSplit>}
    </div> : !masked && <div className="map-workspace-empty"><TopologySymbol size={36} strokeWidth={1.2} /><h2>{t('暂无图谱或脑图', 'No Map Selected')}</h2>
      <div style={{ display: 'flex', gap: 10 }}>
        <button className="map-button is-primary" disabled={busy} onClick={() => { void createMap('topology'); }}><Plus size={15} />{t('新建图谱', 'New Map')}</button>
        <button className="map-button" disabled={busy} onClick={() => { void createMap('mindmap'); }}><MindMapSymbol size={15} />{t('新建脑图', 'New Mind Map')}</button>
      </div></div>}
    {!masked && menu?.kind === 'links' && map && <MapPopover anchor={menu.anchor} onClose={() => setMenu(null)} label={t('插入图谱链接', 'Insert Map Link')}>
      {!menu.targets.length && <p className="map-muted">{t('请先新建其他图谱或骨架。', 'Create another map or structure first.')}</p>}
      {menu.targets.map(target => <button key={target.id} className="map-menu-row" onClick={() => {
        if (canvas.current) createNode(canvas.current.newNodePoint(menu.anchor), undefined, target);
        setMenu(null);
      }}>
        {target.mapKind === 'mindmap' ? <MindMapSymbol size={14}/> : <TopologySymbol size={14}/>}
        <span>{target.parentMapId === map.id && t('子页面 · ', 'Child · ')}{target.title}</span>
      </button>)}
    </MapPopover>}
    {!masked && menu?.kind === 'binding' && bindingNode && <MapBindingPopover nodes={map?.nodes} anchor={menu.anchor} node={bindingNode} notes={projectedNotes} busy={busy} translate={t}
      onChoose={choice => { void bind(bindingNode, choice); }} onClose={() => setMenu(null)} />}
    {!masked && menu?.kind === 'color' && <MapPopover anchor={menu.anchor} onClose={() => setMenu(null)} label={t('颜色', 'Color')} className="map-color-popover">
      {[null, ...NODE_COLORS.map(color => color.hex)].map(color => <button key={color || 'none'} className="map-color-swatch"
        title={color || t('默认颜色', 'Default Color')} aria-label={color || t('默认颜色', 'Default Color')}
        onClick={() => { run(menu.selection.kind === 'node' ? updateNode(menu.selection.id, { colorHex: color }) : updateEdge(menu.selection.id, { colorHex: color })); setMenu(null); }}>
        {color ? <span style={{ background: color }} /> : <X size={15} />}
      </button>)}
    </MapPopover>}
    {!masked && (menu?.kind === 'context' || menu?.kind === 'overflow') && <MapPopover anchor={menu.anchor} onClose={() => setMenu(null)} label={t('图谱操作', 'Map Actions')}>
      {contextNode ? <>
        {canRenameNode(contextNode) && <button className="map-menu-row" onClick={() => { editSelection({ kind: 'node', id: contextNode.id }); setMenu(null); }}>
          <Pencil size={14} /><span>{t('重命名节点', 'Rename Node')}</span>
        </button>}
        {contextNode.noteBinding.kind === 'none' ? <>
          <button className="map-menu-row" disabled={busy} onClick={() => { setMenu(null); void bind(contextNode, { kind: 'detached' }); }}><StickyNote size={14} /><span>{t('创建独立 Map 笔记（与 Notes 解耦）', 'Create Decoupled Map Note')}</span></button>
          <button className="map-menu-row" disabled={busy} onClick={() => { setMenu(null); void bind(contextNode, { kind: 'notes' }); }}><FilePlus2 size={14} /><span>{t('在 Notes 中新建笔记并绑定', 'Create & Bind Note in Notes')}</span></button>
          <button className="map-menu-row" onClick={() => setMenu({ kind: 'binding', anchor: menu.anchor, nodeId: contextNode.id })}><Link size={14} /><span>{t('绑定已有 Notes 笔记…', 'Bind Existing Note…')}</span></button>
        </> : <>
          <button className="map-menu-row" onClick={() => setMenu({ kind: 'binding', anchor: menu.anchor, nodeId: contextNode.id })}><Link size={14}/><span>{t('更改绑定…', 'Change Binding…')}</span></button>
          <button className="map-menu-row" onClick={() => { revealBoundNote(contextNode.id); setMenu(null); }}><FileText size={14} /><span>{t('打开绑定笔记', 'Open Bound Note')}</span></button>
          <button className={'map-menu-row' + (contextNode.noteBinding.kind === 'detachedMapNote' ? ' is-destructive' : '')} disabled={busy}
            onClick={() => { setMenu(null); void bind(contextNode, { kind: 'none' }); }}><Link2Off size={14} /><span>{contextNode.noteBinding.kind === 'detachedMapNote'
              ? t('解除绑定并删除 Map 笔记…', 'Unbind & Delete Map Note…') : t('解除笔记绑定', 'Unbind Note')}</span></button>
        </>}
        <div className="map-menu-divider" /><button className="map-menu-row is-destructive" onClick={() => run(removeSelection({ kind: 'node', id: contextNode.id }))}><Trash2 size={14} /><span>{t('删除节点', 'Delete Node')}</span></button>
      </> : <>
        <button className="map-menu-row" onClick={() => {
          if (menu.kind === 'context' && canvas.current) createNode(canvas.current.newNodePoint(menu.anchor));
          else addAtCenter();
          setMenu(null);
        }}><Plus size={14} /><span>{t('新建节点', 'New Node')}</span></button>
        {menu.kind === 'context' && <button className="map-menu-row" onClick={() => run(showLinks(menu.anchor))}>
          <Link size={14}/><span>{t('插入图谱或脑图链接…', 'Insert Map or Mind Map Link…')}</span></button>}
        {menu.kind === 'overflow' && <>
          <button className="map-menu-row" onClick={() => { setMenu(null); void createMap(); }}><FilePlus2 size={14} /><span>{t('新建图谱', 'New Map')}</span></button>
          <button className="map-menu-row" onClick={() => { setRenamingMap(true); setMenu(null); }}><Pencil size={14} /><span>{t('重命名图谱', 'Rename Map')}</span></button>
          <div className="map-menu-divider" />
          <button className="map-menu-row" disabled={!state.canUndo} onClick={() => { run(travelHistory('undo')); setMenu(null); }}><Undo2 size={14} /><span>{t('撤销', 'Undo')}</span></button>
          <button className="map-menu-row" disabled={!state.canRedo} onClick={() => { run(travelHistory('redo')); setMenu(null); }}><Redo2 size={14} /><span>{t('重做', 'Redo')}</span></button>
        </>}
        <div className="map-menu-divider" />
        <button className="map-menu-row" onClick={() => { run(autoLayout()); setMenu(null); }}><MapLayoutSymbol size={14} /><span>{t('自动整理布局', 'Auto Layout')}</span></button>
        <button className="map-menu-row" onClick={() => { canvas.current?.fit(); setMenu(null); }}><MapFitSymbol size={14} /><span>{t('适应画布', 'Fit to View')}</span></button>
        {menu.kind === 'context' && <div className="map-menu-divider" />}
        <button className="map-menu-row" onClick={() => { run(openCode()); setMenu(null); }}><CodeXml size={14} /><span>{t('拓扑代码…', 'Topology Code…')}</span></button>
      </>}
    </MapPopover>}
    {!masked && importNotesOpen && map && (() => {
      const existingNoteIds = new Set(
        map.nodes.filter(n => n.noteBinding.kind === 'linkedNote').map(n => (n.noteBinding as { kind: 'linkedNote'; noteId: string }).noteId.toUpperCase()),
      );
      const q = importQuery.trim().toLowerCase();
      const candidates = projectedNotes.filter(n => !n.isDeleted && !n.isRedacted
        && (!q || n.title.toLowerCase().includes(q) || formatForDisplay(n.title).toLowerCase().includes(q) || (n.path ?? '').toLowerCase().includes(q)));
      const selectable = candidates.filter(n => !existingNoteIds.has(n.id.toUpperCase()));
      return <MapDialog className="map-import-dialog" title={t('导入笔记到图谱', 'Import Notes to Map')} onClose={() => { if (!importingNotes) setImportNotesOpen(false); }} busy={importingNotes}>
        <header>
          <h2>{t('导入笔记到图谱', 'Import Notes to Map')}</h2>
          <p>{t('勾选笔记库中的笔记批量创建图谱节点，并自动连接已有双向链接。', 'Select notes to place as map nodes and auto-connect existing wikilinks.')}</p>
        </header>
        <div className="map-import-dialog-body">
          <div className="map-import-search-row">
            <label className="map-import-search">
              <Search size={13} />
              <input data-autofocus="true"
                value={importQuery} onChange={e => setImportQuery(e.target.value)}
                placeholder={t('筛选笔记标题或路径…', 'Filter notes by title or path…')} />
            </label>
            <button type="button" className="map-button" disabled={!selectable.length || importingNotes} onClick={() => {
              if (selectable.every(n => selectedImportIds.has(n.id))) setSelectedImportIds(new Set());
              else setSelectedImportIds(new Set(selectable.map(n => n.id)));
            }}>
              {selectable.length > 0 && selectable.every(n => selectedImportIds.has(n.id)) ? t('取消全选', 'Clear All') : t('全选', 'Select All')}
            </button>
          </div>
          <div className="map-import-list">
            {candidates.length === 0 && <div className="map-muted">{t('没有可导入的笔记', 'No notes available to import')}</div>}
            {candidates.map(item => {
              const already = existingNoteIds.has(item.id.toUpperCase());
              const checked = selectedImportIds.has(item.id);
              return <label key={item.id} className={'map-import-row' + (already ? ' is-already' : '') + (checked ? ' is-checked' : '')}>
                <input type="checkbox" disabled={already || importingNotes} checked={already || checked} onChange={e => {
                  setSelectedImportIds(prev => {
                    const next = new Set(prev);
                    if (e.target.checked) next.add(item.id);
                    else next.delete(item.id);
                    return next;
                  });
                }} />
                <FileText size={13} style={{ flexShrink: 0 }} />
                <span className="map-import-row-title">{formatForDisplay(item.title) || t('无标题笔记', 'Untitled Note')}</span>
                {already ? <span className="map-import-row-meta">{t('已在图谱中', 'On map')}</span>
                  : item.path ? <span className="map-import-row-meta">{formatForDisplay(item.path)}</span> : null}
              </label>;
            })}
          </div>
        </div>
        <footer>
          <button type="button" className="map-button" disabled={importingNotes} onClick={() => setImportNotesOpen(false)}>{t('取消', 'Cancel')}</button>
          <button type="button" className="map-button is-primary" disabled={importingNotes || selectedImportIds.size === 0} onClick={() => { void importNotesIntoMap(); }}>
            {importingNotes ? t('导入中…', 'Importing…') : t(`导入 ${selectedImportIds.size} 篇笔记`, `Import ${selectedImportIds.size} Note${selectedImportIds.size === 1 ? '' : 's'}`)}
          </button>
        </footer>
      </MapDialog>;
    })()}
    {codeTarget && <MapCodeDialog key={codeVisibility} openedAt={codeVisibility} onReload={() => run(openCode())} masked={masked} map={codeTarget} notes={projectedNotes} translate={t} onApply={applyCode} onClose={() => setCodeTarget(null)} />}
    {!masked && confirmUnbind && <MapConfirmDialog
      title={!confirmUnbind.choice ? t('删除节点？', 'Delete node?') : confirmUnbind.choice.kind === 'none'
        ? t('解除笔记绑定？', 'Unbind note?') : t('更改笔记绑定？', 'Change note binding?')}
      message={confirmUnbind.node.noteBinding.kind === 'detachedMapNote'
        ? t('原 Map 独立笔记在失去最后一个引用时会随附件一起删除。', 'The previous Map-local note and its attachments will be deleted after the last reference is removed.')
        : t('仅解除节点关联，笔记库中的原笔记会保留。', 'Only the link will be removed. The original note stays in Notes.')}
      confirmLabel={!confirmUnbind.choice ? t('删除节点', 'Delete node') : confirmUnbind.choice.kind === 'none'
        ? t('解除绑定', 'Unbind') : t('更改绑定', 'Change binding')}
      translate={t} busy={busy}
      onConfirm={() => {
        if (confirmUnbind.choice) void bind(confirmUnbind.node, confirmUnbind.choice, true);
        else run(removeSelection({ kind: 'node', id: confirmUnbind.node.id }, confirmUnbind.node));
      }} onClose={() => setConfirmUnbind(null)} />}
  </section>;
}
export default MapWorkspace;
