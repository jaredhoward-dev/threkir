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
-- Words that named a heart rate and passed, now withheld:
--
--   * Japanese: ハートレート (half-width too, by NFKC), 鼓動, 脈 standing alone,
--     and 脈 or パルス beside a number of 30 to 250 with no unit. 山脈, 静脈,
--     文脈, 脈絡, インパルス and "パルス20分" are not that.
--   * "毎分150拍", "1分間に150拍", "150拍/分". The same words give a running
--     cadence, and 150 to 190 is both, so the number cannot decide. It is
--     withheld unless a step-rate word is joined to it: ケイデンス or
--     メトロノーム a few words before, ピッチ or a count of 歩 right before, or
--     any of them right after. A sentence or comma between them ends that, and
--     歩 alone does not count, because 散歩 and 歩く are when a pulse is taken.
--   * German compounds ending in "puls" (Trainingspuls, Zielpulsbereich, not
--     Impuls), Herzrate, "Schläge pro Minute"; Portuguese "batidas por minuto"
--     and frequencímetro; French "fréq. card." and cardiofréquencemètre; the
--     longer abbreviations (FCmoy, FCrep, FCmáxima, HRavg, VFC, MHF); and
--     dotted ones (b.p.m., H.R., F.C.).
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
           '((毎\s*分|(^|[^\d])[1一]\s*分\s*間?)\s*(に|で|の|は|あたり|当たり|につき)?\s*(約|およそ)?\s*((3\d|[4-9]\d|1\d\d|2[0-4]\d|250)\s*[-~〜–]\s*)?(3\d|[4-9]\d|1\d\d|2[0-4]\d|250)\s*拍|(^|[^\d.,])((3\d|[4-9]\d|1\d\d|2[0-4]\d|250)\s*[-~〜–]\s*)?(3\d|[4-9]\d|1\d\d|2[0-4]\d|250)\s*拍\s*(/|毎|per)\s*(1\s*)?(分|min))'::text as rate,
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
      or s ~ '(herz[\s-]*(frequen|rate|schl|zone|rhythm)|[[:alpha:]](?<!im)puls(bereich|zone|wert|frequen|schl|grenze)?(?![[:alpha:]])|fr[eé]q(u[eê]nc[[:alpha:]]*)?\.?\s*card|frec(uencia)?\.?\s*card|cardiofr|frequenc[ií]metro)'
      or s ~ '(schl[aä]ge?n?\s*(pro|je|/|in\s+der)|batidas?\s*(por|p/|/))\s*min'
      or s ~ '(^|[^[:alpha:]])([bpl]\.\s?p\.\s?m|h\.\s?r\.|h\.\s?f\.|f\.\s?c\.)'
      or s ~ '(card[iíì]a[cq]|心拍|脈拍|鼓動|ハート\s*・?\s*(レート|ビート|ゾーン))'
      or s ~ '(^|[^\u3400-\u9fff])脈(?![絡略々打あな])'
      or s ~ '((^|[^山静動鉱水文人葉乱血金地支岩翅])脈|(^|[^\u30a1-\u30fa\u30fc])パルス)[はがをもで]?[^[:alnum:]]{0,3}(約\s*)?(3\d|[4-9]\d|1\d\d|2[0-4]\d|250)(?!\d|[.,]\d|\s*(%|(km|m|cm|g|kg|kcal|w|hz|ms)(?![a-z])|秒|分|円|個|本|セット|年|周))'
      or s ~ '(^|[^\d.,])(3\d|[4-9]\d|1\d\d|2[0-4]\d|250)\s*(以下|以上|前後|台)?\s*の?\s*(脈(?![絡略々])|パルス)'
      -- A count of beats a minute, once the ones that are a step rate are out.
      or regexp_replace(regexp_replace(s, '((ケイデンス|ケーデンス|メトロノーム|cadence)[^。、,.!?\n拍]{0,12}|(ピッチ|歩数|歩幅|歩調|\d\s*歩)[^。、,.!?\n拍]{0,3})' || rate, ' ', 'g'), rate || '[^。、,.!?\n拍]{0,3}(ケイデンス|ケーデンス|メトロノーム|cadence|ピッチ|歩)', ' ', 'g') ~ rate
      or no_hours ~ '(^|[^[:alpha:]])(hr|lthr|mhr|rhr|hrr|hrv|hrm|hf|mhf|rhf|hfv|fc|vfc)(max|m[aá]xima|máx|min|mín|m[eé]dia|m[eé]d|moy|avg|rest|rep|repos|res|reserve|reserva|ruhe|peak|m|r)?(?![[:alpha:]])'
    from h;
$$;
