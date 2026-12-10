import { padApi } from './padApi';
import { padRequest } from './padStore';
import { readPadSnapshot } from './padPersistence';
import { isPadUnavailable } from './types';
import type { PadBridge } from './padNoteBridge';
import type { PadDiagram, PadSnapshot } from './types';

/** Only an actual, unacknowledged frame edit should retain the old CAS token. */
export async function captureProtectedDraft(bridge: PadBridge, id: string, revoked: string[]): Promise<PadSnapshot | null> {
  if (await bridge.call<boolean>('isComposing')) {
    await bridge.call('redactLockedNotesAcrossAllPages', revoked);
  }
  const value = await bridge.call('flushSnapshotNow', true, false, true);
  return readPadSnapshot(value, id);
}

/** The legacy iframe scrub removes formula projections but leaves primary labels in
 * undo. Rebuild from a protected core projection, redacting a local draft separately
 * so that its unacknowledged contents never get rebased onto a fresh owner token. */
export async function readProtectedPad(
  original: PadDiagram, local: PadSnapshot | null, revoked: readonly string[], failedWrite: boolean,
): Promise<PadDiagram> {
  const fresh = await padApi.get(original.id);
  if (fresh.id !== original.id) throw new Error('The protected canvas owner changed.');
  if (isPadUnavailable(fresh)) return fresh;
  if (!local && !failedWrite) return fresh;
  const catalog = await padApi.notes(true);
  const protectedIds = new Set(revoked);
  for (const note of catalog) {
    if (note.isLocked || note.isDeleted || note.isRedacted) protectedIds.add(note.id.toUpperCase());
  }
  const result = await padRequest<{ xml: string }>('canvas.xml.redact', {
    xml: local?.xmlContent ?? original.xmlContent, noteIds: [...protectedIds], removeBindings: false,
  });
  if (typeof result.xml !== 'string' || !result.xml.trim()) throw new Error('The protected projection returned no canvas XML.');
  return { ...original, xmlContent: result.xml, svgPreview: null };
}
