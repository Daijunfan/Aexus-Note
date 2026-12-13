import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { Calendar, ChevronDown, ChevronLeft, ChevronRight, Clock, Minus, Plus, X } from 'lucide-react';
import { useLanguage } from './useLanguage';
import './inline-context-menu.css';

function parseIsoDate(value: string): Date | null {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return null;
  const [y, m, d] = value.split('-').map(Number);
  const date = new Date(y, m - 1, d);
  return date.getFullYear() === y && date.getMonth() === m - 1 && date.getDate() === d ? date : null;
}

function toIsoDate(date: Date): string {
  const y = date.getFullYear();
  const m = String(date.getMonth() + 1).padStart(2, '0');
  const d = String(date.getDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

export function InlineCalendar({
  value,
  onChange,
}: {
  value: string;
  onChange: (nextIso: string) => void;
}) {
  const t = useLanguage();
  const selected = useMemo(() => parseIsoDate(value), [value]);
  const todayIso = toIsoDate(new Date());
  const [cursor, setCursor] = useState(() => {
    const base = selected ?? new Date();
    return { year: base.getFullYear(), month: base.getMonth() };
  });
  useEffect(() => {
    if (selected) setCursor({ year: selected.getFullYear(), month: selected.getMonth() });
  }, [value]);

  const firstDay = new Date(cursor.year, cursor.month, 1);
  const startOffset = firstDay.getDay();
  const daysInMonth = new Date(cursor.year, cursor.month + 1, 0).getDate();
  const daysInPrev = new Date(cursor.year, cursor.month, 0).getDate();
  const cells: { iso: string; day: number; outside: boolean }[] = [];
  for (let i = startOffset - 1; i >= 0; i--) {
    const d = new Date(cursor.year, cursor.month - 1, daysInPrev - i);
    cells.push({ iso: toIsoDate(d), day: d.getDate(), outside: true });
  }
  for (let day = 1; day <= daysInMonth; day++) {
    const d = new Date(cursor.year, cursor.month, day);
    cells.push({ iso: toIsoDate(d), day, outside: false });
  }
  while (cells.length < 42) {
    const nextDay = cells.length - startOffset - daysInMonth + 1;
    const d = new Date(cursor.year, cursor.month + 1, nextDay);
    cells.push({ iso: toIsoDate(d), day: d.getDate(), outside: true });
  }

  const monthNamesEn = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  const monthLabel = t(`${cursor.year}年${cursor.month + 1}月`, `${monthNamesEn[cursor.month]} ${cursor.year}`);
  const weekdays = [
    t('日', 'Su'), t('一', 'Mo'), t('二', 'Tu'), t('三', 'We'),
    t('四', 'Th'), t('五', 'Fr'), t('六', 'Sa'),
  ];

  const shiftMonth = (delta: number) => {
    setCursor(prev => {
      const next = new Date(prev.year, prev.month + delta, 1);
      return { year: next.getFullYear(), month: next.getMonth() };
    });
  };

  return (
    <div className="ax-cal" role="group" aria-label={monthLabel}>
      <div className="ax-cal-nav">
        <button type="button" className="ax-cal-arrow" aria-label={t('上个月', 'Previous Month')} onClick={() => shiftMonth(-1)}>
          <ChevronLeft size={13} />
        </button>
        <span className="ax-cal-title">{monthLabel}</span>
        <button type="button" className="ax-cal-arrow" aria-label={t('下个月', 'Next Month')} onClick={() => shiftMonth(1)}>
          <ChevronRight size={13} />
        </button>
      </div>
      <div className="ax-cal-grid is-head">
        {weekdays.map(day => <span key={day}>{day}</span>)}
      </div>
      <div className="ax-cal-grid">
        {cells.map(cell => (
          <button
            key={cell.iso}
            type="button"
            className={
              'ax-cal-day'
              + (cell.outside ? ' is-outside' : '')
              + (cell.iso === todayIso ? ' is-today' : '')
              + (cell.iso === value ? ' is-selected' : '')
            }
            aria-pressed={cell.iso === value}
            onClick={() => onChange(cell.iso)}
          >
            {cell.day}
          </button>
        ))}
      </div>
    </div>
  );
}

export function DatePickerButton({
  value,
  ariaLabel,
  placeholder = '—',
  className = 'ax-date-trigger',
  disabled = false,
  onChange,
}: {
  value: string;
  ariaLabel: string;
  placeholder?: string;
  className?: string;
  disabled?: boolean;
  onChange: (nextIso: string) => void;
}) {
  const t = useLanguage();
  const [open, setOpen] = useState(false);
  const triggerRef = useRef<HTMLButtonElement>(null);
  const popRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (disabled && open) setOpen(false);
  }, [disabled, open]);

  useLayoutEffect(() => {
    if (!open || !triggerRef.current || !popRef.current) return;
    const anchor = triggerRef.current.getBoundingClientRect();
    const bounds = popRef.current.getBoundingClientRect();
    const left = Math.max(8, Math.min(anchor.left, window.innerWidth - bounds.width - 8));
    const below = anchor.bottom + 4;
    const top = below + bounds.height <= window.innerHeight - 8 ? below : Math.max(8, anchor.top - bounds.height - 4);
    popRef.current.style.left = `${left}px`;
    popRef.current.style.top = `${top}px`;
  }, [open]);

  useEffect(() => {
    if (!open) return;
    const focusable = () => Array.from(popRef.current?.querySelectorAll<HTMLElement>(
      'button:not([disabled]), input:not([disabled]), [tabindex="0"]',
    ) ?? []).filter(node => node.getClientRects().length);
    const initial = popRef.current?.querySelector<HTMLElement>('.ax-cal-day.is-selected:not([disabled]), .ax-cal-day.is-today:not([disabled])')
      ?? focusable()[0];
    initial?.focus({ preventScroll: true });
    const outside = (event: PointerEvent) => {
      const target = event.target as Node | null;
      if (target && !popRef.current?.contains(target) && !triggerRef.current?.contains(target)) setOpen(false);
    };
    const key = (event: KeyboardEvent) => {
      if (event.isComposing || event.keyCode === 229) return;
      if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); setOpen(false); triggerRef.current?.focus({ preventScroll: true }); return; }
      if (event.key === 'Tab') {
        const nodes = focusable();
        if (!nodes.length) { event.preventDefault(); return; }
        const first = nodes[0], last = nodes[nodes.length - 1];
        const active = document.activeElement as HTMLElement | null;
        const inside = !!active && !!popRef.current?.contains(active);
        if (!inside) { (event.shiftKey ? last : first).focus({ preventScroll: true }); event.preventDefault(); event.stopPropagation(); return; }
        if (event.shiftKey && active === first) { last.focus({ preventScroll: true }); event.preventDefault(); event.stopPropagation(); }
        else if (!event.shiftKey && active === last) { first.focus({ preventScroll: true }); event.preventDefault(); event.stopPropagation(); }
      }
    };
    const close = () => setOpen(false);
    const onScroll = (event: Event) => {
      if (event.target instanceof Node && popRef.current?.contains(event.target)) return;
      setOpen(false);
    };
    document.addEventListener('pointerdown', outside, true);
    document.addEventListener('keydown', key, true);
    window.addEventListener('scroll', onScroll, true);
    window.addEventListener('resize', close);
    return () => {
      document.removeEventListener('pointerdown', outside, true);
      document.removeEventListener('keydown', key, true);
      window.removeEventListener('scroll', onScroll, true);
      window.removeEventListener('resize', close);
    };
  }, [open]);

  const parsed = parseIsoDate(value);
  const sameYear = parsed ? parsed.getFullYear() === new Date().getFullYear() : true;
  const display = parsed
    ? t(
      sameYear
        ? `${parsed.getMonth() + 1}月${parsed.getDate()}日`
        : `${parsed.getFullYear()}年${parsed.getMonth() + 1}月${parsed.getDate()}日`,
      parsed.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: sameYear ? undefined : 'numeric' }),
    )
    : placeholder;

  return <>
    <button
      ref={triggerRef}
      type="button"
      className={className + (parsed ? '' : ' is-empty')}
      aria-label={ariaLabel}
      aria-haspopup="dialog"
      aria-expanded={open}
      disabled={disabled}
      onClick={() => { if (!disabled) setOpen(v => !v); }}
    >
      {parsed && <Calendar size={11.5} className="ax-date-trigger-icon" aria-hidden="true" />}
      <span>{display}</span>
    </button>
    {open && createPortal(
      <div ref={popRef} className="ax-date-popover" role="dialog" aria-label={ariaLabel} onContextMenu={e => e.preventDefault()}>
        <InlineCalendar value={value} onChange={iso => { onChange(iso); setOpen(false); triggerRef.current?.focus({ preventScroll: true }); }} />
        <div className="ax-date-popover-footer">
          <button type="button" onClick={() => { onChange(toIsoDate(new Date())); setOpen(false); triggerRef.current?.focus({ preventScroll: true }); }}>{t('今天', 'Today')}</button>
          {parsed && <button type="button" className="is-danger" onClick={() => { onChange(''); setOpen(false); triggerRef.current?.focus({ preventScroll: true }); }}><X size={11} />{t('清除', 'Clear')}</button>}
        </div>
      </div>,
      document.body,
    )}
  </>;
}

const TIME_PRESETS = ['09:00', '13:00', '17:00', '20:00'] as const;

export function TimePickerButton({
  value,
  ariaLabel,
  onChange,
}: {
  value: string;
  ariaLabel: string;
  onChange: (nextTime: string) => void;
}) {
  const t = useLanguage();
  const [open, setOpen] = useState(false);
  const triggerRef = useRef<HTMLButtonElement>(null);
  const popRef = useRef<HTMLDivElement>(null);
  const [rawH, rawM] = value.split(':').map(Number);
  const hour = Number.isFinite(rawH) ? ((rawH % 24) + 24) % 24 : 9;
  const minute = Number.isFinite(rawM) ? ((rawM % 60) + 60) % 60 : 0;
  const formatted = `${String(hour).padStart(2, '0')}:${String(minute).padStart(2, '0')}`;
  const [hourDraft, setHourDraft] = useState<string | null>(null);
  const [minuteDraft, setMinuteDraft] = useState<string | null>(null);
  const draftRef = useRef({ hourDraft, minuteDraft, hour, minute, onChange });
  draftRef.current = { hourDraft, minuteDraft, hour, minute, onChange };

  const parseDraftUnit = (raw: string | null, max: number, fallback: number): number => {
    if (raw === null) return fallback;
    const digits = raw.replace(/\D/g, '');
    if (!digits) return fallback;
    const parsed = Number.parseInt(digits, 10);
    return Number.isFinite(parsed) ? Math.min(max, Math.max(0, parsed)) : fallback;
  };
  const emit = (h: number, m: number) => {
    const nh = ((h % 24) + 24) % 24;
    const nm = ((m % 60) + 60) % 60;
    setHourDraft(null);
    setMinuteDraft(null);
    draftRef.current.onChange(`${String(nh).padStart(2, '0')}:${String(nm).padStart(2, '0')}`);
  };
  const stepTime = (deltaHour: number, deltaMinute: number) => {
    const cur = draftRef.current;
    const baseH = parseDraftUnit(cur.hourDraft, 23, cur.hour);
    const baseM = parseDraftUnit(cur.minuteDraft, 59, cur.minute);
    emit(baseH + deltaHour, baseM + deltaMinute);
  };
  const commitDrafts = () => {
    const cur = draftRef.current;
    if (cur.hourDraft === null && cur.minuteDraft === null) return;
    const nextH = parseDraftUnit(cur.hourDraft, 23, cur.hour);
    const nextM = parseDraftUnit(cur.minuteDraft, 59, cur.minute);
    cur.hourDraft = null;
    cur.minuteDraft = null;
    setHourDraft(null);
    setMinuteDraft(null);
    if (nextH !== cur.hour || nextM !== cur.minute) {
      cur.onChange(`${String(nextH).padStart(2, '0')}:${String(nextM).padStart(2, '0')}`);
    }
  };
  const commitHour = (raw: string | null) => {
    if (raw === null) return;
    const digits = raw.replace(/\D/g, '');
    draftRef.current.hourDraft = null;
    setHourDraft(null);
    if (!digits) return;
    const parsed = Math.min(23, Math.max(0, Number.parseInt(digits, 10)));
    if (Number.isFinite(parsed)) emit(parsed, parseDraftUnit(draftRef.current.minuteDraft, 59, minute));
  };
  const commitMinute = (raw: string | null) => {
    if (raw === null) return;
    const digits = raw.replace(/\D/g, '');
    draftRef.current.minuteDraft = null;
    setMinuteDraft(null);
    if (!digits) return;
    const parsed = Math.min(59, Math.max(0, Number.parseInt(digits, 10)));
    if (Number.isFinite(parsed)) emit(parseDraftUnit(draftRef.current.hourDraft, 23, hour), parsed);
  };
  useEffect(() => { if (!open) { setHourDraft(null); setMinuteDraft(null); } }, [open]);

  useLayoutEffect(() => {
    if (!open || !triggerRef.current || !popRef.current) return;
    const anchor = triggerRef.current.getBoundingClientRect();
    const bounds = popRef.current.getBoundingClientRect();
    const left = Math.max(8, Math.min(anchor.right - bounds.width, window.innerWidth - bounds.width - 8));
    const below = anchor.bottom + 4;
    const top = below + bounds.height <= window.innerHeight - 8 ? below : Math.max(8, anchor.top - bounds.height - 4);
    popRef.current.style.left = `${left}px`;
    popRef.current.style.top = `${top}px`;
  }, [open]);

  useEffect(() => {
    if (!open) return;
    const focusable = () => Array.from(popRef.current?.querySelectorAll<HTMLElement>(
      'input:not([disabled]), button:not([disabled]), [tabindex="0"]',
    ) ?? []).filter(node => node.getClientRects().length);
    focusable()[0]?.focus({ preventScroll: true });
    const outside = (event: PointerEvent) => {
      const target = event.target as Node | null;
      if (target && !popRef.current?.contains(target) && !triggerRef.current?.contains(target)) {
        commitDrafts();
        setOpen(false);
      }
    };
    const key = (event: KeyboardEvent) => {
      if (event.isComposing || event.keyCode === 229) return;
      if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); setOpen(false); triggerRef.current?.focus({ preventScroll: true }); return; }
      if (event.key === 'Tab') {
        const nodes = focusable();
        if (!nodes.length) { event.preventDefault(); return; }
        const first = nodes[0], last = nodes[nodes.length - 1];
        const active = document.activeElement as HTMLElement | null;
        const inside = !!active && !!popRef.current?.contains(active);
        if (!inside) { (event.shiftKey ? last : first).focus({ preventScroll: true }); event.preventDefault(); event.stopPropagation(); return; }
        if (event.shiftKey && active === first) { last.focus({ preventScroll: true }); event.preventDefault(); event.stopPropagation(); }
        else if (!event.shiftKey && active === last) { first.focus({ preventScroll: true }); event.preventDefault(); event.stopPropagation(); }
      }
    };
    const close = () => { commitDrafts(); setOpen(false); };
    const onScroll = (event: Event) => {
      if (event.target instanceof Node && popRef.current?.contains(event.target)) return;
      commitDrafts();
      setOpen(false);
    };
    document.addEventListener('pointerdown', outside, true);
    document.addEventListener('keydown', key, true);
    window.addEventListener('scroll', onScroll, true);
    window.addEventListener('resize', close);
    return () => {
      document.removeEventListener('pointerdown', outside, true);
      document.removeEventListener('keydown', key, true);
      window.removeEventListener('scroll', onScroll, true);
      window.removeEventListener('resize', close);
    };
  }, [open]);

  return <>
    <button
      ref={triggerRef}
      type="button"
      className="ax-time-trigger"
      aria-label={ariaLabel}
      aria-haspopup="dialog"
      aria-expanded={open}
      onClick={() => setOpen(v => !v)}
    >
      <Clock size={11.5} aria-hidden="true" />
      <span>{formatted}</span>
      <ChevronDown size={10} aria-hidden="true" />
    </button>
    {open && createPortal(
      <div ref={popRef} className="ax-time-popover" role="dialog" aria-label={ariaLabel} onContextMenu={e => e.preventDefault()}>
        <div className="ax-time-steppers">
          <div className="ax-time-unit">
            <span>{t('时', 'Hr')}</span>
            <div className="ax-time-stepper">
              <button type="button" aria-label={t('减少小时', 'Decrease hour')} onClick={() => stepTime(-1, 0)}><Minus size={11} /></button>
              <input
                type="text"
                inputMode="numeric"
                maxLength={2}
                aria-label={t('小时', 'Hour')}
                value={hourDraft ?? String(hour).padStart(2, '0')}
                onFocus={event => {
                  setHourDraft(String(hour).padStart(2, '0'));
                  const target = event.currentTarget;
                  requestAnimationFrame(() => target.select());
                }}
                style={{ width: '2ch', textAlign: 'center', font: 'inherit', fontWeight: 600, background: 'transparent', border: 0, color: 'inherit', outline: 'none' }}
                onChange={event => {
                  setHourDraft(event.currentTarget.value.replace(/\D/g, '').slice(0, 2));
                }}
                onBlur={() => commitHour(draftRef.current.hourDraft)}
                onKeyDown={event => {
                  if (event.nativeEvent.isComposing || event.keyCode === 229) return;
                  if (event.key === 'Enter') { event.preventDefault(); commitHour(draftRef.current.hourDraft); event.currentTarget.blur(); }
                  else if (event.key === 'ArrowUp') { event.preventDefault(); stepTime(1, 0); }
                  else if (event.key === 'ArrowDown') { event.preventDefault(); stepTime(-1, 0); }
                }}
              />
              <button type="button" aria-label={t('增加小时', 'Increase hour')} onClick={() => stepTime(1, 0)}><Plus size={11} /></button>
            </div>
          </div>
          <span className="ax-time-colon">:</span>
          <div className="ax-time-unit">
            <span>{t('分', 'Min')}</span>
            <div className="ax-time-stepper">
              <button type="button" aria-label={t('减少分钟', 'Decrease minute')} onClick={() => stepTime(0, -1)}><Minus size={11} /></button>
              <input
                type="text"
                inputMode="numeric"
                maxLength={2}
                aria-label={t('分钟', 'Minute')}
                value={minuteDraft ?? String(minute).padStart(2, '0')}
                onFocus={event => {
                  setMinuteDraft(String(minute).padStart(2, '0'));
                  const target = event.currentTarget;
                  requestAnimationFrame(() => target.select());
                }}
                style={{ width: '2ch', textAlign: 'center', font: 'inherit', fontWeight: 600, background: 'transparent', border: 0, color: 'inherit', outline: 'none' }}
                onChange={event => {
                  setMinuteDraft(event.currentTarget.value.replace(/\D/g, '').slice(0, 2));
                }}
                onBlur={() => commitMinute(draftRef.current.minuteDraft)}
                onKeyDown={event => {
                  if (event.nativeEvent.isComposing || event.keyCode === 229) return;
                  if (event.key === 'Enter') { event.preventDefault(); commitMinute(draftRef.current.minuteDraft); event.currentTarget.blur(); }
                  else if (event.key === 'ArrowUp') { event.preventDefault(); stepTime(0, 1); }
                  else if (event.key === 'ArrowDown') { event.preventDefault(); stepTime(0, -1); }
                }}
              />
              <button type="button" aria-label={t('增加分钟', 'Increase minute')} onClick={() => stepTime(0, 1)}><Plus size={11} /></button>
            </div>
          </div>
        </div>
        <div className="ax-time-presets">
          {TIME_PRESETS.map(preset => (
            <button key={preset} type="button" className={formatted === preset ? 'is-active' : undefined}
              onClick={() => { onChange(preset); setOpen(false); }}>
              {preset}
            </button>
          ))}
        </div>
      </div>,
      document.body,
    )}
  </>;
}
