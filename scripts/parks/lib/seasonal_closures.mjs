// A park's seasonal closures (decisions § 2660): `trail_review.seasonal_closures`
// in its park.json, carried by the build into each course's manifest entry, by
// the payload into `private.load_park_catalogue`, and stored on
// `park_courses.seasonal_closures`, from which the database derives the
// course's `seasonal` status every day.
//
// Each entry keeps its review prose (`trails`, `closure`, `source_urls`). An
// entry that closes courses also carries, all three together:
//
//   courses:     "all", or the course slugs it closes (`[]`: it closes no
//                course, e.g. a section no course walks);
//   closed_from: the first closed day, park-local; "MM-DD" for a yearly
//                season, "YYYY-MM-DD" for a one-off closure, or absent for a
//                one-off closure already in force;
//   reopens_on:  the first open day again, in the same form ("MM-DD" yearly,
//                "YYYY-MM-DD" one-off), or null for a closure the land
//                manager gives no end date for (decisions § 2872): from its
//                "YYYY-MM-DD" closed_from, or now when that is absent, it
//                closes the course until someone sets the date. null is
//                written out, never left out, so a forgotten date is refused
//                rather than read as "closed until further notice".
//
// A yearly season may wrap the new year ("11-01" to "04-15"). An entry with
// none of the three is prose only (dates that move each year, such as a
// park's resource-management days) and closes nothing. Pure.

const YEARLY = /^(\d{2})-(\d{2})$/;
const ONE_OFF = /^(\d{4})-(\d{2})-(\d{2})$/;
const DAYS_IN_MONTH = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
/** The most closures one course may carry: the database's CHECK holds the same cap. */
export const MAX_CLOSURES = 20;

/**
 * @typedef {{ closed_from: string | null, reopens_on: string | null }} CourseClosure
 */

/**
 * @param {boolean} cond
 * @param {string} message
 * @returns {asserts cond}
 */
function check(cond, message) {
	if (!cond) throw new Error(message);
}

/**
 * 'yearly' for a valid "MM-DD" (never 02-29, which most years lack),
 * 'one_off' for a valid calendar "YYYY-MM-DD", else null.
 *
 * @param {unknown} v
 * @returns {'yearly' | 'one_off' | null}
 */
export function closureDateForm(v) {
	if (typeof v !== 'string') return null;
	let m = YEARLY.exec(v);
	if (m) {
		const month = Number(m[1]);
		const day = Number(m[2]);
		return month >= 1 && month <= 12 && day >= 1 && day <= DAYS_IN_MONTH[month - 1] ? 'yearly' : null;
	}
	m = ONE_OFF.exec(v);
	if (m) {
		const d = new Date(`${v}T00:00:00Z`);
		return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === v ? 'one_off' : null;
	}
	return null;
}

/**
 * Checks one stored closure (the shape the payload and database carry) and
 * returns it with exactly its two keys.
 *
 * @param {any} c
 * @param {string} where
 * @returns {CourseClosure}
 */
export function courseClosureOrThrow(c, where) {
	check(c !== null && typeof c === 'object' && !Array.isArray(c), `${where}: a seasonal closure must be an object`);
	check('reopens_on' in c, `${where}: a closure needs reopens_on (null when no reopening date is given)`);
	const from = c.closed_from == null ? null : closureDateForm(c.closed_from);
	check(c.closed_from == null || from !== null, `${where}: closed_from ${c.closed_from} is not an MM-DD or YYYY-MM-DD date`);
	if (c.reopens_on === null) {
		check(from === null || from === 'one_off', `${where}: a closure with no reopening date takes closed_from as YYYY-MM-DD or none`);
		return { closed_from: c.closed_from ?? null, reopens_on: null };
	}
	const reopens = closureDateForm(c.reopens_on);
	check(reopens !== null, `${where}: reopens_on ${c.reopens_on} is not an MM-DD or YYYY-MM-DD date, or null`);
	if (reopens === 'yearly') {
		check(from === 'yearly', `${where}: a yearly season (reopens_on MM-DD) needs its closed_from as MM-DD`);
		check(c.closed_from !== c.reopens_on, `${where}: a yearly season cannot close and reopen on the same day`);
	} else {
		check(from === null || from === 'one_off', `${where}: a one-off closure (reopens_on YYYY-MM-DD) takes closed_from as YYYY-MM-DD or none`);
		check(from === null || c.closed_from < c.reopens_on, `${where}: closed_from ${c.closed_from} is not before reopens_on ${c.reopens_on}`);
	}
	return { closed_from: c.closed_from ?? null, reopens_on: c.reopens_on };
}

/**
 * Validates a park's `trail_review.seasonal_closures` against its course slugs
 * and returns, per course slug, the closures that close it (every slug is a
 * key; a course nothing closes maps to `[]`). Refuses a malformed entry.
 *
 * @param {any} review the park's `trail_review` (may be undefined)
 * @param {string[]} courseSlugs every course and race course slug in the park
 * @returns {Map<string, CourseClosure[]>}
 */
export function seasonalClosuresByCourse(review, courseSlugs) {
	/** @type {Map<string, CourseClosure[]>} */
	const out = new Map(courseSlugs.map((s) => [s, []]));
	const entries = review?.seasonal_closures;
	if (entries == null) return out;
	check(Array.isArray(entries), 'trail_review.seasonal_closures must be an array');
	entries.forEach((/** @type {any} */ e, /** @type {number} */ i) => {
		const where = `trail_review.seasonal_closures[${i}]`;
		check(e !== null && typeof e === 'object' && !Array.isArray(e), `${where} must be an object`);
		check(typeof e.trails === 'string' && e.trails.trim().length > 0, `${where} names no trails`);
		check(typeof e.closure === 'string' && e.closure.trim().length > 0, `${where} has no closure text`);
		check(
			Array.isArray(e.source_urls) && e.source_urls.length > 0 && e.source_urls.every((/** @type {unknown} */ u) => typeof u === 'string' && /^https:\/\//.test(u)),
			`${where} needs at least one https source_url`,
		);
		const structured = 'courses' in e || 'closed_from' in e || 'reopens_on' in e;
		if (!structured) return;
		check('courses' in e && 'reopens_on' in e, `${where}: a dated closure needs both courses and reopens_on (null: no reopening date yet)`);
		const closure = courseClosureOrThrow(e, where);
		/** @type {string[]} */
		let slugs;
		if (e.courses === 'all') slugs = courseSlugs;
		else {
			check(Array.isArray(e.courses) && e.courses.every((/** @type {unknown} */ s) => typeof s === 'string'), `${where}: courses must be "all" or an array of course slugs`);
			for (const s of e.courses) check(out.has(s), `${where}: courses names ${s}, which is not a course of this park`);
			slugs = e.courses;
		}
		for (const s of slugs) /** @type {CourseClosure[]} */ (out.get(s)).push(closure);
	});
	for (const [slug, own] of out) {
		check(own.length <= MAX_CLOSURES, `${slug}: ${own.length} seasonal closures, over the ${MAX_CLOSURES} the database allows`);
		check(!closedAllYear(own), `${slug}: its yearly seasonal closures cover every day of the year; that is a closed course, not a season`);
	}
	return out;
}

/**
 * Whether a course's yearly seasons, together, leave no day of a common year
 * open (the database would find no first open day).
 *
 * @param {CourseClosure[]} closures
 */
export function closedAllYear(closures) {
	const yearly = closures.filter((c) => closureDateForm(c.reopens_on) === 'yearly');
	if (yearly.length === 0) return false;
	for (let month = 1; month <= 12; month++) {
		for (let day = 1; day <= DAYS_IN_MONTH[month - 1]; day++) {
			const md = `${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
			const inside = yearly.some((c) => {
				const from = /** @type {string} */ (c.closed_from);
				const to = /** @type {string} */ (c.reopens_on);
				return from < to ? md >= from && md < to : md >= from || md < to;
			});
			if (!inside) return false;
		}
	}
	return true;
}
