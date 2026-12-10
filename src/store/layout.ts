export interface WorkspaceLayoutPreferences {
  sidebarVisible: boolean;
  sidebarWidth: number;
  inspectorVisible: boolean;
  inspectorWidth: number;
  focusMode: boolean;
}

export const WORKSPACE_LAYOUT = Object.freeze({
  railWidth: 62,
  sidebarDefault: 286,
  sidebarMinimum: 252,
  sidebarMaximum: 600,
  inspectorDefault: 275,
  inspectorMinimum: 250,
  inspectorMaximum: 320,
  inspectorDrawerMinimum: 265,
  inspectorDrawerMaximum: 295,
});

export const DEFAULT_WORKSPACE_LAYOUT: Readonly<WorkspaceLayoutPreferences> = Object.freeze({
  sidebarVisible: true,
  sidebarWidth: WORKSPACE_LAYOUT.sidebarDefault,
  inspectorVisible: false,
  inspectorWidth: WORKSPACE_LAYOUT.inspectorDefault,
  focusMode: false,
});

function clamp(value: number | undefined, fallback: number, minimum: number, maximum: number): number {
  return value !== undefined && Number.isFinite(value)
    ? Math.min(maximum, Math.max(minimum, value))
    : fallback;
}

/** Accept a persisted settings projection without storing a second copy of domain data. */
export function normalizeLayoutPreferences(
  preferences: Partial<WorkspaceLayoutPreferences>,
  current: WorkspaceLayoutPreferences = DEFAULT_WORKSPACE_LAYOUT,
): WorkspaceLayoutPreferences {
  return {
    sidebarVisible: typeof preferences.sidebarVisible === 'boolean'
      ? preferences.sidebarVisible : current.sidebarVisible,
    sidebarWidth: clamp(preferences.sidebarWidth, current.sidebarWidth,
      WORKSPACE_LAYOUT.sidebarMinimum, WORKSPACE_LAYOUT.sidebarMaximum),
    inspectorVisible: typeof preferences.inspectorVisible === 'boolean'
      ? preferences.inspectorVisible : current.inspectorVisible,
    inspectorWidth: clamp(preferences.inspectorWidth, current.inspectorWidth,
      WORKSPACE_LAYOUT.inspectorMinimum, WORKSPACE_LAYOUT.inspectorMaximum),
    focusMode: typeof preferences.focusMode === 'boolean' ? preferences.focusMode : current.focusMode,
  };
}

/** Mirrors MainWorkspaceView.shouldDockInspectorInline, including its focus-mode exception. */
export function resolveInspectorMode(
  workspaceWidth: number,
  layout: Pick<WorkspaceLayoutPreferences, 'sidebarVisible' | 'sidebarWidth' | 'focusMode'>,
  zoomScale = 1,
): 'inline' | 'drawer' {
  if (!Number.isFinite(workspaceWidth) || workspaceWidth <= 0) return 'drawer';
  if (layout.focusMode) return workspaceWidth >= 820 ? 'inline' : 'drawer';
  const scale = Number.isFinite(zoomScale) ? Math.min(1.5, Math.max(0.8, zoomScale)) : 1;
  const widthFactor = Math.max(0.85, Math.min(1.3, 1 + (scale - 1) * 0.45));
  const sidebar = layout.sidebarVisible
    ? clamp(Math.round(layout.sidebarWidth * widthFactor), WORKSPACE_LAYOUT.sidebarDefault,
      WORKSPACE_LAYOUT.sidebarMinimum, WORKSPACE_LAYOUT.sidebarMaximum)
    : 0;
  const rail = Math.round(WORKSPACE_LAYOUT.railWidth * Math.min(1.18, Math.max(0.88, scale)));
  return workspaceWidth >= 1050 && workspaceWidth - rail - sidebar - 283 >= 540
    ? 'inline' : 'drawer';
}
