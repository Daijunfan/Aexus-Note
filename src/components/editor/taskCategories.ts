import { Bookmark, createLucideIcon, Flag, FolderCog, Hammer, Inbox, Sparkles, Star } from "lucide-react";
import type { LucideIcon } from "lucide-react";

const ShieldLightning = createLucideIcon("TaskCategoryShieldLightning", [
  ["path", { d: "M12 22s8-4 8-11V5l-8-3-8 3v6c0 7 8 11 8 11Z", key: "shield" }],
  ["path", { d: "m13 7-5 6h4l-1 4 5-6h-4l1-4Z", key: "lightning" }],
]);

/** Persist native SF Symbol identifiers; the platform-neutral renderer only supplies their presentation. */
export const CATEGORY_ICON_OPTIONS: readonly { value: string; chinese: string; english: string; Icon: LucideIcon }[] = [
  { value: "folder.badge.gearshape", chinese: "文件夹", english: "Folder", Icon: FolderCog },
  { value: "sparkles", chinese: "灵感", english: "Sparkles", Icon: Sparkles },
  { value: "hammer.fill", chinese: "工具", english: "Hammer", Icon: Hammer },
  { value: "bolt.shield.fill", chinese: "护盾", english: "Shield", Icon: ShieldLightning },
  { value: "tray.full.fill", chinese: "收件箱", english: "Tray", Icon: Inbox },
  { value: "bookmark.fill", chinese: "书签", english: "Bookmark", Icon: Bookmark },
  { value: "star.fill", chinese: "星标", english: "Star", Icon: Star },
  { value: "flag.fill", chinese: "旗标", english: "Flag", Icon: Flag },
];
export const CATEGORY_COLORS = ["#007AFF", "#5856D6", "#AF52DE", "#FF2D55", "#FF3B30", "#FF9500", "#34C759", "#00C7BE"] as const;
export function categoryIcon(value: string | undefined): LucideIcon { return CATEGORY_ICON_OPTIONS.find(option => option.value === value)?.Icon ?? FolderCog; }
