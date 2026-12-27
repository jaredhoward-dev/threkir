// Whether free text a runner or a coach typed names a heart-rate target.
// TS twin of the SQL `private.mcp_mentions_heart_rate` (migration
// 20280624100100_heart_rate_text_lets_foods_through.sql, which says why "pulses"
// and "Maftoul" are let through), which screens the same plan text out of
// the Claude connector; `heart_rate_text.test.ts` holds both to one set of
// cases, so the in-app Coach and Claude withhold the same notes from a runner
// who has not given health-data consent.

const HOURS =
	/(^|[^\p{L}\p{N}.,])((\d{1,2}\s*[-–/]\s*)?([01]?\d|2[0-4])([.,]\d+)?|an?|half|per|one|two|three|four|five|six)[\s-]*hrs?(?!\p{L})/gu;

const ON_TEXT: readonly RegExp[] = [
	/heart[\s-]*(rate|beat|rhythm|zone)/u,
	/beats?\s*(per|a|\/)\s*min/u,
	/(zon[ea]s?|ゾーン)\s*\d(\s*[-–/]\s*\d)?\s*hr(?![\p{L}\p{N}])/u,
	/(^|[^\p{L}])(bpm|ppm|lpm|puls(?!es(?!\p{L}))|pouls|latido|battement|batimento|maf(?!toul|tul|roum|rum|ald|i[ao]|[eé]s?(?!\p{L}))|karvonen)/u,
	/(herz[\s-]*(frequen|rate|schl|zone|rhythm)|\p{L}(?<!im)puls(bereich|zone|wert|frequen|schl|grenze)?(?!\p{L})|fr[eé]q(u[eê]nc\p{L}*)?\.?\s*card|frec(uencia)?\.?\s*card|cardiofr|frequenc[ií]metro)/u,
	/(schl[aä]ge?n?\s*(pro|je|\/|in\s+der)|batidas?\s*(por|p\/|\/))\s*min/u,
	/(^|[^\p{L}])([bpl]\.\s?p\.\s?m|h\.\s?r\.|h\.\s?f\.|f\.\s?c\.)/u,
	/(card[iíì]a[cq]|心拍|脈拍|鼓動|ハート\s*・?\s*(レート|ビート|ゾーン))/u,
	/(^|[^\u3400-\u9fff])脈(?![絡略々打あな])/u,
	/((^|[^山静動鉱水文人葉乱血金地支岩翅])脈|(^|[^\u30a1-\u30fa\u30fc])パルス)[はがをもで]?[^\p{L}\p{N}]{0,3}(約\s*)?(3\d|[4-9]\d|1\d\d|2[0-4]\d|250)(?!\d|[.,]\d|\s*(%|(km|m|cm|g|kg|kcal|w|hz|ms)(?![a-z])|秒|分|円|個|本|セット|年|周))/u,
	/(^|[^\d.,])(3\d|[4-9]\d|1\d\d|2[0-4]\d|250)\s*(以下|以上|前後|台)?\s*の?\s*(脈(?![絡略々])|パルス)/u,
];

const CJK = '[\\u3005-\\u3007\\u3040-\\u30ff\\u31f0-\\u31ff\\u3400-\\u4dbf\\u4e00-\\u9fff\\uac00-\\ud7af]';
const CJK_THEN_LATIN = new RegExp(`(${CJK})(?=[a-z0-9])`, 'gu');
const LATIN_THEN_CJK = new RegExp(`([a-z0-9])(?=${CJK})`, 'gu');

const BEATS_A_MINUTE = String.raw`((毎\s*分|(^|[^\d])[1一]\s*分\s*間?)\s*(に|で|の|は|あたり|当たり|につき)?\s*(約|およそ)?\s*((3\d|[4-9]\d|1\d\d|2[0-4]\d|250)\s*[-~〜–]\s*)?(3\d|[4-9]\d|1\d\d|2[0-4]\d|250)\s*拍|(^|[^\d.,])((3\d|[4-9]\d|1\d\d|2[0-4]\d|250)\s*[-~〜–]\s*)?(3\d|[4-9]\d|1\d\d|2[0-4]\d|250)\s*拍\s*(/|毎|per)\s*(1\s*)?(分|min))`;
const HAS_BEATS_A_MINUTE = new RegExp(BEATS_A_MINUTE, 'u');
const STEP_RATE_THEN_BEATS = new RegExp(
	String.raw`((ケイデンス|ケーデンス|メトロノーム|cadence)[^。、,.!?\n拍]{0,12}|(ピッチ|歩数|歩幅|歩調|\d\s*歩)[^。、,.!?\n拍]{0,3})` + BEATS_A_MINUTE,
	'gu',
);
const BEATS_THEN_STEP_RATE = new RegExp(
	BEATS_A_MINUTE + String.raw`[^。、,.!?\n拍]{0,3}(ケイデンス|ケーデンス|メトロノーム|cadence|ピッチ|歩)`,
	'gu',
);

const PULSES = /(^|[^\p{L}])pulses(?!\p{L})/u;

const PULSES_ARE_HEART_RATE: readonly RegExp[] = [
	/(^|[^\d.,])\d{2,3}(?!\d|[.,]\d|\s*(%|(g|gr|grams?|kg|mg|ml|cl|dl|l|oz|lbs?|k?cals?|kj)(?!\p{L})))/u,
	/(^|[^\p{L}])(mn|mins?|minutes?|zones?|z\s*\d|threshold|aerobic|anaerobic|cardio)(?!\p{L})/u,
	/(^|[^\p{L}])(heart|rest|resting|max|maximum|maximal|peak|target|average|avg|mean|high|higher|highest|low|lower|lowest|slow|fast|racing|steady|elevated|morning|waking|exercise|training|running|recovery|your|my|his|her|their|our|keep|check|take|count|watch|hold)\s+pulses/u,
	/pulses\s*[:=]?\s*(\/|per|a|an|are|is|at|in\s+check|low|lower|high|higher|down|up|steady|under|below|above|between|max|rates?|settle|drop|rise|racing|elevated|controlled|calm|easy)(?!\p{L})/u,
];

const ON_TEXT_WITHOUT_HOURS =
	/(^|[^\p{L}])(hr|lthr|mhr|rhr|hrr|hrv|hrm|hf|mhf|rhf|hfv|fc|vfc)(max|m[aá]xima|máx|min|mín|m[eé]dia|m[eé]d|moy|avg|rest|rep|repos|res|reserve|reserva|ruhe|peak|m|r)?(?!\p{L})/u;

export function mentionsHeartRate(text: string | null | undefined): boolean {
	const s = (text ?? '')
		.normalize('NFKC')
		.toLowerCase()
		.replace(CJK_THEN_LATIN, '$1 ')
		.replace(LATIN_THEN_CJK, '$1 ');
	if (ON_TEXT.some((re) => re.test(s))) return true;
	if (PULSES.test(s) && PULSES_ARE_HEART_RATE.some((re) => re.test(s))) return true;
	const beats = s.replace(STEP_RATE_THEN_BEATS, ' ').replace(BEATS_THEN_STEP_RATE, ' ');
	if (HAS_BEATS_A_MINUTE.test(beats)) return true;
	return ON_TEXT_WITHOUT_HOURS.test(s.replace(HOURS, '$1 '));
}
