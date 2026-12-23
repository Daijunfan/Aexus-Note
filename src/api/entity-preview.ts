import type { EntityPreview, EntityPreviewRequest } from '../types';
import { request } from './request';

export function fetchEntityPreviews(items: readonly EntityPreviewRequest[]) {
  return request<{ items: EntityPreview[] }>('entity.preview.batch', { items });
}
