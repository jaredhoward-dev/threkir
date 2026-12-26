-- A food named "Mixed pulses" or "Maftoul" is not heart rate (decisions § 3382).
--
-- private.mcp_mentions_heart_rate read any word starting with "puls" or "maf"
-- as heart rate, so the connector's food tools withheld those names. It screens
-- health data, so the word starts stay and only the foods are let out:
--
--   * "maf" still catches MAF alone, with a number, a hyphen or a suffix in any
--     language ("MAF180", "MAF-Test", "MAFテスト"). Not maftoul or maftul,
--     mafroum or mafrum, mafalde, mafaldine and Mafalda, mafia and mafiosa, or
--     mafe and mafé.
--   * "puls" still catches every other word, "pulse" and "Pulsbereich" among
--     them. The plural "pulses" alone is let out, and only while nothing in the
--     text reads as a heart rate: a number of two or three digits that is not a
--     food amount or a percentage, a minute, a zone, or a word of measuring
--     beside it ("resting pulses", "pulses under").
--   * "ppm" is unchanged: no food name starts with it, and "150 ppm" is
--     Spanish for 150 bpm, so "gluten under 20 ppm" stays withheld.
--
-- "Pulse pasta" stays withheld too: the singular is the word for a heart rate.
-- Japanese is written without spaces, and kana and kanji count as letters, so
-- "HRを150以下" and "最大HR" had no word edge around the abbreviation and came
-- back as not heart rate. A space now goes between a kana, kanji or hangul
-- character and the Latin letter or digit beside it before anything is looked
-- for. Full-width ＨＲ and ｂｐｍ are plain letters by then (NFKC). "ゾーン2 HR" is
-- read before the hours go, as "zone 2 HR" is.
--
-- The alternatives "puls" already covered (pulse, pulso, pulsation, pulsaci,
-- pulsaç) are gone from the list; it matches the same words without them.
--
-- TS twin: apps/web/src/lib/coach/heart_rate_text.ts. Body from 20280301100000.
-- Lock: function DDL only; CREATE OR REPLACE keeps the grants, and no index,
-- constraint or stored column uses the function (docs/backend/migration_locks.md).

create or replace function private.mcp_mentions_heart_rate(p_text text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  -- "1 hr easy" is a length of time and "keep HR under 150" is not, so hours
  -- are taken out before the abbreviations are looked for. An hour count is 0
  -- to 24 with no letter or digit against it, which leaves "Z2 HR" and
  -- "150 HR" as heart rate; "zone 2 HR" is read before the hours go.
  with t as (
    select regexp_replace(regexp_replace(
             lower(normalize(coalesce(p_text, ''), nfkc)),
             '([\u3005-\u3007\u3040-\u30ff\u31f0-\u31ff\u3400-\u4dbf\u4e00-\u9fff\uac00-\ud7af])(?=[a-z0-9])', '\1 ', 'g'),
             '([a-z0-9])(?=[\u3005-\u3007\u3040-\u30ff\u31f0-\u31ff\u3400-\u4dbf\u4e00-\u9fff\uac00-\ud7af])', '\1 ', 'g') as s
  ), h as (
    select s,
           regexp_replace(
             s,
             '(^|[^[:alnum:].,])((\d{1,2}\s*[-–/]\s*)?([01]?\d|2[0-4])([.,]\d+)?|an?|half|per|one|two|three|four|five|six)[\s-]*hrs?(?![[:alpha:]])',
             '\1 ', 'g'
           ) as no_hours
      from t
  )
  select s ~ 'heart[\s-]*(rate|beat|rhythm|zone)'
      or s ~ 'beats?\s*(per|a|/)\s*min'
      or s ~ '(zon[ea]s?|ゾーン)\s*\d(\s*[-–/]\s*\d)?\s*hr(?![[:alnum:]])'
      or s ~ '(^|[^[:alpha:]])(bpm|ppm|lpm|puls(?!es(?![[:alpha:]]))|pouls|latido|battement|batimento|maf(?!toul|tul|roum|rum|ald|i[ao]|[eé]s?(?![[:alpha:]]))|karvonen)'
      -- "Mixed pulses" is a food and "keep pulses under 150" is not.
      or (s ~ '(^|[^[:alpha:]])pulses(?![[:alpha:]])' and (
           s ~ '(^|[^\d.,])\d{2,3}(?!\d|[.,]\d|\s*(%|(g|gr|grams?|kg|mg|ml|cl|dl|l|oz|lbs?|k?cals?|kj)(?![[:alpha:]])))'
        or s ~ '(^|[^[:alpha:]])(mn|mins?|minutes?|zones?|z\s*\d|threshold|aerobic|anaerobic|cardio)(?![[:alpha:]])'
        or s ~ '(^|[^[:alpha:]])(heart|rest|resting|max|maximum|maximal|peak|target|average|avg|mean|high|higher|highest|low|lower|lowest|slow|fast|racing|steady|elevated|morning|waking|exercise|training|running|recovery|your|my|his|her|their|our|keep|check|take|count|watch|hold)\s+pulses'
        or s ~ 'pulses\s*[:=]?\s*(/|per|a|an|are|is|at|in\s+check|low|lower|high|higher|down|up|steady|under|below|above|between|max|rates?|settle|drop|rise|racing|elevated|controlled|calm|easy)(?![[:alpha:]])'
      ))
      or s ~ '(herzfrequen|herzschl|ruhepuls|maximalpuls|maxpuls|fr[eé]quence\s*card|frecuencia\s*card|frequência\s*card|frequencia\s*card)'
      or s ~ '(card[iíì]a[cq]|心拍|脈拍|心拍数)'
      or no_hours ~ '(^|[^[:alpha:]])(hr|lthr|mhr|rhr|hrr|hrv|hrm|hf|fc)(max|máx|m|r)?(?![[:alpha:]])'
    from h;
$$;
