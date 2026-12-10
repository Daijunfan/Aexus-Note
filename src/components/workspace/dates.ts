import { useEffect, useState } from 'react';

export const nowSeconds = (): number => Date.now() / 1000;
export const asDate = (seconds: number): Date => new Date(seconds * 1000);

export function startOfDay(seconds = nowSeconds()): number {
  const value = asDate(seconds);
  value.setHours(0, 0, 0, 0);
  return value.getTime() / 1000;
}

/** Calendar arithmetic deliberately uses local components, including across DST. */
export function addDays(seconds: number, amount: number): number {
  const value = asDate(seconds);
  value.setDate(value.getDate() + amount);
  return value.getTime() / 1000;
}

export function startOfMonth(seconds = nowSeconds()): number {
  const value = asDate(seconds);
  value.setDate(1);
  value.setHours(0, 0, 0, 0);
  return value.getTime() / 1000;
}

export function addMonths(seconds: number, amount: number): number {
  const value = asDate(seconds);
  const wantedDay = value.getDate();
  value.setDate(1);
  value.setMonth(value.getMonth() + amount);
  const last = new Date(value);
  last.setMonth(last.getMonth() + 1);
  last.setDate(0);
  value.setDate(Math.min(wantedDay, last.getDate()));
  return value.getTime() / 1000;
}

/** Count local calendar dates rather than elapsed 24-hour periods. */
export function dayDistance(from: number, to: number): number {
  const civilDay = (seconds: number) => {
    const value = asDate(seconds), utc = new Date(0);
    utc.setUTCFullYear(value.getFullYear(), value.getMonth(), value.getDate());
    return utc.getTime() / 86400000;
  };
  return Math.round(civilDay(to) - civilDay(from));
}

export const sameDay = (a: number, b: number): boolean => dayDistance(a, b) === 0;

export function uiLocale(): string {
  const language = document.documentElement.lang || navigator.language || 'en-US';
  return language.toLowerCase().startsWith('zh') ? 'zh-CN'
    : language.toLowerCase().startsWith('en') ? (language.includes('-') ? language : 'en-US') : 'en-US';
}

type LocaleWeekInfo = { firstDay: number; weekend?: number[] };
type LocaleWithWeekInfo = Intl.Locale & {
  weekInfo?: LocaleWeekInfo;
  getWeekInfo?: () => LocaleWeekInfo;
};

let cachedWeekInfo: { language: string; info: LocaleWeekInfo } | undefined;
function systemWeekInfo(): LocaleWeekInfo {
  const language = navigator.language || uiLocale();
  if (cachedWeekInfo?.language === language) return cachedWeekInfo.info;
  try {
    const locale = new Intl.Locale(language) as LocaleWithWeekInfo;
    // Calendar.current uses Sunday in the reference Chinese environment.
    // Keep an explicit Unicode first-day preference and other regions' week data.
    const override = language.match(/-fw-(sun|mon|tue|wed|thu|fri|sat)(?:-|$)/i)?.[1]?.toLowerCase();
    const firstDay = override ? ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'].indexOf(override) + 1
      : locale.language === 'zh' && locale.maximize().region === 'CN' ? 7 : undefined;
    const system = locale.getWeekInfo?.() ?? locale.weekInfo;
    const info = firstDay === undefined ? system : { firstDay, weekend: system?.weekend };
    if (info) { cachedWeekInfo = { language, info }; return info; }
    const region = locale.maximize().region ?? '';
    const sunday = new Set(['US', 'CA', 'JP', 'PH', 'TW', 'TH', 'HK', 'MX', 'BR', 'IL', 'SA']);
    const fallback = { firstDay: sunday.has(region) ? 7 : 1, weekend: ['IL', 'SA'].includes(region) ? [5, 6] : [6, 7] };
    cachedWeekInfo = { language, info: fallback };
    return fallback;
  } catch {
    return { firstDay: 1, weekend: [6, 7] };
  }
}

export const firstWeekday = (): number => systemWeekInfo().firstDay % 7;

export function isWeekend(seconds: number): boolean {
  const day = asDate(seconds).getDay() || 7;
  return (systemWeekInfo().weekend ?? [6, 7]).includes(day);
}

export function monthGrid(month: number, firstDay = firstWeekday()): number[] {
  const first = startOfMonth(month), value = asDate(first);
  const end = asDate(addMonths(first, 1));
  end.setDate(0);
  const count = end.getDate();
  const leading = (value.getDay() - firstDay + 7) % 7;
  const cells = Math.ceil((leading + count) / 7) * 7;
  return Array.from({ length: cells }, (_, index) => addDays(first, index - leading));
}

const formatters = new Map<string, Intl.DateTimeFormat>();
function formatter(options: Intl.DateTimeFormatOptions, locale = uiLocale()): Intl.DateTimeFormat {
  const key = locale + JSON.stringify(options);
  let value = formatters.get(key);
  if (!value) {
    value = new Intl.DateTimeFormat(locale, options);
    formatters.set(key, value);
  }
  return value;
}

export function weekdayLabels(firstDay = firstWeekday()): string[] {
  const format = formatter({ weekday: 'short' });
  return Array.from({ length: 7 }, (_, index) => {
    const text = format.format(new Date(2024, 11, 1 + (firstDay + index) % 7));
    return uiLocale().startsWith('en') ? text.toLocaleUpperCase() : text;
  });
}

export function shortWeekdayLabel(seconds: number): string {
  return formatter({ weekday: 'narrow' }).format(asDate(seconds));
}

export function formatMonth(seconds: number, short = false): string {
  return formatter({ year: 'numeric', month: short ? 'short' : 'long' }).format(asDate(seconds));
}

export function monthLabel(seconds: number): string {
  return formatter({ month: 'short' }).format(asDate(seconds));
}

export function formatShortDate(seconds: number): string {
  return formatter({ month: 'short', day: 'numeric' }).format(asDate(seconds));
}

// WorkspaceDateFormatting fixes the order independently of OS region settings.
function dateLabel(date: Date, year: boolean, chinese: boolean): string {
  if (chinese) return (year ? date.getFullYear() + '年' : '') + (date.getMonth() + 1) + '月' + date.getDate() + '日';
  return formatter({ month: 'short', day: 'numeric', year: year ? 'numeric' : undefined }, 'en-US').format(date);
}

function appendTime(day: string, date: Date, hasTime: boolean, chinese: boolean): string {
  if (!hasTime) return day;
  const time = chinese ? String(date.getHours()).padStart(2, '0') + ':' + String(date.getMinutes()).padStart(2, '0')
    : formatter({ hour: 'numeric', minute: '2-digit', hour12: true }, 'en-US').format(date);
  return day + (chinese ? ' ' : ', ') + time;
}

export function formatDueDate(seconds: number, hasTime = false, today = startOfDay()): string {
  const offset = dayDistance(today, seconds), date = asDate(seconds);
  const chinese = uiLocale().startsWith('zh');
  const day = offset === 0 ? (chinese ? '今天' : 'Today')
    : offset === 1 ? (chinese ? '明天' : 'Tomorrow')
    : offset === -1 ? (chinese ? '昨天' : 'Yesterday')
    : dateLabel(date, date.getFullYear() !== asDate(today).getFullYear(), chinese);
  return appendTime(day, date, hasTime, chinese);
}

export function formatCardDate(seconds: number, hasTime = false): string {
  const date = asDate(seconds), chinese = uiLocale().startsWith('zh');
  return appendTime(dateLabel(date, true, chinese), date, hasTime, chinese);
}

export function toDateInput(seconds: number | null | undefined): string {
  if (seconds == null || !Number.isFinite(seconds)) return '';
  const value = asDate(seconds);
  return String(value.getFullYear()).padStart(4, '0') + '-'
    + String(value.getMonth() + 1).padStart(2, '0') + '-' + String(value.getDate()).padStart(2, '0');
}

export function fromDateInput(value: string): number | null {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
  if (!match) return null;
  const year = Number(match[1]), month = Number(match[2]) - 1, day = Number(match[3]);
  const date = new Date(0);
  date.setFullYear(year, month, day);
  date.setHours(0, 0, 0, 0);
  return date.getFullYear() === year && date.getMonth() === month && date.getDate() === day
    ? date.getTime() / 1000 : null;
}

export function useLocalToday(): number {
  const [today, setToday] = useState(() => startOfDay());
  useEffect(() => {
    let timer = 0;
    const refresh = () => {
      window.clearTimeout(timer);
      const now = nowSeconds(), day = startOfDay(now);
      setToday(day);
      timer = window.setTimeout(refresh, Math.max(100, (addDays(day, 1) - now) * 1000 + 50));
    };
    const onVisible = () => { if (document.visibilityState === 'visible') refresh(); };
    refresh();
    window.addEventListener('focus', refresh);
    document.addEventListener('visibilitychange', onVisible);
    return () => {
      window.clearTimeout(timer);
      window.removeEventListener('focus', refresh);
      document.removeEventListener('visibilitychange', onVisible);
    };
  }, []);
  return today;
}
