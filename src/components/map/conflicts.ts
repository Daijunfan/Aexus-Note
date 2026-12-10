import { WorkspaceRequestError } from '../../api';

export interface EntityConflict {
  entity?: string; id?: string; expectedUpdatedAt?: number; actualUpdatedAt?: number;
}
export function readEntityConflict(cause: unknown): EntityConflict | null {
  if (!(cause instanceof WorkspaceRequestError) || cause.code !== 'conflict') return null;
  const details = cause.details;
  if (!details || typeof details !== 'object' || Array.isArray(details)) return {};
  const fields = details as Record<string, unknown>;
  return {
    entity: typeof fields.entity === 'string' ? fields.entity : undefined,
    id: typeof fields.id === 'string' ? fields.id : undefined,
    expectedUpdatedAt: typeof fields.expectedUpdatedAt === 'number' && Number.isFinite(fields.expectedUpdatedAt) ? fields.expectedUpdatedAt : undefined,
    actualUpdatedAt: typeof fields.actualUpdatedAt === 'number' && Number.isFinite(fields.actualUpdatedAt) ? fields.actualUpdatedAt : undefined,
  };
}
