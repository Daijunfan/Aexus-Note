export class WorkspaceRequestError extends Error {
  readonly operation: string;
  readonly code?: string;
  readonly details?: unknown;

  constructor(operation: string, message: string, code?: string, details?: unknown) {
    super(message);
    this.name = 'WorkspaceRequestError';
    this.operation = operation;
    this.code = code;
    this.details = details;
  }
}

function errorObject(value: unknown): Record<string, unknown> | undefined {
  let decoded = value;
  if (typeof value === 'string' && value.trimStart().startsWith('{')) {
    try { decoded = JSON.parse(value) as unknown; } catch { return undefined; }
  }
  return decoded && typeof decoded === 'object' && !Array.isArray(decoded)
    ? decoded as Record<string, unknown> : undefined;
}

/** Accepts the CLI error envelope and JSON details carried by the frozen native String error. */
export function toWorkspaceRequestError(
  operation: string,
  error: unknown,
  fallbackCode?: string,
): WorkspaceRequestError {
  if (error instanceof WorkspaceRequestError) return error;
  const source = errorObject(error);
  const nested = errorObject(source?.details);
  const code = typeof nested?.code === 'string' ? nested.code
    : typeof source?.code === 'string' ? source.code : fallbackCode;
  const message = typeof source?.message === 'string' ? source.message
    : error instanceof Error ? error.message
      : typeof error === 'string' ? error : 'The workspace operation could not be completed.';
  return new WorkspaceRequestError(operation, message, code, source?.details ?? source);
}
