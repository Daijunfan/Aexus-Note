import { padRequest as request } from './padStore';
import { padApi } from './padApi';
import { countPadChecklist } from './padNoteActions';
import { padVersion } from './padVersion';
import { errorMessage, isPrivateNote, record, stringValue } from './types';
import type { DrawioMethod, PadDiagram, PadNoteSummary } from './types';

export interface PadBridge {
  call<T = unknown>(method: DrawioMethod | string, ...args: unknown[]): Promise<T>;
  dispose(): void;
}

interface Candidate { id: string; key: string; kind: 'ordinary' | 'unknown' }
type ResolvedNote = { note: PadNoteSummary; detached: boolean } | null;
interface Projection {
  notes: Map<string, PadNoteSummary>;
  ordinaryIds: Set<string>;
  detachedIds: Set<string>;
  boundIds: Set<string>;
  restoreTitles: Set<string>;
  cellLabels: Map<string, Set<string>>;
}

function key(id: string): string { return id.trim().toUpperCase(); }
function missingNote(error: unknown): boolean {
  return /(?:^|\b)(?:detached )?note not found\b/i.test(errorMessage(error));
}

function segmentText(segment: Record<string, unknown>): string {
  const paragraphs = record(segment.richText).paragraphs;
  if (Array.isArray(paragraphs)) return paragraphs.map((value: unknown) => {
    const runs = record(value).runs;
    return Array.isArray(runs) ? runs.map((run: unknown) => stringValue(record(run).text)).join('') : '';
  }).join('\n');
  const rows = record(record(segment.table).data).rows;
  if (Array.isArray(rows)) return rows.map((row: unknown) => Array.isArray(row) ? row.map((value: unknown) => stringValue(value)).join('\t') : '').join('\n');
  if (segment.audio) return stringValue(record(segment.audio).transcript);
  if (segment.bookmark) {
    const value = record(segment.bookmark);
    return [value.title, value.descriptionText, value.url].map((item) => stringValue(item).trim()).filter(Boolean).join(' — ');
  }
  if (segment.drawioDiagram) return stringValue(record(segment.drawioDiagram).caption);
  return stringValue(record(segment.latex).expression);
}

/** Keep metadata only: decrypted bodies never stay in the canvas projection cache. */
function project(note: PadNoteSummary, detached = false): PadNoteSummary {
  const result = { ...note };
  delete result.document;
  delete result.plainText;
  delete result.outgoingLinks;
  delete result.backlinks;
  if (isPrivateNote(note) || note.document === null) {
    return { ...result, title: '', snippet: '', tags: [], isRedacted: true, wordCount: 0,
      checklistDone: 0, checklistTotal: 0, hasChecklist: false, hasMath: false,
      hasTables: false, hasSketches: false, hasAttachments: false };
  }
  const segments = record(note.document).segments;
  if (Array.isArray(segments)) {
    const values = segments.map(record);
    const checklist = countPadChecklist(note.document);
    const plain = values.map(segmentText).join('\n').trim();
    const lines = plain.split(/\r\n|[\n\r\u2028\u2029]/).map((line) => line.trim()).filter(Boolean);
    const richRuns = values.flatMap((segment) => {
      const paragraphs = record(segment.richText).paragraphs;
      return Array.isArray(paragraphs) ? paragraphs.flatMap((paragraph: unknown) => {
        const runs = record(paragraph).runs;
        return Array.isArray(runs) ? runs.map(record) : [];
      }) : [];
    });
    result.snippet = detached ? lines.slice(1, 3).join(' ') : note.snippet ?? lines.slice(1, 3).join(' ');
    result.checklistDone = checklist.done;
    result.checklistTotal = checklist.total;
    result.hasChecklist = checklist.total > 0;
    result.hasTables = values.some((segment) => segment.table !== undefined);
    result.hasSketches = values.some((segment) => segment.sketch !== undefined);
    result.hasAttachments = values.some((segment) => segment.attachment !== undefined || segment.audio !== undefined);
    result.hasMath = note.hasMath === true || values.some((segment) => segment.latex !== undefined)
      || richRuns.some((run) => Boolean(stringValue(run.latexExpression).trim() || stringValue(run.mathResult).trim()));
    if (detached || typeof note.wordCount !== 'number') {
      result.wordCount = Array.from(new Intl.Segmenter(undefined, { granularity: 'grapheme' }).segment(plain)).length;
    }
  }
  if (detached) {
    result.folderName = globalThis.document?.documentElement.lang.startsWith('zh') ? 'Pad 独立笔记' : 'Pad Note';
    result.folderColorHex = '#AF52DE';
    result.tags = [];
  }
  return result;
}

/** Session-only note projections; all authoritative writes go through the core. */
export class PadNoteBridge {
  heatmap = false;
  private notes = new Map<string, PadNoteSummary>();
  private detachedIds = new Set<string>();
  private observedIds = new Set<string>();
  private purgedIds = new Set<string>();
  private autoSpawnedIds = new Set<string>();
  private boundIds = new Set<string>();
  private refreshGeneration = 0;
  private lastProjectionKey = '';
  private pendingTitles = new Map<string, { noteId: string; title: string }>();
  private pendingBindings = new Map<string, Map<string, string>>();
  private retired = false;

  invalidate(): void {
    this.retired = true; this.refreshGeneration += 1; this.lastProjectionKey = '';
    this.notes.clear(); this.detachedIds.clear(); this.observedIds.clear();
    this.purgedIds.clear(); this.autoSpawnedIds.clear(); this.boundIds.clear();
    this.pendingTitles.clear(); this.pendingBindings.clear();
  }

  /** Revoke metadata before any asynchronous catalog or XML operation starts. */
  maskVisibility(ids?: readonly string[]): string[] {
    this.refreshGeneration += 1; this.lastProjectionKey = '';
    const targets = new Set((ids ?? []).map(key));
    if (!ids) for (const [id, note] of this.notes) {
      if (note.isLocked && !this.detachedIds.has(id)) targets.add(id);
    }
    for (const id of targets) {
      this.pendingTitles.delete(id);
      const note = this.notes.get(id);
      if (note && !this.detachedIds.has(id)) {
        this.notes.set(id, project({ ...note, isLocked: true, isUnlocked: false, isRedacted: true }));
      }
    }
    return [...targets];
  }

  get hasPendingTitles(): boolean { return this.pendingTitles.size > 0; }
  get(id: string): PadNoteSummary | undefined { return this.notes.get(key(id)); }
  isDetached(id: string): boolean { return this.detachedIds.has(key(id)); }

  /** Existing Notes dropped onto the canvas never qualify for automatic trashing. */
  rememberExisting(note: PadNoteSummary, detached = false): void {
    this.remember(note, detached);
  }

  rememberCreated(note: PadNoteSummary): void {
    this.remember(note, false);
    this.autoSpawnedIds.add(key(note.id));
  }

  private remember(note: PadNoteSummary, detached: boolean): void {
    if (this.retired) return;
    this.refreshGeneration += 1; this.lastProjectionKey = '';
    this.boundIds.add(key(note.id));
    this.notes.set(key(note.id), project(note, detached));
    if (detached) this.detachedIds.add(key(note.id));
    else this.observedIds.add(key(note.id));
  }

  private async resolveUnknown(id: string): Promise<ResolvedNote> {
    try { return { note: await padApi.note(id), detached: false }; }
    catch (error) { if (!missingNote(error)) throw error; }
    try { return { note: await padApi.detachedNote(id), detached: true }; }
    catch (error) { if (!missingNote(error)) throw error; }
    return null;
  }

  private async readProjection(diagramId: string, generation: number, xmlContent?: string): Promise<Projection | null> {
    for (let attempt = 0; attempt < 2; attempt += 1) {
      const [detached, ordinaryBindings] = await Promise.all([
        padApi.detachedNotes(diagramId), padApi.bindings(diagramId),
      ]);
      if (generation !== this.refreshGeneration) return null;
      const xml = xmlContent ?? (await padApi.get(diagramId)).xmlContent;
      const inspection = record(await request('canvas.xml.inspect', { xml }));
      if (generation !== this.refreshGeneration) return null;
      const bindings = Array.isArray(inspection.bindings) ? inspection.bindings.map(record) : [];
      const inspectedIds = new Set(bindings.map((binding) => key(stringValue(binding.noteId))));
      const restoreTitles = new Set(bindings.filter((binding) => /^(Locked|Deleted) Note$/.test(stringValue(binding.cellLabel).trim()))
        .map((binding) => key(stringValue(binding.noteId))));
      const cellLabels = new Map<string, Set<string>>();
      for (const binding of bindings) {
        const nid = key(stringValue(binding.noteId));
        if (!nid) continue;
        let labels = cellLabels.get(nid);
        if (!labels) { labels = new Set(); cellLabels.set(nid, labels); }
        labels.add(stringValue(binding.cellLabel).trim());
      }
      const pendingBindings = this.pendingBindings.get(diagramId);
      if (pendingBindings) for (const [id, noteId] of pendingBindings) {
        if (inspectedIds.has(id)) pendingBindings.delete(id);
        else bindings.push({ noteId });
      }
      // A canvas only needs metadata for its own cells. Check previous owners
      // once more for deletion or a pending unbind before dropping them.
      const allBindings = [...ordinaryBindings, ...bindings];
      const boundIds = new Set(allBindings.map(binding => key(stringValue(binding.noteId))).filter(Boolean));
      const matchingIds = [...new Set([...boundIds, ...this.observedIds])];
      const catalog = matchingIds.length
        ? await request<PadNoteSummary[]>('note.list', { includeDeleted: true, matchingIds }) : [];
      if (generation !== this.refreshGeneration) return null;
      const ordinaryIds = new Set(catalog.map((note) => key(note.id)));
      const detachedIds = new Set(detached.map((note) => key(note.id)));
      const notes = new Map([...catalog.map((note) => project(note)), ...detached.map((note) => project(note, true))]
        .map((note) => [key(note.id), note]));
      const candidates = new Map<string, Candidate>();
      for (const binding of allBindings) {
        const id = stringValue(binding.noteId);
        if (!id) continue;
        const normalized = key(id);
        if (detachedIds.has(normalized) || notes.get(normalized)?.isDeleted) continue;
        candidates.set(normalized, {
          id: notes.get(normalized)?.id ?? id, key: normalized,
          kind: ordinaryIds.has(normalized) ? 'ordinary' : 'unknown',
        });
      }
      const pending = [...candidates.values()];
      const resolved = new Map<string, ResolvedNote>();
      const missing = new Set<string>();
      const failures: unknown[] = [];
      let cursor = 0;
      await Promise.all(Array.from({ length: Math.min(4, pending.length) }, async () => {
        while (cursor < pending.length && generation === this.refreshGeneration) {
          const candidate = pending[cursor++];
          try {
            const value = candidate.kind === 'ordinary'
              ? { note: await padApi.note(candidate.id), detached: false }
              : await this.resolveUnknown(candidate.id);
            resolved.set(candidate.key, value ? { note: project(value.note, value.detached), detached: value.detached } : null);
          } catch (error) {
            if (missingNote(error)) missing.add(candidate.key);
            else failures.push(error);
          }
        }
      }));
      if (generation !== this.refreshGeneration) return null;
      if (failures.length) throw failures[0];
      // A note may be purged between the catalog/binding and body transactions.
      if (missing.size && attempt === 0) continue;
      for (const id of missing) { notes.delete(id); ordinaryIds.delete(id); }
      for (const [id, value] of resolved) {
        if (!value) continue;
        notes.set(id, value.note);
        if (value.detached) detachedIds.add(id);
        else ordinaryIds.add(id);
      }
      return { notes, ordinaryIds, detachedIds, boundIds, restoreTitles, cellLabels };
    }
    return null;
  }

  private async pushBridgeState(generation: number, bridge: PadBridge, onBridgeMutated?: () => void, skipOverlays = false): Promise<boolean> {
    const current = () => !this.retired && generation === this.refreshGeneration;
    const privateIds = [...this.notes.values()].filter(isPrivateNote).map((note) => note.id);
    const redacted = [...new Set([...privateIds, ...this.purgedIds])];
    if (redacted.length) {
      onBridgeMutated?.();
      await bridge.call('redactLockedNotesAcrossAllPages', redacted);
      onBridgeMutated?.();
    }
    if (!current()) return false;
    if (this.purgedIds.size) {
      onBridgeMutated?.();
      await bridge.call('unbindNotesFromAllPages', [...this.purgedIds]);
      onBridgeMutated?.();
    }
    if (!current()) return false;
    if (!skipOverlays || redacted.length > 0 || this.purgedIds.size > 0) {
      await bridge.call('syncNoteMetadataOverlays', this.overlays(), this.heatmap);
      if (!current()) return false;
    }
    if (!this.hasPendingTitles || await bridge.call<boolean>('isComposing')) return current();
    for (const [id, pending] of this.pendingTitles) {
      if (!current()) return false;
      const note = this.notes.get(id);
      if (!note || isPrivateNote(note) || !this.boundIds.has(id) || !note.title.trim() || note.title !== pending.title) {
        this.pendingTitles.delete(id);
        continue;
      }
      const mutated = await bridge.call<boolean>('updateNoteTitleFromNative', pending.noteId, pending.title);
      if (mutated) onBridgeMutated?.();
      if (current() && this.pendingTitles.get(id) === pending) this.pendingTitles.delete(id);
    }
    return current();
  }

  async syncProjectedBridge(diagramId: string, bridge: PadBridge, xmlContent?: string, onBridgeMutated?: () => void, skipOverlays = false): Promise<boolean> {
    if (this.retired) return false;
    const projectionKey = `${diagramId}:${xmlContent ?? ''}`;
    if (this.lastProjectionKey === projectionKey) {
      return this.pushBridgeState(this.refreshGeneration, bridge, onBridgeMutated, skipOverlays);
    }
    return this.refresh(diagramId, bridge, xmlContent, onBridgeMutated);
  }

  async refresh(diagramId: string, bridge: PadBridge | null, xmlContent?: string, onBridgeMutated?: () => void): Promise<boolean> {
    if (this.retired) return false;
    const generation = ++this.refreshGeneration;
    const projection = await this.readProjection(diagramId, generation, xmlContent);
    if (!projection || generation !== this.refreshGeneration) return false;
    const previous = this.notes;
    for (const id of this.observedIds) if (!projection.ordinaryIds.has(id)) this.purgedIds.add(id);
    for (const id of projection.boundIds) {
      const note = projection.notes.get(id);
      const before = previous.get(id);
      const labels = projection.cellLabels.get(id);
      const canvasMatchesTitle = !!note && !!labels && labels.size > 0 && [...labels].every(label => label === note.title.trim());
      if (note && !isPrivateNote(note) && (projection.restoreTitles.has(id) || (before ? (isPrivateNote(before) || before.title !== note.title) : !canvasMatchesTitle))) {
        this.pendingTitles.set(id, { noteId: note.id, title: note.title });
      }
    }
    this.notes = projection.notes;
    this.observedIds = new Set([...projection.ordinaryIds].filter(id => projection.boundIds.has(id)));
    this.detachedIds = projection.detachedIds;
    this.boundIds = projection.boundIds;
    this.lastProjectionKey = `${diagramId}:${xmlContent ?? ''}`;
    if (!bridge) return true;
    return this.pushBridgeState(generation, bridge, onBridgeMutated);
  }

  overlays(): Record<string, unknown>[] {
    return [...this.notes.values()].filter(note => this.boundIds.has(key(note.id))).map((note) => {
      if (this.isDetached(note.id)) return {
        noteId: note.id, title: note.title, snippet: note.snippet ?? '',
        folderName: stringValue(note.folderName), folderColorHex: '#AF52DE', tags: [],
        wordCount: note.wordCount ?? 0, checklistDone: note.checklistDone ?? 0, checklistTotal: note.checklistTotal ?? 0,
        hasMath: note.hasMath === true, hasTables: note.hasTables === true, hasAttachments: note.hasAttachments === true,
        isPinned: false, isLocked: false, isRedacted: false, isDeleted: false, isDetached: true,
      };
      const privateNote = isPrivateNote(note);
      return {
        noteId: note.id, title: privateNote ? '' : note.title, snippet: privateNote ? '' : note.snippet ?? '',
        folderName: privateNote ? '' : stringValue(note.folderName), folderColorHex: stringValue(note.folderColorHex),
        tags: privateNote ? [] : Array.isArray(note.tags) ? note.tags : [],
        wordCount: privateNote ? 0 : note.wordCount ?? 0, checklistDone: privateNote ? 0 : note.checklistDone ?? 0,
        checklistTotal: privateNote ? 0 : note.checklistTotal ?? 0, hasMath: !privateNote && note.hasMath === true,
        hasTables: !privateNote && note.hasTables === true, hasAttachments: !privateNote && note.hasAttachments === true,
        isPinned: note.isPinned === true, isLocked: note.isLocked === true,
        isRedacted: privateNote, isDeleted: note.isDeleted === true, isDetached: false,
      };
    });
  }

  async handle(type: string, payload: Record<string, unknown>, diagram: PadDiagram, bridge: PadBridge): Promise<void> {
    if (this.retired) return;
    if (type === 'nodesCreated' || type === 'nodesRestored') {
      const nodes = Array.isArray(payload.nodes) ? payload.nodes.map(record) : [];
      const pending = this.pendingBindings.get(diagram.id) ?? new Map<string, string>();
      for (const node of nodes) {
        const id = stringValue(node.noteId);
        if (id) pending.set(key(id), id);
      }
      this.pendingBindings.set(diagram.id, pending);
      await this.refresh(diagram.id, null, diagram.xmlContent);
      const purged: string[] = [];
      for (const node of nodes) {
        const id = stringValue(node.noteId);
        if (!id) continue;
        if (this.purgedIds.has(key(id))) { pending.delete(key(id)); purged.push(id); continue; }
        let known = this.get(id);
        if (!known) {
          const existing = await this.resolveUnknown(id);
          if (existing) { this.remember(existing.note, existing.detached); known = this.get(id); }
        }
        if (known) {
          if (known.isDeleted && type === 'nodesRestored' && !this.isDetached(known.id)) await padApi.restoreNote(known.id, padVersion(known));
          continue;
        }
        // Undo or old clipboard data can refer to a deleted Pad-only note.
        // A restored reference never grants permission to create a Notes note.
        if (type === 'nodesRestored') { pending.delete(key(id)); purged.push(id); continue; }
        const source = this.get(stringValue(node.clonedFromNoteId));
        const text = source && !source.isDeleted && !source.isLocked ? source.snippet ?? '' : '';
        const title = stringValue(node.plainTitle).trim() || 'New Node';
        const note = await padApi.createNote(id, title, text, diagram.folderId);
        this.rememberCreated(note);
        if (key(note.id) !== key(id)) await bridge.call('bindCellToExistingNote', stringValue(node.cellId), note.id, isPrivateNote(note) ? '' : note.title);
      }
      if (purged.length) {
        await bridge.call('redactLockedNotesAcrossAllPages', purged);
        await bridge.call('unbindNotesFromAllPages', purged);
      }
    } else if (type === 'nodesRenamed') {
      const nodes = Array.isArray(payload.nodes) ? payload.nodes.map(record) : [];
      await this.refresh(diagram.id, null, diagram.xmlContent);
      for (const node of nodes) {
        const id = stringValue(node.noteId);
        const title = stringValue(node.plainTitle).trim();
        const known = this.get(id);
        if (!known || !title || isPrivateNote(known) || title === known.title) continue;
        const detached = this.isDetached(id);
        const version = padVersion({ updatedAt: known.updatedAt });
        const saved = detached
          ? await padApi.updateDetachedNote(known.id, { title }, version)
          : await padApi.renameNote(known.id, title, version);
        this.remember(saved, detached);
      }
    } else if (type === 'nodesRemovedFromDiagram') {
      const ids = Array.isArray(payload.unreferencedNoteIds) ? payload.unreferencedNoteIds.filter((id): id is string => typeof id === 'string') : [];
      for (const id of ids) this.pendingBindings.get(diagram.id)?.delete(key(id));
      await this.refresh(diagram.id, null, diagram.xmlContent);
      for (const id of ids) {
        const note = this.get(id);
        if (!note || !this.autoSpawnedIds.has(key(id)) || note.isDeleted || note.isLocked || note.snippet?.trim()
          || note.hasChecklist || note.hasTables || note.hasSketches || note.hasAttachments || note.hasMath) continue;
        await padApi.trashNote(note.id, padVersion(note));
      }
    }
    await this.refresh(diagram.id, bridge, diagram.xmlContent);
  }
}
