export type WorkspaceCommandHandler =
  (payload?: unknown) => boolean | void | Promise<boolean | void>;

export interface WorkspaceCommandOptions {
  /** Higher priority handlers run first; equal priorities prefer the latest owner. */
  priority?: number;
  /** Read current focus/selection here, rather than capturing it at registration. */
  when?: () => boolean;
}

interface CommandRegistration {
  handler: WorkspaceCommandHandler;
  priority: number;
  when?: () => boolean;
  sequence: number;
}

const commands = new Map<string, Set<CommandRegistration>>();
let sequence = 0;

/** Returning false leaves the command for another eligible owner. */
export function registerWorkspaceCommand(
  id: string,
  handler: WorkspaceCommandHandler,
  options: WorkspaceCommandOptions = {},
): () => void {
  const registration: CommandRegistration = {
    handler,
    priority: Number.isFinite(options.priority) ? (options.priority ?? 0) : 0,
    when: options.when,
    sequence: ++sequence,
  };
  const registrations = commands.get(id) ?? new Set<CommandRegistration>();
  registrations.add(registration);
  commands.set(id, registrations);
  return () => {
    registrations.delete(registration);
    if (registrations.size === 0 && commands.get(id) === registrations) commands.delete(id);
  };
}

/**
 * Menu and keyboard callers share the same dispatch path. Exceptions propagate:
 * a failed handler must not fall through into an unrelated fallback action.
 */
export async function dispatchWorkspaceCommand(id: string, payload?: unknown): Promise<boolean> {
  const registrations = commands.get(id);
  if (!registrations) return false;
  const ordered = [...registrations].sort((left, right) =>
    right.priority - left.priority || right.sequence - left.sequence);
  for (const registration of ordered) {
    if (!registrations.has(registration) || registration.when?.() === false) continue;
    if (await registration.handler(payload) !== false) return true;
  }
  return false;
}

/** Shadow DOM aware text-focus check for shortcuts such as entity deletion. */
export function isTextEditingTarget(target: EventTarget | null): boolean {
  if (typeof Element === 'undefined' || !(target instanceof Element)) return false;
  let element: Element | null = target;
  while (element) {
    if (element instanceof HTMLElement && element.isContentEditable) return true;
    if (element.matches('textarea, input, select, [role="textbox"], [role="combobox"]')) return true;
    const root = element.getRootNode();
    element = element.parentElement
      ?? (typeof ShadowRoot !== 'undefined' && root instanceof ShadowRoot ? root.host : null);
  }
  return false;
}
