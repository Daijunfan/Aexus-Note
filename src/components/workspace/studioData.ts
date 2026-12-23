export function parseCsv(source: string) {
  const input = source.replace(/^\uFEFF/, '').replace(/[\r\n]+$/, '');
  const rows: string[][] = [];
  let row: string[] = [], cell = '', line = 1, start = 1;
  let state: 'start' | 'field' | 'quoted' | 'closed' = 'start';
  const endCell = () => { row.push(cell); cell = ''; };
  const endRow = () => {
    endCell();
    if (rows.length && row.length !== rows[0].length) throw Error(`Line ${start} · expected ${rows[0].length} fields, got ${row.length}`);
    rows.push(row); row = [];
  };
  for (let i = 0; i < input.length; i++) {
    const ch = input[i];
    const newline = ch === '\r' || ch === '\n';
    if (state === 'quoted') {
      if (ch === '"') {
        if (input[i + 1] === '"') { cell += '"'; i++; }
        else state = 'closed';
      } else {
        cell += ch;
        if (ch === '\n' || (ch === '\r' && input[i + 1] !== '\n')) line++;
      }
    } else if (newline) {
      if (ch === '\r' && input[i + 1] === '\n') i++;
      endRow(); start = ++line; state = 'start';
    } else if (ch === ',') { endCell(); state = 'start'; }
    else if (ch === '"' && state === 'start') state = 'quoted';
    else if (state === 'closed' || ch === '"') throw Error(`Line ${line} · unexpected character in CSV field`);
    else { cell += ch; state = 'field'; }
  }
  if (state === 'quoted') throw Error(`Line ${start} · unclosed CSV quote`);
  if (row.length || state !== 'start') endRow();
  return rows;
}

export function formatCsv(rows: string[][]) {
  return rows.map(row => row.map(cell => /[",\r\n]/.test(cell) ? '"' + cell.replaceAll('"', '""') + '"' : cell).join(',')).join('\r\n');
}

export function parseStudioData(source: string) {
  const text = source.replace(/^\uFEFF/, '');
  if (!text.trim()) return { mode: 'empty' as const };
  const json = /^\s*[[{]/.test(text) || /^(?:null|true|false|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?|"(?:[^"\\\r\n]|\\.)*")$/.test(text.trim());
  try {
    if (json) return { mode: 'json' as const, value: JSON.parse(text) as unknown };
    const [headers, ...rows] = parseCsv(text);
    return { mode: 'csv' as const, headers, rows };
  } catch (cause) {
    const message = cause instanceof Error ? cause.message : String(cause);
    const pos = message.match(/position (\d+)/i);
    const line = text.slice(0, pos ? Number(pos[1]) : text.length).split(/\r\n?|\n/).length;
    return { mode: 'error' as const, message: json && !/line \d+/i.test(message) ? `Line ${line} · ${message}` : message };
  }
}

// Retain the ancestors of matching values, including keys with null values.
export function filterJson(value: unknown, term: string): unknown {
  if (!term) return value;
  if (value === null || typeof value !== 'object') return String(value).toLowerCase().includes(term) ? value : undefined;
  const matches = Object.entries(value).map(([key, child]) =>
    [key, key.toLowerCase().includes(term) ? child : filterJson(child, term)] as const).filter(([, child]) => child !== undefined);
  if (!matches.length) return undefined;
  return Array.isArray(value) ? matches.map(([, item]) => item) : Object.fromEntries(matches);
}
