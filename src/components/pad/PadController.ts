import { useWorkspaceStore } from '../../store';
import { linkEvent } from './padLinkBridge';
import { flushWorkspaceChanges, withWorkspaceWriteBarrier } from '../../store/transitions';
import { padApi } from './padApi';
import { PadNoteBridge } from './padNoteBridge';
import type { PadBridge } from './padNoteBridge';
import { PadWriteQueue, readPadSnapshot } from './padPersistence';
import { emptySelection, errorMessage, isPadUnavailable } from './types';
import { padVersion } from './padVersion';
import { captureProtectedDraft, readProtectedPad } from './padVisibility';
import { assertPadStore, padRequest as request, padStoreVersion } from './padStore';
import type { DrawioEvent, DrawioMethod, PadBindingTarget, PadDiagram, PadElementBinding, PadFloatingNoteTarget, PadPage, PadSelection, PadSnapshot, PadTool } from './types';
import { dispatchPadEvent } from './padBridgeEvents';

export interface PadState {
  catalog: PadDiagram[];
  diagram: PadDiagram | null;
  selection: PadSelection;
  pages: PadPage[];
  pageId: string;
  zoom: number;
  tool: PadTool;
  advancedShapesOpen: boolean;
  showGrid: boolean;
  engineReady: boolean;
  visualReady: boolean;
  liveCanvasHasNodes: boolean;
  loading: boolean;
  saving: boolean;
  error: string;
  failure: unknown;
  writeError: string;
  writeFailure: unknown;
  noteReveal: number;
  floatingNote: PadFloatingNoteTarget | null;
  noteId: string | null;
  noteDetached: boolean;
  bindingTarget: PadBindingTarget | null;
  metadataRevision: number;
  privacyPending: boolean;
  visibilityRevision: number;
  frameRevision: number;
}

export function isFatalPadError(state: PadState): boolean {
  const isCode = state.diagram?.padKind === 'code';
  return Boolean(state.error || state.writeError)
    && (state.privacyPending || (!isCode && (!state.engineReady || !state.visualReady)) || isPadUnavailable(state.diagram));
}

export interface PadControllerOptions {
  language: 'en' | 'zh';
  dark: boolean;
  isActive: boolean;
  splitVisible?: boolean;
  onOpenPad: (id: string) => void;
  onOpenNote: (id: string, shape?: PadFloatingNoteTarget) => void;
  onOpenElementBinding?: (cellId: string, pageId: string) => void;
  onChanged: () => void;
  onExport: (payload: Record<string, unknown>) => Promise<void>;
  onExportPdf: (payload: Record<string, unknown>) => Promise<void>;
}

const READ_ONLY_DRAWIO_METHODS = new Set<string>([
  'focusAndSelectCell',
  'spotlightTarget',
  'getTopologicalWalkthroughSteps',
  'setToolMode',
  'setAdvancedShapesDrawerVisible',
  'toggleAdvancedShapesDrawer',
  'isComposing',
  'setDiagramPreferences',
  'setLanguage',
  'setZoomScale',
  'exportRasterPng',
]);
const READ_ONLY_PAD_COMMANDS = new Set<string>([
  'refitCanvas',
  'fitWindow',
  'zoomIn',
  'zoomOut',
  'resetZoom',
  'find',
  'toggleShapesDrawer',
  'selectTool',
  'panTool',
  'exportPng',
  'exportSvg',
  'exportPdf',
  'exportDrawio',
]);

function isReadOnlyBridgeCall(method: DrawioMethod, args: unknown[]): boolean {
  if (READ_ONLY_DRAWIO_METHODS.has(method)) return true;
  return method === 'performCommand' && typeof args[0] === 'string' && READ_ONLY_PAD_COMMANDS.has(args[0]);
}

function isSnapshotUnchanged(current: PadDiagram | null, snapshot: PadSnapshot): boolean {
  if (!current || current.id !== snapshot.diagramId) return false;
  return snapshot.xmlContent === current.xmlContent
    && snapshot.nodeCount === current.nodeCount
    && snapshot.edgeCount === current.edgeCount
    && snapshot.pageCount === current.pageCount
    && (!snapshot.svgPreview || current.svgPreview != null);
}

export class PadController {
  bridge: PadBridge | null = null;
  readonly notes = new PadNoteBridge();
  readonly writes: PadWriteQueue;
  options: PadControllerOptions;
  private listeners = new Set<() => void>();
  private readonly storeVersion = padStoreVersion();
  private retired = false;

  get isCurrent(): boolean { return !this.retired && this.storeVersion === padStoreVersion(); }

  private assertEditable(id?: string): void {
    this.assertActive();
    if (isPadUnavailable(this.state.diagram) || (id !== undefined && id !== this.state.diagram?.id)) {
      throw new Error(this.options.language === 'zh' ? '当前画布不可编辑，原始内容已保留。' : 'This canvas is unavailable for editing. The original is preserved.');
    }
  }

  private assertActive(): void {
    assertPadStore(this.storeVersion);
    if (this.retired) throw new Error('This canvas session has ended.');
  }

  invalidate(): void {
    if (this.retired) return;
    this.retired = true; this.loadGeneration += 1; this.catalogGeneration += 1; this.visibilityEpoch += 1;
    this.activeRetry = null; this.inFlightOpenId = undefined; this.inFlightOpen = null; this.inFlightFlush = null; this.activeNoteRefreshCount = 0; this.activeNoteRefreshPromises.clear();
    this.revokedIds.clear(); this.privacyFrame = null;
    this.acceptingSnapshots = false; this.unconfirmedSnapshot = null; this.focusTarget = null;
    this.composing = false; this.pendingPreferences = false;
    this.writes.invalidate(new Error('The note store was replaced.'));
    this.notes.invalidate(); this.detachFrameListeners?.(); this.detachFrameListeners = null; this.bridge?.dispose(); this.bridge = null; this.frame = null; this.frameTouched = true;
    this.state = { ...this.state, catalog: [], diagram: null, floatingNote: null, noteId: null, noteDetached: false, bindingTarget: null,
      selection: emptySelection, pages: [], pageId: '', advancedShapesOpen: false, engineReady: false, visualReady: false, saving: false, loading: false, error: '', failure: null, writeError: '', writeFailure: null };
    for (const listener of this.listeners) listener();
  }
  private visibilityEpoch = 0;
  private readonly revokedIds = new Set<string>();
  private privacyFrame: PadBridge | null = null;
  private privacyCapture: Promise<void> = Promise.resolve();
  private loadGeneration = 0;
  private catalogGeneration = 0;
  private acceptingSnapshots = false;
  private frame: HTMLIFrameElement | null = null;
  private unconfirmedSnapshot: PadSnapshot | null = null;
  private focusTarget: {diagramId: string; pageId?: string; cellId?: string; noteId?: string} | null = null;
  private restoreSidebarFocusOnReady = false;
  private requestedId: string | null = null;
  private mountGeneration = 0;
  private firstFrameTimer: ReturnType<typeof setTimeout> | null = null;

  private clearFirstFrameTimer(): void {
    if (this.firstFrameTimer !== null) {
      clearTimeout(this.firstFrameTimer);
      this.firstFrameTimer = null;
    }
  }
  private isActiveView = true;
  private justFlushedClean = false;
  private cleanWhileHidden = false;
  private frameTouched = true;
  private detachFrameListeners: (() => void) | null = null;
  private editMutationSeq = 0;
  private bridgeMutationSeq = 0;
  private activeNoteRefreshCount = 0;
  private activeNoteRefreshPromises = new Map<string, Set<Promise<boolean>>>();
  private inFlightOpenId: string | null | undefined = undefined;
  private inFlightOpen: { id: string | null; generation: number; promise: Promise<boolean> } | null = null;
  private inFlightFlush: { diagramId: string | null; promise: Promise<void> } | null = null;
  private activeRetry: { id: string | null; generation: number; promise: Promise<'completed' | 'missing' | 'stale'> } | null = null;
  private composing = false;
  private pendingPreferences = false;

  private markCanvasActivity(bridgeMutated = false): void {
    this.editMutationSeq += 1;
    if (bridgeMutated) this.bridgeMutationSeq += 1;
    this.justFlushedClean = false;
    this.cleanWhileHidden = false;
    this.frameTouched = true;
  }

  private t(zh: string, en: string): string {
    return this.options.language === 'zh' ? zh : en;
  }

  private runNotesRefresh(diagramId: string, bridge: PadBridge | null, xmlContent?: string, reuseProjection = false, skipOverlays = false): Promise<boolean> {
    if (!bridge) {
      return this.notes.refresh(diagramId, null, xmlContent);
    }
    this.activeNoteRefreshCount += 1;
    this.markCanvasActivity(false);
    let bucket = this.activeNoteRefreshPromises.get(diagramId);
    if (!bucket) { bucket = new Set(); this.activeNoteRefreshPromises.set(diagramId, bucket); }
    const task = reuseProjection
      ? this.notes.syncProjectedBridge(diagramId, bridge, xmlContent, () => this.markCanvasActivity(true), skipOverlays)
      : this.notes.refresh(diagramId, bridge, xmlContent, () => this.markCanvasActivity(true));
    const tracked: Promise<boolean> = task
      .finally(() => {
        bucket.delete(tracked);
        if (bucket.size === 0) this.activeNoteRefreshPromises.delete(diagramId);
        this.activeNoteRefreshCount = Math.max(0, this.activeNoteRefreshCount - 1);
      });
    bucket.add(tracked);
    return tracked;
  }

  setActiveView(active: boolean): void {
    this.isActiveView = active;
    if (active) {
      this.cleanWhileHidden = false;
      this.justFlushedClean = false;
    } else if (this.justFlushedClean && this.activeNoteRefreshCount === 0 && !this.unconfirmedSnapshot) {
      this.cleanWhileHidden = true;
      this.frameTouched = false;
    }
  }

  private keepSidebarFocus(prior: HTMLElement | null): void {
    if (!this.isCurrent || this.focusTarget || !this.frame) return;
    if (document.activeElement !== this.frame) return;
    if (document.querySelector('[aria-modal="true"]')) return;
    const target = (prior?.isConnected && prior !== this.frame && !prior.closest('[hidden], [inert]') ? prior : null)
      ?? document.querySelector<HTMLElement>('.pad-library [role="treeitem"].is-selected, .pad-library [role="treeitem"]');
    if (!target) return;
    this.frame.blur();
    target.focus({ preventScroll: true });
    if (target.closest('[data-workspace-focus="tree"]')) {
      useWorkspaceStore.getState().setFocusContext('tree');
    }
  }
  private state: PadState = {
    catalog: [], diagram: null, selection: emptySelection, pages: [], pageId: '', zoom: 100,
    privacyPending: false, visibilityRevision: 0, frameRevision: 0,
    tool: 'select', advancedShapesOpen: false, showGrid: true, engineReady: false, visualReady: false, liveCanvasHasNodes: false, loading: false,
    saving: false, error: '', failure: null, writeError: '', writeFailure: null, noteReveal: 0, floatingNote: null, noteId: null, noteDetached: false, bindingTarget: null, metadataRevision: 0,
  };

  constructor(options: PadControllerOptions) {
    this.options = options;
    this.writes = new PadWriteQueue((saving, error) => this.patch({
      saving,
      writeError: error ? errorMessage(error) : '',
      writeFailure: error ?? null,
      ...(error ? { error: errorMessage(error), failure: error } : {}),
    }));
  }

  subscribe = (listener: () => void): (() => void) => { this.listeners.add(listener); return () => { this.listeners.delete(listener); }; };
  getSnapshot = (): PadState => this.state;
  patch = (patch: Partial<PadState>): void => { if (!this.isCurrent) return; this.state = { ...this.state, ...patch }; for (const listener of this.listeners) listener(); };
  report = (error: unknown): void => this.patch({ error: errorMessage(error), failure: error });
  openCanvasLink = (target: string): void => {
    const { diagram, pageId } = this.state;
    const destination = this.state.catalog.find(item => item.id.toUpperCase() === target.toUpperCase());
    if (!destination) {
      this.report(this.t('链接目标已删除。', 'Link target no longer exists.'));
      return;
    }
    void withWorkspaceWriteBarrier(() => {
      if (this.isCurrent && this.options.isActive && !this.state.privacyPending && this.state.diagram?.id === diagram?.id
        && this.state.pageId === pageId) this.options.onOpenPad(destination.id);
    }).catch(this.report);
  };

  handleEvent = (raw: DrawioEvent): void => {
    const event = linkEvent(raw);
    if (!event) return;
    if (!this.isCurrent || isPadUnavailable(this.state.diagram)) return;
    if (event.type === 'canvasTouched') { this.markCanvasActivity(false); return; }
    if (event.type === 'diagramSnapshot') this.markCanvasActivity(true);
    else if (event.type === 'htmlInputFocusChanged' || event.type === 'htmlInputCompositionChanged'
      || event.type === 'nodesCreated' || event.type === 'nodesRenamed'
      || event.type === 'nodesRemovedFromDiagram' || event.type === 'nodesRestored'
      || event.type === 'dropIdentifierString') {
      this.markCanvasActivity(false);
    }
    if (this.state.privacyPending) {
      if (!this.privacyFrame || this.bridge !== this.privacyFrame) {
        // The old iframe may have posted its last dirty snapshot just before
        // the invalidation. Keep it sealed for redaction, never write it here.
        const id = this.state.diagram?.id;
        if (event.type === 'diagramSnapshot' && id && event.payload.diagramId === id) {
          try { this.capture(event.payload, id); } catch (error) { this.report(error); }
        }
        return;
      }
      if (!['ready', 'firstFrameReady', 'pagesChanged', 'chromeStateChanged'].includes(event.type)) return;
    }
    void dispatchPadEvent(this, event).catch(this.report);
  };

  attachBridge(bridge: PadBridge | null, frame: HTMLIFrameElement | null = null): void {
    this.clearFirstFrameTimer();
    this.detachFrameListeners?.();
    this.detachFrameListeners = null;
    this.bridge = bridge;
    this.frame = frame;
    if (frame) {
      const touch = () => { this.markCanvasActivity(false); };
      const onWindowBlur = () => { if (document.activeElement === frame) touch(); };
      frame.addEventListener('dragenter', touch, true);
      frame.addEventListener('pointerdown', touch, true);
      frame.addEventListener('focus', touch, true);
      window.addEventListener('blur', onWindowBlur);
      this.detachFrameListeners = () => {
        frame.removeEventListener('dragenter', touch, true);
        frame.removeEventListener('pointerdown', touch, true);
        frame.removeEventListener('focus', touch, true);
        window.removeEventListener('blur', onWindowBlur);
      };
    }
    if (this.state.privacyPending) this.privacyFrame = bridge;
    this.acceptingSnapshots = false;
    this.markCanvasActivity();
    const preserveCodeReady = bridge === null && this.state.diagram?.padKind === 'code';
    this.patch({ engineReady: false, visualReady: preserveCodeReady });
  }

  async refreshCatalog(): Promise<PadDiagram[]> {
    this.assertActive();
    const generation = ++this.catalogGeneration;
    const catalog = await padApi.list();
    if (generation === this.catalogGeneration) this.patch({ catalog });
    return catalog;
  }

  async refreshNotes(): Promise<void> {
    if (!this.isCurrent || this.state.privacyPending || !this.state.diagram || isPadUnavailable(this.state.diagram)) return;
    await this.runNotesRefresh(this.state.diagram.id, this.state.engineReady ? this.bridge : null, this.state.diagram.xmlContent);
    this.patch({ metadataRevision: this.state.metadataRevision + 1 });
  }

  async syncElementBindings(bindings: readonly PadElementBinding[]): Promise<void> {
    if (!this.isCurrent || this.state.privacyPending || !this.state.diagram || this.state.diagram.padKind === 'code' || !this.bridge || !this.state.engineReady) return;
    const payload = [
      ...this.notes.overlays(),
      { _kind: 'elementBindingsClear' },
      ...bindings.map(b => ({
        _kind: 'elementBinding',
        cellId: b.cellId,
        pageId: b.pageId,
        elementId: b.elementId,
        elementKind: b.elementKind,
        previewText: b.elementLabel || '',
      })),
    ];
    await this.bridge.call('syncNoteMetadataOverlays', payload, this.notes.heatmap);
  }

  /** Shut the old frame immediately. A new frame identity is required because
   * firstFrameReady carries only a diagram ID and a same-ID reply can be stale. */
  revokeVisibility(ids?: readonly string[]): void {
    if (!this.isCurrent) return;
    const epoch = ++this.visibilityEpoch;
    const diagram = this.state.diagram;
    const bridge = this.bridge;
    this.loadGeneration += 1;
    this.activeRetry = null;
    this.inFlightOpen = null;
    this.inFlightOpenId = undefined;
    for (const id of this.notes.maskVisibility(ids)) this.revokedIds.add(id);
    if (!diagram || diagram.padKind === 'code' || isPadUnavailable(diagram)) {
      this.revokedIds.clear(); this.patch({ loading: false, privacyPending: false, visibilityRevision: this.state.visibilityRevision + 1 });
      return;
    }
    const capture = this.acceptingSnapshots && this.state.visualReady && bridge !== null;
    this.acceptingSnapshots = false; this.privacyFrame = null;
    if (this.frame) { this.frame.inert = true; this.frame.style.visibility = 'hidden'; }
    this.patch({ privacyPending: true, visualReady: false, selection: emptySelection, bindingTarget: null, loading: false });
    const current = () => this.isCurrent && epoch === this.visibilityEpoch && this.state.diagram?.id === diagram.id;
    if (capture && bridge) {
      this.privacyCapture = captureProtectedDraft(bridge, diagram.id, [...this.revokedIds]).then((draft) => {
        if (draft && this.isCurrent && this.state.diagram?.id === diagram.id) this.unconfirmedSnapshot = draft;
      }).catch((reason: unknown) => {
        this.privacyCapture = Promise.resolve();
        throw reason;
      });
    }
    void (async () => {
      await this.privacyCapture;
      if (!current()) return;
      let failedWrite = false;
      try { await this.writes.wait(); } catch { failedWrite = true; }
      if (!current()) return;
      const owner = this.state.diagram;
      if (!owner || owner.id !== diagram.id) return;
      const local = this.unconfirmedSnapshot?.diagramId === owner.id ? this.unconfirmedSnapshot : null;
      const protectedDiagram = await readProtectedPad(owner, local, [...this.revokedIds], failedWrite);
      if (!current()) return;
      const unavailable = isPadUnavailable(protectedDiagram);
      this.patch({ diagram: protectedDiagram, engineReady: false, frameRevision: this.state.frameRevision + 1,
        ...(unavailable ? { privacyPending: false, visualReady: false } : {}) });
    })().catch((reason: unknown) => { if (current()) this.report(reason); });
  }

  retryVisibility(): void {
    if (!this.state.privacyPending || !this.isCurrent) return;
    this.privacyCapture = Promise.resolve();
    this.patch({ error: '' });
    if (this.bridge && this.frame?.style.visibility === 'hidden') {
      // A failed dirty-draft capture must retry against the original frame.
      this.acceptingSnapshots = true;
      this.patch({ visualReady: true });
    }
    this.revokeVisibility([...this.revokedIds]);
  }

  open(id: string | null, force = false): Promise<boolean> {
    if (this.focusTarget?.diagramId !== id) this.focusTarget = null;
    if (this.activeRetry && (this.activeRetry.id !== id || this.requestedId !== id || this.activeRetry.generation !== this.loadGeneration)) {
      this.activeRetry = null;
    }
    if (!this.isCurrent || this.state.privacyPending) {
      this.requestedId = id;
      this.activeRetry = null;
      this.inFlightOpen = null;
      return Promise.resolve(false);
    }
    if (!force && this.activeRetry && this.activeRetry.id === id && this.requestedId === id
      && this.activeRetry.generation === this.loadGeneration
      && (this.inFlightOpenId === undefined || this.inFlightOpenId === id)) {
      return this.activeRetry.promise.then((outcome) => outcome === 'completed');
    }
    if (!force && this.inFlightOpen && this.inFlightOpen.id === id && this.requestedId === id
      && this.inFlightOpen.generation === this.loadGeneration) {
      return this.inFlightOpen.promise;
    }
    this.requestedId = id;
    // A catalog refresh can arrive while Draw.io is starting. Its ready event
    // mounts the already loaded XML. Reopening it also flushes unrelated edits.
    if (!force && id === this.state.diagram?.id && !this.state.error
      && (this.inFlightOpenId === undefined || this.state.visualReady || isPadUnavailable(this.state.diagram))) {
      if (this.inFlightOpenId !== undefined && this.inFlightOpenId !== id) {
        this.loadGeneration += 1;
        this.inFlightOpenId = undefined;
        this.inFlightOpen = null;
      }
      if (this.state.loading && this.inFlightOpenId === undefined) this.patch({ loading: false });
      return Promise.resolve(true);
    }
    if (force && this.activeRetry && this.activeRetry.id !== id) this.activeRetry = null;
    const generation = ++this.loadGeneration;
    if (this.activeRetry && this.activeRetry.id === id) {
      this.activeRetry.generation = generation;
    }
    this.inFlightOpenId = id;
    const task = (async (): Promise<boolean> => {
    try {
      await flushWorkspaceChanges();
      if (!this.isCurrent || !this.isActiveView || generation !== this.loadGeneration) return false;
      if (!id) {
        this.acceptingSnapshots = false;
        this.markCanvasActivity();
        this.patch({ diagram: null, floatingNote: null, noteId: null, noteDetached: false, selection: emptySelection, pages: [], error: '', failure: null, loading: false });
        return true;
      }
      this.patch({ loading: true, error: '', failure: null });
      const diagram = await padApi.get(id);
      if (!this.isCurrent || !this.isActiveView || generation !== this.loadGeneration) return false;
      this.acceptingSnapshots = false;
      this.markCanvasActivity();
      this.patch({ diagram, floatingNote: null, noteId: null, noteDetached: false, bindingTarget: null, selection: emptySelection, pages: [], visualReady: diagram.padKind === 'code', error: '', failure: null });
      if (diagram.padKind === 'code' || isPadUnavailable(diagram)) { this.focusTarget = null; return true; }
      if (this.state.engineReady) await this.mountDiagram();
      return true;
    } catch (error) {
      if (!this.isCurrent || generation !== this.loadGeneration) return false;
      const text = error instanceof Error ? error.message : String(error);
      if (/not found|找不到/i.test(text) && id) {
        const catalog = await this.refreshCatalog().catch(() => null);
        if (!this.isCurrent || generation !== this.loadGeneration) return false;
        if (catalog && !catalog.some((item) => item.id === id)) {
          if (this.state.diagram?.id === id) {
            this.acceptingSnapshots = false;
            this.patch({ diagram: null, floatingNote: null, noteId: null, noteDetached: false, selection: emptySelection, pages: [], visualReady: false });
          }
          this.patch({ error: '', failure: null });
          return false;
        }
      }
      throw error;
    } finally {
      if (generation === this.loadGeneration) {
        this.inFlightOpenId = undefined;
        if (this.inFlightOpen?.generation === generation) this.inFlightOpen = null;
        this.patch({ loading: false });
      }
    }
    })();
    this.inFlightOpen = { id, generation, promise: task };
    return task;
  }

  async create(title: string): Promise<PadDiagram> {
    await flushWorkspaceChanges();
    this.assertActive();
    const diagram = await padApi.create(title);
    await this.refreshCatalog();
    await this.open(diagram.id);
    this.options.onChanged();
    return diagram;
  }

  async update(patch: Partial<PadDiagram>, expectedDiagramId?: string): Promise<void> {
    this.assertActive();
    if (this.state.privacyPending) throw new Error(this.options.language === 'zh' ? '请等待画布权限确认完成。' : 'Wait for the canvas access check.');
    const id = expectedDiagramId ?? this.state.diagram?.id;
    if (!id) return;
    if (expectedDiagramId && this.state.diagram?.id !== expectedDiagramId) {
      // Explicit target ID no longer active: still persist safely against that target's own token without clobbering the newly active diagram.
      await this.writes.enqueue(async () => {
        const saved = await padApi.update(expectedDiagramId, patch, this.tokenFor(expectedDiagramId));
        this.acceptSaved(saved);
      });
      if ('title' in patch) this.options.onChanged();
      return;
    }
    this.assertEditable(id);
    await this.writes.enqueue(async () => { this.assertEditable(id); const saved = await padApi.update(id, patch, this.tokenFor(id)); this.acceptSaved(saved); });
    if ('title' in patch) this.options.onChanged();
    if ('autoBindNewNodes' in patch || 'syncEdgesToNoteLinks' in patch) await this.applyPreferences();
  }

  async remove(id: string): Promise<void> {
    await this.flush();
    this.assertActive();
    await padApi.remove(id, this.tokenFor(id));
    if (this.state.diagram?.id === id) { this.acceptingSnapshots = false; this.patch({ diagram: null, floatingNote: null, noteId: null }); }
    await this.refreshCatalog();
    this.options.onChanged();
  }

  private tokenFor(id: string): number {
    return padVersion(this.state.diagram?.id === id ? this.state.diagram : this.state.catalog.find((entry) => entry.id === id));
  }

  private acceptSaved(saved: PadDiagram): void {
    this.patch({
      ...(this.state.diagram?.id === saved.id ? { diagram: saved } : {}),
      catalog: this.state.catalog.map((entry) => entry.id === saved.id ? { ...entry, ...saved } : entry),
    });
  }

  async mountDiagram(): Promise<void> {
    const diagram = this.state.diagram;
    const bridge = this.bridge;
    if (!this.isCurrent || !diagram || diagram.padKind === 'code' || isPadUnavailable(diagram) || !bridge || !this.state.engineReady) return;
    this.acceptingSnapshots = false;
    this.composing = false;
    this.pendingPreferences = false;
    this.justFlushedClean = false;
    this.cleanWhileHidden = false;
    this.patch({ visualReady: false, liveCanvasHasNodes: diagram.nodeCount > 0 || diagram.edgeCount > 0 });
    const epoch = this.visibilityEpoch;
    const loadGen = this.loadGeneration;
    const mountToken = ++this.mountGeneration;
    this.clearFirstFrameTimer();
    const projected = await this.runNotesRefresh(diagram.id, null, diagram.xmlContent);
    if (!this.isCurrent || !this.isActiveView || this.bridge !== bridge || this.state.diagram?.id !== diagram.id || epoch !== this.visibilityEpoch || loadGen !== this.loadGeneration || mountToken !== this.mountGeneration) return;
    if (!projected && this.state.privacyPending) throw new Error(this.t('受保护的画布元数据已变更，请重试加载。', 'The protected canvas metadata changed. Retry loading.'));
    const priorFocus = document.activeElement instanceof HTMLElement && document.activeElement !== this.frame ? document.activeElement : null;
    const preserveSidebarFocus = !this.focusTarget && document.activeElement !== this.frame;
    this.restoreSidebarFocusOnReady = preserveSidebarFocus;
    this.firstFrameTimer = setTimeout(() => {
      if (!this.isCurrent || !this.isActiveView || mountToken !== this.mountGeneration || this.state.visualReady) return;
      this.report(this.t('画布渲染超时，请点击重试恢复。', 'Canvas rendering timed out. Click Retry to recover.'));
    }, 6500);
    await bridge.call('loadDiagram', diagram.id, diagram.xmlContent, {
      title: diagram.title, language: this.options.language, darkMode: this.options.dark,
      autoBindNewNodes: diagram.autoBindNewNodes, autoBindImportedVertices: false,
      metadataOverlays: this.notes.overlays(), heatmapMode: this.notes.heatmap,
      chromeStyle: 'freeformClean', showGrid: this.state.showGrid, gridSize: 10,
    });
    if (!this.isCurrent || !this.isActiveView || mountToken !== this.mountGeneration) return;
    if (preserveSidebarFocus) this.keepSidebarFocus(priorFocus);
    this.patch({ metadataRevision: this.state.metadataRevision + 1 });
  }

  async firstFrameReady(): Promise<void> {
    this.clearFirstFrameTimer();
    if (!this.isCurrent || !this.state.diagram || isPadUnavailable(this.state.diagram)) return;
    const openingBridge = this.bridge, openingOwner = this.state.diagram.id, openingEpoch = this.visibilityEpoch;
    if (this.state.privacyPending) {
      const epoch = this.visibilityEpoch;
      const bridge = this.bridge, diagram = this.state.diagram;
      if (!bridge || bridge !== this.privacyFrame) return;
      const verified = await this.runNotesRefresh(diagram.id, bridge, diagram.xmlContent);
      if (!this.isCurrent || epoch !== this.visibilityEpoch || bridge !== this.privacyFrame) return;
      if (!verified) throw new Error(this.t('受保护的画布元数据已变更，请重试加载。', 'The protected canvas metadata changed. Retry loading.'));
      this.revokedIds.clear(); this.privacyFrame = null;
      this.patch({ privacyPending: false, visibilityRevision: this.state.visibilityRevision + 1,
        metadataRevision: this.state.metadataRevision + 1 });
    } else if (openingBridge) {
      await this.runNotesRefresh(openingOwner, openingBridge, this.state.diagram.xmlContent, true, true);
      if (this.state.privacyPending || this.bridge !== openingBridge || this.state.diagram?.id !== openingOwner || openingEpoch !== this.visibilityEpoch) return;
      this.patch({ metadataRevision: this.state.metadataRevision + 1 });
    }
    this.acceptingSnapshots = true;
    this.patch({ visualReady: true });
    if (this.restoreSidebarFocusOnReady) {
      this.restoreSidebarFocusOnReady = false;
      this.keepSidebarFocus(null);
      requestAnimationFrame(() => this.keepSidebarFocus(null));
    }
    await this.consumeFocusTarget();
  }

  setComposing(active: boolean): void {
    this.composing = active;
  }

  async flushPendingPreferences(): Promise<void> {
    if (!this.pendingPreferences || this.composing) return;
    this.pendingPreferences = false;
    await this.applyPreferences();
  }

  async applyPreferences(): Promise<void> {
    if (!this.isCurrent || isPadUnavailable(this.state.diagram) || !this.bridge || !this.state.engineReady) return;
    if (this.composing) {
      this.pendingPreferences = true;
      return;
    }
    this.pendingPreferences = false;
    await this.bridge.call('setDiagramPreferences', { darkMode: this.options.dark, language: this.options.language, autoBindNewNodes: this.state.diagram?.autoBindNewNodes ?? false, heatmapMode: this.notes.heatmap, chromeStyle: 'freeformClean', showGrid: this.state.showGrid, gridSize: 10 });
  }

  run = async (method: DrawioMethod, args: unknown[] = []): Promise<unknown> => {
    this.assertEditable();
    if (this.state.privacyPending || !this.bridge || !this.state.engineReady) throw new Error(this.t('画布引擎尚未就绪。', 'The canvas engine is not ready.'));
    if (!isReadOnlyBridgeCall(method, args)) this.markCanvasActivity(true);
    return this.bridge.call(method, ...args);
  };

  async persistSnapshot(snapshot: PadSnapshot): Promise<void> {
    try {
      this.assertEditable(snapshot.diagramId);
      this.acceptSaved(await padApi.saveSnapshot(snapshot, this.tokenFor(snapshot.diagramId)));
      if (this.unconfirmedSnapshot === snapshot) this.unconfirmedSnapshot = null;
      this.options.onChanged();
    } catch (error) {
      await this.bridge?.call('restoreSnapshotDirty', snapshot.diagramId).catch(() => undefined);
      throw error;
    }
  }

  private capture(value: unknown, diagramId: string): PadSnapshot | null {
    const snapshot = readPadSnapshot(value, diagramId);
    if (snapshot) {
      this.markCanvasActivity();
      this.unconfirmedSnapshot = snapshot;
      const liveCanvasHasNodes = snapshot.nodeCount > 0 || snapshot.edgeCount > 0;
      if (!this.state.privacyPending && liveCanvasHasNodes !== this.state.liveCanvasHasNodes) this.patch({ liveCanvasHasNodes });
    }
    return snapshot;
  }

  async receiveSnapshot(value: unknown): Promise<void> {
    const id = this.state.diagram?.id;
    if (!this.acceptingSnapshots || !id || isPadUnavailable(this.state.diagram)) return;
    try {
      const snapshot = this.capture(value, id);
      if (snapshot) {
        if (!this.writes.hasPending && isSnapshotUnchanged(this.state.diagram, snapshot)) {
          if (this.unconfirmedSnapshot === snapshot) this.unconfirmedSnapshot = null;
          return;
        }
        await this.writes.enqueue(() => this.persistSnapshot(snapshot));
      }
    } catch (error) {
      await this.bridge?.call('restoreSnapshotDirty', id).catch(() => undefined);
      throw error;
    }
  }

  flush = (): void | Promise<void> => {
    if (!this.isCurrent) return;
    const diagramId = this.state.diagram?.id ?? null;
    const existing = this.inFlightFlush;
    if (existing && existing.diagramId === diagramId) return existing.promise;
    if (!existing && !this.writes.hasPending && !this.state.privacyPending && !this.unconfirmedSnapshot
      && this.activeNoteRefreshCount === 0) {
      const diagram = this.state.diagram;
      const unavailable = !diagram || isPadUnavailable(diagram) || !this.bridge
        || !this.state.engineReady || !this.acceptingSnapshots;
      const cleanFrame = !this.frameTouched && document.activeElement !== this.frame;
      if (unavailable || (!this.isActiveView && this.cleanWhileHidden)) return;
      if (cleanFrame) {
        this.justFlushedClean = true;
        return;
      }
    }
    const run = (existing ? existing.promise.catch(() => undefined) : Promise.resolve())
      .then(() => this.performFlush())
      .finally(() => {
        if (this.inFlightFlush?.promise === run) this.inFlightFlush = null;
      });
    this.inFlightFlush = { diagramId, promise: run };
    return run;
  };

  private async performFlush(): Promise<void> {
    if (!this.isCurrent) return;
    await this.writes.wait();
    if (!this.isCurrent) return;
    if (this.state.privacyPending) {
      // Do not prevent returning to a hidden Pad to retry an access check.
      // A failed write or an unconfirmed frame must still veto navigation.
      await this.privacyCapture;
      if (!this.isCurrent) return;
      if (this.state.privacyPending) {
        if (!this.unconfirmedSnapshot) return;
        throw new Error(this.options.language === 'zh' ? '请等待画布权限确认完成。' : 'Wait for the canvas access check.');
      }
    }
    const diagram = this.state.diagram;
    const bridge = this.bridge;
    if (!diagram || isPadUnavailable(diagram) || !bridge || !this.state.engineReady || !this.acceptingSnapshots) return;
    const initialRefreshes = Array.from(this.activeNoteRefreshPromises.get(diagram.id) ?? []);
    if (initialRefreshes.length > 0) {
      await Promise.allSettled(initialRefreshes);
    }
    if (!this.isCurrent || this.bridge !== bridge || this.state.diagram?.id !== diagram.id) return;
    if (this.state.privacyPending) {
      await this.privacyCapture;
      if (!this.isCurrent) return;
      if (this.state.privacyPending) {
        if (!this.unconfirmedSnapshot) return;
        throw new Error(this.options.language === 'zh' ? '请等待画布权限确认完成。' : 'Wait for the canvas access check.');
      }
    }
    if (isPadUnavailable(this.state.diagram) || !this.state.engineReady || !this.acceptingSnapshots) return;
    if (!this.isActiveView && this.cleanWhileHidden && this.activeNoteRefreshCount === 0 && !this.unconfirmedSnapshot) return;
    for (let pass = 0; pass < 2; pass += 1) {
      try {
        const bridgeSeqAtStart = this.bridgeMutationSeq;
        const value = await bridge.call('__flushChecked', diagram.id, true);
        if (!this.isCurrent || this.bridge !== bridge || this.state.diagram?.id !== diagram.id) return;
        const snapshot = this.capture(value, diagram.id);
        const seqAfterCapture = this.editMutationSeq;
        if (this.state.privacyPending || !this.acceptingSnapshots) return;
        if (snapshot) {
          if (!this.writes.hasPending && isSnapshotUnchanged(this.state.diagram, snapshot)) {
            if (this.unconfirmedSnapshot === snapshot) this.unconfirmedSnapshot = null;
          } else {
            await this.writes.enqueue(() => this.persistSnapshot(snapshot));
          }
        }
        await this.writes.wait();
        if (!this.isCurrent || this.bridge !== bridge || this.state.diagram?.id !== diagram.id) return;
        if (this.bridgeMutationSeq === bridgeSeqAtStart && this.editMutationSeq === seqAfterCapture
          && this.activeNoteRefreshCount === 0 && !this.unconfirmedSnapshot) {
          this.justFlushedClean = true;
          this.frameTouched = document.activeElement === this.frame;
          if (!this.isActiveView) {
            this.cleanWhileHidden = true;
            this.frameTouched = false;
          }
          return;
        }
        if (this.bridgeMutationSeq === bridgeSeqAtStart && !this.unconfirmedSnapshot) {
          return;
        }
      } catch (error) {
        await bridge.call('restoreSnapshotDirty', diagram.id).catch(() => undefined);
        throw error;
      }
    }
  }

  retry = async (targetId?: string | null): Promise<'completed' | 'missing' | 'stale'> => {
    if (!this.isCurrent) return 'stale';
    const startGeneration = this.loadGeneration;
    const startRequested = this.requestedId;
    const isStale = () => !this.isCurrent || this.loadGeneration !== startGeneration || this.requestedId !== startRequested;
    const desired = targetId === undefined ? startRequested : targetId;
    const runRetry = async (): Promise<'completed' | 'missing' | 'stale'> => {
      this.patch({ error: '', failure: null });
      let catalog: PadDiagram[];
      try {
        await this.writes.retry();
        if (isStale()) return 'stale';
        await this.flush();
        if (isStale()) return 'stale';
        catalog = await this.refreshCatalog();
        if (isStale()) return 'stale';
      } catch (error) {
        if (isStale()) return 'stale';
        throw error;
      }
      if (!desired) return 'completed';
      if (!catalog.some((item) => item.id === desired)) return 'missing';
      if (this.state.privacyPending) return 'stale';
      const expectedOpenGen = this.loadGeneration + 1;
      const isOpenStale = () => !this.isCurrent || this.loadGeneration !== expectedOpenGen || this.requestedId !== desired;
      try {
        const opened = await this.open(desired, true);
        if (isOpenStale()) return 'stale';
        return opened ? 'completed' : 'missing';
      } catch (error) {
        if (isOpenStale()) return 'stale';
        throw error;
      }
    };
    const token: { id: string | null; generation: number; promise: Promise<'completed' | 'missing' | 'stale'> } = {
      id: desired,
      generation: startGeneration,
      promise: Promise.resolve('stale'),
    };
    this.activeRetry = token;
    token.promise = runRetry();
    try { return await token.promise; }
    finally { if (this.activeRetry === token) this.activeRetry = null; }
  };

  /** Discard a wedged write failure (e.g. optimistic-concurrency conflict) and reload the latest server state. */
  async discardFailedWrite(targetId?: string | null): Promise<'completed' | 'missing' | 'stale'> {
    if (!this.isCurrent) return 'stale';
    const msg = (zh: string, en: string) => this.options.language === 'zh' ? zh : en;
    const desired = targetId === undefined ? this.requestedId : targetId;
    this.writes.discard(new Error(msg('已放弃未保存的冲突草稿并重新载入最新版本。', 'Discarded conflicting local draft and reloaded the latest version.')));
    this.unconfirmedSnapshot = null;

    this.patch({ error: '', failure: null, writeError: '', writeFailure: null });
    const catalog = await this.refreshCatalog();
    if (!this.isCurrent) return 'stale';
    if (!desired) return 'completed';
    if (!catalog.some((item) => item.id === desired)) return 'missing';
    const opened = await this.open(desired, true);
    this.options.onChanged();
    return opened ? 'completed' : 'missing';
  }

  /** Preserve a conflicting local canvas as a new entity without replacing the newer original. */
  async saveConflictCopy(overridePatch?: Partial<PadDiagram>, onBeforeSwitch?: () => void): Promise<PadDiagram> {
    this.assertEditable();
    const epoch = this.visibilityEpoch;
    const msg = (zh: string, en: string) => this.options.language === 'zh' ? zh : en;
    if (this.state.privacyPending) throw new Error(msg('请等待画布访问权限校验完成。', 'Wait for the canvas access check.'));
    const original = this.state.diagram;
    if (!original) throw new Error(msg('当前没有可保留的画布草稿。', 'There is no canvas draft to preserve.'));
    let snapshot = this.unconfirmedSnapshot;
    if (original.padKind !== 'code' && this.bridge && this.state.engineReady) {
      snapshot = this.capture(await this.bridge.call('__flushChecked', original.id), original.id) ?? snapshot;
    }
    this.assertEditable(original.id);
    if (epoch !== this.visibilityEpoch) throw new Error(msg('绑定笔记的访问权限已变化，请重试恢复。', 'The visibility of linked notes changed. Retry the recovery.'));
    const draftTitle = (overridePatch?.title ?? original.title) + msg(' — 草稿副本', ' — Draft Copy');
    const draftDiagram: PadDiagram = {
      ...original,
      ...(overridePatch ?? {}),
      xmlContent: overridePatch?.xmlContent ?? snapshot?.xmlContent ?? original.xmlContent,
      svgPreview: overridePatch?.svgPreview !== undefined
        ? overridePatch.svgPreview
        : (snapshot?.svgPreview ?? original.svgPreview ?? null),
    };
    const copy = await request<PadDiagram>('canvas.copyDraft', {
      title: draftTitle,
      diagram: draftDiagram,
    });
    this.assertActive();
    // Clear editor dirty draft BEFORE discarding queue & switching active diagram so unmount cleanup cannot write back to the original!
    onBeforeSwitch?.();
    this.writes.discard(new Error(msg('草稿已另存为独立画板。', 'The draft has been preserved as a separate Pad.')));
    this.unconfirmedSnapshot = null;

    if (epoch !== this.visibilityEpoch || this.state.diagram?.id !== original.id) {
      // The copy already exists. Never mount the response from before a lock;
      // selecting its ID goes through open() and a fresh, protected canvas.get.
      this.options.onChanged();
      return copy;
    }
    this.acceptingSnapshots = false;
    this.patch({ diagram: copy, selection: emptySelection, error: '', failure: null, writeError: '', writeFailure: null });
    await this.refreshCatalog();
    if (epoch === this.visibilityEpoch && copy.padKind !== 'code') await this.mountDiagram();
    this.options.onChanged();
    return copy;
  }

  async locate(diagramId: string, target: {pageId?: string; cellId?: string; noteId?: string}): Promise<void> {
    this.focusTarget = { ...target, diagramId };
    if (await this.open(diagramId)) await this.consumeFocusTarget();
  }

  private async consumeFocusTarget(): Promise<void> {
    if (!this.focusTarget || this.focusTarget.diagramId !== this.state.diagram?.id || !this.state.visualReady || !this.bridge) return;
    const target = this.focusTarget;
    this.focusTarget = null;
    if (target.cellId) await this.bridge.call('focusAndSelectCell', target.pageId ?? null, target.cellId, 820);
    else if (target.noteId) await this.bridge.call('spotlightTarget', target.pageId ?? null, null, target.noteId, true);
  }
}
