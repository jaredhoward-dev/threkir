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
	/(herzfrequen|herzschl|ruhepuls|maximalpuls|maxpuls|fr[eé]quence\s*card|frecuencia\s*card|frequência\s*card|frequencia\s*card)/u,
	/(card[iíì]a[cq]|心拍|脈拍|心拍数)/u,
];

const CJK = '[\\u3005-\\u3007\\u3040-\\u30ff\\u31f0-\\u31ff\\u3400-\\u4dbf\\u4e00-\\u9fff\\uac00-\\ud7af]';
const CJK_THEN_LATIN = new RegExp(`(${CJK})(?=[a-z0-9])`, 'gu');
const LATIN_THEN_CJK = new RegExp(`([a-z0-9])(?=${CJK})`, 'gu');

const PULSES = /(^|[^\p{L}])pulses(?!\p{L})/u;

const PULSES_ARE_HEART_RATE: readonly RegExp[] = [
	/(^|[^\d.,])\d{2,3}(?!\d|[.,]\d|\s*(%|(g|gr|grams?|kg|mg|ml|cl|dl|l|oz|lbs?|k?cals?|kj)(?!\p{L})))/u,
	/(^|[^\p{L}])(mn|mins?|minutes?|zones?|z\s*\d|threshold|aerobic|anaerobic|cardio)(?!\p{L})/u,
	/(^|[^\p{L}])(heart|rest|resting|max|maximum|maximal|peak|target|average|avg|mean|high|higher|highest|low|lower|lowest|slow|fast|racing|steady|elevated|morning|waking|exercise|training|running|recovery|your|my|his|her|their|our|keep|check|take|count|watch|hold)\s+pulses/u,
	/pulses\s*[:=]?\s*(\/|per|a|an|are|is|at|in\s+check|low|lower|high|higher|down|up|steady|under|below|above|between|max|rates?|settle|drop|rise|racing|elevated|controlled|calm|easy)(?!\p{L})/u,
];

const ON_TEXT_WITHOUT_HOURS =
	/(^|[^\p{L}])(hr|lthr|mhr|rhr|hrr|hrv|hrm|hf|fc)(max|máx|m|r)?(?!\p{L})/u;

export function mentionsHeartRate(text: string | null | undefined): boolean {
	const s = (text ?? '')
		.normalize('NFKC')
		.toLowerCase()
		.replace(CJK_THEN_LATIN, '$1 ')
		.replace(LATIN_THEN_CJK, '$1 ');
	if (ON_TEXT.some((re) => re.test(s))) return true;
	if (PULSES.test(s) && PULSES_ARE_HEART_RATE.some((re) => re.test(s))) return true;
	return ON_TEXT_WITHOUT_HOURS.test(s.replace(HOURS, '$1 '));
}
