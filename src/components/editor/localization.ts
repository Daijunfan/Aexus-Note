/** UI-only translation for ProseMirror renderers and deferred callbacks outside React. */
export function editorText(chinese: string, english: string): string {
  return typeof document !== "undefined" && document.documentElement.lang.toLowerCase().startsWith("en") ? english : chinese;
}
export function editorLocale(): string {
  return typeof document !== "undefined" && document.documentElement.lang.toLowerCase().startsWith("en") ? "en-US" : "zh-CN";
}
