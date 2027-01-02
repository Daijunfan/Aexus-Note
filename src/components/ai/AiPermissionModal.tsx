import { useEffect, useMemo, useState } from 'react';
import {
  Check,
  FileText,
  Folder,
  GitBranch,
  LayoutGrid,
  Lock,
  Plus,
  Search,
  Shield,
  ShieldAlert,
  ShieldCheck,
  Trash2,
  Workflow,
} from 'lucide-react';
import { Dialog } from '../common/Dialog';
import { useLanguage } from '../common/useLanguage';
import { message } from '../common/models';
import { DEFAULT_PERMISSION_PROFILE_ID } from './aiApi';
import type {
  AiPermissionMode,
  AiPermissionProfile,
  WorkspaceEntityItem,
  WorkspaceEntityKind,
} from './aiTypes';

interface Props {
  profiles: AiPermissionProfile[];
  activeProfileId: string;
  entities: WorkspaceEntityItem[];
  onRefreshEntities: () => void;
  onSaveProfile: (profile: AiPermissionProfile) => Promise<AiPermissionProfile[]>;
  onDeleteProfile: (id: string) => Promise<AiPermissionProfile[]>;
  onSelectForSession: (profileId: string) => Promise<void>;
  onClose: () => void;
}

type EntityFilter = 'all' | WorkspaceEntityKind;

function makeDraftProfile(english: boolean): AiPermissionProfile {
  const suffix = Math.random().toString(36).slice(2, 6);
  return {
    id: `profile-${Date.now().toString(36)}-${suffix}`,
    name: english ? 'Custom Worker Policy' : '受限 AI 员工方案',
    mode: 'allowlist',
    allowedIds: [],
    deniedIds: [],
    allowCliWrite: false,
    isDefault: false,
  };
}

function EntityIcon({ kind }: { kind: WorkspaceEntityKind }) {
  switch (kind) {
    case 'folder':
      return <Folder size={13} />;
    case 'note':
      return <FileText size={13} />;
    case 'page':
      return <LayoutGrid size={13} />;
    case 'pad':
      return <Workflow size={13} />;
    case 'map':
      return <GitBranch size={13} />;
  }
}

export function AiPermissionModal({
  profiles,
  activeProfileId,
  entities,
  onRefreshEntities,
  onSaveProfile,
  onDeleteProfile,
  onSelectForSession,
  onClose,
}: Props) {
  const t = useLanguage();
  const isEn = t('zh', 'en') === 'en';
  const [selectedId, setSelectedId] = useState<string>(activeProfileId || DEFAULT_PERMISSION_PROFILE_ID);
  const [draft, setDraft] = useState<AiPermissionProfile>(() => {
    const found = profiles.find(p => p.id === activeProfileId) ?? profiles[0];
    return found
      ? { ...found, allowedIds: [...found.allowedIds], deniedIds: [...found.deniedIds] }
      : {
          id: DEFAULT_PERMISSION_PROFILE_ID,
          name: '最高权限 (Full Access)',
          mode: 'full',
          allowedIds: [],
          deniedIds: [],
          allowCliWrite: true,
          isDefault: true,
        };
  });
  const [isNewDraft, setIsNewDraft] = useState(false);
  const [query, setQuery] = useState('');
  const [kindFilter, setKindFilter] = useState<EntityFilter>('all');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  useEffect(() => {
    onRefreshEntities();
  }, [onRefreshEntities]);

  const isDraftDirty = useMemo(() => {
    if (isNewDraft) return true;
    const saved = profiles.find(p => p.id === draft.id);
    if (!saved) return false;
    const sameList = (a: string[], b: string[]) => a.length === b.length && a.every((v, i) => v === b[i]);
    return saved.name !== draft.name
      || saved.mode !== draft.mode
      || saved.allowCliWrite !== draft.allowCliWrite
      || !sameList(saved.allowedIds, draft.allowedIds)
      || !sameList(saved.deniedIds, draft.deniedIds);
  }, [draft, isNewDraft, profiles]);

  const confirmDiscardIfDirty = (): boolean => {
    if (!isDraftDirty) return true;
    return window.confirm(t(
      '当前权限方案有未保存的修改，切换将放弃这些草稿。是否继续？',
      'Current permission profile has unsaved changes. Switch and discard draft?',
    ));
  };

  const selectProfile = (profile: AiPermissionProfile) => {
    if (profile.id === selectedId && !isNewDraft) return;
    if (!confirmDiscardIfDirty()) return;
    setIsNewDraft(false);
    setSelectedId(profile.id);
    setDraft({
      ...profile,
      allowedIds: [...profile.allowedIds],
      deniedIds: [...profile.deniedIds],
    });
    setError('');
  };

  const handleCreateNew = () => {
    if (!confirmDiscardIfDirty()) return;
    const fresh = makeDraftProfile(isEn);
    setIsNewDraft(true);
    setSelectedId(fresh.id);
    setDraft(fresh);
    setError('');
  };

  const isDefaultProfile = draft.id === DEFAULT_PERMISSION_PROFILE_ID || draft.isDefault === true;
  const targetListKey: 'allowedIds' | 'deniedIds' = draft.mode === 'denylist' ? 'deniedIds' : 'allowedIds';
  const checkedSet = useMemo(() => new Set(draft[targetListKey]), [draft, targetListKey]);

  const filteredEntities = useMemo(() => {
    const term = query.trim().toLowerCase();
    return entities.filter(item => {
      if (kindFilter !== 'all' && item.kind !== kindFilter) return false;
      if (!term) return true;
      return item.title.toLowerCase().includes(term) || item.id.toLowerCase().includes(term);
    });
  }, [entities, kindFilter, query]);

  const toggleEntityId = (id: string) => {
    if (isDefaultProfile) return;
    setDraft(prev => {
      const current = new Set(prev[targetListKey]);
      if (current.has(id)) current.delete(id);
      else current.add(id);
      return { ...prev, [targetListKey]: Array.from(current) };
    });
  };

  const setMode = (mode: AiPermissionMode) => {
    if (isDefaultProfile) return;
    setDraft(prev => ({
      ...prev,
      mode,
      allowCliWrite: mode === 'full' ? true : mode === 'readonly' ? false : prev.allowCliWrite,
    }));
  };

  const handleSave = async (applyToSession: boolean) => {
    const trimmedName = draft.name.trim();
    if (!trimmedName) {
      setError(t('请输入权限方案名称', 'Please enter a profile name'));
      return;
    }
    setBusy(true);
    setError('');
    try {
      if (!isDefaultProfile) {
        const normalized: AiPermissionProfile = {
          ...draft,
          name: trimmedName,
          allowCliWrite: draft.mode === 'full' ? true : draft.mode === 'readonly' ? false : draft.allowCliWrite,
        };
        await onSaveProfile(normalized);
        setIsNewDraft(false);
      }
      if (applyToSession) {
        await onSelectForSession(draft.id);
        onClose();
      }
    } catch (failure) {
      setError(message(failure));
    } finally {
      setBusy(false);
    }
  };

  const handleDelete = async (id: string) => {
    if (id === DEFAULT_PERMISSION_PROFILE_ID) return;
    if (id === activeProfileId) {
      setError(t(
        '当前会话正在使用该权限方案，请先为当前会话切换到其他方案后再删除。',
        'This profile is active on the current session. Switch to another profile before deleting it.',
      ));
      return;
    }
    setBusy(true);
    setError('');
    try {
      const next = await onDeleteProfile(id);
      const fallback = next.find(p => p.id === activeProfileId)
        ?? next.find(p => p.id === DEFAULT_PERMISSION_PROFILE_ID)
        ?? next[0];
      if (fallback) selectProfile(fallback);
    } catch (failure) {
      setError(message(failure));
    } finally {
      setBusy(false);
    }
  };

  const modeOptions: {
    mode: AiPermissionMode;
    title: string;
    desc: string;
    icon: typeof ShieldCheck;
  }[] = [
    {
      mode: 'full',
      title: t('最高权限 (Full Access)', 'Full Access'),
      desc: t('默认模式：允许注入当前未锁定页面上下文，并放行 aexus CLI 读写操作', 'Default: injects unlocked page context and permits aexus CLI read/write'),
      icon: ShieldCheck,
    },
    {
      mode: 'allowlist',
      title: t('白名单：仅允许看指定页面', 'Allowlist: Specific Pages Only'),
      desc: t('上下文门控与 aexus CLI 策略包装层仅暴露勾选的页面/文件夹，其余页面不予注入或读取', 'Context gate & aexus CLI policy wrapper expose only checked pages/folders'),
      icon: Shield,
    },
    {
      mode: 'denylist',
      title: t('黑名单：禁止看指定页面', 'Denylist: Block Specific Pages'),
      desc: t('上下文门控与 aexus CLI 策略包装层拦截勾选的私密页面/文件夹，禁止注入或读取', 'Context gate & aexus CLI policy wrapper block checked private pages/folders'),
      icon: ShieldAlert,
    },
    {
      mode: 'readonly',
      title: t('只读模式 (Read-Only)', 'Read-Only'),
      desc: t('允许只读注入页面上下文，并拦截经由 aexus CLI 发起的创建/修改/删除操作', 'Allows read-only context and blocks create/edit/delete via aexus CLI'),
      icon: Lock,
    },
  ];

  const kindTabs: { id: EntityFilter; label: string }[] = [
    { id: 'all', label: t('全部', 'All') },
    { id: 'folder', label: t('文件夹', 'Folders') },
    { id: 'note', label: t('笔记', 'Notes') },
    { id: 'page', label: t('页面', 'Pages') },
    { id: 'pad', label: 'Pad' },
    { id: 'map', label: 'Map' },
  ];

  const modeBadgeText = (p: AiPermissionProfile) => {
    if (p.mode === 'full') return t('最高权限', 'Full');
    if (p.mode === 'allowlist') return t(`仅 ${p.allowedIds.length} 项`, `Allow ${p.allowedIds.length}`);
    if (p.mode === 'denylist') return t(`禁 ${p.deniedIds.length} 项`, `Deny ${p.deniedIds.length}`);
    return t('只读', 'Read-only');
  };

  return (
    <Dialog
      title={t('AI 权限方案管理', 'AI Permission Profiles')}
      onClose={onClose}
      className="ax-ai-modal ax-ai-perm-modal"
      busy={busy}
      footer={
        <>
          <button type="button" className="ax-button" disabled={busy} onClick={onClose}>
            {t('关闭', 'Close')}
          </button>
          {!isDefaultProfile && (
            <button
              type="button"
              className="ax-button"
              disabled={busy}
              onClick={() => void handleSave(false)}
            >
              {t('仅保存方案', 'Save Only')}
            </button>
          )}
          <button
            type="button"
            className="ax-button ax-primary"
            disabled={busy}
            onClick={() => void handleSave(true)}
          >
            {isDefaultProfile
              ? t('使用最高权限', 'Use Full Access')
              : t('保存并应用到当前会话', 'Save & Apply to Session')}
          </button>
        </>
      }
    >
      <div className="ax-ai-perm-layout">
        <aside className="ax-ai-perm-sidebar">
          <div className="ax-ai-perm-sidebar-head">
            <span>{t('权限方案', 'Profiles')}</span>
            <button
              type="button"
              className="ax-ai-mini-btn"
              onClick={handleCreateNew}
              disabled={busy}
            >
              <Plus size={12} />
              <span>{t('新建', 'New')}</span>
            </button>
          </div>
          <div className="ax-ai-perm-list" role="listbox" aria-label={t('权限方案列表', 'Permission Profiles')}>
            {profiles.map(profile => {
              const selected = !isNewDraft && selectedId === profile.id;
              const isCurrent = activeProfileId === profile.id;
              return (
                <div
                  key={profile.id}
                  className={`ax-ai-perm-item${selected ? ' is-selected' : ''}`}
                  role="option"
                  aria-selected={selected}
                  onClick={() => selectProfile(profile)}
                >
                  <div className="ax-ai-perm-item-main">
                    <div className="ax-ai-perm-item-title">
                      <span>{profile.name}</span>
                      {isCurrent && (
                        <span className="ax-ai-perm-active-dot" title={t('当前会话使用中', 'Active in session')} />
                      )}
                    </div>
                    <span className={`ax-ai-perm-mode-tag is-${profile.mode}`}>
                      {modeBadgeText(profile)}
                    </span>
                  </div>
                  {profile.id !== DEFAULT_PERMISSION_PROFILE_ID && !profile.isDefault && (
                    <button
                      type="button"
                      className="ax-ai-perm-delete"
                      disabled={isCurrent || busy}
                      aria-label={t('删除方案', 'Delete profile')}
                      title={isCurrent
                        ? t('当前会话正在使用此方案，请先切换后再删除', 'Active on current session — switch profile before deleting')
                        : t('删除方案', 'Delete profile')}
                      onClick={(event) => {
                        event.stopPropagation();
                        void handleDelete(profile.id);
                      }}
                    >
                      <Trash2 size={12} />
                    </button>
                  )}
                </div>
              );
            })}
            {isNewDraft && (
              <div className="ax-ai-perm-item is-selected" role="option" aria-selected="true">
                <div className="ax-ai-perm-item-main">
                  <div className="ax-ai-perm-item-title">
                    <span>{draft.name || t('未命名方案', 'Untitled')}</span>
                  </div>
                  <span className="ax-ai-perm-mode-tag is-draft">{t('草稿', 'Draft')}</span>
                </div>
              </div>
            )}
          </div>
        </aside>

        <section className="ax-ai-perm-editor">
          <div className="ax-ai-field-group">
            <label htmlFor="ax-ai-perm-name">{t('方案名称（AI 员工角色）', 'Profile Name (AI Worker Role)')}</label>
            <input
              id="ax-ai-perm-name"
              data-autofocus={!isDefaultProfile ? 'true' : undefined}
              className="ax-field"
              value={draft.name}
              disabled={isDefaultProfile}
              placeholder={t('例如：论文审稿员 - 仅看研究目录', 'e.g. Paper Reviewer - Research Only')}
              onChange={(event) => setDraft(prev => ({ ...prev, name: event.target.value }))}
            />
          </div>

          <div className="ax-ai-field-group">
            <span className="ax-ai-field-label">{t('权限边界模式', 'Permission Mode')}</span>
            <div className="ax-ai-mode-grid">
              {modeOptions.map(opt => {
                const Icon = opt.icon;
                const active = draft.mode === opt.mode;
                return (
                  <button
                    key={opt.mode}
                    type="button"
                    className={`ax-ai-mode-card${active ? ' is-active' : ''}`}
                    aria-pressed={active}
                    disabled={isDefaultProfile && !active}
                    onClick={() => setMode(opt.mode)}
                  >
                    <div className="ax-ai-mode-card-head">
                      <Icon size={14} />
                      <strong>{opt.title}</strong>
                      {active && <Check size={13} className="ax-ai-mode-check" />}
                    </div>
                    <p>{opt.desc}</p>
                  </button>
                );
              })}
            </div>
          </div>

          {(draft.mode === 'allowlist' || draft.mode === 'denylist') && (
            <>
              <label className="ax-ai-checkbox-row">
                <input
                  type="checkbox"
                  checked={draft.allowCliWrite}
                  disabled={isDefaultProfile}
                  onChange={(event) => setDraft(prev => ({ ...prev, allowCliWrite: event.target.checked }))}
                />
                <span>
                  {t(
                    '允许对可见范围内的页面执行 CLI 写入/编辑操作',
                    'Allow CLI write/edit mutations within permitted pages',
                  )}
                </span>
              </label>

              <div className="ax-ai-entity-picker">
                <div className="ax-ai-entity-picker-head">
                  <strong>
                    {draft.mode === 'allowlist'
                      ? t(`勾选允许访问的页面/文件夹（已选 ${checkedSet.size}）`, `Select Allowed Pages/Folders (${checkedSet.size})`)
                      : t(`勾选禁止访问的页面/文件夹（已选 ${checkedSet.size}）`, `Select Blocked Pages/Folders (${checkedSet.size})`)}
                  </strong>
                  {checkedSet.size > 0 && (
                    <button
                      type="button"
                      className="ax-ai-text-btn"
                      onClick={() => setDraft(prev => ({ ...prev, [targetListKey]: [] }))}
                    >
                      {t('清空勾选', 'Clear')}
                    </button>
                  )}
                </div>

                <div className="ax-ai-entity-toolbar">
                  <div className="ax-search-field ax-ai-entity-search">
                    <Search size={12} />
                    <input
                      value={query}
                      onChange={(event) => setQuery(event.target.value)}
                      placeholder={t('搜索笔记、文件夹、页面、Pad、Map…', 'Filter notes, folders, pages, Pad, Map…')}
                      aria-label={t('搜索页面', 'Filter pages')}
                    />
                  </div>
                  <div className="ax-ai-kind-tabs" role="tablist">
                    {kindTabs.map(tab => (
                      <button
                        key={tab.id}
                        type="button"
                        role="tab"
                        aria-selected={kindFilter === tab.id}
                        className={kindFilter === tab.id ? 'is-active' : undefined}
                        onClick={() => setKindFilter(tab.id)}
                      >
                        {tab.label}
                      </button>
                    ))}
                  </div>
                </div>

                <div className="ax-ai-entity-list">
                  {filteredEntities.length === 0 ? (
                    <div className="ax-ai-entity-empty">
                      {t('没有匹配的页面或文件夹', 'No matching pages or folders')}
                    </div>
                  ) : (
                    filteredEntities.map(item => {
                      const checked = checkedSet.has(item.id);
                      return (
                        <label
                          key={item.id}
                          className={`ax-ai-entity-row${checked ? ' is-checked' : ''}`}
                        >
                          <input
                            type="checkbox"
                            checked={checked}
                            onChange={() => toggleEntityId(item.id)}
                          />
                          <span className={`ax-ai-entity-icon is-${item.kind}`}>
                            <EntityIcon kind={item.kind} />
                          </span>
                          <span className="ax-ai-entity-title">{item.title}</span>
                          <span className="ax-ai-entity-kind">{item.kind}</span>
                        </label>
                      );
                    })
                  )}
                </div>
              </div>
            </>
          )}

          {isDefaultProfile && (
            <div className="ax-ai-perm-note">
              <ShieldCheck size={14} />
              <span>
                {t(
                  '「最高权限」为内置默认方案，允许注入未锁定工作区页面上下文并放行 aexus CLI 自动化操作。点击左侧「新建」可创建白名单、黑名单或只读方案。',
                  'Full Access is the built-in default policy allowing unlocked workspace context and aexus CLI automation. Click "New" on the left to create an allowlist, denylist, or read-only policy.',
                )}
              </span>
            </div>
          )}

          <div className="ax-ai-perm-scope-note">
            <ShieldAlert size={13.5} />
            <span>
              {t(
                '保护范围说明：策略由 ① Aexus 上下文门控（拦截未授权/已锁定页面与选区注入）和 ② aexus CLI 策略包装层执行。外部本地 CLI（如 claude / codex / agy）仍在当前系统用户权限下运行，不构成操作系统级文件系统沙盒。',
                'Enforcement scope: enforced by (1) Aexus Context Gate (blocks unauthorized and locked pages/selections) and (2) the aexus CLI policy wrapper. Local CLI binaries still run under your OS user account and are not OS-sandboxed.',
              )}
            </span>
          </div>

          {error && <p className="ax-inline-error" role="alert">{error}</p>}
        </section>
      </div>
    </Dialog>
  );
}
