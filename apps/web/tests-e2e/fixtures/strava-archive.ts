/**
 * Strava archives built in memory for the import specs: the csv Strava writes,
 * with its repeated second block, and the small activity files it names.
 */

export interface ArchiveRow {
	id: string;
	startedAt: Date;
	name: string;
	type?: string;
	description?: string;
	gear?: string;
	/** Path as the csv names it, e.g. `activities/1.tcx`. */
	file?: string;
	metres?: number;
	movingS?: number;
}

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const two = (n: number) => String(n).padStart(2, '0');

/** "Apr 15, 2026, 1:00:00 PM", Strava's English cell: UTC clock time, no zone. */
function englishDate(d: Date): string {
	const h = d.getUTCHours();
	return `${MONTHS[d.getUTCMonth()]} ${d.getUTCDate()}, ${d.getUTCFullYear()}, ${h % 12 || 12}:${two(d.getUTCMinutes())}:${two(d.getUTCSeconds())} ${h < 12 ? 'AM' : 'PM'}`;
}

/** "15.04.2026, 13:00:00", as a German export writes the same cell. */
function germanDate(d: Date): string {
	return `${two(d.getUTCDate())}.${two(d.getUTCMonth() + 1)}.${d.getUTCFullYear()}, ${two(d.getUTCHours())}:${two(d.getUTCMinutes())}:${two(d.getUTCSeconds())}`;
}

const HEADERS = {
	en: 'Activity ID,Activity Date,Activity Name,Activity Type,Activity Description,Elapsed Time,Distance,Max Heart Rate,Relative Effort,Commute,Activity Private Note,Activity Gear,Filename,Athlete Weight,Bike Weight,Elapsed Time,Moving Time,Distance,Max Speed,Average Speed,Elevation Gain',
	de: 'Aktivitäts-ID,Aktivitätsdatum,Name der Aktivität,Aktivitätsart,Aktivitätsbeschreibung,Verstrichene Zeit,Distanz,Max. Herzfrequenz,Relative Leistung,Pendeln,Hinweis zur Privatsphäre für Aktivitäten,Aktivitätsausrüstung,Dateiname,Sportlergewicht,Fahrradgewicht,Verstrichene Zeit,Bewegungszeit,Distanz,Höchstgeschw.,Durchschnittliche Geschwindigkeit,Höhenzunahme'
} as const;

const quoted = (s: string) => `"${s.replace(/"/g, '""')}"`;

export async function buildStravaArchive(
	rows: ArchiveRow[],
	files: Record<string, string> = {},
	language: keyof typeof HEADERS = 'en'
): Promise<{ name: string; mimeType: string; buffer: Buffer }> {
	const lines = rows.map((r) => {
		const metres = r.metres ?? 5000;
		const moving = r.movingS ?? 1500;
		const shown = (metres / 1000).toFixed(2);
		return [
			r.id,
			quoted(language === 'de' ? germanDate(r.startedAt) : englishDate(r.startedAt)),
			quoted(r.name),
			r.type ?? 'Run',
			quoted(r.description ?? ''),
			moving + 300,
			quoted(language === 'de' ? shown.replace('.', ',') : shown),
			'',
			'',
			'false',
			'',
			quoted(r.gear ?? ''),
			r.file ?? '',
			'',
			'',
			(moving + 300).toFixed(1),
			moving.toFixed(1),
			metres.toFixed(1),
			'4.1',
			'3.3',
			'42.0'
		].join(',');
	});
	const JSZip = (await import('jszip')).default;
	const zip = new JSZip();
	zip.file('activities.csv', [HEADERS[language], ...lines, ''].join('\n'));
	for (const [path, body] of Object.entries(files)) zip.file(path, body);
	const bytes = await zip.generateAsync({ type: 'uint8array', compression: 'DEFLATE' });
	return { name: 'export_1.zip', mimeType: 'application/zip', buffer: Buffer.from(bytes) };
}

/** A TCX as Strava writes it, ten spaces ahead of its XML declaration. */
export function stravaTcx(startedAt: Date, opts: { gps: boolean }): string {
	const at = (s: number) => new Date(startedAt.getTime() + s * 1000).toISOString();
	const points = Array.from({ length: 4 }, (_, i) => {
		const position = opts.gps
			? `<Position><LatitudeDegrees>${51.5 + i * 0.001}</LatitudeDegrees><LongitudeDegrees>-0.12</LongitudeDegrees></Position>`
			: '';
		return `<Trackpoint><Time>${at(i * 30)}</Time>${position}<DistanceMeters>${i * 111}</DistanceMeters><HeartRateBpm><Value>${140 + i}</Value></HeartRateBpm></Trackpoint>`;
	}).join('');
	return `          <?xml version="1.0" encoding="UTF-8"?>
<TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2"><Activities><Activity Sport="Running"><Id>${at(0)}</Id><Lap StartTime="${at(0)}"><Track>${points}</Track></Lap></Activity></Activities></TrainingCenterDatabase>`;
}

/** Digits only, like Strava's own ids. */
export const newStravaId = () => `${Date.now()}${Math.floor(Math.random() * 100000)}`;
