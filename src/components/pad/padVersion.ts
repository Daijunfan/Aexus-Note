export function padVersion(entity: { updatedAt?: unknown } | null | undefined): number {
  const value = entity?.updatedAt;
  if (typeof value !== 'number' || !Number.isFinite(value)) throw new Error('The entity has no valid revision. Reload it before saving.');
  return value;
}
