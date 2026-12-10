import { detectHostPlatform } from '../styles/theme';
import type { HostPlatform } from '../styles/theme';

export type DesktopPlatform = HostPlatform;

export function getPlatform(): DesktopPlatform {
  return detectHostPlatform();
}

export function primaryModifier(event: Pick<KeyboardEvent, 'metaKey' | 'ctrlKey'>): boolean {
  return getPlatform() === 'macos' ? event.metaKey : event.ctrlKey;
}

export function shortcutLabel(key: string, modifiers: { shift?: boolean; alt?: boolean } = {}): string {
  if (getPlatform() === 'macos') {
    return (modifiers.alt ? '⌥' : '') + (modifiers.shift ? '⇧' : '') + '⌘' + key.toUpperCase();
  }
  return 'Ctrl+' + (modifiers.alt ? 'Alt+' : '') + (modifiers.shift ? 'Shift+' : '') + key.toUpperCase();
}

export function getInterfaceLanguage(preference: string = 'system'): 'zh' | 'en' {
  const language = preference === 'system'
    ? (typeof navigator === 'undefined' ? 'zh' : navigator.language)
    : preference;
  return language.toLowerCase().startsWith('en') ? 'en' : 'zh';
}
