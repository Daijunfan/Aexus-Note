import { WorkspaceRequestError } from '../../api/errors';

export function isPadConflict(error: unknown): boolean {
  return error instanceof WorkspaceRequestError && error.code === 'conflict';
}
