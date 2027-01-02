import { useMemo, useState } from 'react';
import { Brain, Check, Cpu, Search } from 'lucide-react';
import { useLanguage } from '../common/useLanguage';
import { AiEngineGlyph } from './AiBrandIcon';
import { formatContextWindow } from './aiApi';
import type { AiModelListResponse } from './aiTypes';

interface Props {
  engineId?: string;
  engineName: string;
  catalog: AiModelListResponse | null;
  loading: boolean;
  activeModelId: string;
  activeEffort: string;
  effortSupportedForActiveModel?: boolean;
  onSelectModel: (modelId: string) => void;
  onSelectEffort: (effort: string) => void;
  onClose: () => void;
}

export function formatEffortLabel(level: string): string {
  switch (level.toLowerCase()) {
    case 'none':
    case 'off':
      return 'Off';
    case 'minimal':
      return 'Min';
    case 'low':
      return 'Low';
    case 'medium':
      return 'Medium';
    case 'high':
      return 'High';
    case 'xhigh':
      return 'XHigh';
    case 'max':
      return 'Max';
    default:
      return level.charAt(0).toUpperCase() + level.slice(1);
  }
}

export function AiModelPopover({
  engineId,
  engineName,
  catalog,
  loading,
  activeModelId,
  activeEffort,
  effortSupportedForActiveModel = true,
  onSelectModel,
  onSelectEffort,
  onClose,
}: Props) {
  const t = useLanguage();
  const [query, setQuery] = useState('');
  const [customDraft, setCustomDraft] = useState('');
  const [customError, setCustomError] = useState('');
  const [highlightIdx, setHighlightIdx] = useState(0);

  const models = catalog?.models ?? [];
  const filteredModels = useMemo(() => {
    const term = query.trim().toLowerCase();
    if (!term) return models;
    return models.filter(m =>
      m.label.toLowerCase().includes(term)
      || m.id.toLowerCase().includes(term)
      || (m.provider?.toLowerCase().includes(term) ?? false)
      || (m.description?.toLowerCase().includes(term) ?? false),
    );
  }, [models, query]);

  const isCustomActive = Boolean(
    activeModelId && !models.some(m => m.id === activeModelId),
  );

  const handleApplyCustom = () => {
    const trimmed = customDraft.trim();
    if (!trimmed) return;
    if (trimmed.startsWith('-') || /[\s\u0000-\u001f]/.test(trimmed)) {
      setCustomError(t('模型 ID 不能以 "-" 开头或包含空格', 'Model ID cannot start with "-" or contain spaces'));
      return;
    }
    setCustomError('');
    onSelectModel(trimmed);
    setCustomDraft('');
    onClose();
  };

  const effortLevels = catalog?.supportsEffort ? (catalog.effortLevels ?? []) : [];

  return (
    <div
      className="ax-ai-popover ax-ai-up-popover ax-ai-model-popover"
      role="dialog"
      aria-label={t('选择模型与推理强度', 'Select Model & Reasoning Effort')}
    >
      {/* Search Bar */}
      <div className="ax-ai-popover-search">
        <Search size={12.5} />
        <input
          value={query}
          onChange={(event) => {
            setQuery(event.target.value);
            setHighlightIdx(0);
          }}
          onKeyDown={(event) => {
            if (filteredModels.length === 0) return;
            if (event.key === 'ArrowDown') {
              event.preventDefault();
              setHighlightIdx(i => Math.min(filteredModels.length - 1, i + 1));
            } else if (event.key === 'ArrowUp') {
              event.preventDefault();
              setHighlightIdx(i => Math.max(0, i - 1));
            } else if (event.key === 'Enter') {
              event.preventDefault();
              const target = filteredModels[highlightIdx] ?? filteredModels[0];
              if (target) {
                onSelectModel(target.id);
                onClose();
              }
            }
          }}
          placeholder={t(`搜索 ${engineName} 模型…`, `Search ${engineName} models…`)}
          aria-label={t('搜索模型', 'Search models')}
          autoFocus
        />
        <span className="ax-ai-model-engine-tag">{engineName}</span>
      </div>

      {/* Reasoning Effort Segmented Bar */}
      {effortLevels.length > 0 && (
        <div className="ax-ai-effort-section">
          <div className="ax-ai-effort-head">
            <Brain size={11.5} />
            <span>{t('推理强度 (Reasoning Effort)', 'Reasoning Effort')}</span>
          </div>
          {effortSupportedForActiveModel ? (
            <div className="ax-ai-effort-segmented" role="radiogroup" aria-label={t('推理强度', 'Reasoning Effort')}>
              {effortLevels.map(level => {
                const selected = activeEffort.toLowerCase() === level.toLowerCase();
                return (
                  <button
                    key={level}
                    type="button"
                    role="radio"
                    aria-checked={selected}
                    className={`ax-ai-effort-seg${selected ? ' is-active' : ''}`}
                    onClick={() => onSelectEffort(level)}
                  >
                    {formatEffortLabel(level)}
                  </button>
                );
              })}
            </div>
          ) : (
            <div className="ax-ai-effort-unsupported">
              {t('当前模型使用内置推理策略，不支持单独调节推理强度', 'This model manages reasoning automatically (effort toggle not applicable)')}
            </div>
          )}
        </div>
      )}

      {/* Active Custom Model Banner (when using a manual ID not in preset list) */}
      {isCustomActive && (
        <div className="ax-ai-custom-active-row">
          <AiEngineGlyph engineId={engineId} size={13} />
          <div className="ax-ai-custom-active-text">
            <span>{t('当前自定义模型', 'Active Custom Model')}</span>
            <code>{activeModelId}</code>
          </div>
          <Check size={13} className="ax-ai-option-check" />
        </div>
      )}

      {/* Models List */}
      <div className="ax-ai-model-list" role="listbox" aria-label={t('可用模型列表', 'Available Models')}>
        {loading && models.length === 0 ? (
          <div className="ax-ai-popover-empty">{t('正在读取引擎模型列表…', 'Discovering available models…')}</div>
        ) : filteredModels.length === 0 ? (
          <div className="ax-ai-popover-empty">
            {t('未找到匹配模型，可在下方直接输入模型 ID', 'No matching models — enter any custom ID below')}
          </div>
        ) : (
          filteredModels.map((model, index) => {
            const selected = model.id === activeModelId;
            const highlighted = index === highlightIdx;
            return (
              <button
                key={model.id}
                type="button"
                role="option"
                aria-selected={selected}
                className={`ax-ai-model-option${selected ? ' is-selected' : ''}${highlighted ? ' is-highlighted' : ''}`}
                onPointerMove={() => setHighlightIdx(index)}
                onClick={() => {
                  onSelectModel(model.id);
                  onClose();
                }}
              >
                <div className="ax-ai-model-option-main">
                  <div className="ax-ai-model-option-top">
                    <strong className="ax-ai-model-label">{model.label}</strong>
                    <div className="ax-ai-model-badges">
                      {model.provider && (
                        <span className="ax-ai-model-provider">{model.provider}</span>
                      )}
                      {model.contextWindow > 0 && (
                        <span className="ax-ai-model-ctx-badge">
                          {formatContextWindow(model.contextWindow)}
                        </span>
                      )}
                    </div>
                  </div>
                  <div className="ax-ai-model-option-sub">
                    <code>{model.id}</code>
                    {model.description && <span>{model.description}</span>}
                  </div>
                </div>
                {selected && <Check size={13.5} className="ax-ai-option-check" />}
              </button>
            );
          })
        )}
      </div>

      {/* Custom Model ID Footer */}
      <div className="ax-ai-model-custom-footer">
        <div className="ax-ai-model-custom-input-wrap">
          <Cpu size={12} />
          <input
            value={customDraft}
            onChange={(event) => {
              setCustomDraft(event.target.value);
              if (customError) setCustomError('');
            }}
            placeholder={t('输入自定义模型 ID…', 'Custom model ID…')}
            aria-label={t('自定义模型 ID', 'Custom model ID')}
            onKeyDown={(event) => {
              if (event.key === 'Enter') {
                event.preventDefault();
                handleApplyCustom();
              }
            }}
          />
          <button
            type="button"
            className="ax-ai-mini-primary"
            disabled={!customDraft.trim()}
            onClick={handleApplyCustom}
          >
            {t('应用', 'Apply')}
          </button>
        </div>
        {customError && <div className="ax-ai-model-custom-error" role="alert">{customError}</div>}
      </div>
    </div>
  );
}
