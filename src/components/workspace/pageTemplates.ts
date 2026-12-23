import { workspaceRequest } from './api';
import type { PageBlock } from './domain';
import { normalizeBlock, object } from './domain';
import { afterWrites, token } from './persistence';

export interface PageTemplate {
  id: string; title: string; subtitle: string; icon: string; category: string; tintHex: string;
  coverPreset?: string | null; previewBlocks: PageBlock[]; defaultProperties: Record<string, string>;
  createsStandaloneDatabase: boolean; embedsInlineDatabase: boolean;
}
function normalizeTemplate(value: unknown): PageTemplate {
  const raw = object(value);
  if (typeof raw.id !== 'string' || !raw.id) throw new Error('The page template has no identifier.');
  return { id: raw.id, title: typeof raw.title === 'string' ? raw.title : '',
    subtitle: typeof raw.subtitle === 'string' ? raw.subtitle : typeof raw.snippet === 'string' ? raw.snippet : '',
    icon: typeof raw.icon === 'string' ? raw.icon : 'doc.text', category: typeof raw.category === 'string' ? raw.category : 'saved',
    tintHex: typeof raw.tintHex === 'string' ? raw.tintHex : '#007AFF',
    coverPreset: typeof raw.coverPreset === 'string' ? raw.coverPreset : null,
    previewBlocks: Array.isArray(raw.previewBlocks) ? raw.previewBlocks.map(normalizeBlock) : [],
    defaultProperties: object(raw.defaultProperties) as Record<string, string>,
    createsStandaloneDatabase: raw.createsStandaloneDatabase === true, embedsInlineDatabase: raw.embedsInlineDatabase === true };
}
export async function listPageTemplates(): Promise<PageTemplate[]> {
  return (await workspaceRequest<unknown[]>('pages.template.list')).map(normalizeTemplate);
}
export async function applyPageTemplate(templateId: string, targetPageId: string) {
  await afterWrites('page', targetPageId, current => workspaceRequest('pages.template.apply', {
    templateId, targetPageId, expectedUpdatedAt: token(current.updatedAt),
  }));
}
