import type { ButtonHTMLAttributes, ReactNode } from 'react';
export interface IconButtonProps extends ButtonHTMLAttributes<HTMLButtonElement> { label: string; children: ReactNode; active?: boolean; preserveSelection?: boolean; }
export function IconButton({ label, children, active, preserveSelection, className = '', onMouseDown, ...props }: IconButtonProps) {
  return <button type="button" {...props} aria-label={label} title={label} aria-pressed={active} className={`ax-icon-button ${className}`} onMouseDown={(event) => { if (preserveSelection) event.preventDefault(); onMouseDown?.(event); }}>{children}</button>;
}
export default IconButton;
