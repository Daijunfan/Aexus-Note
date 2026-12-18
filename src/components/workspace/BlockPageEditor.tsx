import { useDeferredValue, useEffect, useLayoutEffect, useMemo, useRef, useState, useSyncExternalStore } from 'react';
import type { CSSProperties } from 'react';
import { convertFileSrc, invoke } from '@tauri-apps/api/core';
import { save } from '@tauri-apps/plugin-dialog';
import { writeTextFile } from '@tauri-apps/plugin-fs';
import { AlignCenter, AlignLeft, Copy, FilePlus2, FileText, ImagePlus, List, Lock, LockOpen, MoreHorizontal, Pin, Plus, RefreshCw, Smile, Sparkles, Star, Table2, Trash2, Type, X } from 'lucide-react';
import { flushWorkspaceChanges, registerWorkspaceFlush } from '../../store';
import { writeClipboardText } from '../common/clipboard';
import { useBlockHistory } from './useBlockHistory';
import { workspaceRequest as request } from './api';
import { reconcilePageDraft, workspaceApi } from './api';
import type { BlockPage, WorkspaceDatabase } from './domain';
import { makeBlock } from './domain';
import { headingList, walkBlocks } from './blockTreeModel';
import { BlockTree } from './BlockTree';
import { PageBadge, PageBreadcrumbs, PageOutline, SubpageIndex, pageMetrics, usePageRelations } from './PageNavigation';
import type { PageNavigationProps } from './PageNavigation';
import { STUDIO_PAGE_SPECS } from './studioPageCatalog';
import { DeferredHeadingsContext } from './BlockEmbeds';
import type { BlockContext } from './BlockEmbeds';
import { IconButton, MenuRow, Modal, Popover, t } from './ui';
import { ImeInput, ImeTextarea } from './DeferredField';
import { useDurableDraft } from './useDurableDraft';
import { acknowledged, discardEntityWrite, hasPendingOrFailedWrite, renderSnapshot, retryEntityWrites } from './persistence';
import { consumePageLocation, useNavigationHandoff } from './navigation';
import { assertWorkspaceGeneration, workspaceGeneration } from './lifecycle';

// Shell preferences publish --ax-ui-scale for all desktop zoom commands.
function subscribeToUiScale(notify: () => void) {
  const observer = new MutationObserver(notify);
  observer.observe(document.documentElement, { attributes: true, attributeFilter: ['style'] });
  return () => observer.disconnect();
}
function readUiScale() {
  const value = Number.parseFloat(document.documentElement.style.getPropertyValue('--ax-ui-scale'));
  return Number.isFinite(value) ? value : 1;
}

const covers: [string, string, string][] = [
  ['paper', '纸张', 'Paper'], ['ocean', '海洋', 'Ocean'], ['sage', '鼠尾草', 'Sage'],
  ['dusk', '暮色', 'Dusk'], ['sunset', '日落', 'Sunset'], ['sand', '暖沙', 'Sand'],
  ['rose', '玫瑰', 'Rose'], ['aurora', '极光', 'Aurora'], ['midnight', '午夜', 'Midnight'],
  ['graphite', '石墨', 'Graphite'],
];
function coverImage(value: string | null | undefined, attachmentsRoot: string | null): CSSProperties | undefined {
  if (!value) return undefined;
  const managedPrefix = 'Attachments/Covers/';
  if (value.startsWith(managedPrefix)) {
    const leaf = value.slice(managedPrefix.length);
    if (!attachmentsRoot || !leaf || leaf.startsWith('.') || leaf === '..' || leaf.includes('/') || leaf.includes('\\') || leaf.includes('\0') || leaf.includes(':')) return undefined;
    const sep = attachmentsRoot.includes('\\') ? '\\' : '/';
    const base = attachmentsRoot.replace(/[\\/]+$/, '');
    const full = `${base}${sep}Covers${sep}${leaf}`;
    return { backgroundImage: `url("${convertFileSrc(full).replaceAll('"', '%22')}")` };
  }
  if (/^#[\da-f]{6}$/i.test(value)) return { backgroundImage: `linear-gradient(135deg, ${value}59, ${value}24)` };
  return undefined;
}
export function BlockPageEditor({ page, pages, databases, navigation, onOpenPage, onOpenNote, onOpenMap, onSaved, onCatalogChange, onDelete, onDuplicate, onConvert, onApplyTemplate, onEmbedDatabase, onNotice, onError }: {
  page: BlockPage; navigation: PageNavigationProps; pages: BlockPage[]; databases: WorkspaceDatabase[]; onOpenPage: (id: string) => void; onOpenNote?: (id: string) => void;
  onOpenMap: (id: string) => void; onSaved: (page: BlockPage) => void; onCatalogChange: () => void;
  onDelete: (discardCurrentDraft?: boolean) => Promise<void>; onDuplicate: () => void; onConvert: () => void; onError: (error: unknown) => void;
  onApplyTemplate: () => void; onEmbedDatabase: () => void; onNotice: (message: string) => void;
}) {
  const mountedRef = useRef(true);
  useEffect(() => { mountedRef.current = true; return () => { mountedRef.current = false; }; }, []);
  const beforeFlushRef = useRef(new Set<() => void>());
  const titleComposingRef = useRef(false);
  const titleComposingValueRef = useRef<string | null>(null);
  const latestTitleRef = useRef<{ readOnly: boolean; title: string; change: (update: BlockPage | ((value: BlockPage) => BlockPage)) => void }>({
    readOnly: page.properties.isLocked === '1', title: page.title, change: () => undefined,
  });
  const flushTitleComposing = () => {
    if (!titleComposingRef.current) return;
    titleComposingRef.current = false;
    const raw = titleComposingValueRef.current;
    titleComposingValueRef.current = null;
    if (mountedRef.current) setTitleComposingText(null);
    if (raw !== null && !latestTitleRef.current.readOnly) {
      const next = raw.replace(/\n/g, '');
      if (next !== latestTitleRef.current.title) latestTitleRef.current.change(value => ({ ...value, title: next }));
    }
  };
  const runBeforeFlush = () => {
    flushTitleComposing();
    for (const callback of beforeFlushRef.current) callback();
  };
  const saver = async (value: BlockPage) => { const saved = await workspaceApi.savePage(value); onSaved(saved); return saved; };
  const { draft, change, status, flush, cancelTimer, setSuppressUnmountFlush, discard, reset, reconcileRetried, syncExternal } = useDurableDraft(page, saver, onError, 400, undefined, 'page', runBeforeFlush, reconcilePageDraft);
  const articleRef = useRef<HTMLElement>(null);
  const readOnly = draft.properties.isLocked === '1';
  latestTitleRef.current = { readOnly, title: draft.title, change };
  const { tree, onKeyDownCapture, clearHistory } = useBlockHistory(draft, change, articleRef, readOnly);
  const clearHistoryRef = useRef(clearHistory); clearHistoryRef.current = clearHistory;
  const lastServerUpdatedAtRef = useRef(page.updatedAt);
  useEffect(() => {
    if (page.updatedAt <= lastServerUpdatedAtRef.current) return;
    lastServerUpdatedAtRef.current = page.updatedAt;
    let replaced = false;
    syncExternal((current, clean) => {
      if (current.id !== page.id || page.updatedAt <= current.updatedAt) return current;
      if (!clean || hasPendingOrFailedWrite('page', page.id)) return current;
      replaced = true;
      return renderSnapshot(page);
    });
    if (replaced) clearHistoryRef.current();
  }, [page, syncExternal]);
  const { onFocus: focusBlock, onChange: setBlocks } = tree;
  const [outlinePinned, setOutlinePinned] = useState(false);
  const [descriptionVisible, setDescriptionVisible] = useState(!!page.properties._description);
  useEffect(() => { if (draft.properties._description) setDescriptionVisible(true); }, [draft.properties._description]);
  const [propertyOpen, setPropertyOpen] = useState(false), [propertyName, setPropertyName] = useState('');
  const [deleteOpen, setDeleteOpen] = useState(false);
  const uiScale = useSyncExternalStore(subscribeToUiScale, readUiScale, () => 1);
  const [pageScale, setPageScale] = useState<number | null>(null);
  // A manual page adjustment lasts until the shell scale changes or the page closes.
  useLayoutEffect(() => { setPageScale(null); }, [uiScale]);
  const zoom = Math.min(1.4, Math.max(.8, pageScale ?? uiScale));
  const titleRef = useRef<HTMLTextAreaElement>(null), descriptionRef = useRef<HTMLTextAreaElement>(null), owner = useRef(workspaceGeneration());
  const [titleComposingText, setTitleComposingText] = useState<string | null>(null);
  useEffect(() => registerWorkspaceFlush(() => {
    if (titleComposingRef.current) {
      flushTitleComposing();
      setTitleComposingText(null);
    }
  }, { priority: -5 }), []);
  const retry = async () => {
    cancelTimer();
    assertWorkspaceGeneration(owner.current);
    await retryEntityWrites(['page:' + draft.id]);
    assertWorkspaceGeneration(owner.current);
    const ack = acknowledged<BlockPage>('page', draft.id);
    if (ack) {
      const outcome = reconcileRetried(ack);
      if (outcome === 'clean' || outcome === 'merged') {
        clearHistoryRef.current();
      }
      if (outcome === 'clean') onSaved(ack);
    }
    await flush();
  };
  const discardChanges = async () => {
    cancelTimer();
    titleComposingRef.current = false;
    titleComposingValueRef.current = null;
    setTitleComposingText(null);
    assertWorkspaceGeneration(owner.current);
    const discarded = await discardEntityWrite('page', draft.id);
    assertWorkspaceGeneration(owner.current);
    if (discarded === 'missing') {
      setSuppressUnmountFlush(true);
      clearHistoryRef.current();
      discard();
      onCatalogChange();
      return;
    }
    const fresh = (discarded as BlockPage | undefined) ?? await workspaceApi.page(draft.id);
    assertWorkspaceGeneration(owner.current);
    clearHistoryRef.current();
    reset(fresh);
    onSaved(fresh);
  };
  const [revealBlockId, setRevealBlockId] = useState<string | undefined>(undefined);
  const location = useNavigationHandoff().page;
  useEffect(() => {
    if (!location || location.pageId !== draft.id) return;
    if (!walkBlocks(draft.blocks).some(block => block.id === location.blockId)) {
      onError(t('找不到此页面块。', 'This page block could not be found.')); consumePageLocation(location); return;
    }
    setRevealBlockId(location.blockId); focusBlock(location.blockId, 'start');
    const reveal = () => {
      const element = articleRef.current?.querySelector<HTMLElement>('[data-block-id="' + CSS.escape(location.blockId) + '"]');
      if (!element) return;
      element.scrollIntoView({ block: 'center', behavior: window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
      element.classList.add('is-anchor-target'); setTimeout(() => element.classList.remove('is-anchor-target'), 1800);
      consumePageLocation(location);
    };
    const frame = requestAnimationFrame(reveal), observer = new MutationObserver(reveal);
    if (articleRef.current) observer.observe(articleRef.current, { subtree: true, childList: true });
    return () => { cancelAnimationFrame(frame); observer.disconnect(); };
  }, [location, draft.id, draft.blocks, onError]);
  const deferredBlocks = useDeferredValue(draft.blocks);
  const allDeferredHeadings = useMemo(() => headingList(deferredBlocks), [deferredBlocks]);
  const headings = useMemo(() => allDeferredHeadings.filter(heading => heading.title.trim()), [allDeferredHeadings]);
  const [activeHeading, setActiveHeading] = useState<string | null>(null);
  const metrics = useMemo(() => pageMetrics(deferredBlocks), [deferredBlocks]);
  const [attachmentsRoot, setAttachmentsRoot] = useState<string | null>(null);
  const [resolvedLegacyCover, setResolvedLegacyCover] = useState<{ key: string; managedRef: string } | null>(null);
  const migratedCovers = useRef(new Set<string>());
  useEffect(() => {
    const resetRoot = () => {
      setAttachmentsRoot(null);
      setResolvedLegacyCover(null);
      migratedCovers.current.clear();
    };
    window.addEventListener('aexus:store-replaced', resetRoot);
    return () => window.removeEventListener('aexus:store-replaced', resetRoot);
  }, []);
  const effectiveCover = draft.coverStyle && resolvedLegacyCover?.key === `${draft.id}\0${draft.coverStyle}`
    ? resolvedLegacyCover.managedRef
    : draft.coverStyle;
  useEffect(() => {
    if (attachmentsRoot || !('__TAURI_INTERNALS__' in window) || !effectiveCover?.startsWith('Attachments/Covers/')) return;
    let active = true;
    const currentOwner = owner.current;
    void request<{ attachmentsPath?: unknown }>('status', {}).then(status => {
      if (active && currentOwner === owner.current && typeof status.attachmentsPath === 'string' && status.attachmentsPath) {
        setAttachmentsRoot(status.attachmentsPath);
      }
    }).catch(() => undefined);
    return () => { active = false; };
  }, [effectiveCover, draft.id, attachmentsRoot]);
  const { children, ancestors } = usePageRelations(draft, navigation.catalog);
  const readOnlyRef = useRef(readOnly); readOnlyRef.current = readOnly;
  const changeRef = useRef(change); changeRef.current = change;
  useEffect(() => {
    const rawCover = draft.coverStyle;
    if (!('__TAURI_INTERNALS__' in window) || !rawCover || rawCover.startsWith('Attachments/Covers/') || !/^(?:file:\/\/|\/|[a-z]:[\\/])/i.test(rawCover)) return;
    const key = `${draft.id}\0${rawCover}`;
    if (migratedCovers.current.has(key)) return;
    migratedCovers.current.add(key);
    let active = true;
    let settled = false;
    const currentOwner = owner.current;
    const generation = workspaceGeneration();
    void invoke<string | null>('migrate_legacy_page_cover', { pageId: draft.id }).then(managedRef => {
      settled = true;
      if (!active || currentOwner !== owner.current || generation !== workspaceGeneration()) return;
      if (typeof managedRef === 'string' && managedRef) {
        setResolvedLegacyCover({ key, managedRef });
        if (!readOnlyRef.current) {
          changeRef.current(value => value.coverStyle === rawCover ? { ...value, coverStyle: managedRef } : value);
        }
      }
    }).catch(() => { settled = true; });
    return () => { active = false; if (!settled) migratedCovers.current.delete(key); };
  }, [draft.coverStyle, draft.id]);
  useEffect(() => {
    const rawCover = draft.coverStyle;
    if (readOnly || !rawCover || rawCover.startsWith('Attachments/Covers/')) return;
    if (resolvedLegacyCover?.key === `${draft.id}\0${rawCover}`) {
      change(value => value.coverStyle === rawCover ? { ...value, coverStyle: resolvedLegacyCover.managedRef } : value);
    }
  }, [readOnly, draft.coverStyle, draft.id, resolvedLegacyCover, change]);
  const jump = (id: string) => {
    setActiveHeading(id);
    document.getElementById('ax-block-' + id)?.scrollIntoView({ block: 'center', behavior: window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
  };
  const displayTitle = titleComposingText ?? draft.title;
  useLayoutEffect(() => {
    const title = titleRef.current;
    if (!title) return;
    title.style.height = 'auto';
    title.style.height = title.scrollHeight + 'px';
  }, [displayTitle, zoom, draft.properties._smallText, draft.properties._fontStyle]);
  useLayoutEffect(() => {
    const title = titleRef.current;
    if (!title) return;
    let width = title.clientWidth;
    const observer = new ResizeObserver(() => {
      if (title.clientWidth && width !== title.clientWidth) {
        width = title.clientWidth;
        title.style.height = 'auto';
        title.style.height = title.scrollHeight + 'px';
      }
    });
    observer.observe(title);
    return () => observer.disconnect();
  }, []);
  useLayoutEffect(() => {
    const description = descriptionRef.current;
    if (!description) return;
    description.style.height = 'auto';
    description.style.height = description.scrollHeight + 'px';
  }, [draft.properties._description, descriptionVisible, zoom]);
  useLayoutEffect(() => {
    const description = descriptionRef.current;
    if (!description || !descriptionVisible) return;
    let width = description.clientWidth;
    const observer = new ResizeObserver(() => {
      if (description.clientWidth && width !== description.clientWidth) {
        width = description.clientWidth;
        description.style.height = 'auto';
        description.style.height = description.scrollHeight + 'px';
      }
    });
    observer.observe(description);
    return () => observer.disconnect();
  }, [descriptionVisible]);
  const centered = draft.properties.layoutAlign === 'centered' && !draft.isFullWidth;
  const small = draft.properties._smallText === 'true', font = draft.properties._fontStyle ?? 'default';
  const updateProperties = (patch: Record<string, string | undefined>) => change(value => {
    const properties = { ...value.properties };
    for (const [key, value] of Object.entries(patch)) { if (value === undefined) delete properties[key]; else properties[key] = value; }
    return { ...value, properties };
  });
  const sources = useMemo<BlockContext['sources']>(() => new Map(), [draft.id]);
  const context: BlockContext = { sources, beforeFlush: beforeFlushRef.current, pageId: draft.id, pages, databases, allBlocks: draft.blocks, revealBlockId, onOpenPage, onOpenNote, onOpenMap, onError, onCatalogChange };
  const imageStyle = coverImage(effectiveCover, attachmentsRoot);
  const coverKey = draft.coverStyle?.replace(/^blue$/, 'ocean').replace(/^green$/, 'sage').replace(/^purple$/, 'dusk').replace(/^orange$/, 'sunset')
    .replace(/^(amber|yellow)$/, 'sand').replace(/^pink$/, 'rose').replace(/^teal$/, 'aurora').replace(/^gray$/, 'graphite') || 'paper';
  const hasIcon = !!draft.icon && !['doc', 'doc.text', 'doc.richtext', 'note.text'].includes(draft.icon);
  const propertyEntries = Object.entries(draft.properties).filter(([key]) => !key.startsWith('_') && key !== 'layoutAlign' && key !== 'isLocked');
  const markdown = async () => {
    await flushWorkspaceChanges(); assertWorkspaceGeneration(owner.current);
    return (await request<{ content: string }>('pages.export', { id: draft.id })).content;
  };
  const exportMarkdown = async () => {
    const content = await markdown();
    const name = (draft.title || 'Untitled').replace(/[\\/:*?"<>|]/g, '_') + '.md';
    if ('__TAURI_INTERNALS__' in window) {
      const path = await save({ defaultPath: name, filters: [{ name: 'Markdown', extensions: ['md'] }] });
      assertWorkspaceGeneration(owner.current);
      if (path) await writeTextFile(path, content);
    } else {
      const url = URL.createObjectURL(new Blob([content], { type: 'text/markdown;charset=utf-8' }));
      const anchor = document.createElement('a'); anchor.href = url; anchor.download = name; anchor.click(); URL.revokeObjectURL(url);
    }
  };
  const copyMarkdown = async () => {
    await writeClipboardText(await markdown());
    onNotice(t('已复制 Markdown 到剪贴板', 'Copied Markdown to clipboard'));
  };
  const linkedNoteId = draft.linkedNoteId;
  const chooseImage = async () => {
    if (!('__TAURI_INTERNALS__' in window)) return;
    const managedRef = await invoke<string | null>('pick_page_cover');
    assertWorkspaceGeneration(owner.current);
    if (typeof managedRef === 'string' && managedRef && !readOnly) change(value => ({ ...value, coverStyle: managedRef }));
  };
  const coverPicker = <Popover label={<><ImagePlus size={13} />{draft.coverStyle ? t('更换封面', 'Change Cover') : t('添加封面', 'Add Cover')}</>} title={t('页面封面', 'Page Cover')} width={300}>
    <div className="ax-cover-picker">{covers.map(([key, zh, en]) => <button key={key} className="ax-cover-preset" data-cover={key}
      onClick={() => change(value => ({ ...value, coverStyle: key }))}>{t(zh, en)}</button>)}
      <button className="ax-text-button" onClick={() => void chooseImage().catch(onError)}><ImagePlus size={13} />{t('选择图片…', 'Choose Image…')}</button>
      {draft.coverStyle && <button className="ax-text-button is-danger" onClick={() => change(value => ({ ...value, coverStyle: null }))}>{t('移除封面', 'Remove Cover')}</button>}</div>
  </Popover>;
  const iconPicker = <Popover label={hasIcon ? <PageBadge icon={draft.icon} size={draft.coverStyle ? 68 : 56} /> : <><Smile size={13} />{t('添加图标', 'Add Icon')}</>}
    className={hasIcon ? 'ax-page-hero-icon' : ''} title={t('页面图标', 'Page Icon')} width={250}>
    <div className="ax-control-popover"><input value={draft.icon} aria-label={t('页面图标', 'Page icon')} placeholder={t('输入图标或表情', 'Enter an icon or emoji')}
      onChange={event => change(value => ({ ...value, icon: event.target.value }))} />
      <div className="ax-icon-presets">{['📄', '📚', '📝', '🎯', '💡', '🗂️', '🌱', '🚀', '⭐', '📐', '🔬', '🎨'].map(icon => <button key={icon} onClick={() => change(value => ({ ...value, icon }))}>{icon}</button>)}</div>
      <button className="ax-text-button" onClick={() => change(value => ({ ...value, icon: '' }))}>{t('移除图标', 'Remove Icon')}</button></div>
  </Popover>;
  return <article ref={articleRef} className={`ax-block-page ${readOnly ? 'is-read-only' : ''} ${centered ? 'is-centered' : 'is-full-width'} ${small ? 'is-small-text' : ''} ${outlinePinned && headings.length ? 'outline-pinned' : ''} font-${font}`}
    style={{ '--page-zoom': zoom } as CSSProperties}
    data-block-history onKeyDownCapture={onKeyDownCapture}>
    <header className="ax-page-actionbar">
      <PageBreadcrumbs page={draft} ancestors={ancestors} onNavigate={navigation.onNavigate} onOpenNote={navigation.onOpenNote} onError={onError} />
      <div className="ax-page-actions">
      {status === 'error' && <>
        <button className="ax-text-button is-danger" onClick={() => void retry().catch(onError)}>{t('保存失败，重试', 'Save failed. Retry')}</button>
        <button className="ax-text-button" onClick={() => void discardChanges().catch(onError)}>{t('放弃更改', 'Discard Changes')}</button>
      </>}
      {metrics.words > 0 && <span className="ax-page-count">{metrics.words} {t('词', metrics.words === 1 ? 'word' : 'words')}</span>}
      <IconButton icon={readOnly ? Lock : LockOpen} active={readOnly}
        label={readOnly ? t('解锁页面以编辑', 'Unlock page to edit') : t('锁定页面（防止误改）', 'Lock page (read-only)')}
        onClick={() => { focusBlock(null); updateProperties({ isLocked: readOnly ? '0' : '1' }); void flush().catch(onError); }} />
      <IconButton icon={Star} active={draft.isFavorite} disabled={readOnly} label={draft.isFavorite ? t('取消收藏', 'Remove from Favorites') : t('收藏此页面', 'Add to Favorites')}
        onClick={() => { if (!readOnly) change(value => ({ ...value, isFavorite: !value.isFavorite })); }} />
      <Popover label={<MoreHorizontal size={16} />} title={t('页面选项', 'Page Options')} align="end" width={260}>{close => <>
        <div className="ax-control-popover"><div className="ax-font-options">{[['default', t('默认', 'Default')], ['serif', t('衬线', 'Serif')], ['mono', t('等宽', 'Mono')]].map(([value, label]) =>
          <button key={value} disabled={readOnly} className={font === value ? 'is-selected' : ''} onClick={() => { if (!readOnly) updateProperties({ _fontStyle: value === 'default' ? undefined : value }); }}><Type size={18} />{label}</button>)}</div>
          <label className="ax-check-line"><input type="checkbox" disabled={readOnly} checked={small} onChange={event => { if (!readOnly) updateProperties({ _smallText: event.target.checked ? 'true' : undefined }); }} />{t('小字号', 'Small text')}</label>
          <label className="ax-check-line"><input type="checkbox" disabled={readOnly} checked={draft.isFullWidth} onChange={event => { if (!readOnly) change(value => ({ ...value, isFullWidth: event.target.checked })); }} />{t('全宽页面', 'Full width')}</label>
          <label className="ax-control-line">{t('缩放', 'Zoom')}<input type="range" min=".8" max="1.4" step=".05" value={zoom} onChange={event => setPageScale(Number(event.target.value))} /><span>{Math.round(zoom * 100)}%</span></label></div>
        <MenuRow icon={centered ? AlignLeft : AlignCenter} disabled={readOnly} onClick={() => { if (readOnly) return; updateProperties({ layoutAlign: centered ? 'full' : 'centered' }); change(value => ({ ...value, isFullWidth: false })); close(); }}>{centered ? t('左对齐', 'Align Left') : t('居中排版', 'Center Layout')}</MenuRow>
        <MenuRow icon={Pin} selected={outlinePinned} disabled={!headings.length} onClick={() => { setOutlinePinned(value => !value); close(); }}>{t('固定展开大纲', 'Pin Outline Open')}</MenuRow>
        {linkedNoteId && onOpenNote && <MenuRow icon={FileText} onClick={() => { void flush().then(() => onOpenNote(linkedNoteId)).catch(onError); close(); }}>{t('打开关联笔记', 'Open Linked Note')}</MenuRow>}
        <MenuRow icon={RefreshCw} disabled={readOnly} onClick={() => { if (!readOnly) void flush().then(onConvert).catch(onError); close(); }}>{linkedNoteId
          ? t('重新同步内容至关联笔记', 'Re-sync Content to Linked Note') : t('转为传统笔记', 'Convert to Note')}</MenuRow>
        <MenuRow icon={Sparkles} disabled={readOnly} onClick={() => { onApplyTemplate(); close(); }}>{t('从模板库套用…', 'Apply Template…')}</MenuRow>
        <div className="ax-menu-divider" />
        <MenuRow icon={FileText} onClick={() => { void exportMarkdown().catch(onError); close(); }}>{t('导出 Markdown', 'Export Markdown')}</MenuRow>
        <MenuRow icon={Copy} onClick={() => { void copyMarkdown().catch(onError); close(); }}>{t('复制 Markdown 到剪贴板', 'Copy Markdown to Clipboard')}</MenuRow>
        <div className="ax-menu-divider" />
        <MenuRow icon={Table2} disabled={readOnly} onClick={() => { onEmbedDatabase(); close(); }}>{t('嵌入新建 6 视图数据库', 'Embed New 6-View Database')}</MenuRow>
        <MenuRow icon={FileText} disabled={readOnly || navigation.creating} onClick={() => { navigation.onCreateChild({ kind: 'notes' }); close(); }}>{t('新建子笔记', 'New Subnote')}</MenuRow>
        <MenuRow icon={FilePlus2} disabled={readOnly || navigation.creating} onClick={() => { navigation.onCreateChild({ kind: 'notion' }); close(); }}>{t('新建子块页面', 'New Block Subpage')}</MenuRow>
        {STUDIO_PAGE_SPECS.map(spec => (
          <MenuRow key={spec.kind} icon={FilePlus2} disabled={readOnly || navigation.creating} onClick={() => { navigation.onCreateChild({ kind: 'notion', studioKind: spec.kind }); close(); }}>
            {t(`新建 ${spec.menuLabelZh}子页`, `New ${spec.menuLabelEn} Subpage`)}
          </MenuRow>
        ))}
        <MenuRow icon={Copy} onClick={() => { void flush().then(onDuplicate).catch(onError); close(); }}>{t('复制页面及子页', 'Duplicate with Subpages')}</MenuRow>
        <MenuRow icon={Star} disabled={readOnly} selected={draft.isTemplate} onClick={() => { if (!readOnly) change(value => ({ ...value, isTemplate: !value.isTemplate })); close(); }}>{t('保存为模板', 'Save as Template')}</MenuRow>
        <div className="ax-menu-divider" /><MenuRow icon={Trash2} danger onClick={() => { setDeleteOpen(true); close(); }}>{t('删除页面', 'Delete Page')}</MenuRow>
      </>}</Popover>
      </div>
    </header>
    <div className="ax-page-scroll">
      {draft.coverStyle && <div className="ax-page-cover" data-cover={coverKey} style={imageStyle}>{!readOnly && <div>{coverPicker}</div>}</div>}
      <div className={`ax-page-document ${draft.coverStyle ? 'has-cover' : ''} ${hasIcon ? 'has-icon' : ''}`}>
        <header className="ax-page-hero">{hasIcon && (readOnly ? <div className="ax-page-hero-icon"><PageBadge icon={draft.icon} size={draft.coverStyle ? 68 : 56} /></div> : iconPicker)}
          {!readOnly && <div className="ax-page-hover-actions">{!hasIcon && iconPicker}{!draft.coverStyle && coverPicker}
          <Popover className="ax-add-page-property" title={t('页面属性', 'Page Properties')} label={<><Plus size={11} />{t('添加属性', 'Add Property')}</>} width={260}>
            {close => <form className="ax-control-popover" onSubmit={event => { event.preventDefault(); const name = propertyName.trim(); if (!name || name.startsWith('_') || name === 'isLocked' || name === 'layoutAlign') return;
              updateProperties({ [name]: draft.properties[name] ?? '' }); setPropertyName(''); setPropertyOpen(true); close(); }}>
              <input value={propertyName} placeholder={t('属性名称', 'Property name')} aria-label={t('属性名称', 'Property name')} onChange={event => setPropertyName(event.target.value)}
                onKeyDown={event => { if (event.key === 'Enter' && (event.nativeEvent.isComposing || event.keyCode === 229)) event.preventDefault(); }} />
              <button className="ax-primary-button">{t('添加', 'Add')}</button></form>}
          </Popover>
            {!descriptionVisible && <button onClick={() => setDescriptionVisible(true)}><List size={13} />{t('添加说明', 'Add Description')}</button>}</div>}
          <textarea autoFocus={!readOnly && !draft.title && draft.blocks.length === 1 && !draft.blocks[0].text && draft.blocks[0].type === 'paragraph'}
            readOnly={readOnly} ref={titleRef} className="ax-page-title" onFocus={() => focusBlock(null)} rows={1} value={displayTitle} aria-label={t('页面标题', 'Page title')} placeholder={t('新页面', 'New Page')}
            onCompositionStart={event => {
              titleComposingRef.current = true;
              titleComposingValueRef.current = event.currentTarget.value;
              setTitleComposingText(event.currentTarget.value);
            }}
            onCompositionEnd={event => {
              titleComposingRef.current = false;
              titleComposingValueRef.current = null;
              setTitleComposingText(null);
              const next = event.currentTarget.value.replace(/\n/g, '');
              if (!readOnly && next !== draft.title) change(value => ({ ...value, title: next }));
            }}
            onBlur={event => {
              if (titleComposingRef.current) {
                titleComposingRef.current = false;
                titleComposingValueRef.current = null;
                setTitleComposingText(null);
                const next = event.currentTarget.value.replace(/\n/g, '');
                if (!readOnly && next !== draft.title) change(value => ({ ...value, title: next }));
              }
            }}
            onChange={event => {
              const raw = event.target.value;
              if (titleComposingRef.current || (event.nativeEvent as InputEvent)?.isComposing) {
                titleComposingRef.current = true;
                titleComposingValueRef.current = raw;
                setTitleComposingText(raw);
                return;
              }
              const next = raw.replace(/\n/g, '');
              change(value => ({ ...value, title: next }));
            }}
            onKeyDown={event => { if (readOnly || event.nativeEvent.isComposing || event.keyCode === 229 || event.key !== 'Enter') return; event.preventDefault();
              const first = draft.blocks[0] ?? makeBlock(); if (!draft.blocks.length) setBlocks([first]); focusBlock(first.id, 'start'); }} />
          {descriptionVisible && <ImeTextarea textareaRef={descriptionRef} className="ax-page-description" readOnly={readOnly} rows={1} value={draft.properties._description ?? ''} beforeFlush={beforeFlushRef.current} placeholder={t('添加页面说明…', 'Add a description…')}
            aria-label={t('页面说明', 'Page description')} onValueChange={next => { updateProperties({ _description: next }); }} />}
          {(propertyEntries.length > 0 || propertyOpen) && <div className="ax-page-properties">{propertyEntries.map(([key, value]) => <div key={key}><span>{key}</span>
            <ImeInput readOnly={readOnly} value={value} beforeFlush={beforeFlushRef.current} placeholder={t('空', 'Empty')} aria-label={key} onValueChange={next => updateProperties({ [key]: next })} />
            {!readOnly && <IconButton icon={X} label={t('移除属性', 'Remove property')} onClick={() => updateProperties({ [key]: undefined })} />}</div>)}</div>}
          <SubpageIndex entries={children} readOnly={readOnly} onCreateChild={navigation.onCreateChild}
            creating={navigation.creating} onNavigate={navigation.onNavigate} onOpenNote={navigation.onOpenNote} />
        </header>
        <DeferredHeadingsContext.Provider value={allDeferredHeadings}>
        <BlockTree readOnly={readOnly} blocks={draft.blocks} context={context} {...tree}
          onFocus={(id, target) => { focusBlock(id, target); if (headings.some(heading => heading.id === id)) setActiveHeading(id); }} />
        </DeferredHeadingsContext.Provider>
        {!readOnly && <div className="ax-page-bottom-insert" aria-hidden="true" onMouseDown={event => {
          event.preventDefault();
          const last = draft.blocks[draft.blocks.length - 1];
          if (last && last.type === 'paragraph' && !last.text.trim()) {
            focusBlock(last.id, 'end');
            articleRef.current?.querySelector<HTMLElement>(`[data-block-input="${CSS.escape(last.id)}"]`)?.focus();
            return;
          }
          const block = makeBlock();
          setBlocks([...draft.blocks, block]);
          focusBlock(block.id, 'start');
        }} />}
        <footer className="ax-page-stats"><span>{metrics.blocks} {t('个块', metrics.blocks === 1 ? 'block' : 'blocks')}</span><span>{new Date(draft.updatedAt * 1000).toLocaleString()}</span></footer>
      </div>
    </div>
    <PageOutline headings={headings} activeId={activeHeading} metrics={metrics} hasCover={!!draft.coverStyle}
      pinned={outlinePinned} onPin={() => setOutlinePinned(value => !value)} onJump={jump} />
    {deleteOpen && <Modal title={t('删除页面？', 'Delete Page?')} onClose={() => setDeleteOpen(false)} footer={<>
      <button className="ax-secondary-button" onClick={() => setDeleteOpen(false)}>{t('取消', 'Cancel')}</button>
      <button className="ax-danger-button" onClick={() => {
        const run = status === 'error'
          ? (cancelTimer(), setSuppressUnmountFlush(true), onDelete(true).then(() => { discard(); setDeleteOpen(false); }, err => { setSuppressUnmountFlush(false); throw err; }))
          : flush().then(() => { setSuppressUnmountFlush(true); return onDelete(false).catch(err => { setSuppressUnmountFlush(false); throw err; }); }).then(() => { setDeleteOpen(false); });
        void run.catch(onError);
      }}>{status === 'error' ? t('丢弃更改并移到废纸篓', 'Discard & Move to Trash') : t('移到废纸篓', 'Move to Trash')}</button></>}>
      <p>{draft.title || t('无标题', 'Untitled')}</p>
      {status === 'error' && <p className="ax-workspace-error">{t('此页面有未保存的更改，移到废纸篓后将丢弃这些未保存的修改。', 'This page has unsaved changes that will be lost when moved to Trash.')}</p>}
    </Modal>}
  </article>;
}
