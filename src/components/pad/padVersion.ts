import { isEnglishDocument } from '../common/useLanguage';

export function padVersion(entity: { updatedAt?: unknown } | null | undefined): number {
  const value = entity?.updatedAt;
  if (typeof value !== 'number' || !Number.isFinite(value)) {
    throw new Error(isEnglishDocument()
      ? 'The entity has no valid revision. Reload it before saving.'
      : '当前实体缺少有效版本标记，请重新载入后再保存。');
  }
  return value;
}
