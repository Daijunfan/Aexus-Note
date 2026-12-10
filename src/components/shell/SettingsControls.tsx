import type { SelectHTMLAttributes } from 'react';
import { ChevronsUpDown } from 'lucide-react';

export function SettingsPicker(props: SelectHTMLAttributes<HTMLSelectElement>) {
  return <span className="ax-settings-picker">
    <select {...props} />
    <span aria-hidden="true"><ChevronsUpDown size={14} strokeWidth={2.4} /></span>
  </span>;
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
