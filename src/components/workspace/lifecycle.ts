import { useSyncExternalStore } from 'react';

let generation = 0;
const listeners = new Set<() => void>();
export const workspaceGeneration = () => generation;
export function onWorkspaceReplacement(listener: () => void): () => void {
  listeners.add(listener); return () => { listeners.delete(listener); };
}
export function useWorkspaceGeneration(): number {
  return useSyncExternalStore(onWorkspaceReplacement, workspaceGeneration, workspaceGeneration);
}
export class WorkspaceOwnershipExpired extends Error {
  constructor() { super('The workspace store was replaced. This editor no longer owns its previous data.'); this.name = 'WorkspaceOwnershipExpired'; }
}
export function assertWorkspaceGeneration(expected: number): void {
  if (expected !== generation) throw new WorkspaceOwnershipExpired();
}
window.addEventListener('aexus:store-replaced', () => {
  generation += 1;
  for (const listener of [...listeners]) listener();
});
