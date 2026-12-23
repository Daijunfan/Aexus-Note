import { Braces, Code2, FileCode, PenTool, Presentation, Sigma } from 'lucide-react';
import { STUDIO_PAGE_SPECS } from '../workspace/studioPageCatalog';
import type { StudioPageKind } from '../workspace/studioPageCatalog';
import type { Labeler, SidebarMenuItem } from './ui';

export function studioPageIcon(studioKind: StudioPageKind) {
  switch (studioKind) {
    case 'html': return <Code2 size={14} />;
    case 'markdown': return <FileCode size={14} />;
    case 'svg': return <PenTool size={14} />;
    case 'latex': return <Sigma size={14} />;
    case 'slides': return <Presentation size={14} />;
    case 'data': return <Braces size={14} />;
  }
}

export function buildPageCreationItems(options: {
  t: Labeler;
  onCreateStudioPage: (kind: StudioPageKind) => void;
}): SidebarMenuItem[] {
  const { t, onCreateStudioPage } = options;
  return STUDIO_PAGE_SPECS.map(spec => ({
    label: t(spec.menuLabelZh, spec.menuLabelEn),
    icon: studioPageIcon(spec.kind),
    onSelect: () => onCreateStudioPage(spec.kind),
  }));
}
