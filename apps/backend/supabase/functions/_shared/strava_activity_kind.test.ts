/// The Edge Functions' copy of the shared Strava sport classifier. The deploy
/// bundler sees only apps/backend, so the module is copied rather than
/// imported; it has no imports of its own, so the copy is the file.
///
/// Run with `cd apps/backend && deno test --no-check --allow-read
/// supabase/functions/_shared/strava_activity_kind.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { classifyStravaActivity, stravaActivityIndoor } from './strava_activity_kind.ts';

const read = (path: string) => Deno.readTextFile(new URL(`../../../../../${path}`, import.meta.url));

Deno.test('the copy is the web module, byte for byte', async () => {
  assertEquals(
    await Deno.readTextFile(new URL('./strava_activity_kind.ts', import.meta.url)),
    await read('apps/web/src/lib/integrations/strava_activity_kind.ts'),
    'copy apps/web/src/lib/integrations/strava_activity_kind.ts over it',
  );
});

Deno.test('every name in the shared fixture reads as it does everywhere else', async () => {
  const cases = JSON.parse(await read('fixtures/strava_export_cases.json')).sports;
  for (const c of cases) {
    const got = classifyStravaActivity(c.raw);
    assertEquals([got.activityType, got.leftOut], [c.activity_type, c.left_out], c.raw);
  }
});

Deno.test('an activity is indoor by the shared rule, as on web and the phone', async () => {
  const cases = JSON.parse(await read('fixtures/strava_export_cases.json')).indoor;
  assert(cases.length > 20);
  for (const c of cases) {
    assertEquals(
      stravaActivityIndoor({ sport: c.sport, fileIndoor: c.file_indoor, trainer: c.trainer }),
      c.indoor,
      JSON.stringify(c),
    );
  }
});

/// The database's copy, private.strava_sport_kind (migration 20280217150000),
/// read out of the newest migration that defines it. It may know fewer names,
/// because a shipped migration can't be edited, and answers null for those; it
/// may never contradict the others. Where the importers say "other" for a name
/// nobody knows, it says null: a repair must not act on one.
Deno.test('the database classifier never contradicts the shared one', async () => {
  const dir = new URL('../../migrations/', import.meta.url);
  const files = [...Deno.readDirSync(dir)].map((f) => f.name).sort();
  let source = '';
  for (const name of files) {
    const sql = await Deno.readTextFile(new URL(name, dir));
    if (sql.includes('create or replace function private.strava_sport_kind(')) source = sql;
  }
  const body = source.slice(source.indexOf('return case'), source.indexOf('  end;\nend;'));
  const names = new Map<string, string>();
  for (const m of body.matchAll(/when v_name in \(([\s\S]*?)\n    \) then '(\w+)'/g)) {
    for (const n of m[1].matchAll(/'((?:[^']|'')+)'/g)) names.set(n[1].replaceAll("''", "'"), m[2]);
  }
  const endings = [...body.matchAll(/when v_name ~ '(\w+)\$' then '(\w+)'/g)];
  assert(names.size > 500 && endings.length === 4, 'the function was not parsed');
  const cases = JSON.parse(await read('fixtures/strava_export_cases.json')).sports;
  let known = 0;
  for (const c of cases) {
    const name = c.raw.toLowerCase().replace(/[\s\-_./()'’・\u200b]/g, '');
    const got = names.get(name) ?? endings.find((m) => name.endsWith(m[1]))?.[2] ?? null;
    const want = c.activity_type ?? c.left_out;
    if (got !== null) known++;
    assertEquals(got ?? 'other', want, c.raw);
  }
  assert(known > 600, `only ${known} names are known`);
});

/// The database's copy of the virtual-run names, private.strava_virtual_run
/// (migration 20280421100000), which the stored-run repair reads. The trainer
/// and file signals are not names, so only a case without them is held to it.
Deno.test('the database names the same virtual runs as the shared rule', async () => {
  const dir = new URL('../../migrations/', import.meta.url);
  const files = [...Deno.readDirSync(dir)].map((f) => f.name).sort();
  let source = '';
  for (const name of files) {
    const sql = await Deno.readTextFile(new URL(name, dir));
    if (sql.includes('create or replace function private.strava_virtual_run(')) source = sql;
  }
  const start = source.indexOf('create or replace function private.strava_virtual_run(');
  const body = source.slice(source.indexOf(' in (', start), source.indexOf('$$;', start));
  const names = new Set([...body.matchAll(/'([^']+)'/g)].map((m) => m[1]));
  assert(names.size >= 12, 'the function was not parsed');
  for (const name of names) assert(stravaActivityIndoor({ sport: name }), name);
  const cases = JSON.parse(await read('fixtures/strava_export_cases.json')).indoor;
  let virtual = 0;
  for (const c of cases) {
    if (c.file_indoor === true || c.trainer === true) continue;
    const name = (c.sport ?? '').toLowerCase().replace(/[\s\-_./()'’・\u200b]/g, '');
    if (names.has(name)) virtual++;
    assertEquals(names.has(name), c.indoor, JSON.stringify(c));
  }
  assert(virtual > 0, 'no fixture case names a virtual run');
});
