/// Reads the connector's SQL functions out of the migrations, as last defined,
/// for the guards that need to know what a tool's function says
/// (tool_text_guard.test.ts) or does (tool_hints_guard.test.ts). Only tests
/// import it.

const MIGRATIONS = new URL('../../migrations/', import.meta.url);

export async function readMigrations(): Promise<Array<{ name: string; sql: string }>> {
  const names: string[] = [];
  for await (const entry of Deno.readDir(MIGRATIONS)) if (entry.isFile && entry.name.endsWith('.sql')) names.push(entry.name);
  const files = [];
  for (const name of names.sort()) files.push({ name, sql: await Deno.readTextFile(new URL(name, MIGRATIONS)) });
  return files;
}

const SQL_TOKEN =
  /(?<comment>--[^\n]*|\/\*[\s\S]*?\*\/)|(?<string>'(?:[^']|'')*')|(?<dollar>\$(?<tag>\w*)\$[\s\S]*?\$\k<tag>\$)|"[^"]*"|\w+|\s+|[\s\S]/g;

/// Each `;`-ended statement of a migration without its comments. A function
/// body is one dollar-quoted token, so a `;` inside it ends nothing.
function statements(sql: string): string[] {
  const out: string[] = [];
  let current = '';
  for (const m of sql.matchAll(SQL_TOKEN)) {
    if (m[0] === ';') {
      out.push(current.trim());
      current = '';
    } else current += m.groups!.comment ? ' ' : m[0];
  }
  out.push(current.trim());
  return out;
}

/// The number of arguments in the parenthesised list `text` opens with, which
/// tells overloads apart.
function arity(text: string): number {
  let depth = 0;
  let commas = 0;
  let any = false;
  for (const m of text.matchAll(SQL_TOKEN)) {
    if (m[0] === '(') depth++;
    else if (m[0] === ')') {
      if (--depth === 0) break;
    } else if (m[0] === ',' && depth === 1) commas++;
    else if (depth > 0 && m[0].trim() !== '') any = true;
  }
  return any ? commas + 1 : 0;
}

export type SqlFunction = { file: string; text: string };

/// Every function the migrations leave in the database, by name and then by
/// argument count: a later create replaces an earlier one and a drop removes
/// it, so text a newer migration has replaced is never read.
export function liveFunctions(files: Array<{ name: string; sql: string }>): Map<string, Map<number, SqlFunction>> {
  const live = new Map<string, Map<number, SqlFunction>>();
  const qualified = (name: string) => (name.includes('.') ? name : `public.${name}`).toLowerCase();
  for (const { name: file, sql } of files) {
    for (const text of statements(sql)) {
      const created = text.match(/^create\s+(?:or\s+replace\s+)?function\s+([\w.]+)\s*(?=\()/i);
      if (created) {
        const name = qualified(created[1]);
        if (!live.has(name)) live.set(name, new Map());
        live.get(name)!.set(arity(text.slice(created[0].length)), { file, text });
        continue;
      }
      if (!/^drop\s+function\b/i.test(text)) continue;
      for (const m of text.replace(/^drop\s+function\s+(if\s+exists\s+)?/i, '').matchAll(/([\w.]+)\s*(\([^)]*\))/g)) {
        live.get(qualified(m[1]))?.delete(arity(m[2]));
      }
    }
  }
  return live;
}

/// The connector's functions wherever they are defined: each one the Edge
/// Function calls or that carries the mcp_ prefix, and every function those
/// call in turn, since a helper's refusal reaches the assistant the same way.
/// `prefix: false` keeps to `called` and what those call.
export function connectorFunctions(
  live: Map<string, Map<number, SqlFunction>>,
  called: Iterable<string>,
  { prefix = true } = {},
): Map<string, SqlFunction[]> {
  const reached = new Map<string, SqlFunction[]>();
  const queue = [...called].map((n) => `public.${n}`);
  if (prefix) for (const name of live.keys()) if (/\.mcp_/.test(name)) queue.push(name);
  while (queue.length > 0) {
    const name = queue.pop()!;
    const defs = [...(live.get(name)?.values() ?? [])];
    if (reached.has(name) || defs.length === 0) continue;
    reached.set(name, defs);
    for (const { text } of defs) {
      for (const m of text.matchAll(/\b((?:public|private)\.\w+)\s*\(/gi)) queue.push(m[1].toLowerCase());
    }
  }
  return reached;
}

/// Every string literal in a function, its body's comments left out. A refusal
/// is a literal however it is raised: `raise exception '…'`, `using message =`,
/// or a text column the Edge Function raises itself (mcp_log_manual_run).
export function sqlStrings(text: string): string[] {
  const out: string[] = [];
  for (const m of text.matchAll(SQL_TOKEN)) {
    const { string, dollar, tag } = m.groups!;
    if (string) out.push(string.slice(1, -1).replaceAll("''", "'"));
    else if (dollar) out.push(...sqlStrings(dollar.slice(tag.length + 2, -(tag.length + 2))));
  }
  return out;
}

export type TableWrite = { verb: 'insert' | 'update' | 'delete'; table: string };

/// The tables a function writes in its own body, by statement kind. Comments and
/// string literals are left out, so SQL built as text for `execute` is not seen,
/// and neither is what a trigger does.
export function tableWrites(text: string): TableWrite[] {
  const body = sqlCode(text);
  const out: TableWrite[] = [];
  // `for update`, `do update set` and a trigger's `on update` name no table.
  const re =
    /\b(?:(insert)\s+into\s+([\w.]+)|(delete)\s+from\s+(?:only\s+)?([\w.]+)|(update)\s+(?:only\s+)?([\w.]+)\s+(?:(?:as\s+)?\w+\s+)?set\b)/gi;
  for (const m of body.matchAll(re)) {
    const verb = (m[1] ?? m[3] ?? m[5]).toLowerCase() as TableWrite['verb'];
    const name = (m[2] ?? m[4] ?? m[6]).toLowerCase();
    const table = name.includes('.') ? name : `public.${name}`;
    out.push({ verb, table });
    // An upsert overwrites a row that is already there.
    if (verb === 'insert' && /\bon\s+conflict\b[^;]*\bdo\s+update\b/i.test(body.slice(m.index).split(';')[0])) {
      out.push({ verb: 'update', table });
    }
  }
  return out;
}

function sqlCode(text: string): string {
  let out = '';
  for (const m of text.matchAll(SQL_TOKEN)) {
    const { comment, string, dollar, tag } = m.groups!;
    if (comment || string) out += ' ';
    else if (dollar) out += sqlCode(dollar.slice(tag.length + 2, -(tag.length + 2)));
    else out += m[0];
  }
  return out;
}
