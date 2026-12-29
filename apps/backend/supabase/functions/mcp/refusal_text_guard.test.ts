/// A refusal a connector SQL function raises on purpose (an MCP* SQLSTATE)
/// reaches the assistant in the function's own words, so nothing a person
/// wrote may be inside one: it would read as the connector speaking (issue
/// #1684 P6.3, decisions § 3561).
///
/// This reads every function the connector reaches, as last defined, and every
/// value a refusal puts into its sentence: the arguments of a `raise` with an
/// MCP* code, a `using message` that is not a literal, and the arguments of
/// `format()` in a helper that returns text. A value passes on its own when it
/// is made only of parameters and variables declared as a number, a date, a
/// uuid or a boolean. Anything else must be listed in WORDS with what it is,
/// and no listed kind is a name, a title or a note.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { REFUSAL_MAX_CHARS } from './failures.ts';
import { FOOD_WRITE_CODES } from './food_writes.ts';
import { GYM_WRITE_CODES } from './gym_tools.ts';
import { PLAN_WRITE_CODES } from './session_writes.ts';
import { connectorFunctions, liveFunctions, readMigrations, type SqlFunction, sqlFormats, sqlRaises, typedNames } from './test_sql.ts';
import { TRAINING_WRITE_CODES } from './training_writes.ts';

const HERE = new URL('./', import.meta.url);

/// What a listed value is. None of them is text a person wrote for people.
const KINDS = {
  path: 'where in the call the problem is: fixed words and positions, built by the SQL',
  field: 'a field or setting name the SQL names itself, or has checked against its own list',
  choice: 'one of a fixed list of words, checked before the refusal or held by a CHECK constraint',
  words: 'fixed words the function writes itself, chosen by a condition',
  number: 'a number, or fixed words around one',
  date: 'a date or a time',
  id: 'an id',
  own: 'a key, id or date the call itself sent, quoted back; never read from a table, and never a name, a title or a note',
  relay: 'a sentence another function wrote, read by this guard where it is written',
} as const;
type Kind = keyof typeof KINDS;

/// function → expression as written → kind. An entry no refusal uses fails the
/// suite, so the list cannot outlive what it excuses.
const WORDS: Record<string, Record<string, Kind>> = {
  'private.build_plan_change': {
    'v_id': 'own',
    'v_w ->> \'scheduled_date\'': 'date',
  },
  'private.build_race_change': {
    'p_change ->> \'workout_id\'': 'own',
    'round(v_plan.goal_distance_m / 1000, 1)': 'number',
    'v_plan.end_date': 'date',
    'v_plan.start_date': 'date',
    'v_w ->> \'scheduled_date\'': 'date',
  },
  'private.check_connector_plan': {
    'v_key': 'own',
  },
  'private.check_plan_change_operations': {
    'v_op ->> \'date\'': 'own',
    'v_op ->> \'op\'': 'choice',
    'v_unknown': 'own',
  },
  'private.check_race_change': {
    'p_change ->> \'date\'': 'own',
    'v_op': 'choice',
    'v_unknown': 'own',
  },
  'private.evaluate_plan_change': {
    'case when v_message like \'plan_workouts: %\' then substr(v_message, 16) else \'two workouts on one day, or a value it cannot hold\' end': 'words',
  },
  'private.mcp_food_amount': {
    'p_field': 'field',
    'p_where': 'path',
  },
  'private.mcp_food_energy_check': {
    'p_where': 'path',
  },
  'private.mcp_food_entry': {
    'p_where': 'path',
  },
  'private.mcp_food_slot': {
    'p_where': 'path',
  },
  'private.mcp_gear_check_payload': {
    'left(v_key, 80)': 'own',
  },
  'private.mcp_gear_uuid': {
    'p_field': 'field',
  },
  'private.mcp_gym_known_fields': {
    'array_to_string(p_allowed, \', \')': 'choice',
    'array_to_string(v_unknown, \'", "\')': 'own',
    'p_where': 'path',
  },
  'private.mcp_gym_number': {
    'p_field': 'field',
    'p_where': 'path',
  },
  'private.mcp_gym_payload_sets': {
    'v_set_where': 'path',
    'v_where': 'path',
  },
  'private.mcp_gym_routine_payload_exercises': {
    'case p_where when \'routine\' then \'it\' else \'exercises\' end': 'words',
    'p_where': 'path',
    'v_modality': 'choice',
    'v_set_where': 'path',
    'v_where': 'path',
  },
  'private.mcp_nutrition_plan_number': {
    'p_key': 'field',
  },
  'private.mcp_plan_id': {
    'p_field': 'field',
    'p_where': 'path',
  },
  'private.mcp_plan_int': {
    'p_field': 'field',
    'p_where': 'path',
  },
  'private.mcp_plan_known_fields': {
    'array_to_string(v_unknown, \'", "\')': 'own',
    'case when array_to_string(v_unknown, \' \') ~* \'(weight|load|kg|lbs?|rpe|1rm)\' then \'; a follow-along plan has no weights: save a lifting session with loads with create_gym_routine\' else \'\' end': 'words',
    'p_where': 'path',
  },
  'private.mcp_plan_text': {
    'p_field': 'field',
    'p_where': 'path',
  },
  'private.mcp_refuse_ended_plan': {
    'p_plan.status': 'choice',
  },
  'private.mcp_run_goal_problem': {
    'left(p_id, 80)': 'own',
    'p_id': 'own',
    'v_key': 'own',
  },
  'private.mcp_saved_meal_foods': {
    'v_where': 'path',
  },
  'private.mcp_saved_routes_check_change': {
    'array_to_string(p_fields || \'runner_agreed\'::text, \', \')': 'choice',
  },
  'private.mcp_saved_routes_id': {
    'p_field': 'field',
  },
  'private.mcp_write_session_plan': {
    'v_block_where': 'path',
    'v_kind': 'choice',
    'v_where': 'path',
  },
  'private.plan_change_fields': {
    'p_image ->> \'scheduled_date\'': 'date',
    'v_field.name': 'field',
  },
  'private.store_change_request': {
    'case when p_request.action = \'edit\' then \'edits\' when p_request.action = \'end\' then \'ended plans\' when v_run_delete then \'deleted runs\' else \'deletes\' end': 'words',
  },
  'private.undo_plan_change': {
    'v_row.scheduled_date': 'date',
  },
  'private.workout_structure_error': {
    'v_extra': 'own',
    'v_part': 'path',
  },
  'private.workout_structure_number_error': {
    'p_key': 'field',
    'p_part': 'path',
  },
  'public.mcp_add_gear': {
    'v_key': 'field',
    'v_request': 'own',
  },
  'public.mcp_draft_plan_change': {
    'p_operations -> 0 ->> \'date\'': 'own',
  },
  'public.mcp_draft_race_change': {
    'coalesce((p_change ->> \'date\')::date, v_today)': 'date',
  },
  'public.mcp_draft_training_plan': {
    'regexp_replace(v_message, \'^create_training_plan: \', \'\')': 'relay',
  },
  'public.mcp_log_gym_workout': {
    'v_clash.id': 'id',
  },
  'public.mcp_log_manual_run': {
    'v_activity': 'choice',
    'v_clash.id': 'id',
    'v_key': 'own',
  },
  'public.mcp_log_session': {
    'v_clash.id': 'id',
    'v_item.steps': 'number',
  },
  'public.mcp_mark_planned_workout': {
    'v_wo.scheduled_date': 'date',
  },
  'public.mcp_request_gym_routine_edit': {
    'v_field': 'field',
  },
  'public.mcp_request_gym_workout_edit': {
    'v_clash.id': 'id',
    'v_field': 'field',
  },
  'public.mcp_request_plan_end': {
    'v_plan.end_date': 'date',
  },
  'public.mcp_request_run_edit': {
    'array_to_string(c_activity_types, \', \')': 'choice',
    'private.fastest_plausible_s_per_km(v_activity, v_distance)': 'number',
    'v_activity': 'choice',
    'v_field': 'field',
  },
  'public.mcp_request_setting_change': {
    '( select string_agg(c.setting, \', \' order by c.setting) from private.mcp_setting_choices() c)': 'choice',
    '(select string_agg(c.setting, \', \' order by c.setting) from private.mcp_setting_choices() c)': 'choice',
    'array_to_string(v_choices, \', \')': 'choice',
    'case when v_setting ~ \'^[a-z][a-z0-9_]{0,63}$\' then \'the setting "\' || v_setting || \'"\' else \'that setting\' end': 'own',
    'v_setting': 'field',
  },
  'public.mcp_resume_training_plan': {
    'v_plan.end_date': 'date',
  },
  'public.mcp_set_goals': {
    'v_key': 'own',
    'v_problem': 'relay',
    'v_request': 'own',
  },
  'public.mcp_undo_gym_workout': {
    'v_refusal': 'relay',
  },
  'public.mcp_undo_manual_run': {
    'c_ask': 'words',
    'v_refusal || c_ask': 'relay',
  },
};

const LITERAL = /^'(?:[^']|'')*'$/;
const SQL_WORDS = new Set([
  'case', 'when', 'then', 'else', 'end', 'and', 'or', 'not', 'is', 'null', 'true', 'false',
  'ceil', 'round', 'trunc', 'greatest', 'least', 'coalesce', 'abs',
  'integer', 'int', 'bigint', 'numeric', 'float8', 'text', 'date',
]);
const CAST = /^(?:\([^()]*\)|[\w.]+)::(?:date|integer|int|bigint|numeric|float8|uuid)$/;

/// True when a value cannot hold free text: a literal, a cast to a number, a
/// date or a uuid, or arithmetic over typed names.
export function cannotHoldText(expression: string, typed: Set<string>): boolean {
  const bare = expression.replace(/'(?:[^']|'')*'/g, "''").trim();
  if (CAST.test(bare)) return true;
  const names = bare.match(/[A-Za-z_][\w.]*/g) ?? [];
  return names.every((n) => typed.has(n.toLowerCase()) || SQL_WORDS.has(n.toLowerCase()));
}

type Shown = { fn: string; file: string; expression: string; how: 'raise' | 'format' };

const PASSED_ON = /^'MCP[0-9A-Z]{2}'$/;

/// Every value the function can put into a sentence the assistant reads.
function shownValues(fn: string, { file, text }: SqlFunction): Shown[] {
  const out: Shown[] = [];
  for (const raised of sqlRaises(text)) {
    if (!PASSED_ON.test(raised.using.errcode ?? '')) continue;
    for (const expression of raised.args) out.push({ fn, file, expression, how: 'raise' });
    for (const key of ['message', 'detail', 'hint']) {
      const value = raised.using[key];
      if (value !== undefined && !LITERAL.test(value)) out.push({ fn, file, expression: value, how: 'raise' });
    }
  }
  const head = text.slice(0, text.search(/\$\w*\$/));
  if (/\breturns\b[\s\S]*\btext\b/i.test(head)) {
    for (const args of sqlFormats(text)) for (const expression of args) out.push({ fn, file, expression, how: 'format' });
  }
  return out;
}

function problems(functions: Map<string, SqlFunction[]>, words: Record<string, Record<string, Kind>>): string[] {
  const found: string[] = [];
  const used = new Set<string>();
  for (const [fn, defs] of functions) {
    for (const def of defs) {
      const typed = typedNames(def.text);
      for (const { expression, file, how } of shownValues(fn, def)) {
        if (cannotHoldText(expression, typed)) continue;
        const kind = words[fn]?.[expression];
        if (kind === undefined) found.push(`${fn} (${file}) puts ${expression} into a ${how === 'raise' ? 'refusal' : 'sentence it returns'}: say what it is in WORDS, or leave it out of the sentence`);
        else used.add(`${fn} | ${expression}`);
      }
    }
  }
  for (const [fn, entries] of Object.entries(words)) {
    for (const expression of Object.keys(entries)) {
      if (!used.has(`${fn} | ${expression}`)) found.push(`WORDS lists ${expression} for ${fn}, which no refusal of it uses any more`);
    }
  }
  return found;
}

async function connector(): Promise<Map<string, SqlFunction[]>> {
  const live = liveFunctions(await readMigrations());
  const index = await Deno.readTextFile(new URL('index.ts', HERE));
  const called = new Set([...index.matchAll(/\.rpc\(\s*'(\w+)'/g)].map((m) => m[1]));
  assert(called.size > 30, `found only ${called.size} functions the connector calls`);
  return connectorFunctions(live, called);
}

Deno.test('every value a connector refusal puts into its sentence is typed, or listed with what it is', async () => {
  const functions = await connector();
  const found = problems(functions, WORDS);
  assertEquals(found, []);
});

/// A column or variable that holds what a person wrote for people to read.
const PERSON_TEXT = /(?<![.\w])v_name\b|_name\b|\btitle\b|\bnotes?\b|\bcue\b|\bdescription\b|\bbio\b|\bcomment\b/i;

Deno.test('no listed value is a name, a title or a note, and every kind is used', () => {
  const kinds = new Set<string>();
  for (const [fn, entries] of Object.entries(WORDS)) {
    for (const [expression, kind] of Object.entries(entries)) {
      assert(kind in KINDS, `${fn}: ${expression} has no kind`);
      kinds.add(kind);
      const bare = expression.replace(/'(?:[^']|'')*'/g, "''");
      assert(!PERSON_TEXT.test(bare) || bare === 'v_field.name', `${fn}: ${expression} reads as a person's text`);
    }
  }
  assertEquals([...kinds].sort(), Object.keys(KINDS).sort());
});

Deno.test('the fixed words of every connector refusal fit under the cap the Edge Function cuts at', async () => {
  let read = 0;
  for (const [fn, defs] of await connector()) {
    for (const { text } of defs) {
      for (const raised of sqlRaises(text)) {
        if (!PASSED_ON.test(raised.using.errcode ?? '')) continue;
        read++;
        const words = raised.format ?? raised.using.message ?? '';
        assert(words.length <= REFUSAL_MAX_CHARS - 200, `${fn}: a refusal of ${words.length} characters: ${words.slice(0, 60)}`);
      }
    }
  }
  assert(read > 400, `read only ${read} refusals`);
});

Deno.test('only an MCP* refusal is passed on, and each through refusalWords', async () => {
  for (const codes of [FOOD_WRITE_CODES, GYM_WRITE_CODES, PLAN_WRITE_CODES, TRAINING_WRITE_CODES]) {
    for (const code of codes) assert(PASSED_ON.test(`'${code}'`), `${code} is passed on but this guard does not read its refusals`);
  }
  const loose: string[] = [];
  let passed = 0;
  for await (const entry of Deno.readDir(HERE)) {
    if (!entry.isFile || !entry.name.endsWith('.ts') || entry.name.endsWith('.test.ts')) continue;
    const lines = (await Deno.readTextFile(new URL(entry.name, HERE))).split('\n');
    lines.forEach((line, i) => {
      if (line.trim().startsWith('//')) return;
      for (const m of line.matchAll(/\b(?:error\.message|row\.refusal)\b(?!\s*[;:)]\s*$)/g)) {
        const before = line.slice(0, m.index);
        if (/\bif \($/.test(before) || /message: string/.test(line)) continue;
        if (before.endsWith('refusalWords(')) passed++;
        else loose.push(`${entry.name}:${i + 1} hands a database message on without refusalWords`);
      }
    });
  }
  assertEquals(loose, []);
  assertEquals(passed, 5, 'the four write failures and the manual run refusal');
});

Deno.test('the guard catches what it is for', () => {
  const fn = (name: string, declare: string, body: string, returns = 'void') =>
    `create or replace function ${name}(p_n integer, p_text text) returns ${returns} language plpgsql as $$ declare ${declare} begin ${body} end; $$;`;
  const found = (words: Record<string, Record<string, Kind>>, ...sqls: string[]) =>
    problems(connectorFunctions(liveFunctions(sqls.map((sql, i) => ({ name: `${i}.sql`, sql }))), ['mcp_a'], { prefix: false }), words);
  const echo = fn('public.mcp_a', 'v_row record;', `raise exception 'No "%" here', v_row.title using errcode = 'MCPV1';`);

  assertEquals(found({}, echo).length, 1, 'a stored title in a refusal');
  assertEquals(found({}, fn('public.mcp_a', '', `raise exception 'No "%" here', p_text using errcode = 'MCPN1';`)).length, 1, 'a text argument');
  assertEquals(found({}, fn('public.mcp_a', '', `raise exception using errcode = 'MCPV1', message = 'No ' || p_text;`)).length, 1, 'a built message');
  assertEquals(found({}, fn('public.mcp_a', '', `raise exception 'x' using errcode = 'MCPV1', hint = p_text;`)).length, 1, 'a hint');
  assertEquals(found({}, fn('public.mcp_a', '', `return format('Goal "%s"', p_text);`, 'text')).length, 1, 'a sentence a helper returns');
  assertEquals(
    found({}, fn('private.helper', '', `raise exception '%', p_text using errcode = 'MCPV1';`), fn('public.mcp_a', '', 'perform private.helper(1, p_text);')).length,
    1,
    'a helper the connector function calls',
  );

  const typed = `raise exception 'At most % a day, % left, on %', c_max, p_n + 1, v_day using errcode = 'MCPL1';`;
  assertEquals(found({}, fn('public.mcp_a', 'c_max constant integer := 5; v_day date;', typed)), [], 'numbers and dates need no entry');
  assertEquals(found({}, fn('public.mcp_a', '', `raise exception '%', (p_text)::date using errcode = 'MCPV1';`)), [], 'nor a cast to a date');
  assertEquals(found({}, fn('public.mcp_a', '', `raise exception 'Not found: %', p_text using errcode = 'P0002';`)), [], 'a code the Edge Function names only by its code');
  assertEquals(found({}, fn('public.mcp_a', '', `raise exception 'Fixed words.' using errcode = 'MCPV1';`)), []);
  assertEquals(found({}, fn('public.mcp_a', '', `-- raise exception '%', p_text using errcode = 'MCPV1';\n null;`)), [], 'a comment raises nothing');
  assertEquals(found({}, echo, fn('public.mcp_a', '', `raise exception 'Fixed.' using errcode = 'MCPV1';`)), [], 'a replaced definition is not read');

  assertEquals(found({ 'public.mcp_a': { 'v_row.title': 'own' } }, echo), [], 'a listed value passes this test, and fails the kind test');
  assert(PERSON_TEXT.test('v_row.title') && PERSON_TEXT.test('v_item.movement_name') && PERSON_TEXT.test('left(v_name, 60)'));
  assertEquals(found({ 'public.mcp_a': { p_text: 'own', gone: 'path' } }, fn('public.mcp_a', '', `raise exception '%', p_text using errcode = 'MCPV1';`)).length, 1, 'a stale entry');

  assert(cannotHoldText(`case when v_retry >= 3600 then ceil(v_retry / 3600.0)::integer || ' hour(s)' else 'soon' end`, new Set(['v_retry'])));
  assert(!cannotHoldText(`coalesce(v_label, 'none')`, new Set(['v_retry'])));
  assert(!cannotHoldText(`'a' || v_text`, new Set()));
});
