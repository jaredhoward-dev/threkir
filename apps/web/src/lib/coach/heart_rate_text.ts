// Whether free text a runner or a coach typed names a heart-rate target.
// TS twin of the SQL `private.mcp_mentions_heart_rate` (migration
// 20280301100000_mcp_plan_reads.sql), which screens the same plan text out of
// the Claude connector; `heart_rate_text.test.ts` holds both to one set of
// cases, so the in-app Coach and Claude withhold the same notes from a runner
// who has not given health-data consent.

const HOURS =
	/(^|[^\p{L}\p{N}.,])((\d{1,2}\s*[-–/]\s*)?([01]?\d|2[0-4])([.,]\d+)?|an?|half|per|one|two|three|four|five|six)[\s-]*hrs?(?!\p{L})/gu;

const ON_TEXT: readonly RegExp[] = [
	/heart[\s-]*(rate|beat|rhythm|zone)/u,
	/beats?\s*(per|a|\/)\s*min/u,
	/zon[ea]s?\s*\d(\s*[-–/]\s*\d)?\s*hr(?![\p{L}\p{N}])/u,
	/(^|[^\p{L}])(bpm|ppm|lpm|pulse|puls|pulso|pouls|pulsation|pulsaci|pulsaç|latido|battement|batimento|maf|karvonen)/u,
	/(herzfrequen|herzschl|ruhepuls|maximalpuls|maxpuls|fr[eé]quence\s*card|frecuencia\s*card|frequência\s*card|frequencia\s*card)/u,
	/(card[iíì]a[cq]|心拍|脈拍|心拍数)/u,
];

const ON_TEXT_WITHOUT_HOURS =
	/(^|[^\p{L}])(hr|lthr|mhr|rhr|hrr|hrv|hrm|hf|fc)(max|máx|m|r)?(?!\p{L})/u;

export function mentionsHeartRate(text: string | null | undefined): boolean {
	const s = (text ?? '').normalize('NFKC').toLowerCase();
	if (ON_TEXT.some((re) => re.test(s))) return true;
	return ON_TEXT_WITHOUT_HOURS.test(s.replace(HOURS, '$1 '));
}
