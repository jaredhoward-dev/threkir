/// Reads `activities.csv` from a Strava archive, whatever language the account
/// uses: Strava writes the column names, the dates and the first block's
/// decimals in the account's language.
///
/// Columns are found by name in English, German and French, the three headers
/// seen in real exports. Those three put the same column at the same position
/// up to `Average Heart Rate`, so any other language is read by position, once
/// the rows under the header look like Strava's.
///
/// The second ("raw") block repeats elapsed time and distance in seconds and
/// metres. The first block's distance is in the athlete's own unit, so it is
/// the fallback.
///
/// TS↔Dart parity pair with
/// `packages/core_models/lib/src/strava_export_csv.dart`, held to
/// `fixtures/strava_export_cases.json` (decisions § 3019).

export type StravaExportColumn =
	| 'id'
	| 'date'
	| 'name'
	| 'type'
	| 'description'
	| 'elapsed'
	| 'distance'
	| 'privateNote'
	| 'gear'
	| 'filename'
	| 'elapsedRaw'
	| 'moving'
	| 'distanceRaw'
	| 'elevationGain'
	| 'averageCadence'
	| 'maxHeartRate'
	| 'averageHeartRate'
	| 'media';

/// The labels to show a person whose file lacks them, as an English export
/// spells them.
export type StravaRequiredColumn =
	| 'Activity ID'
	| 'Activity Date'
	| 'Activity Type'
	| 'Filename'
	| 'Moving Time'
	| 'Distance';

export interface StravaExportLayout {
	columns: Partial<Record<StravaExportColumn, number>>;
	/// A bare comma in a number is a decimal point, as in "4,97".
	decimalComma: boolean;
	/// What multiplies the first block's distance into metres.
	distanceUnitM: number;
}

export type StravaExportHeader =
	| { layout: StravaExportLayout; missing: null }
	| { layout: null; missing: StravaRequiredColumn[] };

/// One row, with every number in SI units. A cell that is empty or unreadable
/// is null, so a caller can tell "0" from "not said".
export interface StravaExportRow {
	id: string;
	/// ISO 8601 in UTC, or null when the cell is not a date this reads.
	startedAt: string | null;
	rawDate: string;
	name: string;
	type: string;
	description: string;
	privateNote: string;
	gear: string;
	filename: string;
	media: string;
	/// Moving time, or elapsed time when the row has none.
	durationS: number | null;
	elapsedS: number | null;
	distanceM: number | null;
	elevationGainM: number | null;
	averageCadence: number | null;
	averageHeartRate: number | null;
	maxHeartRate: number | null;
}

const POSITIONS: Record<Exclude<StravaExportColumn, 'media'>, number> = {
	id: 0,
	date: 1,
	name: 2,
	type: 3,
	description: 4,
	elapsed: 5,
	distance: 6,
	privateNote: 10,
	gear: 11,
	filename: 12,
	elapsedRaw: 15,
	moving: 16,
	distanceRaw: 17,
	elevationGain: 20,
	averageCadence: 29,
	maxHeartRate: 30,
	averageHeartRate: 31,
};

/// The photo column is last, and the columns before it grow with each export
/// era. An archive old enough to have none is shorter than this.
const MEDIA_MIN_COLUMNS = 80;

/// Columns a name can appear twice for take the second one as the raw block.
const COLUMN_NAMES: Record<string, readonly string[]> = {
	id: ['activity id', 'aktivitäts-id', "id de l'activité"],
	date: ['activity date', 'aktivitätsdatum', "date de l'activité"],
	name: ['activity name', 'name der aktivität', "nom de l'activité"],
	type: ['activity type', 'sport type', 'aktivitätsart', "type d'activité"],
	description: ['activity description', 'aktivitätsbeschreibung', "description de l'activité"],
	elapsed: ['elapsed time', 'verstrichene zeit', 'temps écoulé'],
	distance: ['distance', 'distanz'],
	privateNote: [
		'activity private note',
		'hinweis zur privatsphäre für aktivitäten',
		'note privée sur les activités',
	],
	gear: ['activity gear', 'aktivitätsausrüstung', "matériel utilisé pour l'activité"],
	filename: ['filename', 'dateiname', 'nom du fichier'],
	moving: ['moving time', 'moving time (seconds)', 'bewegungszeit', 'durée de déplacement'],
	elevationGain: ['elevation gain', 'elevation gain (m)', 'höhenzunahme', 'dénivelé positif'],
	averageCadence: ['average cadence', 'durchschnittliche trittfrequenz', 'cadence moyenne'],
	averageHeartRate: [
		'average heart rate',
		'durchschnittliche herzfrequenz',
		'fréquence cardiaque moyenne',
	],
	maxHeartRate: ['max heart rate', 'max. herzfrequenz', 'fréquence cardiaque max.'],
	media: ['media', 'medien', 'support'],
};

const DISTANCE_M_NAMES = ['distance (m)', 'distance in meters', 'distance in metres'];
const DISTANCE_KM_NAMES = ['distance (km)', 'distance in kilometers', 'distance in kilometres'];
const DISTANCE_MI_NAMES = ['distance (mi)', 'distance in miles'];
const METRES_PER_MILE = 1609.344;

function cleanHeader(cell: string): string {
	return cell.replace(/^\ufeff/, '').replace(/’/g, "'").trim().toLowerCase();
}

/// Where each column is, or the required ones the file does not have. `rows`
/// are some of the rows under the header: only a header in a language with no
/// names here needs them.
export function readStravaExportHeader(
	header: readonly string[],
	rows: readonly (readonly string[])[],
): StravaExportHeader {
	const names = header.map(cleanHeader);
	const all = (wanted: readonly string[]): number[] =>
		names.flatMap((name, i) => (wanted.includes(name) ? [i] : []));

	const columns: Partial<Record<StravaExportColumn, number>> = {};
	for (const key of Object.keys(COLUMN_NAMES) as StravaExportColumn[]) {
		const found = all(COLUMN_NAMES[key]);
		if (found.length === 0) continue;
		// "Activity Type" wins over "Sport Type" wherever either sits.
		columns[key] =
			key === 'type'
				? Math.min(...COLUMN_NAMES.type.map((n) => names.indexOf(n)).filter((i) => i >= 0))
				: key === 'maxHeartRate'
					? found[found.length - 1]
					: found[0];
		if (key === 'elapsed' && found.length > 1) columns.elapsedRaw = found[1];
		if (key === 'distance' && found.length > 1) columns.distanceRaw = found[1];
	}
	let distanceUnitM = 1000;
	if (columns.distance === undefined) {
		const metres = all(DISTANCE_M_NAMES)[0];
		const km = all(DISTANCE_KM_NAMES)[0];
		const miles = all(DISTANCE_MI_NAMES)[0];
		if (metres !== undefined) columns.distanceRaw = metres;
		if (km !== undefined) {
			columns.distance = km;
		} else if (miles !== undefined) {
			columns.distance = miles;
			distanceUnitM = METRES_PER_MILE;
		}
	}

	const missing = missingColumns(columns);
	if (missing.length === 0) {
		return {
			layout: { columns, decimalComma: names[columns.id!] !== 'activity id', distanceUnitM },
			missing: null,
		};
	}
	// A header naming the id column is in a language read above, so what it
	// lacks is lacking. Guessing by position there would put another column's
	// numbers in its place.
	if (columns.id === undefined && looksLikeStravaLayout(header, rows)) {
		const byPosition: Partial<Record<StravaExportColumn, number>> = {};
		for (const [key, at] of Object.entries(POSITIONS)) {
			if (at < header.length) byPosition[key as StravaExportColumn] = at;
		}
		if (header.length >= MEDIA_MIN_COLUMNS) byPosition.media = header.length - 1;
		return {
			layout: { columns: byPosition, decimalComma: true, distanceUnitM: 1000 },
			missing: null,
		};
	}
	return { layout: null, missing };
}

function missingColumns(
	columns: Partial<Record<StravaExportColumn, number>>,
): StravaRequiredColumn[] {
	const out: StravaRequiredColumn[] = [];
	if (columns.id === undefined) out.push('Activity ID');
	if (columns.date === undefined) out.push('Activity Date');
	if (columns.type === undefined) out.push('Activity Type');
	if (columns.filename === undefined) out.push('Filename');
	if (columns.moving === undefined && columns.elapsed === undefined) out.push('Moving Time');
	if (columns.distance === undefined && columns.distanceRaw === undefined) out.push('Distance');
	return out;
}

function looksLikeStravaLayout(
	header: readonly string[],
	rows: readonly (readonly string[])[],
): boolean {
	if (header.length <= POSITIONS.distanceRaw) return false;
	const sample = rows.filter((r) => r.length > POSITIONS.distanceRaw).slice(0, 20);
	if (sample.length === 0) return false;
	return sample.every((r) => {
		const file = r[POSITIONS.filename].trim();
		return (
			/^\d+$/.test(r[POSITIONS.id].trim()) &&
			(file === '' || file.startsWith('activities/')) &&
			[POSITIONS.elapsedRaw, POSITIONS.moving, POSITIONS.distanceRaw].every((i) =>
				/^(\d+(\.\d+)?)?$/.test(r[i].trim()),
			)
		);
	});
}

export function readStravaExportRow(
	row: readonly string[],
	layout: StravaExportLayout,
): StravaExportRow {
	const text = (key: StravaExportColumn): string => {
		const at = layout.columns[key];
		return at === undefined || at >= row.length ? '' : row[at].trim();
	};
	const number = (key: StravaExportColumn): number | null =>
		parseStravaNumber(text(key), layout.decimalComma);
	const positive = (value: number | null): number | null =>
		value !== null && value > 0 ? value : null;

	const elapsedS = positive(number('elapsedRaw')) ?? positive(number('elapsed'));
	const shown = number('distance');
	return {
		id: text('id'),
		startedAt: parseStravaExportDate(text('date')),
		rawDate: text('date'),
		name: text('name'),
		type: text('type'),
		description: text('description'),
		privateNote: text('privateNote'),
		gear: text('gear'),
		filename: text('filename'),
		media: text('media'),
		durationS: positive(number('moving')) ?? elapsedS,
		elapsedS,
		distanceM: number('distanceRaw') ?? (shown === null ? null : shown * layout.distanceUnitM),
		elevationGainM: number('elevationGain'),
		averageCadence: positive(number('averageCadence')),
		averageHeartRate: positive(number('averageHeartRate')),
		maxHeartRate: positive(number('maxHeartRate')),
	};
}

/// A number as Strava writes it: `4551.3`, `1,000`, or `4,97` where the
/// account's language uses a decimal comma. Null when it is not a number.
export function parseStravaNumber(raw: string, decimalComma: boolean): number | null {
	let s = raw.replace(/[\s\u00a0\u202f]/g, '');
	const comma = s.lastIndexOf(',');
	const dot = s.lastIndexOf('.');
	if (comma >= 0 && dot >= 0) {
		s = comma > dot ? s.replace(/\./g, '').replace(',', '.') : s.replace(/,/g, '');
	} else if (comma >= 0) {
		s = decimalComma ? s.replace(',', '.') : s.replace(/,/g, '');
	}
	return /^-?\d+(\.\d+)?$/.test(s) ? Number(s) : null;
}

/// Month names and their short forms in Strava's languages, January first.
const MONTH_WORDS = [
	'jan january januar jän janv janvier ene enero janeiro gen gennaio januari янв января',
	'feb february februar févr fév février febrero fev fevereiro febbraio februari фев февр февраля',
	'mar march mär märz mrz mars marzo março mrt maart maret мар марта',
	'apr april avr avril abr abril aprile апр апреля',
	'may mai mayo maio mag maggio mei май мая',
	'jun june juni juin junio junho giu giugno июн июня',
	'jul july juli juil juillet julio julho lug luglio июл июля',
	'aug august août agosto ago augustus agu agt agustus авг августа',
	'sep sept september septembre septiembre setiembre set setembro sett settembre сен сент сентября',
	'oct october okt oktober octobre octubre out outubro ott ottobre окт октября',
	'nov november novembre noviembre novembro ноя нояб ноября',
	'dec december dez dezember déc décembre dic diciembre dezembro dicembre des desember дек декабря',
].map((words) => words.split(' '));

const MONTH_BY_WORD: ReadonlyMap<string, number> = new Map(
	MONTH_WORDS.flatMap((words, i) => words.map((word) => [word, i + 1] as const)),
);

/// Words Strava's languages put around the parts of a date, and the weekdays of
/// an HTTP-style one.
const DATE_FILLERS = new Set(
	'de del à às a las um г pukul om mon tue wed thu fri sat sun'.split(' '),
);

const MERIDIEM_AM = new Set(['am', '上午', '午前', '오전']);
const MERIDIEM_PM = new Set(['pm', '下午', '午後', '오후']);

const ZONE_RE = /\s*(Z|UTC|GMT|[+-]\d{2}:?\d{2})$/i;
const TIME_RE =
	/(?:^|[\s,T日일])(上午|下午|午前|午後|오전|오후)?\s*(\d{1,2})(?::(\d{2})(?::(\d{2})(?:\.\d+)?)?|\.(\d{2})\.(\d{2}))\s*([ap]\.?\s?m\.?)?$/i;
const YEAR_FIRST_RE = /^(\d{4})\s*[-./年]\s*(\d{1,2})\s*[-./月]\s*(\d{1,2})\s*[日.]?$/;
const YEAR_LAST_RE = /^(\d{1,2})\s*[-./]\s*(\d{1,2})\s*[-./]\s*(\d{4})\.?$/;

/// The instant an "Activity Date" cell names, as ISO 8601 in UTC, or null.
///
/// Strava writes UTC clock time with no zone, so the device's own zone never
/// enters into it. Numbers split by dots or slashes are day first: only an
/// American export is month first, and that one spells the month. A date that
/// does not exist is null, not the next one that does.
export function parseStravaExportDate(raw: string | null | undefined): string | null {
	let s = (raw ?? '').replace(/[\u00a0\u202f]/g, ' ').trim();
	const isoDay = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s);
	if (isoDay) return utcIso(+isoDay[1], +isoDay[2], +isoDay[3], 0, 0, 0, 0);

	let offsetMin = 0;
	const zone = ZONE_RE.exec(s);
	if (zone && /\d{2}:\d{2}/.test(s.slice(0, zone.index))) {
		const m = /^([+-])(\d{2}):?(\d{2})$/.exec(zone[1]);
		if (m) offsetMin = (m[1] === '-' ? -1 : 1) * (+m[2] * 60 + +m[3]);
		s = s.slice(0, zone.index);
	}
	const time = TIME_RE.exec(s);
	if (!time) return null;
	let hour = +time[2];
	const meridiem = (time[1] ?? time[7] ?? '').replace(/[.\s]/g, '').toLowerCase();
	if (meridiem !== '' && (hour < 1 || hour > 12)) return null;
	if (MERIDIEM_PM.has(meridiem) && hour < 12) hour += 12;
	if (MERIDIEM_AM.has(meridiem) && hour === 12) hour = 0;
	const minute = +(time[3] ?? time[5]);
	const second = +(time[4] ?? time[6] ?? 0);

	// 日 and 일 close the date as well as opening the time.
	const day = s.slice(0, time.index) + (/^[日일]/.test(time[0]) ? time[0][0] : '');
	const date = readDay(day.replace(/[\s,]+$/, '').trim());
	return date === null
		? null
		: utcIso(date.year, date.month, date.day, hour, minute, second, offsetMin);
}

function readDay(s: string): { year: number; month: number; day: number } | null {
	const yearFirst = YEAR_FIRST_RE.exec(s.replace('년', '年').replace('월', '月').replace('일', '日'));
	if (yearFirst) return { year: +yearFirst[1], month: +yearFirst[2], day: +yearFirst[3] };
	const yearLast = YEAR_LAST_RE.exec(s);
	if (yearLast) return { year: +yearLast[3], month: +yearLast[2], day: +yearLast[1] };

	let month: number | null = null;
	let day: number | null = null;
	let year: number | null = null;
	for (const token of s.toLowerCase().split(/[\s,.]+/)) {
		if (token === '' || DATE_FILLERS.has(token)) continue;
		if (/^\d{4}$/.test(token) && year === null) year = +token;
		else if (/^\d{1,2}$/.test(token) && day === null) day = +token;
		else if (MONTH_BY_WORD.has(token) && month === null) month = MONTH_BY_WORD.get(token)!;
		else return null;
	}
	return year === null || month === null || day === null ? null : { year, month, day };
}

function utcIso(
	year: number,
	month: number,
	day: number,
	hour: number,
	minute: number,
	second: number,
	offsetMin: number,
): string | null {
	if (hour > 23 || minute > 59 || second > 59) return null;
	const d = new Date(Date.UTC(year, month - 1, day, hour, minute, second));
	if (d.getUTCFullYear() !== year || d.getUTCMonth() !== month - 1 || d.getUTCDate() !== day) {
		return null;
	}
	return new Date(d.getTime() - offsetMin * 60_000).toISOString();
}
