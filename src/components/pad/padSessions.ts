import { withWorkspaceWriteBarrier } from '../../store/transitions';
import type { PadController } from './PadController';
import { padApi } from './padApi';
import type { PadDiagram } from './types';
import { padVersion } from './padVersion';
import { assertPadStore, padStoreVersion } from './padStore';

type PadAcknowledged = Pick<PadDiagram, 'updatedAt'>;
const sessions = new Set<PadController>();

if (typeof window !== 'undefined') window.addEventListener('aexus:store-replaced', () => { sessions.clear(); });

export function registerPadSession(controller: PadController): () => void {
  sessions.add(controller);
  return () => { sessions.delete(controller); };
}

export async function deletePad(id: string, acknowledged: PadAcknowledged): Promise<void> {
  const generation = padStoreVersion();
  await withWorkspaceWriteBarrier(async () => {
    assertPadStore(generation);
    const owner = [...sessions].find((session) => session.getSnapshot().diagram?.id === id);
    if (owner) await owner.remove(id);
    else await padApi.remove(id, padVersion(acknowledged));
  });
}

/** Raw field write for registered flush handlers, which must never enter another barrier. */
export async function updatePadFields(id: string, patch: Partial<PadDiagram>, acknowledged?: PadAcknowledged): Promise<PadDiagram> {
  const generation = padStoreVersion();
  const owner = [...sessions].find((session) => session.getSnapshot().diagram?.id === id);
  if (!owner) {
    const saved = await padApi.update(id, patch, padVersion(acknowledged));
    assertPadStore(generation);
    return saved;
  }
  await owner.update(patch);
  assertPadStore(generation);
  const state = owner.getSnapshot();
  const saved = state.diagram?.id === id ? state.diagram : state.catalog.find((entry) => entry.id === id);
  if (!saved) throw new Error('The saved Pad is no longer available. Reload the library.');
  return saved;
}

export async function updatePad(id: string, patch: Partial<PadDiagram>, acknowledged?: PadAcknowledged): Promise<void> {
  const generation = padStoreVersion();
  await withWorkspaceWriteBarrier(async () => {
    assertPadStore(generation);
    await updatePadFields(id, patch, acknowledged);
  });
}
