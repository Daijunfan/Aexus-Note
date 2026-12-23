import { linkSnapshot } from './padLinkBridge';
import { isEnglishDocument } from '../common/useLanguage';
import { numberValue, record, stringValue } from './types';

function padError(zh: string, en: string): Error {
  return new Error(isEnglishDocument() ? en : zh);
}
import type { PadSnapshot } from './types';

interface WriteJob {
  run: () => Promise<void>;
  reject: (reason: unknown) => void;
}

/** A failed write stops following writes until an explicit retry succeeds. */
export class PadWriteQueue {
  private jobs: WriteJob[] = [];
  private running = false;
  private failure: unknown = null;
  private invalidation: Error | null = null;
  private waiters: Array<{resolve: () => void; reject: (reason: unknown) => void}> = [];
  constructor(private onState: (saving: boolean, error?: unknown) => void) {}

  get hasPending(): boolean {
    return this.jobs.length > 0 || this.running || this.failure !== null || this.invalidation !== null;
  }

  enqueue<T>(action: () => Promise<T>): Promise<T> {
    if (this.invalidation) return Promise.reject(this.invalidation);
    const promise = new Promise<T>((resolve, reject) => {
      this.jobs.push({ run: async () => resolve(await action()), reject });
    });
    if (!this.failure) void this.drain();
    return promise;
  }

  async wait(): Promise<void> {
    if (this.invalidation) throw this.invalidation;
    if (this.failure) throw this.failure;
    if (!this.jobs.length && !this.running) return;
    return new Promise<void>((resolve, reject) => this.waiters.push({ resolve, reject }));
  }

  async retry(): Promise<void> {
    if (this.invalidation) throw this.invalidation;
    this.failure = null;
    void this.drain();
    await this.wait();
  }

  /** Used only after an explicit recovery action has preserved the user's draft. */
  discard(reason: Error): void {
    if (this.running) throw padError('请等待当前保存完成后再恢复草稿。', 'Wait for the current write before recovering the draft.');
    for (const job of this.jobs.splice(0)) job.reject(reason);
    for (const waiter of this.waiters.splice(0)) waiter.reject(reason);
    this.failure = null;
    this.onState(false);
  }

  /** Store replacement permanently retires this owner, including queued retries. */
  invalidate(reason: Error): void {
    this.invalidation = reason;
    for (const job of this.jobs.splice(0)) job.reject(reason);
    for (const waiter of this.waiters.splice(0)) waiter.reject(reason);
    this.failure = null;
    this.onState(false);
  }

  private async drain(): Promise<void> {
    if (this.running || this.failure || this.invalidation) return;
    this.running = true;
    this.onState(true);
    while (this.jobs.length && !this.invalidation) {
      const job = this.jobs[0];
      try { await job.run(); this.jobs.shift(); }
      catch (error) {
        if (this.invalidation) break;
        this.failure = error;
        job.reject(error);
        break;
      }
    }
    this.running = false;
    if (this.invalidation) return;
    this.onState(false, this.failure ?? undefined);
    for (const waiter of this.waiters.splice(0)) {
      if (this.failure) waiter.reject(this.failure);
      else waiter.resolve();
    }
  }
}

export function readPadSnapshot(value: unknown, expectedId: string): PadSnapshot | null {
  if (value === null || value === undefined || value === false) return null;
  const source = linkSnapshot(record(value));
  const diagramId = stringValue(source.diagramId);
  const xmlContent = stringValue(source.xmlContent);
  if (diagramId !== expectedId) throw padError('画布快照属于其他节点流图。', 'Canvas snapshot belongs to a different diagram.');
  if (!xmlContent.trim()) throw padError('画布快照缺少 XML 内容。', 'Canvas snapshot contains no XML.');
  const nodeCount = numberValue(source.nodeCount, -1);
  const edgeCount = numberValue(source.edgeCount, -1);
  const pageCount = numberValue(source.pageCount, -1);
  if (nodeCount < 0 || edgeCount < 0 || pageCount < 1) throw padError('画布快照包含无效的计数信息。', 'Canvas snapshot contains invalid counts.');
  if (!Array.isArray(source.bindings) || !Array.isArray(source.directedEdges)) throw padError('画布快照缺少绑定索引。', 'Canvas snapshot is missing binding indexes.');
  const bindings = source.bindings.map((item: unknown) => {
    const binding = record(item);
    const noteId = stringValue(binding.noteId);
    const cellId = stringValue(binding.cellId);
    const pageId = stringValue(binding.pageId);
    if (!noteId || !cellId || !pageId) throw padError('画布快照包含无效的笔记绑定。', 'Canvas snapshot contains an invalid note binding.');
    return { diagramId, noteId, cellId, pageId, pageName: stringValue(binding.pageName), cellLabel: stringValue(binding.cellLabel), updatedAt: Date.now() / 1000 };
  });
  const directedEdges = source.directedEdges.map((item: unknown) => {
    const edge = record(item);
    const sourceNoteId = stringValue(edge.sourceNoteId);
    const targetNoteId = stringValue(edge.targetNoteId);
    if (!sourceNoteId || !targetNoteId) throw padError('画布快照包含无效的有向连线。', 'Canvas snapshot contains an invalid directed edge.');
    return { sourceNoteId, targetNoteId, label: stringValue(edge.label) };
  });
  return { diagramId, xmlContent, svgPreview: typeof source.svgPreview === 'string' ? source.svgPreview : undefined, nodeCount, edgeCount, pageCount, bindings, directedEdges };
}
