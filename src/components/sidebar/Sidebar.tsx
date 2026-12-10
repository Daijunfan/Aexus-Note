import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { flushSync } from 'react-dom';
import { useSidebarProjection } from './useSidebarProjection';
import { MapLibrary } from '../map';
import { PadLibrary } from '../pad';
import { TagsSidebar } from './TagsSidebar';
import { TreeSidebar } from './TreeSidebar';
import { AttachmentsSidebar, TrashSidebar } from './UtilitySidebars';
import type { SidebarFilter, SidebarProps } from './props';
import type { TagsSidebarViewState, TreeSidebarViewState } from './viewState';
import './sidebar.css';

export function Sidebar(props: SidebarProps) {
  const generation = useRef(0);
  const [session, setSession] = useState<number | null>(0);
  useLayoutEffect(() => {
    let live = true;
    const replace = () => {
      const next = ++generation.current;
      // The shared store resets navigation immediately after this event. Remove
      // old inputs, portals and command owners before mounting the new tree.
      flushSync(() => setSession(null));
      queueMicrotask(() => {
        if (live && generation.current === next) setSession(next);
      });
    };
    window.addEventListener('aexus:store-replaced', replace);
    return () => {
      live = false;
      window.removeEventListener('aexus:store-replaced', replace);
    };
  }, []);
  if (session === null) return null;
  return <SidebarSession key={session} {...props} onSelect={(id, kind) => {
    if (session === generation.current) props.onSelect(id, kind);
  }} />;
}

function SidebarSession(props: SidebarProps) {
  const [folderRequest, setFolderRequest] = useState<number | null>(null);
  const [smartRequest, setSmartRequest] = useState<number | null>(null);
  const [selectTagRequest, setSelectTagRequest] = useState<string | null>(null);
  const [treeView, setTreeView] = useState<TreeSidebarViewState>();
  const [tagsView, setTagsView] = useState<TagsSidebarViewState>();
  const [attachmentKind, setAttachmentKind] = useState<string | null>(null);
  const [trashKind, setTrashKind] = useState<'notes' | 'notion' | null>(null);
  const [attachmentEpoch, setAttachmentEpoch] = useState(0);
  useSidebarProjection(() => {
    setSelectTagRequest(null);
    setTagsView(undefined);
    setAttachmentEpoch(value => value + 1);
  });
  const updateFilter = useCallback((filter: SidebarFilter) => {
    if ('attachmentKind' in filter) setAttachmentKind(filter.attachmentKind ?? null);
    if ('trashKind' in filter) setTrashKind(filter.trashKind ?? null);
    props.onFilterChange?.(filter);
  }, [props.onFilterChange]);
  useEffect(() => {
    const folder = () => setFolderRequest(value => (value ?? 0) + 1);
    const smart = () => setSmartRequest(value => (value ?? 0) + 1);
    const selectTag = (event: Event) => {
      const detail: unknown = (event as CustomEvent<unknown>).detail;
      if (!detail || typeof detail !== 'object' || !('tag' in detail) || typeof detail.tag !== 'string') return;
      const tag = detail.tag.trim().replace(/^#+|#+$/g, '');
      if (tag) setSelectTagRequest(tag);
    };
    window.addEventListener('aexus:create-folder', folder);
    window.addEventListener('aexus:create-smart-folder', smart);
    window.addEventListener('aexus:select-tag', selectTag);
    return () => {
      window.removeEventListener('aexus:create-folder', folder);
      window.removeEventListener('aexus:create-smart-folder', smart);
      window.removeEventListener('aexus:select-tag', selectTag);
    };
  }, []);
  switch (props.section) {
    case 'pad':
      return <PadLibrary selectedId={props.selectedId} onSelect={id => props.onSelect(id ?? '', id ? 'drawio' : 'none')} />;
    case 'map':
      return <MapLibrary selectedId={props.selectedId} onSelect={id => props.onSelect(id ?? '', id ? 'topology' : 'none')} />;
    case 'tags':
    case 'smart-folders':
      return <TagsSidebar {...props} selectTagRequest={selectTagRequest} onSelectTagRequestConsumed={() => setSelectTagRequest(null)} viewState={tagsView} onViewStateChange={setTagsView} createSmartFolderRequest={smartRequest} onCreateSmartFolderRequestConsumed={() => setSmartRequest(null)} />;
    case 'attachments':
      return <AttachmentsSidebar key={attachmentEpoch} {...props} initialKind={props.attachmentKind === undefined ? attachmentKind : props.attachmentKind} onFilterChange={updateFilter} />;
    case 'trash':
      return <TrashSidebar {...props} initialKind={trashKind} onFilterChange={updateFilter} />;
    default:
      return <TreeSidebar {...props} viewState={treeView} onViewStateChange={setTreeView} createFolderRequest={folderRequest} onCreateFolderRequestConsumed={() => setFolderRequest(null)} />;
  }
}
export default Sidebar;
