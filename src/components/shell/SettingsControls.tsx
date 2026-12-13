import { Children, isValidElement, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import type { ChangeEvent, KeyboardEvent, OptionHTMLAttributes, ReactNode, SelectHTMLAttributes } from 'react';
import { createPortal } from 'react-dom';
import { Check, ChevronsUpDown } from 'lucide-react';
import '../common/inline-context-menu.css';

interface PickerOption {
  value: string;
  label: string;
  disabled?: boolean;
}

function textFromNode(node: ReactNode): string {
  if (typeof node === 'string' || typeof node === 'number') return String(node);
  if (Array.isArray(node)) return node.map(textFromNode).join('');
  return '';
}

function collectOptions(children: ReactNode): PickerOption[] {
  const result: PickerOption[] = [];
  Children.forEach(children, child => {
    if (!isValidElement(child)) return;
    if (child.type === 'option') {
      const props = child.props as OptionHTMLAttributes<HTMLOptionElement>;
      const label = textFromNode(props.children);
      result.push({
        value: props.value !== undefined ? String(props.value) : label,
        label,
        disabled: props.disabled,
      });
    } else if (child.props && typeof child.props === 'object' && 'children' in child.props) {
      result.push(...collectOptions((child.props as { children?: ReactNode }).children));
    }
  });
  return result;
}

export function SettingsPicker({
  children,
  value,
  defaultValue,
  disabled,
  className = '',
  id,
  name,
  onChange,
  'aria-label': ariaLabel,
  'aria-labelledby': ariaLabelledBy,
}: SelectHTMLAttributes<HTMLSelectElement>) {
  const options = useMemo(() => collectOptions(children), [children]);
  const [uncontrolled, setUncontrolled] = useState(() => defaultValue !== undefined ? String(defaultValue) : options[0]?.value ?? '');
  const currentValue = value !== undefined ? String(value) : uncontrolled;
  const activeOption = options.find(opt => opt.value === currentValue) ?? options[0];
  const [open, setOpen] = useState(false);
  const triggerRef = useRef<HTMLButtonElement>(null);
  const menuRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (disabled) setOpen(false);
  }, [disabled]);

  useLayoutEffect(() => {
    if (!open || !triggerRef.current || !menuRef.current) return;
    const place = () => {
      const trigger = triggerRef.current;
      const menu = menuRef.current;
      if (!trigger || !menu) return;
      const anchor = trigger.getBoundingClientRect();
      const bounds = menu.getBoundingClientRect();
      const width = Math.max(bounds.width, Math.min(240, anchor.width + 24));
      menu.style.minWidth = `${width}px`;
      const left = Math.max(8, Math.min(anchor.right - width, window.innerWidth - width - 8));
      const below = anchor.bottom + 4;
      const top = below + bounds.height <= window.innerHeight - 8 ? below : Math.max(8, anchor.top - bounds.height - 4);
      menu.style.left = `${left}px`;
      menu.style.top = `${top}px`;
    };
    place();
    const observer = new ResizeObserver(place);
    observer.observe(menuRef.current);
    return () => observer.disconnect();
  }, [open, options.length]);

  useEffect(() => {
    if (!open) return;
    const menu = menuRef.current;
    const selectedEl = menu?.querySelector<HTMLButtonElement>('[aria-selected="true"]:not(:disabled)');
    const firstEl = menu?.querySelector<HTMLButtonElement>('button:not(:disabled)');
    (selectedEl ?? firstEl)?.focus({ preventScroll: true });
    const outside = (event: PointerEvent) => {
      const target = event.target as Node | null;
      if (target && !menu?.contains(target) && !triggerRef.current?.contains(target)) setOpen(false);
    };
    const close = () => setOpen(false);
    const onScroll = (event: Event) => {
      if (event.target instanceof Node && menu?.contains(event.target)) return;
      setOpen(false);
    };
    document.addEventListener('pointerdown', outside, true);
    window.addEventListener('scroll', onScroll, true);
    window.addEventListener('resize', close);
    window.addEventListener('blur', close);
    return () => {
      document.removeEventListener('pointerdown', outside, true);
      window.removeEventListener('scroll', onScroll, true);
      window.removeEventListener('resize', close);
      window.removeEventListener('blur', close);
    };
  }, [open]);

  const choose = (nextValue: string) => {
    setOpen(false);
    if (value === undefined) setUncontrolled(nextValue);
    if (nextValue !== currentValue && onChange) {
      const target = { value: nextValue, name: name ?? '' } as EventTarget & HTMLSelectElement;
      onChange({ target, currentTarget: target } as ChangeEvent<HTMLSelectElement>);
    }
    triggerRef.current?.focus({ preventScroll: true });
  };

  const onMenuKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.key === 'Escape' || event.key === 'Tab') {
      event.preventDefault();
      event.stopPropagation();
      setOpen(false);
      triggerRef.current?.focus({ preventScroll: true });
      return;
    }
    if (!['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(event.key)) return;
    const buttons = Array.from(menuRef.current?.querySelectorAll<HTMLButtonElement>('button:not(:disabled)') ?? []);
    if (!buttons.length) return;
    event.preventDefault();
    event.stopPropagation();
    const index = buttons.indexOf(document.activeElement as HTMLButtonElement);
    const next = event.key === 'Home' ? 0
      : event.key === 'End' ? buttons.length - 1
        : event.key === 'ArrowDown' ? (index + 1) % buttons.length
          : index <= 0 ? buttons.length - 1 : index - 1;
    buttons[next]?.focus({ preventScroll: true });
  };

  return (
    <span className="ax-settings-picker" data-open={open || undefined}>
      <button
        ref={triggerRef}
        id={id}
        type="button"
        role="combobox"
        className={`ax-settings-picker-trigger ${className}`.trim()}
        aria-label={ariaLabel}
        aria-labelledby={ariaLabelledBy}
        aria-haspopup="listbox"
        aria-expanded={open}
        disabled={disabled}
        onClick={() => { if (!disabled) setOpen(prev => !prev); }}
        onKeyDown={event => {
          if (disabled) return;
          if (event.key === 'ArrowDown' || event.key === 'ArrowUp' || event.key === 'Enter' || event.key === ' ') {
            event.preventDefault();
            setOpen(true);
          }
        }}
      >
        <span className="ax-settings-picker-value">{activeOption?.label ?? ''}</span>
      </button>
      <span className="ax-settings-picker-chevron" aria-hidden="true">
        <ChevronsUpDown size={14} strokeWidth={2.4} />
      </span>
      {open && createPortal(
        <div
          ref={menuRef}
          className="ax-settings-picker-menu"
          role="listbox"
          aria-label={ariaLabel}
          onKeyDown={onMenuKeyDown}
          onContextMenu={event => event.preventDefault()}
        >
          {options.map(option => {
            const selected = option.value === currentValue;
            return (
              <button
                key={option.value}
                type="button"
                role="option"
                className="ax-settings-picker-option"
                aria-selected={selected}
                disabled={option.disabled}
                onClick={() => choose(option.value)}
              >
                <span>{option.label}</span>
                {selected && <Check size={12.5} strokeWidth={2.5} aria-hidden="true" />}
              </button>
            );
          })}
        </div>,
        document.body,
      )}
    </span>
  );
}

interface SliderProps {
  min: number;
  max: number;
  step: number;
  value: number;
  label: string;
  formatted: string;
  onChange: (value: number) => void;
}

export function SettingsSlider({ min, max, step, value, label, formatted, onChange }: SliderProps) {
  const count = Math.round((max - min) / step);
  const progress = Math.max(0, Math.min(1, (value - min) / (max - min)));
  return <>
    <span className="ax-settings-slider">
      <span className="ax-settings-track" aria-hidden="true">
        <span style={{ width: 'calc(10px + (100% - 20px) * ' + progress + ')' }} />
      </span>
      <span className="ax-settings-ticks" aria-hidden="true">
        {Array.from({ length: count + 1 }, (_, index) => <i key={index} />)}
      </span>
      <input type="range" min={min} max={max} step={step} value={value} aria-label={label}
        aria-valuetext={formatted} onChange={(event) => onChange(event.currentTarget.valueAsNumber)} />
    </span>
    <output>{formatted}</output>
  </>;
}
