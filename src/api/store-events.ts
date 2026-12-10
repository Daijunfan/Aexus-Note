import { useWorkspaceStore } from '../store/workspace';

export function isStoreReplacement(operation: string): boolean {
  return operation === 'backup.restore' || operation === 'database.import';
}

/** Called only after the backend has committed a replacement. Never retry that write. */
export function notifyStoreReplaced(operation: string): void {
  try {
    // Retire draft/bridge generations before navigation can unmount their owners.
    if (typeof window !== 'undefined') {
      window.dispatchEvent(new CustomEvent('aexus:store-replaced', { detail: { operation } }));
    }
    useWorkspaceStore.getState().resetSession();
  } catch (failure) {
    const error = failure instanceof Error ? failure : new Error(String(failure));
    console.error('The workspace was replaced, but a view could not reset.', error);
    if (typeof window !== 'undefined') {
      window.dispatchEvent(new CustomEvent('aexus:operation-error', { detail: { error } }));
    }
  }
}
