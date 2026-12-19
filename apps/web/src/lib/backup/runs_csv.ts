/// The columns of the runs CSV, in order.
///
/// The first five are the ones every earlier file carried, under the same
/// names, so an older app still reads a new file. The run's own id is `run_id`
/// and not `id`: an older importer takes an `id` column as the id to save
/// under, which would replace a run with its trackless CSV row.
///
/// Twin of `kRunsCsvColumns` in `apps/mobile_android/lib/runs_csv.dart`.
export const RUNS_CSV_COLUMNS = [
	'date',
	'distance_m',
	'duration_s',
	'pace_s_per_km',
	'source',
	'activity_type',
	'title',
	'elevation_gain_m',
	'avg_bpm',
	'run_id',
	'external_id',
] as const;

/// Columns a person reading the file wants, added after [RUNS_CSV_COLUMNS]
/// when the caller says how: the start in local time, and the distance, time
/// and pace in the runner's own unit. The machine columns before them stay, so
/// the phone still reads the file back.
export const RUNS_CSV_LOCAL_COLUMNS = ['local_date', 'local_time', 'distance', 'unit', 'time', 'pace'] as const;

export interface RunsCsvLocal {
	unit: 'km' | 'mi';
	/// Minutes east of UTC at an instant: the device's own zone in the app.
	offsetMinutes: (ms: number) => number;
}

/// The device's own zone, as `DateTime.toLocal` reads it on the phone.
export const deviceOffsetMinutes = (ms: number): number => -new Date(ms).getTimezoneOffset();

const METRES_PER_MILE = 1609.344;

/// What makes Excel read a title's accents. Written to the file, not part of
/// `buildRunsCsv`'s answer.
export const CSV_BYTE_ORDER_MARK = '\uFEFF';

export interface RunsCsvRow {
	id?: unknown;
	started_at?: unknown;
	distance_m?: unknown;
	duration_s?: unknown;
	source?: unknown;
	activity_type?: unknown;
	elevation_gain_m?: unknown;
	external_id?: unknown;
	metadata?: unknown;
}

/// One row per run, newest first. `includeHeartRate` follows the account's
/// health-data consent: without it the column is there and empty.
export function buildRunsCsv(
	rows: readonly RunsCsvRow[],
	opts: { includeHeartRate: boolean; local?: RunsCsvLocal },
): string {
	const local = opts.local;
	const sorted = rows
		.map((row) => ({ row, at: startOf(row.started_at) }))
		.sort((a, b) => (b.at ?? -Infinity) - (a.at ?? -Infinity) || 0);
	const lines = sorted.map(({ row, at }) => {
		const meta =
			row.metadata !== null && typeof row.metadata === 'object' && !Array.isArray(row.metadata)
				? (row.metadata as Record<string, unknown>)
				: {};
		const distance = finite(row.distance_m) ?? 0;
		const duration = finite(row.duration_s) ?? 0;
		const pace = distance > 0 ? Math.round(duration / (distance / 1000)) : 0;
		const climb = finite(row.elevation_gain_m) ?? finite(meta.elevation_m);
		const bpm = opts.includeHeartRate ? finite(meta.avg_bpm) : null;
		return [
			at === null ? '' : new Date(at).toISOString(),
			String(Math.round(distance)),
			String(Math.round(duration)),
			String(pace),
			cell(row.source),
			cell(row.activity_type ?? meta.activity_type ?? 'run'),
			typeof meta.title === 'string' ? freeText(meta.title) : '',
			climb === null ? '' : String(Math.round(climb)),
			bpm === null || bpm <= 0 ? '' : String(Math.round(bpm)),
			cell(row.id),
			cell(row.external_id),
			...(local ? localCells(at, distance, duration, local) : []),
		].join(',');
	});
	const header = local ? [...RUNS_CSV_COLUMNS, ...RUNS_CSV_LOCAL_COLUMNS] : RUNS_CSV_COLUMNS;
	return [header.join(','), ...lines].join('\n') + '\n';
}

function localCells(at: number | null, metres: number, seconds: number, local: RunsCsvLocal): string[] {
	const two = (n: number) => String(n).padStart(2, '0');
	let date = '';
	let time = '';
	if (at !== null) {
		const d = new Date(at + local.offsetMinutes(at) * 60_000);
		date = `${d.getUTCFullYear()}-${two(d.getUTCMonth() + 1)}-${two(d.getUTCDate())}`;
		time = `${two(d.getUTCHours())}:${two(d.getUTCMinutes())}`;
	}
	const perUnit = local.unit === 'mi' ? METRES_PER_MILE : 1000;
	const units = metres / perUnit;
	const s = Math.round(seconds);
	const clock = `${Math.floor(s / 3600)}:${two(Math.floor((s % 3600) / 60))}:${two(s % 60)}`;
	const pace = units > 0 ? Math.round(seconds / units) : null;
	return [
		date,
		time,
		units.toFixed(2),
		local.unit,
		clock,
		pace === null ? '' : `${Math.floor(pace / 60)}:${two(pace % 60)}`,
	];
}

function startOf(v: unknown): number | null {
	const t = typeof v === 'string' ? Date.parse(v) : NaN;
	return Number.isFinite(t) ? t : null;
}

function finite(v: unknown): number | null {
	return typeof v === 'number' && Number.isFinite(v) ? v : null;
}

function cell(v: unknown): string {
	return v === null || v === undefined ? '' : quoted(String(v));
}

/// A title a spreadsheet would run as a formula gets a leading apostrophe,
/// which the phone's CSV import takes off again.
function freeText(v: string): string {
	return quoted(/^[=+\-@\t\r]/.test(v) ? `'${v}` : v);
}

function quoted(v: string): string {
	return /[",\n\r]/.test(v) ? `"${v.replace(/"/g, '""')}"` : v;
}
