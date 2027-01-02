import { useEffect, useLayoutEffect, useMemo, useRef, useState, useSyncExternalStore } from 'react';
import { formatForDisplay } from '../common/formulaDisplay';
import type { CSSProperties } from 'react';
import { AlignLeft, ChevronLeft, ChevronRight, FileText, Image, Workflow, Link2, LoaderCircle, LockKeyhole, Plus, RefreshCw, Shapes, Unlink, X } from 'lucide-react';
import { renderVectorPdf } from '../../api';
import { useResource } from '../common/useResource';
import type { NoteVisibilityInvalidation } from '../../api/visibility-events';
import { assertPadStore, padRequest as request, padStoreVersion } from './padStore';
import { useWorkspaceStore } from '../../store';
import { flushWorkspaceChanges, registerWorkspaceFlush, withWorkspaceWriteBarrier } from '../../store/transitions';
import { PadController, isFatalPadError } from './PadController';
import { PadFrame } from './PadFrame';
import { PadHeader } from './PadHeader';
import { PadToolbar } from './PadToolbar';
import { PadCanvasLinks } from './PadCanvasLinks';
import { PadCodeDiagramWorkspace } from './PadCodeDiagramWorkspace';
import { PadNotePane } from './PadNotePane';
import { PadTemplateGallery } from './PadTemplateGallery';
import type { PadBuiltInTemplateId } from './PadTemplateGallery';
import { usePadSplitWidth } from './usePadSplitWidth';
import { ResizableSplit } from '../workspace/ResizableSplit';
import { padVersion } from './padVersion';
import { PadPairNoteDialog, PadElementPicker, PadTextDialog } from './PadDialogs';
import { usePadEnvironment } from './usePadEnvironment';
import { padApi } from './padApi';
import { savePadFile } from './padFiles';
import { registerPadSession } from './padSessions';
import { usePadCommands } from './usePadCommands';
import { isPadConflict } from './padErrors';
import { isPadUnavailable, isPrivateNote, normId, numberValue, record, stringValue } from './types';
import type { DrawioMethod, PadBindingTarget, PadDiagram, PadElementBinding, NoteElementRef, PadNoteSummary, PadWorkspaceProps, Translate } from './types';
import type { OpenEntity, PadCellRef, PadElement, PairedPad } from '../../types/cross-links';
import { FloatingPanel } from '../editor/FloatingPanel';
import { makeRichText } from '../editor/model';
import './pad.css';

function PadSplitCellPicker({ diagramId, anchor, revision, busy, t, onPick, onClose }: {
  diagramId: string;
  anchor: DOMRect;
  revision: number;
  busy?: boolean;
  t: Translate;
  onPick: (cell: PadCellRef) => void;
  onClose: () => void;
}) {
  const cells = useResource<PadCellRef[]>('canvas.cells.list', { diagramId }, revision);
  return <FloatingPanel anchor={anchor} className="ax-link-picker" label={t('绑定画板节点', 'Bind to Pad Node')} onClose={onClose}>
    <strong>{t('绑定画板节点', 'Bind to Pad Node')}</strong>
    {cells.loading && <small>{t('正在读取…', 'Loading…')}</small>}
    {cells.error && <span role="alert">{cells.error}</span>}
    {cells.data && cells.data.length === 0 && <small>{t('画板中暂无可绑定形状', 'No shapes available on this Pad')}</small>}
    {cells.data?.map((item) => {
      const occupied = Boolean(item.boundElementId);
      return (
        <button type="button" key={item.pageId + ':' + item.cellId} disabled={busy} onClick={() => onPick(item)}
          title={occupied ? t(`已绑定：${item.boundElementLabel || item.boundElementId}（点击替换）`, `Already bound to: ${item.boundElementLabel || item.boundElementId} (click to replace)`) : undefined}>
          <Shapes size={13} />
          <span>{formatForDisplay(item.label) || item.cellId}</span>
          {occupied && <small style={{ marginLeft: 'auto', opacity: 0.72, fontSize: 11 }}>{t('已绑定', 'Bound')}</small>}
        </button>
      );
    })}
  </FloatingPanel>;
}

function canOpenBinding(binding: PadElementBinding) {
  return binding.elementExists || binding.noteLocked === true;
}

interface LocationTarget { diagramId: string; pageId?: string; cellId?: string; noteId?: string }
let pendingLocation: LocationTarget | null = null;
if (typeof window !== 'undefined') window.addEventListener('aexus:locate-pad', (event) => {
  const value = record((event as CustomEvent<unknown>).detail);
  if (typeof value.diagramId === 'string') pendingLocation = { diagramId: value.diagramId, pageId: stringValue(value.pageId) || undefined, cellId: stringValue(value.cellId) || undefined, noteId: stringValue(value.noteId) || undefined };
});

interface DialogState { title: string; initialValue?: string; description?: string; submitLabel: string; danger?: boolean; submit: (text: string) => Promise<void> }
interface WalkStep { pageId: string; cellId: string; plainTitle: string }

export function PadWorkspace(props: PadWorkspaceProps = {}) {
  const [generation, setGeneration] = useState(0);
  useEffect(() => {
    const replace = () => { pendingLocation = null; setGeneration((value) => value + 1); };
    window.addEventListener('aexus:store-replaced', replace);
    return () => window.removeEventListener('aexus:store-replaced', replace);
  }, []);
  return <PadWorkspaceSession key={generation} {...props}/>;
}

function PadWorkspaceSession({ selectedId, onSelect, onOpenNote, onSplitVisibilityChange, onCodeDiagramModeChange, onActionNoteChange, isActive, getTemplateFolderId }: PadWorkspaceProps) {
  const storeVersion = useRef(padStoreVersion()).current;
  const environment = usePadEnvironment();
  const { t, shortcut, dark, language } = environment;
  const section = useWorkspaceStore((store) => store.section);
  const navigationTarget = useWorkspaceStore(store => store.activeTarget);
  const selectionId = useWorkspaceStore((store) => store.selectedBySection.pad);
  const revision = useWorkspaceStore((store) => store.revision);
  const refresh = useWorkspaceStore((store) => store.refresh);
  const active = isActive ?? section === 'pad';
  const chosenId = selectedId === undefined ? selectionId : selectedId;
  const openNote = (id: string) => {
    assertPadStore(storeVersion);
    if (onOpenNote) { onOpenNote(id); return; }
    void withWorkspaceWriteBarrier(() => { assertPadStore(storeVersion); useWorkspaceStore.getState().navigateTo('notes', id); }).catch(controller.report);
  };
  const jumpToElement = (binding: PadElementBinding) => {
    assertPadStore(storeVersion);
    const { diagram, pageId, selection } = controller.getSnapshot();
    const noteId = diagram?.pairedNoteId?.trim();
    if (!diagram || !noteId || diagram.id !== binding.diagramId || normId(noteId) !== normId(binding.noteId)
      || pageId !== binding.pageId || selection.cellId !== binding.cellId || !canOpenBinding(binding)) return;
    const origin = {
      noteId, diagramId: diagram.id, diagramTitle: diagram.title,
      pageId, cellId: binding.cellId, shapeLabel: selection.plainTitle || binding.subDiagramTitle || '',
      elementId: binding.elementId,
    };
    const activeMainNoteId = controller.getSnapshot().noteId ?? noteId;
    if (controller.options.splitVisible && activeMainNoteId && normId(activeMainNoteId) === normId(binding.noteId)) {
      setSplitScrollTarget(binding.elementId);
      requestAnimationFrame(() => {
        window.dispatchEvent(new CustomEvent('aexus:editor-scroll', {
          detail: { noteId: activeMainNoteId, paragraphId: binding.elementId },
        }));
      });
      return;
    }
    if (onOpenNote) onOpenNote(noteId, origin);
    else void withWorkspaceWriteBarrier(() => {
      assertPadStore(storeVersion);
      useWorkspaceStore.getState().openNoteFromNodeFlow(noteId, origin);
    }).catch(controller.report);
  };
  const visibilityEpoch = useRef(0);
  const exportLease = () => {
    const epoch = visibilityEpoch.current;
    return () => epoch === visibilityEpoch.current && storeVersion === padStoreVersion();
  };
  const choose = (id: string | null) => { if (onSelect) onSelect(id); else useWorkspaceStore.getState().navigateTo('pad', id); };
  const [controller] = useState(() => new PadController({
    language, dark, isActive: active, onChanged: refresh, onOpenNote: openNote, onOpenPad: choose,
    onExport: (payload) => savePadFile(stringValue(payload.filename, 'canvas.drawio'), stringValue(payload.data), stringValue(payload.mimeType, 'application/xml'), payload.isBase64 === true, exportLease()),
    onExportPdf: async (payload) => {
      const current = exportLease();
      const file = await renderVectorPdf({ svgMarkup: stringValue(payload.svgMarkup), width: numberValue(payload.width), height: numberValue(payload.height), filename: stringValue(payload.filename, 'canvas.pdf'), diagramId: stringValue(payload.diagramId) || null });
      await savePadFile(file.filename, file.data, file.mimeType, file.isBase64, current);
    },
  }));
  controller.options = {
    ...controller.options,
    language,
    dark,
    isActive: active,
    onOpenNote: openNote,
    onOpenPad: choose,
    onOpenElementBinding: (cellId, pageId) => {
      const found = byCellRef.current.get(pageId + ':' + cellId);
      if (found) jumpToElement(found);
    },
    onChanged: refresh,
  };
  const state = useSyncExternalStore(controller.subscribe, controller.getSnapshot);
  const [templatesVisible, setTemplatesVisible] = useState(false);
  const [noteVisible, setNoteVisible] = useState(false);
  const [pairOpen, setPairOpen] = useState(false);
  const [placeOpen, setPlaceOpen] = useState(false);
  const [bindings, setBindings] = useState<PadElementBinding[]>([]);
  const [bindingRevision, setBindingRevision] = useState(0);
  const [splitScrollTarget, setSplitScrollTarget] = useState<string | undefined>(undefined);
  const [splitPicker, setSplitPicker] = useState<{ element: PadElement; anchor: DOMRect } | null>(null);
  const target = state.bindingTarget;
  const diagram = state.diagram;
  const padId = diagram?.padKind === 'code' ? undefined : diagram?.id;
  const pairedId = diagram?.pairedNoteId?.trim() || null;
  useEffect(() => {
    setSteps([]);
    setStepIndex(0);
    setSplitPicker(null);
    setSplitScrollTarget(undefined);
  }, [diagram?.id]);
  useEffect(() => {
    if (!noteVisible) setSplitPicker(null);
  }, [noteVisible]);
  useEffect(() => {
    setPairOpen(false);
    setPlaceOpen(false);
    controller.patch({ bindingTarget: null });
  }, [padId, state.pageId, active, state.privacyPending, controller]);
  useEffect(() => {
    if (!padId || !pairedId || !active || state.privacyPending) { setBindings([]); return; }
    let current = true;
    void padApi.listElementBindings(padId).then(rows => {
      if (current) setBindings(rows);
    }).catch(reason => { if (current) controller.report(reason); });
    return () => { current = false; };
  }, [controller, active, padId, pairedId, revision, bindingRevision, state.privacyPending]);
  const byCell = useMemo(() => {
    const owner = normId(pairedId);
    return new Map(bindings.filter(b => owner && b.diagramId === padId && normId(b.noteId) === owner)
      .map(b => [b.pageId + ':' + b.cellId, b]));
  }, [bindings, padId, pairedId]);
  const byCellRef = useRef(byCell);
  byCellRef.current = byCell;
  useEffect(() => {
    if (!active || !state.visualReady || state.privacyPending || !padId) return;
    void controller.syncElementBindings(bindings).catch(() => undefined);
  }, [active, state.visualReady, state.privacyPending, padId, state.pageId, bindings, controller]);
  const { data: catalog, invalidate: clearCatalog } = useResource<PadNoteSummary[]>(
    'note.list', { projection: 'sidebar' }, revision, noteVisible && !state.privacyPending, active,
  );
  const visibleNotes = useMemo(() => (catalog ?? []).filter(note => !isPrivateNote(note)), [catalog]);
  const isCodeDiagram = state.diagram?.padKind === 'code';
  const splitVisible = !isCodeDiagram && noteVisible && Boolean(state.diagram) && !isPadUnavailable(state.diagram);
  controller.options.splitVisible = splitVisible;
  useEffect(() => { onSplitVisibilityChange?.(splitVisible); }, [onSplitVisibilityChange, splitVisible]);
  useEffect(() => {
    if (active) onCodeDiagramModeChange?.(isCodeDiagram);
  }, [active, onCodeDiagramModeChange, isCodeDiagram]);
  const toggleSplit = () => withWorkspaceWriteBarrier(() => {
    const snapshot = controller.getSnapshot();
    if (!snapshot.diagram || snapshot.diagram.padKind === 'code' || isPadUnavailable(snapshot.diagram)) return false;
    if (!noteVisible) controller.patch({ noteId: snapshot.diagram.pairedNoteId?.trim() || null, noteDetached: false });
    setNoteVisible(visible => !visible);
    return true;
  });
  const [heatmap, setHeatmap] = useState(false);
  const [dialog, setDialog] = useState<DialogState | null>(null);
  const [bindingBusy, setBindingBusy] = useState(false);
  const [frameKey, setFrameKey] = useState(0);
  const split = usePadSplitWidth();
  const [width, setWidth] = useState(900);
  const [steps, setSteps] = useState<WalkStep[]>([]);
  const [stepIndex, setStepIndex] = useState(0);
  const root = useRef<HTMLDivElement>(null);
  const body = useRef<HTMLDivElement>(null);
  const importInput = useRef<HTMLInputElement>(null);
  const chooseImport = () => importInput.current?.click();
  useEffect(() => {
    if (!active || state.privacyPending) return;
    window.addEventListener('aexus:pad-import', chooseImport);
    return () => window.removeEventListener('aexus:pad-import', chooseImport);
  }, [active, state.privacyPending]);
  const latestChoice = useRef(chosenId);
  latestChoice.current = chosenId;

  const run = (method: DrawioMethod, args: unknown[] = []) => { void controller.run(method, args).catch(controller.report); };
  const selectTag = (tag: string, noteId: string | null, detached: boolean) => {
    void withWorkspaceWriteBarrier(() => {
      assertPadStore(storeVersion); controller.patch({ floatingNote: null });
      const store = useWorkspaceStore.getState();
      store.navigateTo('tags', detached ? null : noteId); store.setSidebarVisible(true); store.setFocusMode(false);
      requestAnimationFrame(() => { if (storeVersion === padStoreVersion()) window.dispatchEvent(new CustomEvent('aexus:select-tag', { detail: { tag } })); });
    }).catch(controller.report);
  };
  const guard = (action: () => Promise<unknown>) => { void action().catch(controller.report); };

  useLayoutEffect(() => {
    const revoke = (event: Event) => {
      visibilityEpoch.current += 1;
      clearCatalog();
      const ids = (event as CustomEvent<NoteVisibilityInvalidation>).detail?.noteIds;
      const diagram = controller.getSnapshot().diagram;
      if (body.current && diagram && !isPadUnavailable(diagram)) {
        body.current.inert = true; body.current.style.opacity = '0';
      }
      setSteps([]); setDialog(null); setBindings([]); setPairOpen(false);
      controller.revokeVisibility(ids);
    };
    window.addEventListener('aexus:note-visibility-invalidated', revoke);
    return () => window.removeEventListener('aexus:note-visibility-invalidated', revoke);
  }, [controller, clearCatalog]);

  useLayoutEffect(() => {
    if (body.current && !state.privacyPending) { body.current.inert = false; body.current.style.opacity = ''; }
  }, [state.privacyPending, state.visibilityRevision]);

  useEffect(() => {
    const unregister = registerWorkspaceFlush(controller.flush);
    const unregisterSession = registerPadSession(controller);
    const replace = () => { controller.invalidate(); };
    window.addEventListener('aexus:store-replaced', replace);
    return () => { window.removeEventListener('aexus:store-replaced', replace); unregisterSession(); unregister(); void Promise.resolve(controller.flush()).catch(controller.report); };
  }, [controller]);

  useLayoutEffect(() => {
    controller.setActiveView(active);
    if (!active) {
      setDialog(null);
      setTemplatesVisible(false);
      if (controller.getSnapshot().bindingTarget) {
        controller.patch({ bindingTarget: null });
      }
    }
  }, [controller, active]);

  const syncStateRef = useRef<{ controller: PadController; key: string; dirty: boolean } | null>(null);
  const catalogLoadedRef = useRef(false);
  useEffect(() => {
    const syncKey = `${revision}:${state.visibilityRevision}`;
    const prev = syncStateRef.current;
    if (!prev || prev.controller !== controller || prev.key !== syncKey) {
      syncStateRef.current = { controller, key: syncKey, dirty: true };
    }
    if (!active) return;
    let cancelled = false;
    void (async () => {
      const needsCatalog = !catalogLoadedRef.current || Boolean(syncStateRef.current?.dirty);
      let catalog = controller.getSnapshot().catalog;
      if (needsCatalog) {
        catalog = await controller.refreshCatalog();
        if (cancelled) return;
        catalogLoadedRef.current = true;
      }
      const desired = latestChoice.current;
      const latest = desired ? catalog.find(item => item.id === desired) : undefined;
      if (desired && latest) {
        const current = controller.getSnapshot().diagram;
        // Notes can change a pairing while the mounted Pad is hidden. A new
        // write token must travel with the full diagram, never a list summary.
        const currentNote = normId(current?.pairedNoteId);
        const latestNote = normId(latest.pairedNoteId);
        if (current?.id === desired && 'pairedNoteId' in latest && currentNote !== latestNote
          && padVersion(latest) >= padVersion(current)) {
          await controller.open(desired, true);
        } else {
          if (current?.id === desired && currentNote && currentNote === latestNote
            && latest.pairedNoteTitle !== current.pairedNoteTitle) {
            controller.patch({ diagram: { ...current, pairedNoteTitle: latest.pairedNoteTitle } });
          }
          await controller.open(desired);
        }
      } else if (desired && catalogLoadedRef.current) {
        const fallback = catalog[0]?.id ?? null;
        choose(fallback);
        await controller.open(fallback);
      } else if (!desired) {
        if (!controller.getSnapshot().diagram && selectedId === undefined && catalog[0]) {
          await controller.open(catalog[0].id);
          choose(catalog[0].id);
        } else if (controller.getSnapshot().diagram && selectedId !== undefined) {
          await controller.open(null);
        }
      }
      if (!cancelled && needsCatalog) {
        if (controller.getSnapshot().visualReady) await controller.refreshNotes();
        if (!cancelled && syncStateRef.current?.controller === controller && syncStateRef.current.key === syncKey) {
          syncStateRef.current.dirty = false;
        }
      }
    })().catch((reason: unknown) => {
      if (!cancelled && latestChoice.current === chosenId) controller.report(reason);
    });
    return () => { cancelled = true; };
  }, [active, chosenId, revision, state.privacyPending, state.visibilityRevision, controller]);
  useEffect(() => {
    const target = navigationTarget;
    if (!active || !['pad', 'drawio'].includes(target.section) || !target.id || target.id !== chosenId) return;
    const subId = target.subId || '';
    const splitAt = subId.indexOf(':');
    const pageId = target.pageId || (splitAt > 0 ? subId.slice(0, splitAt) : undefined);
    const cellId = splitAt > 0 && subId.startsWith(pageId + ':') ? subId.slice(splitAt + 1) : subId;
    if (cellId || target.nodeFlowOrigin) {
      void controller.locate(target.id, cellId ? { pageId, cellId } : target.nodeFlowOrigin!).catch(controller.report);
    }
  }, [active, chosenId, navigationTarget, controller]);
  useEffect(() => { void controller.applyPreferences().catch(controller.report); }, [controller, language, dark]);
  useEffect(() => { if (state.noteReveal > 0) setNoteVisible(true); }, [state.noteReveal]);

  useEffect(() => {
    const locate = () => {
      if (!pendingLocation) return;
      const target = pendingLocation; pendingLocation = null;
      // The shell already navigated. Selecting again would drop page/cell context
      // and append a second history entry for the same document.
      const current = useWorkspaceStore.getState().activeTarget;
      if (current.section !== 'pad' || current.id !== target.diagramId || current.subId) return;
      void controller.locate(target.diagramId, target).catch(controller.report);
    };
    window.addEventListener('aexus:locate-pad', locate);
    locate();
    return () => window.removeEventListener('aexus:locate-pad', locate);
  }, [controller]);

  useLayoutEffect(() => {
    const element = root.current;
    if (!element) return;
    let frame = 0;
    const observer = new ResizeObserver(([entry]) => {
      cancelAnimationFrame(frame);
      const value = entry?.contentRect.width;
      if (value > 0) frame = requestAnimationFrame(() => setWidth(value));
    });
    observer.observe(element);
    return () => {
      observer.disconnect();
      cancelAnimationFrame(frame);
    };
  }, []);

  const lastRefitStateRef = useRef<{ base: string; panels: string } | null>(null);
  useEffect(() => {
    if (!active || !state.visualReady) return;
    const base = `${state.diagram?.id ?? ''}:${state.frameRevision}`;
    const panels = `${noteVisible ? 1 : 0}`;
    if (!lastRefitStateRef.current || lastRefitStateRef.current.base !== base) {
      lastRefitStateRef.current = { base, panels };
      return;
    }
    if (lastRefitStateRef.current.panels === panels) return;
    const timer = window.setTimeout(() => {
      lastRefitStateRef.current = { base, panels };
      const snap = controller.getSnapshot();
      if (!snap.visualReady || snap.loading || snap.privacyPending || isFatalPadError(snap)) return;
      void controller.run('performCommand', ['refitCanvas']).catch(() => undefined);
    }, 140);
    return () => window.clearTimeout(timer);
  }, [noteVisible, active, state.visualReady, state.diagram?.id, state.frameRevision, controller]);

  const createDiagram = () => setDialog({ title: t('新建画板', 'New Pad'), initialValue: t('未命名画板', 'Untitled Pad'), submitLabel: t('创建', 'Create'), submit: async (title) => { const diagram = await controller.create(title); choose(diagram.id); } });
  const rename = () => { if (state.diagram) setDialog({ title: t('重命名画板', 'Rename Pad'), initialValue: state.diagram.title, submitLabel: t('保存', 'Save'), submit: (title) => controller.update({ title }) }); };
  usePadCommands(controller, active, createDiagram, toggleSplit);
  const closeBinding = () => { setPairOpen(false); controller.patch({ bindingTarget: null }); };
  const changePair = (noteId: string | null, clearBindings: boolean) => withWorkspaceWriteBarrier(async () => {
    assertPadStore(storeVersion);
    const owner = controller.getSnapshot().diagram;
    if (!owner || owner.id !== padId || normId(owner.pairedNoteId) !== normId(pairedId)
      || !controller.options.isActive || controller.getSnapshot().privacyPending) throw new Error(t('画板已更改', 'Pad changed'));
    const { diagram: saved } = await padApi.setPair(owner.id, noteId, { clearBindings, expectedUpdatedAt: padVersion(owner) });
    const current = controller.getSnapshot();
    if (current.diagram?.id !== owner.id) return;
    controller.patch({ diagram: saved, catalog: current.catalog.map(item => item.id === saved.id ? saved : item),
      noteId: saved.pairedNoteId?.trim() || null, noteDetached: false });
    setBindings([]);
    setPairOpen(false);
    // When pairing was requested from a shape, keep its page/cell target
    // so the element picker can continue the same action.
    refresh();
  });
  const changeBinding = (cell: PadBindingTarget, element?: NoteElementRef) => withWorkspaceWriteBarrier(async () => {
    assertPadStore(storeVersion);
    const current = controller.getSnapshot();
    if (!padId || !pairedId || current.diagram?.id !== padId || normId(current.diagram.pairedNoteId) !== normId(pairedId)
      || current.pageId !== cell.pageId || current.privacyPending || !controller.options.isActive) {
      throw new Error(t('画板或配对已更改，请重新选择。', 'The Pad or pairing changed. Select the shape again.'));
    }
    setBindingBusy(true);
    try {
      const previous = byCell.get(cell.pageId + ':' + cell.cellId);
      const saved = element ? await padApi.setElementBinding({
        diagramId: padId, pageId: cell.pageId, cellId: cell.cellId, cellLabel: cell.plainTitle,
        subDiagramId: cell.aexusLinkTarget ?? null, noteId: pairedId, elementKind: element.elementKind,
        elementId: element.elementId, elementLabel: element.label || element.preview,
      }) : null;
      if (!element && previous) await padApi.deleteElementBinding({ id: previous.id });
      if (controller.getSnapshot().diagram?.id !== padId) return;
      setBindings(rows => [...rows.filter(b => b.pageId !== cell.pageId || b.cellId !== cell.cellId), ...(saved ? [saved] : [])]);
      setBindingRevision(value => value + 1);
      refresh();
    } finally { setBindingBusy(false); }
  });
  const { selection } = state;
  const cell = selection.selectionCount === 1 && selection.cellId && selection.isVertex ? {
    cellId: selection.cellId, pageId: state.pageId, plainTitle: selection.plainTitle,
    aexusLinkTarget: selection.aexusLinkTarget,
  } : null;
  const binding = cell && byCell.get(cell.pageId + ':' + cell.cellId);
  const bindingLabel = binding?.noteLocked ? t('已锁定笔记', 'Locked Note')
    : binding?.elementExists ? formatForDisplay(binding.elementLabel || t('笔记元素', 'Note element')) : t('元素已移除', 'Missing element');
  const bind = () => controller.patch({ bindingTarget: cell });
  const bindingControls = cell && <>
    {cell.aexusLinkTarget && <button type="button" className="ax-xview-chip" onClick={() => controller.openCanvasLink(cell.aexusLinkTarget!)}>
      <Workflow size={13}/>{t('打开子图', 'Open Sub-Diagram')}</button>}
    {binding ? <>
      <button type="button" className="ax-xview-chip" disabled={!canOpenBinding(binding)} title={bindingLabel} onClick={() => jumpToElement(binding)}>
        {binding.noteLocked ? <LockKeyhole size={13}/> : binding.elementKind === 'image' ? <Image size={13}/> : <AlignLeft size={13}/>}
        <span>{bindingLabel}</span>
      </button>
      <button type="button" className="pad-binding-chip" disabled={bindingBusy} title={t('更换绑定元素', 'Rebind…')} onClick={bind}><Link2 size={13}/>{t('更换', 'Rebind…')}</button>
      <button type="button" className="pad-binding-chip" disabled={bindingBusy} title={t('解除绑定', 'Unbind')} onClick={() => guard(() => changeBinding(cell))}><Unlink size={13}/></button>
    </> : <button type="button" className="pad-binding-chip is-accent" disabled={bindingBusy} onClick={bind}>
      <Link2 size={13}/>{pairedId ? t('绑定笔记元素', 'Bind Note Element') : t('先配对笔记', 'Pair Note to Bind')}</button>}
  </>;
  const walkthroughRef = useRef<HTMLDivElement>(null);
  const walkthroughActive = steps.length > 0;
  const hasBindingTarget = Boolean(state.bindingTarget);
  useEffect(() => {
    if (!active || (!walkthroughActive && !hasBindingTarget)) return;
    let frame = 0;
    if (walkthroughActive) {
      frame = requestAnimationFrame(() => walkthroughRef.current?.focus({ preventScroll: true }));
    }
    const onEscape = (event: KeyboardEvent) => {
      if (event.defaultPrevented || event.isComposing || event.keyCode === 229 || event.key !== 'Escape') return;
      const targetEl = event.target instanceof Element ? event.target : null;
      if (targetEl?.closest('input, textarea, [contenteditable="true"], [role="dialog"], [role="alertdialog"], [role="menu"]')) return;
      if (document.querySelector('[aria-modal="true"]')) return;
      event.preventDefault();
      event.stopPropagation();
      setSteps([]);
      controller.patch({ bindingTarget: null });
    };
    window.addEventListener('keydown', onEscape, true);
    return () => {
      if (frame) cancelAnimationFrame(frame);
      window.removeEventListener('keydown', onEscape, true);
    };
  }, [active, walkthroughActive, hasBindingTarget, controller]);
  const startWalkthrough = async () => {
    if (steps.length) { setSteps([]); return; }
    const result = await controller.run('getTopologicalWalkthroughSteps');
    const items = Array.isArray(result) ? result : record(result).steps;
    if (!Array.isArray(items) || !items.length) throw new Error(t('请先在画布中添加节点。', 'Add nodes to the canvas first.'));
    const next = items.map((item: unknown) => { const value = record(item); return { pageId: stringValue(value.pageId), cellId: stringValue(value.cellId), plainTitle: stringValue(value.plainTitle) }; });
    setSteps(next); setStepIndex(0); await controller.run('focusAndSelectCell', [next[0].pageId, next[0].cellId, 820]);
    requestAnimationFrame(() => walkthroughRef.current?.focus({ preventScroll: true }));
  };
  const walkTo = (index: number) => guard(async () => {
    const step = steps[index]; if (!step) return;
    await withWorkspaceWriteBarrier(async () => {
      setStepIndex(index); await controller.run('focusAndSelectCell', [step.pageId, step.cellId, 820]);
    });
  });
  const synthesize = async () => withWorkspaceWriteBarrier(async () => {
    assertPadStore(storeVersion);
    const currentDiagram = controller.getSnapshot().diagram; if (!currentDiagram) return;
    const note = await request<PadNoteSummary>('canvas.compileToNote', { id: currentDiagram.id });
    if (!currentDiagram.pairedNoteId?.trim()) {
      const latest = await padApi.get(currentDiagram.id);
      const { diagram: saved } = await padApi.setPair(currentDiagram.id, note.id, { clearBindings: false, expectedUpdatedAt: padVersion(latest) });
      const snap = controller.getSnapshot();
      if (snap.diagram?.id === currentDiagram.id) {
        controller.patch({ diagram: saved, catalog: snap.catalog.map(item => item.id === saved.id ? saved : item), noteId: note.id, noteDetached: false });
      }
    } else {
      controller.patch({ noteId: note.id, noteDetached: false });
    }
    await controller.refreshNotes(); setNoteVisible(true);
    refresh();
  });
  const codeDraftActionsRef = useRef<{ getDraft: () => Partial<PadDiagram>; clearDirty: (resetToDiagram?: boolean) => void } | null>(null);
  const importDiagram = async (file: File) => {
    if (file.size > 10 * 1024 * 1024) {
      throw new Error(t('画布文件超过 10 MB 大小限制。', 'Canvas file exceeds the 10 MB size limit.'));
    }
    const content = await file.text();
    assertPadStore(storeVersion);
    await flushWorkspaceChanges();
    assertPadStore(storeVersion);
    await request('canvas.xml.decode', { xml: content });
    const folderId = await getTemplateFolderId?.();
    assertPadStore(storeVersion);
    const diagram = await request<PadDiagram>('canvas.create', {
      title: file.name.replace(/\.[^.]+$/, '') || t('导入的画板', 'Imported Pad'),
      folderId, xmlContent: content, icon: 'square.and.arrow.down', autoBindNewNodes: false, syncEdgesToNoteLinks: false,
    });
    await controller.refreshCatalog(); await controller.open(diagram.id); choose(diagram.id); refresh();
  };

  const createFromTemplate = (name: PadBuiltInTemplateId, createLinkedNotes = false) => withWorkspaceWriteBarrier(async () => {
    assertPadStore(storeVersion);
    const folderId = name === 'blankCanvas' ? undefined : await getTemplateFolderId?.();
    assertPadStore(storeVersion);
    const diagram = await request<PadDiagram>('canvas.template.create', {
      name, folderId, createLinkedNotes, language: language === 'zh' ? 'zhHans' : 'en', isDark: dark,
    });
    await controller.refreshCatalog(); await controller.open(diagram.id); choose(diagram.id);
    await controller.refreshNotes();
    refresh();
  });

  const unavailable = isPadUnavailable(state.diagram);
  const splitMaximum = Math.min(640, Math.max(320, width - 389), Math.max(320, width * 0.45));
  const narrow = width < 760;
  const mainNoteId = state.noteId ?? pairedId;
  const splitPairedPad: PairedPad | null = useMemo(() => {
    if (!diagram || diagram.padKind === 'code' || !mainNoteId || normId(diagram.pairedNoteId) !== normId(mainNoteId)) return null;
    return {
      id: diagram.id,
      title: diagram.title,
      icon: diagram.icon ?? '',
      accentHex: diagram.accentHex ?? '#C68A12',
      nodeCount: diagram.nodeCount,
      subDiagramCount: typeof diagram.subDiagramCount === 'number' ? diagram.subDiagramCount : 0,
    };
  }, [diagram, mainNoteId]);
  const openEntityFromSplit: OpenEntity = (id, kind, subId) => {
    if ((kind === 'drawio' || kind === 'pad' || kind === 'drawioDiagram') && id === diagram?.id) {
      const splitAt = subId?.indexOf(':') ?? -1;
      const pId = splitAt > 0 ? subId!.slice(0, splitAt) : undefined;
      const cId = splitAt > 0 ? subId!.slice(splitAt + 1) : subId;
      void controller.locate(id, cId ? { pageId: pId, cellId: cId } : {}).catch(controller.report);
      return;
    }
    void withWorkspaceWriteBarrier(() => {
      assertPadStore(storeVersion);
      const sectionMap: Record<string, 'notes' | 'pad' | 'map' | 'pages'> = {
        notes: 'notes', note: 'notes',
        drawio: 'pad', pad: 'pad', drawioDiagram: 'pad',
        map: 'map', mindmap: 'map', mindMap: 'map',
        database: 'pages', pages: 'pages', workspaceDatabase: 'pages', blockPage: 'pages',
      };
      useWorkspaceStore.getState().navigateTo(sectionMap[kind] ?? 'notes', id, subId ? { subId } : undefined);
    }).catch(controller.report);
  };
  const createAndPairNote = () => guard(() => withWorkspaceWriteBarrier(async () => {
    assertPadStore(storeVersion);
    const owner = controller.getSnapshot().diagram;
    if (!owner || owner.padKind === 'code') return;
    const title = owner.title?.trim() || t('未命名笔记', 'Untitled Note');
    const created = await request<PadNoteSummary>('note.create', {
      title,
      folderId: owner.folderId ?? null,
      document: { schemaVersion: 1, segments: [makeRichText(title, 'title')] },
    });
    assertPadStore(storeVersion);
    const { diagram: saved } = await padApi.setPair(owner.id, created.id, { clearBindings: false, expectedUpdatedAt: padVersion(owner) });
    const current = controller.getSnapshot();
    if (current.diagram?.id !== owner.id) return;
    controller.patch({
      diagram: saved,
      catalog: current.catalog.map(item => item.id === saved.id ? saved : item),
      noteId: created.id,
      noteDetached: false,
    });
    setBindings([]);
    refresh();
  }));
  const bannerError = state.writeError || state.error;
  const bannerFailure = state.writeFailure ?? state.failure;
  const showBlankGuide = Boolean(state.diagram && state.diagram.nodeCount === 0 && !unavailable &&
    state.visualReady && !state.loading && !bannerError && !state.liveCanvasHasNodes &&
    state.selection.selectionCount === 0 && !steps.length);

  const fatalError = isFatalPadError(state);
  const saveCodeConflictCopy = async () => {
    const override = codeDraftActionsRef.current?.getDraft();
    const copy = await controller.saveConflictCopy(override, () => {
      codeDraftActionsRef.current?.clearDirty();
    });
    choose(copy.id);
  };
  const discardCodeFailed = async () => {
    const retryTarget = chosenId;
    codeDraftActionsRef.current?.clearDirty(true);
    const outcome = await controller.discardFailedWrite(retryTarget);
    if (outcome === 'missing' && latestChoice.current === retryTarget) {
      choose(controller.getSnapshot().catalog[0]?.id ?? null);
    }
  };

  return <div ref={root} className={`pad-workspace ${narrow ? 'pad-narrow' : ''}`} style={{ '--pad-accent': state.diagram?.accentHex || '#C68A12' } as CSSProperties} data-active={active} data-workspace-focus="canvas" onKeyDown={(event) => {
    if (!active || event.nativeEvent.isComposing || event.keyCode === 229 || event.target instanceof HTMLInputElement || event.target instanceof HTMLTextAreaElement || (event.target instanceof HTMLElement && event.target.isContentEditable)) return;
    const primary = environment.isMac ? event.metaKey : event.ctrlKey;
    if (primary && event.key.toLowerCase() === 's') { event.preventDefault(); guard(flushWorkspaceChanges); }
    if (!isCodeDiagram && event.key === 'Escape') { setSteps([]); controller.patch({ bindingTarget: null }); }
  }}>
    {!isCodeDiagram && <PadHeader controller={controller} state={state} t={t} shortcut={shortcut} noteVisible={noteVisible} heatmap={heatmap} walkthrough={steps.length > 0}
      onPair={() => setPairOpen(true)} onOpenNote={openNote} onPlace={() => setPlaceOpen(true)}
      onCreate={createDiagram} onRename={rename} onImport={chooseImport}
      onNote={() => guard(toggleSplit)}
      onHeatmap={() => { const next = !heatmap; setHeatmap(next); controller.notes.heatmap = next; guard(() => controller.applyPreferences()); }}
      onWalkthrough={() => guard(startWalkthrough)} onSynthesize={() => guard(synthesize)} run={run}/>}
    <input ref={importInput} type="file" accept=".drawio,.xml" className="pad-file-input" aria-label={t('导入画布文件', 'Import canvas file')} onChange={(event) => { const file = event.target.files?.[0]; event.target.value = ''; if (file) guard(() => importDiagram(file)); }}/>
    {bannerError && (isCodeDiagram ? <div className="pad-error-banner" data-fatal={fatalError || undefined} role="alert">
      <span>{bannerError}</span>
      {!isPadConflict(bannerFailure) && <button type="button" onClick={() => { const retryTarget = chosenId; guard(async () => { try { const outcome = await controller.retry(retryTarget); if (outcome === 'stale' || latestChoice.current !== retryTarget) return; if (outcome === 'missing') { choose(controller.getSnapshot().catalog[0]?.id ?? null); } } catch (reason) { if (latestChoice.current === retryTarget) throw reason; } }); }}><RefreshCw size={13}/>{t('重试', 'Retry')}</button>}
      {isPadConflict(bannerFailure) && <button type="button" onClick={() => guard(saveCodeConflictCopy)}>{t('草稿另存为副本', 'Save draft as a copy')}</button>}
      {Boolean(state.writeFailure) && <button type="button" onClick={() => guard(discardCodeFailed)}>{t('放弃草稿并重载', 'Discard & Reload')}</button>}
      {!fatalError && !state.writeFailure && <button type="button" aria-label={t('关闭提示', 'Dismiss')} onClick={() => controller.patch({ error: '', failure: null })}><X size={13}/></button>}
    </div> : <div className="pad-error-banner" data-fatal={fatalError || undefined} role="alert"><span>{bannerError}</span><button type="button" onClick={() => { const retryTarget = chosenId; guard(async () => { if (state.privacyPending) { controller.retryVisibility(); } else if (!state.engineReady) { controller.patch({ error: '', failure: null }); setFrameKey((value) => value + 1); } else { try { const outcome = await controller.retry(retryTarget); if (outcome === 'stale' || latestChoice.current !== retryTarget) return; if (outcome === 'missing') { choose(controller.getSnapshot().catalog[0]?.id ?? null); } } catch (reason) { if (latestChoice.current === retryTarget) throw reason; } } }); }}><RefreshCw size={13}/>{t('重试', 'Retry')}</button>{!state.privacyPending && isPadConflict(bannerFailure) && <button type="button" onClick={() => guard(async () => { const copy = await controller.saveConflictCopy(); choose(copy.id); })}>{t('将画布草稿保存为副本', 'Save canvas draft as a copy')}</button>}{!state.privacyPending && Boolean(state.writeFailure) && <button type="button" onClick={() => { const retryTarget = chosenId; guard(async () => { const outcome = await controller.discardFailedWrite(retryTarget); if (outcome === 'missing' && latestChoice.current === retryTarget) choose(controller.getSnapshot().catalog[0]?.id ?? null); }); }}>{t('放弃变更并重新加载', 'Discard & Reload')}</button>}{!fatalError && !state.writeFailure && <button type="button" aria-label={t('关闭提示', 'Dismiss')} onClick={() => controller.patch({ error: '', failure: null })}><X size={13}/></button>}</div>)}
    {isCodeDiagram && state.diagram && <PadCodeDiagramWorkspace
      key={state.diagram.id}
      diagram={state.diagram}
      dark={dark}
      t={t}
      draftActionsRef={codeDraftActionsRef}
      suppressSaveErrorBanner={Boolean(bannerError)}
      onUpdate={(targetId, patch) => controller.update(patch, targetId)}
      onRetry={async () => {
        const retryTarget = chosenId;
        const outcome = await controller.retry(retryTarget);
        if (outcome === 'missing' && latestChoice.current === retryTarget) {
          choose(controller.getSnapshot().catalog[0]?.id ?? null);
        }
      }}
      onSaveConflictCopy={saveCodeConflictCopy}
      onDiscardAndReload={discardCodeFailed}
    />}
    {!isCodeDiagram && state.privacyPending && <div className="pad-privacy-notice" role="status"><LockKeyhole size={16}/><span>{t('正在重新确认笔记的访问权限…', 'Checking access to linked notes…')}</span></div>}
    <div ref={body} className="pad-workspace-body" hidden={isCodeDiagram} inert={state.privacyPending || isCodeDiagram} style={{ ...(isCodeDiagram ? { display: 'none' } : {}), ...(state.privacyPending ? { opacity: 0 } : {}) }}>
      <div className="pad-stage">
        <div className="pad-canvas-area" style={{ visibility: state.diagram && !isCodeDiagram ? 'visible' : 'hidden' }}>
          {unavailable && !isCodeDiagram ? <div className="pad-loading-cover" role="alert"><LockKeyhole size={20}/><span>{state.diagram?.xmlUnavailableForPrivacy
            ? t('无法安全显示此画布。原始内容已保留，当前不可编辑。', 'This canvas cannot be displayed safely. The original is preserved and editing is disabled.')
            : t('无法读取此画布的 XML。原始内容已保留，当前不可编辑。', 'This canvas XML could not be read. The original is preserved and editing is disabled.')}</span></div>
            : <PadFrame key={`${frameKey}:${state.frameRevision}`} controller={controller} ready={!isCodeDiagram && state.visualReady && !state.loading}/>}
          {state.diagram && active && !state.loading && steps.length === 0 && !unavailable && state.visualReady && !state.privacyPending &&
            <PadCanvasLinks key={state.diagram.id + ':' + state.pageId} controller={controller} diagram={state.diagram}
              catalog={state.catalog} open={placeOpen} onClose={() => setPlaceOpen(false)} t={t} />}
          {state.diagram && !unavailable && <div className="pad-blank-guide" data-visible={showBlankGuide} inert={!showBlankGuide}>
            <span>{t('添加形状或插入子图节点', 'Add a shape or place a sub-diagram')}</span>
            <button type="button" onClick={() => run('insertQuickShape', ['roundedCard', {}])}><Plus size={13} />{t('添加形状', 'Add Shape')}</button>
          </div>}
          {state.diagram && !unavailable && (!state.visualReady || state.loading) && <div className="pad-loading-cover" role="status"><LoaderCircle size={18} className="pad-spinner"/>{t('正在准备画板…', 'Preparing Pad…')}</div>}
          {state.diagram && !unavailable && state.visualReady && <>
            {state.tool === 'connect' && steps.length === 0 && <div className="pad-binding-pill pad-connect-hint">
              <Link2 size={14}/><span>{t('选择要连接的两个形状', 'Select two shapes to connect')}</span>
              <button type="button" onClick={() => run('setToolMode', ['select'])}>{t('完成', 'Done')}</button>
            </div>}
            {bindingControls && state.tool !== 'connect' && steps.length === 0 &&
              <div className="pad-binding-pill pad-element-actions">{bindingControls}</div>}
            <PadToolbar tool={state.tool} advancedShapesOpen={state.advancedShapesOpen} walkthrough={steps.length > 0} zoom={state.zoom} selection={state.selection} pages={state.pages} pageId={state.pageId} disabled={!state.visualReady || state.loading || fatalError} t={t} run={run}
              bindingControls={bindingControls}
              onTemplates={() => setTemplatesVisible(true)}
              onRenamePage={(page) => setDialog({ title: t('重命名页面', 'Rename Page'), initialValue: page.name, submitLabel: t('保存', 'Save'), submit: async (name) => { await controller.run('renamePageById', [page.id, name]); await controller.flush(); } })}
              onDeletePage={(page) => setDialog({ title: t('删除画布页面？', 'Delete canvas page?'), description: t(`将删除「${page.name}」中的形状与连线。`, `Shapes and edges in “${page.name}” will be removed.`), submitLabel: t('删除', 'Delete'), danger: true, submit: async () => { await controller.run('removePageById', [page.id]); await controller.flush(); } })}/>
            {steps.length > 0 && <div ref={walkthroughRef} tabIndex={-1} className="pad-walkthrough"><button type="button" disabled={stepIndex === 0} aria-label={t('上一步', 'Previous step')} onClick={() => walkTo(stepIndex - 1)}><ChevronLeft size={15}/></button><span>{stepIndex + 1} / {steps.length}</span><strong>{formatForDisplay(steps[stepIndex].plainTitle)}</strong><button type="button" disabled={stepIndex === steps.length - 1} aria-label={t('下一步', 'Next step')} onClick={() => walkTo(stepIndex + 1)}><ChevronRight size={15}/></button><button type="button" aria-label={t('退出演示', 'Exit walkthrough')} onClick={() => setSteps([])}><X size={15}/></button></div>}
          </>}
        </div>
        {!state.diagram && <div className="pad-empty-state"><Shapes size={42} strokeWidth={1.1}/><h2>{t('画板', 'Pad')}</h2><p>{t('在画板上关联配对笔记中的文字和图片。', 'Connect shapes to text or images in a paired note.')}</p><button type="button" className="pad-primary-button" onClick={createDiagram}><Plus size={14}/>{t('新建画板', 'New Pad')}</button><button type="button" className="pad-text-button" onClick={chooseImport}>{t('导入 .drawio 文件', 'Import a .drawio file')}</button></div>}
        {noteVisible && state.diagram && !unavailable && <>
          <ResizableSplit visible={noteVisible} narrow={narrow} minimum={320} maximum={splitMaximum} savedWidth={split.splitWidth}
            handleClass="pad-split-handle" paneClass="pad-split-pane" label={t('调整笔记宽度', 'Resize note pane')}
            onCommit={width => { split.changeSplitWidth(width); guard(split.persistSplitWidth); }}>
            {mainNoteId ? <PadNotePane key={mainNoteId} noteId={mainNoteId} detached={false} revision={revision}
              inlineVisible={noteVisible} active={active && noteVisible} onActionNoteChange={active ? onActionNoteChange : undefined}
              pairedPad={splitPairedPad}
              elementBindings={splitPairedPad ? bindings : undefined}
              scrollTargetId={splitScrollTarget}
              onBindElement={splitPairedPad ? (element, anchor) => setSplitPicker({ element, anchor }) : undefined}
              onUnbindElement={splitPairedPad ? (item) => guard(() => withWorkspaceWriteBarrier(async () => {
                assertPadStore(storeVersion);
                await padApi.deleteElementBinding({ id: item.id });
                if (controller.getSnapshot().diagram?.id !== padId) return;
                setBindings(rows => rows.filter(b => b.id !== item.id));
                setBindingRevision(v => v + 1);
                refresh();
              })) : undefined}
              onOpenPadCell={(item) => {
                if (item.diagramId === diagram?.id) {
                  void controller.locate(item.diagramId, { pageId: item.pageId, cellId: item.cellId }).catch(controller.report);
                } else {
                  openEntityFromSplit(item.diagramId, 'drawio', item.pageId + ':' + item.cellId);
                }
              }}
              onOpenEntity={openEntityFromSplit}
              onError={controller.report} onSelectNote={id => controller.patch({ noteId: id, noteDetached: false })}
              t={t} availableNotes={visibleNotes} onClose={() => setNoteVisible(false)} onOpenNote={openNote} onOpenNoteInNotes={openNote} onSelectTag={(tag) => selectTag(tag, mainNoteId, false)} onSaved={refresh}/>
              : <div className="pad-note-empty"><span className="pad-note-empty-badge" aria-hidden="true"><FileText size={24}/></span><h3>{t('关联笔记分屏', 'Split Note Pane')}</h3><p>{t('请先配对笔记，即可在此同步阅读与编辑。', 'Pair a note to read and edit it beside the canvas.')}</p><div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', justifyContent: 'center', marginTop: 4 }}><button type="button" className="pad-primary-button" onClick={() => setPairOpen(true)}><Link2 size={13}/>{t('配对已有笔记', 'Pair Note')}</button><button type="button" className="pad-text-button" onClick={createAndPairNote}><Plus size={13}/>{t('新建关联笔记', 'New Paired Note')}</button></div><button type="button" className="pad-icon-button" aria-label={t('关闭分屏', 'Close split pane')} onClick={() => setNoteVisible(false)}><X size={14}/></button></div>}
          </ResizableSplit>
        </>}
      </div>
    </div>
    {active && noteVisible && splitPicker && diagram && mainNoteId && <PadSplitCellPicker
      diagramId={diagram.id} anchor={splitPicker.anchor} revision={revision} busy={bindingBusy} t={t}
      onClose={() => setSplitPicker(null)}
      onPick={(picked) => {
        if (bindingBusy) return;
        const element = splitPicker.element;
        setSplitPicker(null);
        guard(() => withWorkspaceWriteBarrier(async () => {
          assertPadStore(storeVersion);
          const current = controller.getSnapshot();
          if (current.diagram?.id !== diagram.id || normId(current.diagram.pairedNoteId) !== normId(mainNoteId)) {
            throw new Error(t('画板或配对已更改，请重新绑定。', 'The Pad or pairing changed. Try binding again.'));
          }
          setBindingBusy(true);
          try {
            const saved = await padApi.setElementBinding({
              diagramId: diagram.id, pageId: picked.pageId, cellId: picked.cellId, cellLabel: picked.label,
              subDiagramId: picked.subDiagramId ?? null, noteId: mainNoteId,
              elementKind: element.elementKind, elementId: element.elementId, elementLabel: element.elementLabel,
            });
            if (controller.getSnapshot().diagram?.id !== diagram.id) return;
            setBindings(rows => [...rows.filter(b => b.pageId !== picked.pageId || b.cellId !== picked.cellId), saved]);
            setBindingRevision(v => v + 1);
            refresh();
          } finally {
            setBindingBusy(false);
          }
        }));
      }} />}
    {active && templatesVisible && <PadTemplateGallery t={t} onClose={() => setTemplatesVisible(false)} onSelect={createFromTemplate}/>}
    {active && diagram && !state.privacyPending && (pairOpen || (target && !pairedId)) &&
      <PadPairNoteDialog key={diagram.id} diagram={diagram} t={t} onClose={closeBinding} onPair={changePair}/>}
    {active && diagram && !state.privacyPending && target && pairedId && !pairOpen && (target.unbind
      ? <PadTextDialog t={t} title={t('解除元素绑定？', 'Unbind element?')} submitLabel={t('解除绑定', 'Unbind')}
          onSubmit={() => changeBinding(target)} onClose={closeBinding}/>
      : <PadElementPicker key={pairedId} diagram={diagram} t={t} onClose={closeBinding} onPick={item => changeBinding(target, item)}/>)}
    {dialog && <PadTextDialog key={`${dialog.title}:${dialog.initialValue ?? ''}`} {...dialog} t={t}
      onClose={() => setDialog(null)} onSubmit={dialog.submit}/>}
  </div>;
}

export default PadWorkspace;
