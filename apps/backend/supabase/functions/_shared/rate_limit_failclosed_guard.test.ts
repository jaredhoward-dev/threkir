/// Every rate-limit call site in the tree must be fail-closed.
///
/// `checkRateLimit` / `checkRateLimitTiered` / `spendRateLimitSlot` default to fail-OPEN on an RPC
/// error, so the posture of a call site is decided by whether the author
/// remembered the fifth-or-sixth argument. Four sites had not — and they were
/// exactly the four whose work is an outbound call spending a resource that is
/// not ours (Strava's per-application budget, parkrun.org.uk's tolerance of our
/// egress IP, our RunSignUp / ChronoTrack / UltraSignup credentials), while the
/// nine cheap single-write sites were all guarded. Closed in decisions § 974;
/// this is what stops the shape coming back, on those four or on a tenth.
///
/// The rule is absolute rather than allowlisted on purpose: the RPC that fails
/// is `check_rate_limit` against the same database every one of these functions
/// must then write to, so letting the request through does not rescue it — it
/// only spends whatever the function spends before reaching its own failing
/// write. A caller that genuinely wants fail-open has to come here and say so.
///
/// Run with `cd apps/backend && deno test --no-check --allow-read --allow-env
/// supabase/functions/_shared/rate_limit_failclosed_guard.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';

const FUNCTIONS_DIR = new URL('../', import.meta.url).pathname;

/// The helper's own module declares the parameter and its default; reading it
/// as a call site would assert against the declaration rather than a caller.
const NOT_A_CALL_SITE = '_shared/rate_limit.ts';

function sourceFiles(): string[] {
  const out: string[] = [];
  const walk = (dir: string, prefix: string) => {
    for (const entry of Deno.readDirSync(dir)) {
      const rel = prefix ? `${prefix}/${entry.name}` : entry.name;
      if (entry.isDirectory) {
        walk(`${dir}${entry.name}/`, rel);
      } else if (entry.name.endsWith('.ts') && !entry.name.endsWith('.test.ts')) {
        out.push(rel);
      }
    }
  };
  walk(FUNCTIONS_DIR, '');
  return out.sort();
}

/// The argument text of the call starting at `open` (the index of its `(`).
/// Paren-counting rather than a regex: the argument list carries nested calls
/// (`await ipBucketKey(req)`) and an options object, and a non-greedy `\)` stops
/// at the first of them — which is how a guard reads `{ failClosed: true }` as
/// absent on a call that has it, or present on the call after it.
function callArgs(src: string, open: number): string | null {
  let depth = 0;
  let quote: string | null = null;
  for (let i = open; i < src.length; i++) {
    const c = src[i];
    if (quote) {
      if (c === '\\') i++;
      else if (c === quote) quote = null;
      continue;
    }
    if (c === '"' || c === "'" || c === '`') {
      quote = c;
      continue;
    }
    if (c === '(') depth++;
    else if (c === ')') {
      depth--;
      if (depth === 0) return src.slice(open + 1, i);
    }
  }
  return null;
}

interface Site {
  file: string;
  args: string;
  /// Index of the call's name in the source, and of its closing `)`.
  start: number;
  close: number;
  src: string;
}

function callSites(): Site[] {
  const sites: Site[] = [];
  for (const file of sourceFiles()) {
    if (file === NOT_A_CALL_SITE) continue;
    const src = Deno.readTextFileSync(`${FUNCTIONS_DIR}${file}`);
    const re = /\b(?:checkRateLimit(?:Tiered)?|spendRateLimitSlot)\s*\(/g;
    for (const m of src.matchAll(re)) {
      const open = m.index! + m[0].length - 1;
      const args = callArgs(src, open);
      assert(args !== null, `${file}: unbalanced parentheses at a rate-limit call`);
      sites.push({ file, args: args!, start: m.index!, close: open + args!.length + 1, src });
    }
  }
  return sites;
}

Deno.test('the guard reads real call sites, in more than one function', () => {
  const sites = callSites();
  // A vacuity floor. An empty walk, a broken path or a regex that stopped
  // matching all read as "every call site is fail-closed"; the count only ever
  // grows, so a floor below today's is a floor a refactor can still clear.
  assert(sites.length >= 12, `only ${sites.length} rate-limit call sites found`);
  const files = new Set(sites.map((s) => s.file));
  assert(files.size >= 8, `call sites found in only ${files.size} files`);
  // The names must be reachable: a site whose args are empty would satisfy the
  // absence test below without carrying an argument at all.
  for (const s of sites) {
    assert(s.args.trim().length > 0, `${s.file}: a rate-limit call with no arguments`);
  }
});

Deno.test('every rate-limit call site is fail-closed', () => {
  const sites = callSites();
  // The floor is restated here rather than left to the test above: "no site
  // falls open" is satisfied by finding no sites at all, and a neutered or
  // relocated tree does exactly that. The vacuity operator scored this case as
  // surviving until the floor moved into it.
  assert(sites.length >= 12, `only ${sites.length} rate-limit call sites found`);
  const open = sites.filter((s) => !/failClosed:\s*true/.test(s.args));
  assertEquals(
    open.map((s) => s.file),
    [],
    'these rate-limit call sites fall open on an RPC error; pass { failClosed: true }',
  );
});

Deno.test('the three importers that spend a third-party resource are among them', () => {
  // Named explicitly, because the rule above is satisfied by a tree that has
  // lost these three functions entirely — and they are the reason it exists.
  const byFile = new Map<string, Site[]>();
  for (const s of callSites()) {
    byFile.set(s.file, [...(byFile.get(s.file) ?? []), s]);
  }
  for (
    const file of [
      'strava-import/index.ts',
      'race-results-import/handler.ts',
      'race-listings-sync/index.ts',
    ]
  ) {
    const sites = byFile.get(file);
    assert(sites && sites.length > 0, `${file} has no rate-limit call site`);
    for (const s of sites!) {
      assert(/failClosed:\s*true/.test(s.args), `${file}: a rate-limit call falls open`);
    }
  }
});

/// The index just past the `;` that ends the statement holding the call whose
/// closing `)` is at `close`. Depth-counted for the same reason as `callArgs`:
/// a ternary chain of rate-limit calls (`strava-import`, `race-listings-sync`)
/// carries option objects and nested calls between this call and the `;`.
function statementEnd(src: string, close: number): number | null {
  let depth = 0;
  let quote: string | null = null;
  for (let i = close + 1; i < src.length; i++) {
    const c = src[i];
    if (quote) {
      if (c === '\\') i++;
      else if (c === quote) quote = null;
      continue;
    }
    if (c === '"' || c === "'" || c === '`') {
      quote = c;
      continue;
    }
    if (c === '(' || c === '[' || c === '{') depth++;
    else if (c === ')' || c === ']' || c === '}') {
      // Closing the enclosing block before any `;` means the call was not a
      // statement of its own (an arrow body, an argument): no binding to check.
      if (depth === 0) return null;
      depth--;
    } else if (c === ';' && depth === 0) return i + 1;
  }
  return null;
}

/// Leading whitespace and line comments, which may sit between the spend and
/// its check without changing what runs.
function skipTrivia(text: string): string {
  return text.replace(/^(?:\s+|\/\/[^\n]*)*/, '');
}

type Shape =
  | { kind: 'bound'; name: string; next: string }
  | { kind: 'delegated' }
  | { kind: 'unrecognised'; context: string };

/// How a call site hands its deny result on.
///
/// - `bound`: the result (or its `denied` field) is assigned to a `const`,
///   possibly as one arm of a ternary chain; `next` is the statement that
///   follows the assignment.
/// - `delegated`: the call is the expression body of an arrow, so the arrow
///   returns the result to whoever injected it (`makeXHandler({ rateLimit:
///   (id) => checkRateLimit(...) })`). The handler that awaits the dependency
///   owns the check, and its own unit tests drive a non-null deny through it.
/// - `unrecognised`: anything else (a bare `await checkRateLimit(...);`, a
///   result passed straight into another call) — the guard refuses it rather
///   than guess.
function shapeOf(site: Site): Shape {
  const before = site.src.slice(0, site.start);
  if (/=>\s*(?:await\s+)?$/.test(before)) return { kind: 'delegated' };

  // The nearest `const <binding> =` before the call, with nothing between that
  // ends a statement: the call is (an arm of) its initialiser.
  const decl = [...before.matchAll(/\bconst\s+(\{[^}]*\}|[A-Za-z_$][\w$]*)\s*=/g)].pop();
  const context = site.src.slice(Math.max(0, site.start - 80), site.close + 1);
  if (!decl) return { kind: 'unrecognised', context };
  const between = before.slice(decl.index! + decl[0].length);
  if (/[;{}]/.test(between.replace(/\{[^{}]*\}/g, ''))) return { kind: 'unrecognised', context };

  const binding = decl[1];
  let name: string;
  if (binding.startsWith('{')) {
    // `const { denied, spendId } = await spendRateLimitSlot(...)`: the deny
    // result is the `denied` field, possibly renamed (`denied: refused`).
    const field = binding.match(/\bdenied\b(?:\s*:\s*([A-Za-z_$][\w$]*))?/);
    if (!field) return { kind: 'unrecognised', context };
    name = field[1] ?? 'denied';
  } else {
    name = binding;
  }
  const end = statementEnd(site.src, site.close);
  if (end === null) return { kind: 'unrecognised', context };
  return { kind: 'bound', name, next: skipTrivia(site.src.slice(end)) };
}

/// True when `next` is `if (<name>) return <...name...>;` — the deny result is
/// returned (as-is, or wrapped, as `strava-webhook` does with `refuseUnread`)
/// before any other statement runs.
function returnsDenyFirst(name: string, next: string): boolean {
  const n = name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const re = new RegExp(`^if\\s*\\(\\s*${n}\\s*\\)\\s*(?:\\{\\s*)?return\\b[^;]*\\b${n}\\b[^;]*;`);
  return re.test(next);
}

Deno.test('every rate-limit call site returns its deny result before doing any work', () => {
  // `failClosed` decides what the helper returns on an RPC error; it is worth
  // nothing if the caller then ignores the non-null Response and carries on.
  // Each site must either return the result straight to an injecting handler
  // or test it in the very next statement and return it.
  const sites = callSites();
  assert(sites.length >= 12, `only ${sites.length} rate-limit call sites found`);
  const bad: string[] = [];
  let bound = 0;
  for (const s of sites) {
    const shape = shapeOf(s);
    if (shape.kind === 'delegated') continue;
    if (shape.kind === 'unrecognised') {
      bad.push(`${s.file}: unrecognised call shape near: ${shape.context.replace(/\s+/g, ' ')}`);
      continue;
    }
    bound++;
    if (!returnsDenyFirst(shape.name, shape.next)) {
      bad.push(
        `${s.file}: the statement after the rate-limit call is not \`if (${shape.name}) return ${shape.name};\` ` +
          `(found: ${shape.next.slice(0, 60).replace(/\s+/g, ' ')})`,
      );
    }
  }
  // Floor on the sites this case actually checks: a parser that classified
  // everything as delegated would pass with nothing read.
  assert(bound >= 20, `only ${bound} call sites bind their deny result`);
  assertEquals(bad, [], 'these rate-limit call sites do not return their deny result first');
});

Deno.test('the deny-first reader rejects the shapes it exists to catch', () => {
  // Pins the reader itself, so a loosened regex cannot turn the case above
  // into one that passes every tree. The shapes are cut from the real
  // delete-account spend rather than written out here: a literal-only pin
  // reads no module, so it passes with the whole tree neutered.
  const site = callSites().find((s) => s.file === 'delete-account/index.ts');
  assert(site, 'delete-account must have a rate-limit call site to read');
  const shape = shapeOf(site!);
  assert(shape.kind === 'bound', 'delete-account must bind the spend result');
  const next = shape.next;
  const check = 'if (denied) return denied;';
  assert(next.startsWith(check), `delete-account's spend must be followed by \`${check}\``);
  const rest = next.slice(check.length);
  assert(/\S/.test(rest), 'delete-account must do work after the check');

  // The real tree is accepted.
  assert(returnsDenyFirst('denied', next), 'the real delete-account check must be accepted');
  // The same tree with the check removed: the next statement is the work.
  assert(!returnsDenyFirst('denied', skipTrivia(rest)), 'the tree without its check must be rejected');
  // Work moved ahead of the check.
  assert(!returnsDenyFirst('denied', `let res: Response;\n${next}`), 'work before the check must be rejected');
  // The deny result tested but not returned.
  assert(
    !returnsDenyFirst('denied', next.replace(check, 'if (denied) console.warn(denied);')),
    'a check that does not return must be rejected',
  );
  assert(
    !returnsDenyFirst('denied', next.replace(check, 'if (denied) return null;')),
    'a check that returns something else must be rejected',
  );
  assert(
    !returnsDenyFirst('denied', next.replace(check, 'if (!denied) return denied;')),
    'an inverted check must be rejected',
  );
  assert(
    !returnsDenyFirst('denied', next.replace(check, 'if (spendId) return denied;')),
    'a check on the wrong binding must be rejected',
  );
  // A wrapped return, as strava-webhook writes it, is still a return.
  assert(
    returnsDenyFirst('denied', next.replace(check, 'if (denied) return refuseUnread(denied);')),
    'a wrapped deny return must be accepted',
  );

  assert(returnsDenyFirst('denied', 'if (denied) return denied;\n'));
  assert(returnsDenyFirst('denied', 'if (denied) return refuseUnread(denied);'));
  assert(!returnsDenyFirst('denied', 'let res: Response;\nif (denied) return denied;'));
  assert(!returnsDenyFirst('denied', 'if (denied) console.warn(denied);'));
  assert(!returnsDenyFirst('denied', 'if (denied) return null;'));
  assert(!returnsDenyFirst('denied', 'if (!denied) return denied;'));
  assert(!returnsDenyFirst('denied', 'if (spendId) return denied;'));
});

Deno.test('delete-account returns the spend\'s deny result before erasing', () => {
  // Named, as the three importers are above: the erasure is irreversible, and
  // a tree that lost the spend entirely would satisfy the general rule.
  const sites = callSites().filter((s) => s.file === 'delete-account/index.ts');
  assertEquals(sites.length, 1, 'delete-account must have exactly one rate-limit call site');
  const shape = shapeOf(sites[0]);
  assert(shape.kind === 'bound', 'delete-account must bind the spend result');
  assertEquals(shape.name, 'denied');
  assert(returnsDenyFirst(shape.name, shape.next), 'delete-account must return `denied` right after the spend');
});
