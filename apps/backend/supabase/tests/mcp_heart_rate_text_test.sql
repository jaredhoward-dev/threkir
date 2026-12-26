-- Pins 20280624100100 (decisions § 3382): private.mcp_mentions_heart_rate lets
-- the foods that start like a heart-rate word through ("Mixed pulses",
-- "Maftoul") and still withholds the heart-rate use of each of those words, and
-- reads an abbreviation written against kana or kanji or in full-width letters.
-- heart_rate_text.test.ts holds the TS twin to the same two lists; the plan
-- cases stay in mcp_plan_reads_test.sql.

begin;
select plan(64);

select ok(private.mcp_mentions_heart_rate(n), 'withheld: ' || n)
  from unnest(array[
    'pulse 150',
    'Pulse pasta',
    'keep pulses under 150',
    '150 pulses/min',
    'pulses a minute',
    'resting pulses',
    'pulses in zone 2',
    'keep pulses low',
    'pulses 100-150 g',
    'Pulsbereich 2',
    'Ruhepuls 48',
    'pulsaciones a 150',
    'pulsações baixas',
    'pulso 150',
    'pulsations basses',
    'pouls 150',
    'MAF',
    'MAF test',
    'MAF180',
    'MAF-Test',
    'MAFテスト',
    'Maftoul, then MAF 140',
    'Maftoul at 150bpm',
    '150 ppm',
    'gluten under 20 ppm',
    'HRを150以下',
    'HRは低め',
    '最大HRの75%',
    'max HRで',
    '平均bpm',
    '１５０ｂｐｍ以下',
    'ＨＲを１５０以下',
    'ＨＲ',
    'LTHRまで',
    '安静時RHR',
    'ゾーン2HR',
    'ゾーン2 HRで走る',
    '目標MAFペース',
    '脈拍を抑える'
  ]) n;

select ok(not private.mcp_mentions_heart_rate(n), 'let through: ' || n)
  from unnest(array[
    'Mixed pulses',
    'Dried pulses (400g)',
    'Mixed pulses 2 cans',
    'Beans and pulses 150 g',
    'Pulses 30%',
    'Slow-cooked pulses',
    'Low fat pulses',
    'Heart healthy pulses',
    'Squat pulses',
    'Maftoul',
    'Maftoul salad 150 kcal',
    'Mafaldine al ragù',
    'Chicken mafé',
    'Mafe',
    'Mafroum',
    'Pizza mafiosa',
    '1hrジョグ',
    'ジョグ2hrs',
    '90分ジョグ',
    '5kmをVO2で',
    'LSDで20km',
    'Mサイズのごはん150g',
    'ミックスpulsesカレー',
    'マフトゥール'
  ]) n;

select ok(
  not has_function_privilege('authenticated', 'private.mcp_mentions_heart_rate(text)', 'execute')
  and not has_function_privilege('anon', 'private.mcp_mentions_heart_rate(text)', 'execute'),
  'and no app role may run it');

select * from finish();
rollback;
