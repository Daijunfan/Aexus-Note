import { useEffect, useLayoutEffect, useMemo, useRef, useState, useSyncExternalStore } from 'react';
import type { CSSProperties, ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { ChevronLeft, ChevronRight, FileText, Link2, LoaderCircle, LockKeyhole, Plus, RefreshCw, Shapes, Unlink, X } from 'lucide-react';
import { renderVectorPdf } from '../../api';
import { useResource } from '../common/useResource';
import { isDrawioIdentifierDropEvent } from '../../api/drawio';
import type { NoteVisibilityInvalidation } from '../../api/visibility-events';
import { assertPadStore, padRequest as request, padStoreVersion } from './padStore';
import { useWorkspaceStore } from '../../store';
import { flushWorkspaceChanges, registerWorkspaceFlush, withWorkspaceWriteBarrier } from '../../store/transitions';
import { PadController, isFatalPadError } from './PadController';
import { PadFrame } from './PadFrame';
import { PadHeader } from './PadHeader';
import { PadToolbar } from './PadToolbar';
import { PadCodePanel, type PadCodeDrafts } from './PadCodePanel';
import { PadCodeDiagramWorkspace } from './PadCodeDiagramWorkspace';
import { PadNotePane } from './PadNotePane';
import { PadFloatingNoteWindow } from './PadFloatingNoteWindow';
import { PadTemplateGallery } from './PadTemplateGallery';
import type { PadBuiltInTemplateId } from './PadTemplateGallery';
import { usePadSplitWidth } from './usePadSplitWidth';
import { ResizableSplit } from '../workspace/ResizableSplit';
import { padVersion } from './padVersion';
import { PadNotePicker, PadTextDialog } from './PadDialogs';
import { PadMenu, PadMenuItem } from './PadMenu';
import { usePadEnvironment } from './usePadEnvironment';
import { padApi } from './padApi';
import { copyPadText, savePadFile } from './padFiles';
import { registerPadSession } from './padSessions';
import { usePadCommands } from './usePadCommands';
import { isPadConflict } from './padErrors';
import { isPadUnavailable, isPrivateNote, numberValue, record, stringValue } from './types';
import type { DrawioMethod, PadBindingTarget, PadDiagram, PadFloatingNoteTarget, PadNoteSummary, PadWorkspaceProps } from './types';
import './pad.css';

interface LocationTarget { diagramId: string; pageId?: string; cellId?: string; noteId?: string }
let pendingLocation: LocationTarget | null = null;
if (typeof window !== 'undefined') window.addEventListener('aexus:locate-pad', (event) => {
  const value = record((event as CustomEvent<unknown>).detail);
  if (typeof value.diagramId === 'string') pendingLocation = { diagramId: value.diagramId, pageId: stringValue(value.pageId) || undefined, cellId: stringValue(value.cellId) || undefined, noteId: stringValue(value.noteId) || undefined };
});

interface DialogState { title: string; initialValue?: string; description?: string; submitLabel: string; danger?: boolean; submit: (text: string) => Promise<void> }
type BindingChoice = { kind: 'existing'; note: PadNoteSummary } | { kind: 'notes' | 'pad'; title: string };
interface WalkStep { pageId: string; cellId: string; plainTitle: string; noteId?: string }

export function PadWorkspace(props: PadWorkspaceProps = {}) {
  const [generation, setGeneration] = useState(0);
  useEffect(() => {
    const replace = () => { pendingLocation = null; setGeneration((value) => value + 1); };
    window.addEventListener('aexus:store-replaced', replace);
    return () => window.removeEventListener('aexus:store-replaced', replace);
  }, []);
  return <PadWorkspaceSession key={generation} {...props}/>;
}

function PadWorkspaceSession({ selectedId, onSelect, onOpenNote, onSplitVisibilityChange, onActionNoteChange, isActive, getTemplateFolderId }: PadWorkspaceProps) {
  const storeVersion = useRef(padStoreVersion()).current;
  const environment = usePadEnvironment();
  const { t, shortcut, dark, language } = environment;
  const section = useWorkspaceStore((store) => store.section);
  const returnTarget = useWorkspaceStore((store) => store.activeTarget.nodeFlowOrigin);
  const selectionId = useWorkspaceStore((store) => store.selectedId);
  const revision = useWorkspaceStore((store) => store.revision);
  const select = useWorkspaceStore((store) => store.select);
  const refresh = useWorkspaceStore((store) => store.refresh);
  const active = isActive ?? section === 'pad';
  const chosenId = selectedId === undefined ? selectionId : selectedId;
  const openNote = (id: string) => {
    assertPadStore(storeVersion);
    if (onOpenNote) { onOpenNote(id); return; }
    void withWorkspaceWriteBarrier(() => { assertPadStore(storeVersion); useWorkspaceStore.getState().navigateTo('notes', id); }).catch(controller.report);
  };
  const jumpToNote = (id: string, shape?: PadFloatingNoteTarget) => {
    assertPadStore(storeVersion);
    const { diagram, pageId, selection } = controller.getSnapshot();
    const note = controller.notes.get(id);
    if (!diagram || !note || note.isDeleted || controller.notes.isDetached(id)) return;
    const origin = {
      noteId: id, diagramId: diagram.id, diagramTitle: diagram.title,
      cellId: shape?.cellId ?? selection.cellId, pageId: shape?.pageId || pageId || undefined,
      shapeLabel: note.isLocked || isPrivateNote(note) ? '' : shape?.shapeLabel || selection.plainTitle || note.title,
    };
    if (onOpenNote) { onOpenNote(id, origin); return; }
    void withWorkspaceWriteBarrier(() => { assertPadStore(storeVersion); useWorkspaceStore.getState().openNoteFromNodeFlow(id, origin); }).catch(controller.report);
  };
  const visibilityEpoch = useRef(0);
  const exportLease = () => {
    const epoch = visibilityEpoch.current;
    return () => epoch === visibilityEpoch.current && storeVersion === padStoreVersion();
  };
  const [controller] = useState(() => new PadController({
    language, dark, isActive: active, onChanged: refresh, onOpenNote: jumpToNote,
    onExport: (payload) => savePadFile(stringValue(payload.filename, 'canvas.drawio'), stringValue(payload.data), stringValue(payload.mimeType, 'application/xml'), payload.isBase64 === true, exportLease()),
    onExportPdf: async (payload) => {
      const current = exportLease();
      const file = await renderVectorPdf({ svgMarkup: stringValue(payload.svgMarkup), width: numberValue(payload.width), height: numberValue(payload.height), filename: stringValue(payload.filename, 'canvas.pdf'), diagramId: stringValue(payload.diagramId) || null });
      await savePadFile(file.filename, file.data, file.mimeType, file.isBase64, current);
    },
  }));
  controller.options = { ...controller.options, language, dark, isActive: active, onOpenNote: jumpToNote, onChanged: refresh };
  const state = useSyncExternalStore(controller.subscribe, controller.getSnapshot);
  const drafts = useRef<PadCodeDrafts>(new Map());
  const [codeVisible, setCodeVisible] = useState(false);
  const [templatesVisible, setTemplatesVisible] = useState(false);
  const [noteVisible, setNoteVisible] = useState(false);
  const noteVisibleRef = useRef(noteVisible);
  noteVisibleRef.current = noteVisible;
  const target = state.bindingTarget;
  const needNotes = Boolean((target && !target.unbind) || state.floatingNote || (noteVisible && state.noteId));
  const { data: catalog, invalidate: clearCatalog, error: catalogError, loading: catalogLoading } = useResource<PadNoteSummary[]>(
    'note.list', { projection: 'sidebar' }, revision, needNotes && !state.privacyPending, active,
  );
  const visibleNotes = useMemo(() => (catalog ?? []).filter(note => !isPrivateNote(note)), [catalog]);
  const isCodeDiagram = state.diagram?.padKind === 'code';
  const splitVisible = !isCodeDiagram && noteVisible && Boolean(state.diagram) && !isPadUnavailable(state.diagram);
  controller.options.splitVisible = splitVisible;
  useEffect(() => { onSplitVisibilityChange?.(splitVisible); }, [onSplitVisibilityChange, splitVisible]);
  const toggleSplit = () => withWorkspaceWriteBarrier(() => {
    const snapshot = controller.getSnapshot();
    if (!snapshot.diagram || snapshot.diagram.padKind === 'code' || isPadUnavailable(snapshot.diagram)) return false;
    if (!noteVisible) {
      const nextNoteId = snapshot.selection.noteId ?? snapshot.floatingNote?.noteId ?? snapshot.noteId;
      controller.patch({
        floatingNote: null,
        ...(nextNoteId ? { noteId: nextNoteId, noteDetached: controller.notes.isDetached(nextNoteId) } : {}),
      });
    }
    setNoteVisible(visible => !visible);
    return true;
  });
  const [heatmap, setHeatmap] = useState(false);
  const [dialog, setDialog] = useState<DialogState | null>(null);
  const [bindingBusy, setBindingBusy] = useState(false);
  const bindingBusyRef = useRef(false);
  const [frameKey, setFrameKey] = useState(0);
  const split = usePadSplitWidth();
  const [width, setWidth] = useState(900);
  const [steps, setSteps] = useState<WalkStep[]>([]);
  const [stepIndex, setStepIndex] = useState(0);
  const root = useRef<HTMLDivElement>(null);
  const canvas = useRef<HTMLDivElement>(null);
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

  const choose = (id: string | null) => { if (onSelect) onSelect(id); else select(id); };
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
      // Closing the code panel must not prevent a later lock from sealing its draft.
      for (const draft of drafts.current.values()) {
        if (!ids?.length) draft.revoked = null;
        else if (draft.revoked !== null) {
          const revoked = draft.revoked ??= new Set<string>();
          for (const id of ids) revoked.add(id.toUpperCase());
        }
      }
      const diagram = controller.getSnapshot().diagram;
      if (body.current && diagram && !isPadUnavailable(diagram)) {
        body.current.inert = true; body.current.style.opacity = '0';
      }
      setSteps([]); setDialog(null);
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
    const replace = () => { drafts.current.clear(); controller.invalidate(); };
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
  useEffect(() => {
    const syncKey = `${revision}:${state.visibilityRevision}`;
    const prev = syncStateRef.current;
    if (!prev || prev.controller !== controller || prev.key !== syncKey) {
      syncStateRef.current = { controller, key: syncKey, dirty: true };
    }
    if (!active) return;
    if (syncStateRef.current && !syncStateRef.current.dirty) return;
    let cancelled = false;
    void controller.refreshCatalog().then(async (catalog) => {
      if (cancelled) return;
      const desired = latestChoice.current;
      if (desired && catalog.some((item) => item.id === desired)) await controller.open(desired);
      else if (desired && !catalog.some((item) => item.id === desired)) {
        const fallback = catalog[0]?.id ?? null;
        choose(fallback);
        await controller.open(fallback);
      } else if (!controller.getSnapshot().diagram && selectedId === undefined && catalog[0]) {
        await controller.open(catalog[0].id);
        choose(catalog[0].id);
      }
      if (!cancelled) {
        // mountDiagram and firstFrameReady own the initial projection. A parallel
        // refresh here would invalidate their generation and re-read every binding.
        if (controller.getSnapshot().visualReady) await controller.refreshNotes();
        if (!cancelled && syncStateRef.current?.controller === controller && syncStateRef.current.key === syncKey) {
          syncStateRef.current.dirty = false;
        }
      }
    }).catch(controller.report);
    return () => { cancelled = true; };
  }, [active, revision, state.visibilityRevision, controller]);

  useEffect(() => {
    if (!active) return;
    if (!chosenId) {
      if (controller.getSnapshot().diagram) void controller.open(null).catch(controller.report);
      return;
    }
    let cancelled = false;
    void controller.open(chosenId).then((opened) => {
      if (cancelled || opened || latestChoice.current !== chosenId) return;
      const catalog = controller.getSnapshot().catalog;
      if (!catalog.some((item) => item.id === chosenId)) choose(catalog[0]?.id ?? null);
    }).catch((reason: unknown) => {
      if (!cancelled && latestChoice.current === chosenId) controller.report(reason);
    });
    return () => { cancelled = true; };
  }, [active, chosenId, controller, state.privacyPending, state.visibilityRevision]);
  useEffect(() => {
    if (active && returnTarget) void controller.locate(returnTarget.diagramId, returnTarget).catch(controller.report);
  }, [active, returnTarget, controller]);
  useEffect(() => { void controller.applyPreferences().catch(controller.report); }, [controller, language, dark]);
  useEffect(() => { if (state.noteReveal > 0) setNoteVisible(true); }, [state.noteReveal]);

  useEffect(() => {
    const locate = () => {
      if (!pendingLocation) return;
      const target = pendingLocation; pendingLocation = null;
      choose(target.diagramId);
      void controller.locate(target.diagramId, target).catch(controller.report);
    };
    window.addEventListener('aexus:locate-pad', locate);
    locate();
    return () => window.removeEventListener('aexus:locate-pad', locate);
  }, [controller]);

  useLayoutEffect(() => {
    const element = root.current;
    if (!element) return;
    const observer = new ResizeObserver((entries) => { const value = entries[0]?.contentRect.width; if (value && value > 0) setWidth(value); });
    observer.observe(element);
    return () => observer.disconnect();
  }, []);

  const lastRefitStateRef = useRef<{ base: string; panels: string } | null>(null);
  useEffect(() => {
    if (!active || !state.visualReady) return;
    const base = `${state.diagram?.id ?? ''}:${state.frameRevision}`;
    const panels = `${codeVisible ? 1 : 0}:${noteVisible ? 1 : 0}`;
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
  }, [codeVisible, noteVisible, active, state.visualReady, state.diagram?.id, state.frameRevision, controller]);

  const createDiagram = () => setDialog({ title: t('新建节点流图', 'New Node Flow'), initialValue: t('未命名节点流图', 'Untitled Node Flow'), submitLabel: t('创建', 'Create'), submit: async (title) => { const diagram = await controller.create(title); choose(diagram.id); } });
  const rename = () => { if (state.diagram) setDialog({ title: t('重命名节点流图', 'Rename Node Flow'), initialValue: state.diagram.title, submitLabel: t('保存', 'Save'), submit: (title) => controller.update({ title }) }); };
  usePadCommands(controller, active, createDiagram, toggleSplit);
  const selectedTarget = (): PadBindingTarget | null => {
    const { selection, pageId } = controller.getSnapshot();
    const { cellId, noteId, plainTitle } = selection;
    return cellId ? { cellId, noteId, pageId, plainTitle: noteId ? '' : plainTitle.trim() } : null;
  };
  const pickNote = () => controller.patch({ bindingTarget: selectedTarget() });
  const closeBinding = () => controller.patch({ bindingTarget: null });

  // Capture the exact owner before showing a dialog. Right-clicking a cell
  // need not change the selection, and cell IDs can repeat across pages.
  const changeBinding = (cell: PadBindingTarget, choice: BindingChoice | null) => {
    if (bindingBusyRef.current) return Promise.resolve();
    bindingBusyRef.current = true;
    setBindingBusy(true);
    return withWorkspaceWriteBarrier(async () => {
      assertPadStore(storeVersion);
      const { diagram, pageId, selection } = controller.getSnapshot();
      if (!diagram || diagram.id !== state.diagram?.id || cell.pageId !== pageId) return;
      if (selection.cellId === cell.cellId && (selection.noteId ?? '').toUpperCase() !== (cell.noteId ?? '').toUpperCase()) return;
      const previous = cell.noteId;
      const wasDetached = previous && controller.notes.isDetached(previous);
      const detached = choice?.kind === 'pad';
      let note: PadNoteSummary | null = null;
      let createdDetached: PadNoteSummary | null = null;
      try {
        if (choice?.kind === 'existing') note = choice.note;
        else if (choice) {
          note = detached
            ? await padApi.createDetachedNote(diagram.id, choice.title)
            : await padApi.createNote(crypto.randomUUID().toUpperCase(), choice.title, '', diagram.folderId);
          if (detached) createdDetached = note;
        }
        if (note && isPrivateNote(note)) return;
        // The iframe emits selection changes before the next catalog read finishes.
        if (note) controller.notes.rememberExisting(note, detached);
        const changed = note
          ? await controller.run('bindCellToExistingNote', [cell.cellId, note.id, note.title, previous ?? null])
          : await controller.run('unbindCell', [cell.cellId, previous]);
        if (!changed) throw new Error(t('节点的绑定已变化，请重新选择。', 'This binding has changed. Select the node again.'));
        createdDetached = null;
        await controller.flush();
      } catch (bindError) {
        if (createdDetached) {
          await padApi.removeDetachedNote(createdDetached.id, padVersion(createdDetached)).catch(() => undefined);
        }
        throw bindError;
      }
      if (previous && wasDetached && previous.toUpperCase() !== (note?.id ?? '').toUpperCase()) {
        try {
          const old = await padApi.detachedNote(previous);
          const result = await padApi.removeDetachedNote(old.id, padVersion(old));
          if (result.deleted) await controller.run('unbindNotesFromAllPages', [[old.id]]);
        } catch (cleanupError) {
          const msg = String(cleanupError instanceof Error ? cleanupError.message : cleanupError);
          if (!/not found|does not exist|不存在|找不到/i.test(msg)) throw cleanupError;
        }
      }
      await controller.refreshNotes();
      if (note) {
        controller.patch({
          noteId: note.id,
          noteDetached: detached,
          floatingNote: noteVisibleRef.current ? null : { noteId: note.id, cellId: cell.cellId, pageId, shapeLabel: note.title },
        });
        if (choice?.kind === 'notes') refresh();
      } else {
        const current = controller.getSnapshot();
        const prevUpper = (previous ?? '').toUpperCase();
        controller.patch({
          ...((current.noteId ?? '').toUpperCase() === prevUpper ? { noteId: null, noteDetached: false } : {}),
          ...((current.floatingNote?.noteId ?? '').toUpperCase() === prevUpper ? { floatingNote: null } : {}),
        });
      }
    }).finally(() => {
      bindingBusyRef.current = false;
      setBindingBusy(false);
    });
  };
  const confirmBinding = (cell: PadBindingTarget, replacement: BindingChoice | null): DialogState => {
    const existing = cell.noteId ? controller.notes.get(cell.noteId) : undefined;
    const hasLiveNote = Boolean(existing && !existing.isDeleted);
    const detached = hasLiveNote && controller.notes.isDetached(cell.noteId ?? '');
    return {
      title: replacement ? t('更换绑定笔记？', 'Replace bound note?')
        : hasLiveNote ? t('解除笔记绑定？', 'Unbind note?') : t('清除失效绑定？', 'Clear broken binding?'),
      description: !hasLiveNote
        ? t('该节点关联的笔记已不存在，清除后仅移除节点上的失效引用。', 'The linked note is no longer available. Clearing removes only the broken link on this shape.')
        : detached
          ? t('这篇笔记仅保存在 Pad 中。移除最后一处绑定将永久删除笔记及其附件，无法撤销。',
            'This note is stored only in Pad. Removing its last binding permanently deletes the note and its attachments. This cannot be undone.')
          : t('只会解除此节点的绑定，Notes 中的原笔记会保留。', 'Only this node will be unbound. The original note will stay in Notes.'),
      submitLabel: replacement ? t('更换绑定', 'Replace binding') : hasLiveNote ? t('解除绑定', 'Unbind') : t('清除绑定', 'Clear binding'),
      danger: detached, submit: () => changeBinding(cell, replacement),
    };
  };
  const pick = async (choice: BindingChoice) => {
    if (!target) return;
    const existing = target.noteId ? controller.notes.get(target.noteId) : undefined;
    if (target.noteId && existing && !existing.isDeleted && controller.notes.isDetached(target.noteId)) setDialog(confirmBinding(target, choice));
    else await changeBinding(target, choice);
  };
  const createForSelection = (detached: boolean) => {
    if (bindingBusyRef.current) return;
    const cell = selectedTarget();
    const existing = cell?.noteId ? controller.notes.get(cell.noteId) : undefined;
    if (cell?.noteId && existing && !existing.isDeleted) return pickNote();
    if (cell) guard(() => changeBinding(cell, { kind: detached ? 'pad' : 'notes', title: cell.plainTitle || t('新节点', 'New Node') }));
  };
  const prompt = target?.unbind ? confirmBinding(target, null) : dialog;
  const startWalkthrough = async () => {
    if (steps.length) { setSteps([]); return; }
    const result = await controller.run('getTopologicalWalkthroughSteps');
    const items = Array.isArray(result) ? result : record(result).steps;
    if (!Array.isArray(items) || !items.length) throw new Error(t('请先在画布中添加节点。', 'Add nodes to the canvas first.'));
    const next = items.map((item: unknown) => { const value = record(item); return { pageId: stringValue(value.pageId), cellId: stringValue(value.cellId), plainTitle: stringValue(value.plainTitle), noteId: stringValue(value.noteId) || undefined }; });
    setSteps(next); setStepIndex(0); await controller.run('focusAndSelectCell', [next[0].pageId, next[0].cellId, 820]);
  };
  const walkTo = (index: number) => guard(async () => {
    const step = steps[index]; if (!step) return;
    await withWorkspaceWriteBarrier(async () => {
      setStepIndex(index); await controller.run('focusAndSelectCell', [step.pageId, step.cellId, 820]);
      if (step.noteId) controller.patch({ noteId: step.noteId, noteDetached: controller.notes.isDetached(step.noteId) });
    });
  });
  const synthesize = async () => withWorkspaceWriteBarrier(async () => {
    assertPadStore(storeVersion);
    const diagram = controller.getSnapshot().diagram; if (!diagram) return;
    const note = await request<PadNoteSummary>('canvas.compileToNote', { id: diagram.id });
    await controller.refreshNotes(); controller.patch({ noteId: note.id, noteDetached: false }); setNoteVisible(true);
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
    if (/\.aexuscanvas$/i.test(file.name)) {
      const check = await padApi.validate(content);
      if (check?.valid === false) {
        const firstMsg = check.diagnostics?.[0]?.message;
        throw new Error(firstMsg || t('无效的 .aexuscanvas 语法，已取消导入。', 'Invalid .aexuscanvas DSL; import cancelled.'));
      }
      assertPadStore(storeVersion);
      const liveDiagram = controller.getSnapshot().diagram;
      if (!liveDiagram || liveDiagram.padKind === 'code' || isPadUnavailable(liveDiagram)) {
        const created = await controller.create(file.name.replace(/\.[^.]+$/, ''));
        choose(created.id);
      }
      await controller.applySource(content);
      return;
    }
    await padApi.toDSL(content);
    const folderId = await getTemplateFolderId?.();
    assertPadStore(storeVersion);
    const diagram = await request<PadDiagram>('canvas.create', {
      title: file.name.replace(/\.[^.]+$/, '') || t('导入的节点流图', 'Imported Node Flow'),
      folderId, xmlContent: content, icon: 'square.and.arrow.down', autoBindNewNodes: false, syncEdgesToNoteLinks: true,
    });
    await controller.refreshCatalog(); await controller.open(diagram.id); choose(diagram.id); refresh();
  };

  const createFromTemplate = (name: PadBuiltInTemplateId, createLinkedNotes: boolean) => withWorkspaceWriteBarrier(async () => {
    assertPadStore(storeVersion);
    const folderId = name === 'blankCanvas' ? undefined : await getTemplateFolderId?.();
    assertPadStore(storeVersion);
    const diagram = await request<PadDiagram & { createdNoteIds?: string[] }>('canvas.template.create', {
      name, folderId, createLinkedNotes, language: language === 'zh' ? 'zhHans' : 'en', isDark: dark,
    });
    await controller.refreshCatalog(); await controller.open(diagram.id); choose(diagram.id);
    await controller.refreshNotes();
    const firstNote = diagram.createdNoteIds?.[0];
    if (firstNote) controller.patch({ noteId: firstNote, noteDetached: false });
    refresh();
  });

  const unavailable = isPadUnavailable(state.diagram);
  const selectedNote = state.selection.noteId ? controller.notes.get(state.selection.noteId) : undefined;
  const hasLiveSelectedNote = Boolean(selectedNote && !selectedNote.isDeleted);
  const safeBoundTitle = hasLiveSelectedNote && selectedNote && !isPrivateNote(selectedNote) ? selectedNote.title : t('已绑定笔记', 'Bound Note');
  // SwiftUI allocates the bounded DSL pane before giving the remaining width to the canvas.
  const inlineCodeWidth = Math.min(460, Math.max(260, (width - 0.5) / 2));
  const stageWidth = width - (codeVisible && state.diagram && !unavailable && width >= 780 ? inlineCodeWidth + 0.5 : 0);
  const splitMaximum = Math.min(640, Math.max(320, stageWidth - 389), Math.max(320, stageWidth * 0.45));
  const narrow = stageWidth < 760;
  const floating = state.floatingNote;
  const mainNoteId = noteVisible ? state.noteId : floating?.noteId ?? null;
  const mainDetached = Boolean(mainNoteId && (controller.notes.isDetached(mainNoteId) || (mainNoteId === state.noteId && state.noteDetached)));
  const renderFloatingNote = (body: ReactNode, title: string) => floating && active && canvas.current ? createPortal(
    <PadFloatingNoteWindow target={floating} detached={mainDetached} title={title} t={t}
      onClose={() => guard(() => withWorkspaceWriteBarrier(() => controller.patch({ floatingNote: null })))}
      onDock={() => guard(() => withWorkspaceWriteBarrier(() => controller.patch({ noteId: floating.noteId, noteDetached: mainDetached, floatingNote: null, noteReveal: controller.getSnapshot().noteReveal + 1 })))}
      onOpenNote={(id) => guard(async () => { await withWorkspaceWriteBarrier(() => controller.patch({ floatingNote: null })); jumpToNote(id, floating); })}>{body}</PadFloatingNoteWindow>, canvas.current) : null;
  const openSelectedNote = () => {
    const selection = controller.getSnapshot().selection;
    if (!selection.noteId) return;
    if (controller.notes.isDetached(selection.noteId)) {
      controller.handleEvent({ type: 'openBoundNote', payload: { noteId: selection.noteId, cellId: selection.cellId, shapeLabel: selection.plainTitle } });
    } else jumpToNote(selection.noteId);
  };
  const noteAction = (type: 'requestProjectNoteSpec' | 'expandNoteOutlineDownstream') => {
    const selection = controller.getSnapshot().selection;
    if (selection.noteId && selection.cellId) controller.handleEvent({ type, payload: { noteId: selection.noteId, cellId: selection.cellId } });
  };
  const bannerError = state.writeError || state.error;
  const bannerFailure = state.writeFailure ?? state.failure;
  const showBlankGuide = Boolean(state.diagram && state.diagram.nodeCount === 0 && !unavailable &&
    state.visualReady && !state.loading && !bannerError && !state.liveCanvasHasNodes &&
    state.selection.selectionCount === 0 && !steps.length);

  const fatalError = isFatalPadError(state);

  if (isCodeDiagram && state.diagram) {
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
    return (
      <div ref={root} className={`pad-workspace ${narrow ? 'pad-narrow' : ''}`} style={{ '--pad-accent': state.diagram.accentHex || '#C68A12' } as CSSProperties} data-active={active} data-workspace-focus="canvas" onKeyDown={(event) => {
        if (!active || event.nativeEvent.isComposing || event.keyCode === 229 || event.target instanceof HTMLInputElement || event.target instanceof HTMLTextAreaElement || (event.target instanceof HTMLElement && event.target.isContentEditable)) return;
        const primary = environment.isMac ? event.metaKey : event.ctrlKey;
        if (primary && event.key.toLowerCase() === 's') { event.preventDefault(); guard(flushWorkspaceChanges); }
      }}>
        <input ref={importInput} type="file" accept=".drawio,.xml,.aexuscanvas" className="pad-file-input" aria-label={t('导入画布文件', 'Import canvas file')} onChange={(event) => { const file = event.target.files?.[0]; event.target.value = ''; if (file) guard(() => importDiagram(file)); }}/>
        {bannerError && <div className="pad-error-banner" data-fatal={fatalError || undefined} role="alert">
          <span>{bannerError}</span>
          {!isPadConflict(bannerFailure) && <button type="button" onClick={() => { const retryTarget = chosenId; guard(async () => { try { const outcome = await controller.retry(retryTarget); if (outcome === 'stale' || latestChoice.current !== retryTarget) return; if (outcome === 'missing') { choose(controller.getSnapshot().catalog[0]?.id ?? null); } } catch (reason) { if (latestChoice.current === retryTarget) throw reason; } }); }}><RefreshCw size={13}/>{t('重试', 'Retry')}</button>}
          {isPadConflict(bannerFailure) && <button type="button" onClick={() => guard(saveCodeConflictCopy)}>{t('草稿另存为副本', 'Save draft as a copy')}</button>}
          {Boolean(state.writeFailure) && <button type="button" onClick={() => guard(discardCodeFailed)}>{t('放弃草稿并重载', 'Discard & Reload')}</button>}
          {!fatalError && !state.writeFailure && <button type="button" aria-label={t('关闭提示', 'Dismiss')} onClick={() => controller.patch({ error: '', failure: null })}><X size={13}/></button>}
        </div>}
        <PadCodeDiagramWorkspace
          key={state.diagram.id}
          diagram={state.diagram}
          dark={dark}
          t={t}
          draftActionsRef={codeDraftActionsRef}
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
        />
        {prompt && <PadTextDialog key={`${prompt.title}:${prompt.initialValue ?? ''}`} {...prompt} t={t}
          onClose={target?.unbind ? closeBinding : () => setDialog(null)} onSubmit={prompt.submit}/>}
      </div>
    );
  }

  return <div ref={root} className={`pad-workspace ${narrow ? 'pad-narrow' : ''}`} style={{ '--pad-accent': state.diagram?.accentHex || '#C68A12' } as CSSProperties} data-active={active} data-workspace-focus="canvas" onKeyDown={(event) => {
    if (!active || event.nativeEvent.isComposing || event.keyCode === 229 || event.target instanceof HTMLInputElement || event.target instanceof HTMLTextAreaElement || (event.target instanceof HTMLElement && event.target.isContentEditable)) return;
    const primary = environment.isMac ? event.metaKey : event.ctrlKey;
    if (primary && event.key.toLowerCase() === 's') { event.preventDefault(); guard(flushWorkspaceChanges); }
    if (event.key === 'Escape') { setSteps([]); controller.patch({ bindingTarget: null }); }
  }}>
    <PadHeader controller={controller} state={state} t={t} shortcut={shortcut} codeVisible={codeVisible} noteVisible={noteVisible} heatmap={heatmap} walkthrough={steps.length > 0}
      onCreate={createDiagram} onRename={rename} onImport={chooseImport} onCode={() => setCodeVisible((value) => !value)}
      onNote={() => guard(toggleSplit)}
      onHeatmap={() => { const next = !heatmap; setHeatmap(next); controller.notes.heatmap = next; guard(() => controller.applyPreferences()); }}
      onWalkthrough={() => guard(startWalkthrough)} onSynthesize={() => guard(synthesize)} run={run}/>
    <input ref={importInput} type="file" accept=".drawio,.xml,.aexuscanvas" className="pad-file-input" aria-label={t('导入画布文件', 'Import canvas file')} onChange={(event) => { const file = event.target.files?.[0]; event.target.value = ''; if (file) guard(() => importDiagram(file)); }}/>
    {bannerError && <div className="pad-error-banner" data-fatal={fatalError || undefined} role="alert"><span>{bannerError}</span><button type="button" onClick={() => { const retryTarget = chosenId; guard(async () => { if (state.privacyPending) { controller.retryVisibility(); } else if (!state.engineReady) { controller.patch({ error: '', failure: null }); setFrameKey((value) => value + 1); } else { try { const outcome = await controller.retry(retryTarget); if (outcome === 'stale' || latestChoice.current !== retryTarget) return; if (outcome === 'missing') { choose(controller.getSnapshot().catalog[0]?.id ?? null); } } catch (reason) { if (latestChoice.current === retryTarget) throw reason; } } }); }}><RefreshCw size={13}/>{t('重试', 'Retry')}</button>{!state.privacyPending && isPadConflict(bannerFailure) && <button type="button" onClick={() => guard(async () => { const copy = await controller.saveConflictCopy(); choose(copy.id); })}>{t('将画布草稿保存为副本', 'Save canvas draft as a copy')}</button>}{!fatalError && !state.writeFailure && <button type="button" aria-label={t('关闭提示', 'Dismiss')} onClick={() => controller.patch({ error: '', failure: null })}><X size={13}/></button>}</div>}
    {state.privacyPending && <div className="pad-privacy-notice" role="status"><LockKeyhole size={16}/><span>{t('正在重新确认笔记的访问权限…', 'Checking access to linked notes…')}</span></div>}
    <div ref={body} className="pad-workspace-body" inert={state.privacyPending} style={{ opacity: state.privacyPending ? 0 : undefined }}>
      <div className="pad-stage">
        <div ref={canvas} className="pad-canvas-area" style={{ visibility: state.diagram ? 'visible' : 'hidden' }}>
          {unavailable ? <div className="pad-loading-cover" role="alert"><LockKeyhole size={20}/><span>{state.diagram?.xmlUnavailableForPrivacy
            ? t('无法安全显示此画布。原始内容已保留，当前不可编辑。', 'This canvas cannot be displayed safely. The original is preserved and editing is disabled.')
            : t('无法读取此画布的 XML。原始内容已保留，当前不可编辑。', 'This canvas XML could not be read. The original is preserved and editing is disabled.')}</span></div>
            : <PadFrame key={`${frameKey}:${state.frameRevision}`} controller={controller} ready={state.visualReady && !state.loading}/>}
          {state.diagram && !unavailable && <div className="pad-blank-guide" data-visible={showBlankGuide} inert={!showBlankGuide}>
            <span>{t('拖入笔记，或添加形状', 'Drop a note, or add a shape')}</span>
            <button type="button" onClick={() => run('insertQuickShape', ['roundedCard', {}])}
              onDragOver={event => {
                const transfer = event.dataTransfer;
                if (transfer.types.includes('text/plain') && !transfer.types.includes('Files') && transfer.effectAllowed !== 'none') event.preventDefault();
              }}
              onDrop={event => {
                const transfer = event.dataTransfer, bounds = canvas.current?.getBoundingClientRect();
                if (!bounds || transfer.files.length || !state.diagram) return;
                const drop = { type: 'dropIdentifierString', payload: {
                  diagramId: state.diagram.id, token: transfer.getData('text/plain').trim(),
                  dropPoint: { x: event.clientX - bounds.left, y: event.clientY - bounds.top },
                } };
                if (!isDrawioIdentifierDropEvent(drop)) return;
                event.preventDefault();
                controller.handleEvent(drop);
              }}><Plus size={13} />{t('添加形状', 'Add Shape')}</button>
          </div>}
          {state.diagram && !unavailable && (!state.visualReady || state.loading) && <div className="pad-loading-cover" role="status"><LoaderCircle size={18} className="pad-spinner"/>{t('正在准备画板…', 'Preparing Pad…')}</div>}
          {state.diagram && !unavailable && state.visualReady && <>
            {state.tool === 'connect' && steps.length === 0 && <div className="pad-binding-pill pad-connect-hint">
              <Link2 size={14}/><span>{t('选择要连接的两个形状', 'Select two shapes to connect')}</span>
              <button type="button" onClick={() => run('setToolMode', ['select'])}>{t('完成', 'Done')}</button>
            </div>}
            {state.selection.selectionCount === 1 && state.selection.isVertex && state.tool !== 'connect' && steps.length === 0 && <div className="pad-binding-pill">
              {state.selection.noteId && hasLiveSelectedNote ? <>
                <span className={`pad-binding-doc-icon ${controller.notes.isDetached(state.selection.noteId) ? 'is-detached' : ''}`} aria-hidden="true">{selectedNote && isPrivateNote(selectedNote) ? <LockKeyhole size={12.5}/> : <FileText size={12.5}/>}</span>
                <span className="pad-binding-label">{safeBoundTitle}</span>
                <span className="pad-binding-sep" aria-hidden="true"/>
                <button type="button" disabled={bindingBusy} className={`pad-binding-chip ${controller.notes.isDetached(state.selection.noteId) ? 'is-purple' : 'is-accent'}`} onClick={() => guard(async () => { await withWorkspaceWriteBarrier(() => { controller.patch({ noteId: state.selection.noteId ?? null, noteDetached: controller.notes.isDetached(state.selection.noteId ?? ''), floatingNote: null }); setNoteVisible(true); }); })}>{t('编辑笔记', 'Edit Note')}</button>
                <PadMenu title={t('笔记绑定操作', 'Note binding actions')} label={<Link2 size={12.5}/>}>{(close) => <>
                  <PadMenuItem icon={<Link2 size={14}/>} disabled={bindingBusy} onClick={() => { close(); pickNote(); }}>{t('绑定其他笔记…', 'Bind another note…')}</PadMenuItem>
                  <PadMenuItem icon={<Unlink size={14}/>} disabled={bindingBusy} danger={controller.notes.isDetached(state.selection.noteId ?? '')} onClick={() => {
                    close();
                    const cell = selectedTarget();
                    if (cell?.noteId) controller.patch({ bindingTarget: { ...cell, unbind: true } });
                  }}>{t('解除绑定', 'Unbind note')}</PadMenuItem>
                </>}</PadMenu>
              </> : state.selection.noteId ? <>
                <span className="pad-binding-node-name">{t('关联笔记已移除', 'Missing linked note')}</span>
                <span className="pad-binding-sep" aria-hidden="true"/>
                <button type="button" disabled={bindingBusy} className="pad-binding-chip is-accent" onClick={pickNote}><Link2 size={12}/>{t('重新绑定', 'Rebind')}</button>
                <button type="button" disabled={bindingBusy} className="pad-binding-chip" onClick={() => {
                  const cell = selectedTarget();
                  if (cell?.noteId) controller.patch({ bindingTarget: { ...cell, unbind: true } });
                }}><Unlink size={12}/>{t('清除绑定', 'Clear')}</button>
              </> : <>
                {state.selection.plainTitle.trim() && <><span className="pad-binding-node-name">{state.selection.plainTitle.trim()}</span><span className="pad-binding-sep" aria-hidden="true"/></>}
                <button type="button" disabled={bindingBusy} className="pad-binding-chip is-purple" title={t('仅在 Pad 中新建，不显示在 Notes', 'Create only in Pad, without adding to Notes')} onClick={() => createForSelection(true)}><FileText size={12}/>{t('Pad 独立笔记', 'Pad-only Note')}</button>
                <button type="button" disabled={bindingBusy} className="pad-binding-chip is-accent" onClick={pickNote}><Link2 size={12}/>{t('绑定笔记', 'Bind Note')}</button>
              </>}
            </div>}
            <PadToolbar tool={state.tool} advancedShapesOpen={state.advancedShapesOpen} walkthrough={steps.length > 0} zoom={state.zoom} selection={state.selection} pages={state.pages} pageId={state.pageId} disabled={!state.visualReady || state.loading || fatalError} t={t} run={run}
              note={selectedNote} detached={controller.notes.isDetached(state.selection.noteId ?? '')}
              onOpenNote={openSelectedNote} onBindNote={pickNote} onNewNote={() => createForSelection(false)}
              onProjectNote={() => noteAction('requestProjectNoteSpec')} onExpandOutline={() => noteAction('expandNoteOutlineDownstream')}
              onTemplates={() => setTemplatesVisible(true)}
              onRenamePage={(page) => setDialog({ title: t('重命名页面', 'Rename Page'), initialValue: page.name, submitLabel: t('保存', 'Save'), submit: async (name) => { await controller.run('renamePageById', [page.id, name]); await controller.flush(); } })}
              onDeletePage={(page) => setDialog({ title: t('删除画布页面？', 'Delete canvas page?'), description: t(`将删除「${page.name}」中的形状与连线。`, `Shapes and edges in “${page.name}” will be removed.`), submitLabel: t('删除', 'Delete'), danger: true, submit: async () => { await controller.run('removePageById', [page.id]); await controller.flush(); } })}/>
            {steps.length > 0 && <div className="pad-walkthrough"><button type="button" disabled={stepIndex === 0} aria-label={t('上一步', 'Previous step')} onClick={() => walkTo(stepIndex - 1)}><ChevronLeft size={15}/></button><span>{stepIndex + 1} / {steps.length}</span><strong>{steps[stepIndex].noteId && isPrivateNote(controller.notes.get(steps[stepIndex].noteId!) ?? { id: '', title: '', isLocked: true }) ? t('已锁定笔记', 'Locked Note') : steps[stepIndex].plainTitle}</strong><button type="button" disabled={stepIndex === steps.length - 1} aria-label={t('下一步', 'Next step')} onClick={() => walkTo(stepIndex + 1)}><ChevronRight size={15}/></button><button type="button" aria-label={t('退出演示', 'Exit walkthrough')} onClick={() => setSteps([])}><X size={15}/></button></div>}
          </>}
        </div>
        {!state.diagram && <div className="pad-empty-state"><Shapes size={42} strokeWidth={1.1}/><h2>{t('节点流图', 'Node Flow')}</h2><p>{t('把想法连成一张图，让每个节点连接笔记。', 'Connect ideas on a canvas and bind each node to a note.')}</p><button type="button" className="pad-primary-button" onClick={createDiagram}><Plus size={14}/>{t('新建节点流图', 'New Node Flow')}</button><button type="button" className="pad-text-button" onClick={chooseImport}>{t('导入 .drawio 文件', 'Import a .drawio file')}</button></div>}
        {(noteVisible || floating) && state.diagram && !unavailable && <>
          <ResizableSplit visible={noteVisible} narrow={narrow} minimum={320} maximum={splitMaximum} savedWidth={split.splitWidth}
            handleClass="pad-split-handle" paneClass="pad-split-pane" label={t('调整笔记宽度', 'Resize note pane')}
            onCommit={width => { split.changeSplitWidth(width); guard(split.persistSplitWidth); }}>
            {mainNoteId ? <PadNotePane key={`${mainDetached}:${mainNoteId}`} noteId={mainNoteId} detached={mainDetached} revision={revision} summary={controller.notes.get(mainNoteId)}
              inlineVisible={noteVisible} onActionNoteChange={active ? onActionNoteChange : undefined} renderFloating={!noteVisible && floating?.noteId === mainNoteId ? renderFloatingNote : undefined}
              onError={controller.report} onSelectNote={(id, detached) => controller.patch({ noteId: id, noteDetached: detached, ...(!noteVisible && floating && floating.noteId === mainNoteId ? { floatingNote: { ...floating, noteId: id } } : {}) })}
              t={t} availableNotes={visibleNotes} onClose={() => setNoteVisible(false)} onOpenNote={openNote} onOpenNoteInNotes={jumpToNote} onSelectTag={(tag) => selectTag(tag, mainNoteId, mainDetached)} onSaved={refresh}/>
              : <div className="pad-note-empty"><span className="pad-note-empty-badge" aria-hidden="true"><FileText size={24}/></span><h3>{t('关联笔记分屏', 'Split Note Pane')}</h3><p>{t('在左侧画布中选择一个已绑定笔记的节点，即可在此同步阅读与编辑。', 'Select a bound node on the canvas to read and edit its note side by side.')}</p><button type="button" className="pad-icon-button" aria-label={t('关闭分屏', 'Close split pane')} onClick={() => setNoteVisible(false)}><X size={14}/></button></div>}
          </ResizableSplit>
        </>}
      </div>
      {codeVisible && state.diagram && !unavailable && <div className={width < 780 ? 'pad-code-overlay' : 'pad-code-inline'} style={{ '--pad-code-width': inlineCodeWidth + 'px' } as CSSProperties}>
        {width < 780 && <button type="button" className="pad-code-backdrop" aria-label={t('关闭代码面板', 'Close code panel')} onClick={() => setCodeVisible(false)}/>}
        <PadCodePanel drafts={drafts.current} updatedAt={state.diagram.updatedAt} visibilityRevision={state.visibilityRevision} diagramId={state.diagram.id} xml={state.diagram.xmlContent} title={state.diagram.title} disabled={!state.visualReady} t={t} onClose={() => setCodeVisible(false)} onApply={(source) => controller.applySource(source)} onExport={savePadFile} onCopy={copyPadText}/>
      </div>}
    </div>
    {active && templatesVisible && <PadTemplateGallery t={t} onClose={() => setTemplatesVisible(false)} onSelect={createFromTemplate}/>}
    {target && !target.unbind && <PadNotePicker loading={catalogLoading} catalogError={catalogError} notes={visibleNotes}
      t={t} accentHex={state.diagram?.accentHex || '#C68A12'} defaultTitle={target.plainTitle}
      onClose={closeBinding} onPick={note => pick({ kind: 'existing', note })} onCreate={(title, detached) => pick({ kind: detached ? 'pad' : 'notes', title })}/>}
    {prompt && <PadTextDialog key={`${prompt.title}:${prompt.initialValue ?? ''}`} {...prompt} t={t}
      onClose={target?.unbind ? closeBinding : () => setDialog(null)} onSubmit={prompt.submit}/>}
  </div>;
}

export default PadWorkspace;
