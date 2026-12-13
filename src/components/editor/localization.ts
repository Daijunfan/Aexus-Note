import { isEnglishDocument } from "../common/useLanguage";

/** UI-only translation for ProseMirror renderers and deferred callbacks outside React. */
export function editorText(chinese: string, english: string): string {
  return isEnglishDocument() ? english : chinese;
}
export function editorLocale(): string {
  return isEnglishDocument() ? "en-US" : "zh-CN";
}
