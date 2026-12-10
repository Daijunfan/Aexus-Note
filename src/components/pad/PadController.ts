import { flushWorkspaceChanges } from '../../store/transitions';
import { padApi } from './padApi';
import { PadNoteBridge } from './padNoteBridge';
import type { PadBridge } from './padNoteBridge';
import { PadWriteQueue, readPadSnapshot } from './padPersistence';
import { emptySelection, errorMessage, isPadUnavailable } from './types';
import { padVersion } from './padVersion';
import { compilePadSource } from './padDSL';
import { captureProtectedDraft, readProtectedPad } from './padVisibility';
import { assertPadStore, padRequest as request, padStoreVersion } from './padStore';
import type { DrawioEvent, DrawioMethod, PadDiagram, PadFloatingNoteTarget, PadPage, PadSelection, PadSnapshot, PadTool } from './types';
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
  noteReveal: number;
  floatingNote: PadFloatingNoteTarget | null;
  noteId: string | null;
  noteDetached: boolean;
  pickCellId: string | null;
  metadataRevision: number;
  privacyPending: boolean;
  visibilityRevision: number;
  frameRevision: number;
}

export interface PadControllerOptions {
  language: 'en' | 'zh';
  dark: boolean;
  isActive: boolean;
  onOpenNote: (id: string, shape?: PadFloatingNoteTarget) => void;
  onChanged: () => void;
  onExport: (payload: Record<string, unknown>) => Promise<void>;
  onExportPdf: (payload: Record<string, unknown>) => Promise<void>;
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
    this.revokedIds.clear(); this.privacyFrame = null;
    this.acceptingSnapshots = false; this.unconfirmedSnapshot = null; this.pendingReplacement = null; this.focusTarget = null;
    this.writes.invalidate(new Error('The note store was replaced.'));
    this.notes.invalidate(); this.bridge?.dispose(); this.bridge = null; this.frame = null;
    this.state = { ...this.state, catalog: [], diagram: null, floatingNote: null, noteId: null, noteDetached: false, pickCellId: null,
      selection: emptySelection, pages: [], pageId: '', advancedShapesOpen: false, engineReady: false, visualReady: false, saving: false, loading: false, error: '', failure: null };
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
  private pendingReplacement: { diagramId: string; patch: { xmlContent: string; svgPreview: string; title?: string } } | null = null;
  private focusTarget: {pageId?: string; cellId?: string; noteId?: string} | null = null;
  private state: PadState = {
    catalog: [], diagram: null, selection: emptySelection, pages: [], pageId: '', zoom: 100,
    privacyPending: false, visibilityRevision: 0, frameRevision: 0,
    tool: 'select', advancedShapesOpen: false, showGrid: true, engineReady: false, visualReady: false, liveCanvasHasNodes: false, loading: false,
    saving: false, error: '', failure: null, noteReveal: 0, floatingNote: null, noteId: null, noteDetached: false, pickCellId: null, metadataRevision: 0,
  };

  constructor(options: PadControllerOptions) {
    this.options = options;
    this.writes = new PadWriteQueue((saving, error) => this.patch({ saving, ...(error ? {error: errorMessage(error), failure: error} : {}) }));
  }

  subscribe = (listener: () => void): (() => void) => { this.listeners.add(listener); return () => { this.listeners.delete(listener); }; };
  getSnapshot = (): PadState => this.state;
  patch = (patch: Partial<PadState>): void => { if (!this.isCurrent) return; this.state = { ...this.state, ...patch }; for (const listener of this.listeners) listener(); };
  report = (error: unknown): void => this.patch({ error: errorMessage(error), failure: error });
  handleEvent = (event: DrawioEvent): void => {
    if (!this.isCurrent || isPadUnavailable(this.state.diagram)) return;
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
    this.bridge = bridge;
    this.frame = frame;
    if (this.state.privacyPending) this.privacyFrame = bridge;
    this.acceptingSnapshots = false;
    this.patch({ engineReady: false, visualReady: false });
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
    await this.notes.refresh(this.state.diagram.id, this.state.engineReady ? this.bridge : null, this.state.diagram.xmlContent);
    this.patch({ metadataRevision: this.state.metadataRevision + 1 });
  }

  /** Shut the old frame immediately. A new frame identity is required because
   * firstFrameReady carries only a diagram ID and a same-ID reply can be stale. */
  revokeVisibility(ids?: readonly string[]): void {
    if (!this.isCurrent) return;
    const epoch = ++this.visibilityEpoch;
    const diagram = this.state.diagram;
    const bridge = this.bridge;
    this.loadGeneration += 1;
    for (const id of this.notes.maskVisibility(ids)) this.revokedIds.add(id);
    if (!diagram || isPadUnavailable(diagram)) {
      this.revokedIds.clear(); this.patch({ loading: false, visibilityRevision: this.state.visibilityRevision + 1 });
      return;
    }
    const capture = this.acceptingSnapshots && this.state.visualReady && bridge !== null;
    this.acceptingSnapshots = false; this.privacyFrame = null;
    if (this.frame) { this.frame.inert = true; this.frame.style.visibility = 'hidden'; }
    this.patch({ privacyPending: true, visualReady: false, selection: emptySelection, pickCellId: null, loading: false });
    const current = () => this.isCurrent && epoch === this.visibilityEpoch && this.state.diagram?.id === diagram.id;
    if (capture && bridge) {
      this.privacyCapture = captureProtectedDraft(bridge, diagram.id, [...this.revokedIds]).then((draft) => {
        if (draft && this.isCurrent && this.state.diagram?.id === diagram.id) this.unconfirmedSnapshot = draft;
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
    this.patch({ error: '' });
    if (this.bridge && this.frame?.style.visibility === 'hidden') {
      // A failed dirty-draft capture must retry against the original frame.
      this.acceptingSnapshots = true;
      this.patch({ visualReady: true });
    }
    this.revokeVisibility([...this.revokedIds]);
  }

  async open(id: string | null): Promise<void> {
    if (!this.isCurrent || this.state.privacyPending || id === this.state.diagram?.id) return;
    const generation = ++this.loadGeneration;
    await flushWorkspaceChanges();
    if (generation !== this.loadGeneration) return;
    if (!id) { this.acceptingSnapshots = false; this.patch({ diagram: null, floatingNote: null, noteId: null, selection: emptySelection, pages: [] }); return; }
    this.patch({ loading: true, error: '' });
    try {
      const diagram = await padApi.get(id);
      if (generation !== this.loadGeneration) return;
      this.acceptingSnapshots = false;
      this.patch({ diagram, floatingNote: null, noteId: null, noteDetached: false, pickCellId: null, selection: emptySelection, pages: [], visualReady: false });
      if (isPadUnavailable(diagram)) { this.focusTarget = null; return; }
      if (this.state.engineReady) await this.mountDiagram();
    } finally { if (generation === this.loadGeneration) this.patch({ loading: false }); }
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

  async update(patch: Partial<PadDiagram>): Promise<void> {
    this.assertEditable();
    if (this.state.privacyPending) throw new Error(this.options.language === 'zh' ? '请等待画布权限确认完成。' : 'Wait for the canvas access check.');
    const id = this.state.diagram?.id;
    if (!id) return;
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
    if (!this.isCurrent || !diagram || isPadUnavailable(diagram) || !bridge || !this.state.engineReady) return;
    this.acceptingSnapshots = false;
    this.patch({ visualReady: false, liveCanvasHasNodes: diagram.nodeCount > 0 || diagram.edgeCount > 0 });
    const epoch = this.visibilityEpoch;
    const projected = await this.notes.refresh(diagram.id, null, diagram.xmlContent);
    if (this.bridge !== bridge || this.state.diagram?.id !== diagram.id || epoch !== this.visibilityEpoch) return;
    if (!projected && this.state.privacyPending) throw new Error('The protected canvas metadata changed. Retry loading.');
    await bridge.call('loadDiagram', diagram.id, diagram.xmlContent, {
      title: diagram.title, language: this.options.language, darkMode: this.options.dark,
      autoBindNewNodes: diagram.autoBindNewNodes, autoBindImportedVertices: false,
      metadataOverlays: this.notes.overlays(), heatmapMode: this.notes.heatmap,
      chromeStyle: 'freeformClean', showGrid: this.state.showGrid, gridSize: 10,
    });
    this.patch({ metadataRevision: this.state.metadataRevision + 1 });
  }

  async firstFrameReady(): Promise<void> {
    if (!this.isCurrent || !this.state.diagram || isPadUnavailable(this.state.diagram)) return;
    const openingBridge = this.bridge, openingOwner = this.state.diagram.id, openingEpoch = this.visibilityEpoch;
    if (this.state.privacyPending) {
      const epoch = this.visibilityEpoch;
      const bridge = this.bridge, diagram = this.state.diagram;
      if (!bridge || bridge !== this.privacyFrame) return;
      const verified = await this.notes.refresh(diagram.id, bridge, diagram.xmlContent);
      if (!this.isCurrent || epoch !== this.visibilityEpoch || bridge !== this.privacyFrame) return;
      if (!verified) throw new Error('The protected canvas metadata changed. Retry loading.');
      this.revokedIds.clear(); this.privacyFrame = null;
      this.patch({ privacyPending: false, visibilityRevision: this.state.visibilityRevision + 1,
        metadataRevision: this.state.metadataRevision + 1 });
    } else {
      await this.refreshNotes();
      if (this.state.privacyPending || this.bridge !== openingBridge || this.state.diagram?.id !== openingOwner || openingEpoch !== this.visibilityEpoch) return;
    }
    this.acceptingSnapshots = true;
    this.patch({ visualReady: true });
    await this.consumeFocusTarget();
  }

  async applyPreferences(): Promise<void> {
    if (!this.isCurrent || isPadUnavailable(this.state.diagram) || !this.bridge || !this.state.engineReady) return;
    await this.bridge.call('setLanguage', this.options.language);
    await this.bridge.call('setDiagramPreferences', { darkMode: this.options.dark, language: this.options.language, autoBindNewNodes: this.state.diagram?.autoBindNewNodes ?? true, heatmapMode: this.notes.heatmap, chromeStyle: 'freeformClean', showGrid: this.state.showGrid, gridSize: 10 });
  }

  run = async (method: DrawioMethod, args: unknown[] = []): Promise<unknown> => {
    this.assertEditable();
    if (this.state.privacyPending || !this.bridge || !this.state.engineReady) throw new Error('The canvas engine is not ready.');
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
      if (snapshot) await this.writes.enqueue(() => this.persistSnapshot(snapshot));
    } catch (error) {
      await this.bridge?.call('restoreSnapshotDirty', id).catch(() => undefined);
      throw error;
    }
  }

  flush = async (): Promise<void> => {
    if (!this.isCurrent) return;
    await this.writes.wait();
    if (!this.isCurrent) return;
    if (this.state.privacyPending) {
      // Do not prevent returning to a hidden Pad to retry an access check.
      // A failed write, an unconfirmed frame or a replacement must still veto navigation.
      await this.privacyCapture;
      if (!this.isCurrent) return;
      if (this.state.privacyPending) {
        if (!this.unconfirmedSnapshot && !this.pendingReplacement) return;
        throw new Error(this.options.language === 'zh' ? '请等待画布权限确认完成。' : 'Wait for the canvas access check.');
      }
    }
    const diagram = this.state.diagram;
    const bridge = this.bridge;
    if (!diagram || isPadUnavailable(diagram) || !bridge || !this.state.engineReady || !this.acceptingSnapshots) return;
    try {
      const value = await bridge.call('__flushChecked', diagram.id);
      if (!this.isCurrent || this.bridge !== bridge || this.state.diagram?.id !== diagram.id) return;
      const snapshot = this.capture(value, diagram.id);
      if (this.state.privacyPending || !this.acceptingSnapshots) return;
      if (snapshot) await this.writes.enqueue(() => this.persistSnapshot(snapshot));
      await this.writes.wait();
    } catch (error) {
      await bridge.call('restoreSnapshotDirty', diagram.id).catch(() => undefined);
      throw error;
    }
  };

  retry = async (): Promise<void> => { if (!this.isCurrent) return; this.patch({ error: '', failure: null }); await this.writes.retry(); await this.flush(); };

  /** Preserve a conflicting local canvas as a new entity without replacing the newer original. */
  async saveConflictCopy(): Promise<PadDiagram> {
    this.assertEditable();
    const epoch = this.visibilityEpoch;
    if (this.state.privacyPending) throw new Error('Wait for the canvas access check.');
    const original = this.state.diagram;
    if (!original) throw new Error('There is no canvas draft to preserve.');
    const replacement = this.pendingReplacement?.diagramId === original.id ? this.pendingReplacement.patch : null;
    let snapshot = this.unconfirmedSnapshot;
    if (!replacement && this.bridge && this.state.engineReady) snapshot = this.capture(await this.bridge.call('__flushChecked', original.id), original.id) ?? snapshot;
    this.assertEditable(original.id);
    if (epoch !== this.visibilityEpoch) throw new Error('The visibility of linked notes changed. Retry the recovery.');
    const copy = await request<PadDiagram>('canvas.copyDraft', {
      title: (replacement?.title ?? original.title) + (this.options.language === 'zh' ? ' — 草稿副本' : ' — Draft Copy'),
      diagram: { ...original, xmlContent: replacement?.xmlContent ?? snapshot?.xmlContent ?? original.xmlContent,
        svgPreview: replacement?.svgPreview ?? snapshot?.svgPreview ?? original.svgPreview ?? null },
    });
    this.assertActive();
    this.writes.discard(new Error('The draft has been preserved as a separate Pad.'));
    this.unconfirmedSnapshot = null;
    this.pendingReplacement = null;
    if (epoch !== this.visibilityEpoch || this.state.diagram?.id !== original.id) {
      // The copy already exists. Never mount the response from before a lock;
      // selecting its ID goes through open() and a fresh, protected canvas.get.
      this.options.onChanged();
      return copy;
    }
    this.acceptingSnapshots = false;
    this.patch({ diagram: copy, selection: emptySelection, error: '', failure: null });
    await this.refreshCatalog();
    if (epoch === this.visibilityEpoch) await this.mountDiagram();
    this.options.onChanged();
    return copy;
  }

  async applySource(source: string): Promise<void> {
    this.assertEditable();
    if (this.state.loading || this.state.privacyPending) throw new Error('Wait for the current canvas operation to finish.');
    const visibility = this.visibilityEpoch;
    const frame = this.frame;
    const previouslyInert = frame?.inert ?? false;
    if (frame) { frame.inert = true; if (document.activeElement === frame) frame.blur(); }
    this.patch({ loading: true });
    try {
      await flushWorkspaceChanges();
      this.assertEditable();
      if (visibility !== this.visibilityEpoch) throw new Error('The visibility of linked notes changed. Recheck the source.');
      const diagram = this.state.diagram;
      if (!diagram) return;
      const generation = this.loadGeneration;
      const replacement = await compilePadSource(source, diagram.xmlContent, await padApi.notes(), this.options.dark);
      await this.writes.wait();
      if (generation !== this.loadGeneration || this.state.diagram?.id !== diagram.id) throw new Error('The active canvas changed while applying the source.');
      this.acceptingSnapshots = false;
      const pending = { diagramId: diagram.id, patch: replacement };
      this.pendingReplacement = pending;
      let saved: PadDiagram | null = null;
      try {
        await this.writes.enqueue(async () => {
          this.assertEditable(diagram.id);
          if (!saved) { saved = await padApi.update(diagram.id, replacement, this.tokenFor(diagram.id)); this.acceptSaved(saved); }
          await this.mountDiagram();
          if (this.pendingReplacement === pending) this.pendingReplacement = null;
          this.options.onChanged();
        });
      } catch (error) { this.acceptingSnapshots = !this.state.privacyPending && !isPadUnavailable(this.state.diagram); throw error; }
    } finally {
      if (frame && visibility === this.visibilityEpoch) frame.inert = previouslyInert;
      this.patch({ loading: false });
    }
  }

  async locate(diagramId: string, target: {pageId?: string; cellId?: string; noteId?: string}): Promise<void> {
    this.focusTarget = target;
    await this.open(diagramId);
    await this.consumeFocusTarget();
  }

  private async consumeFocusTarget(): Promise<void> {
    if (!this.focusTarget || !this.state.visualReady || !this.bridge) return;
    const target = this.focusTarget;
    this.focusTarget = null;
    if (target.cellId) await this.bridge.call('focusAndSelectCell', target.pageId ?? null, target.cellId, 820);
    else if (target.noteId) await this.bridge.call('spotlightTarget', target.pageId ?? null, null, target.noteId, true);
  }
}
