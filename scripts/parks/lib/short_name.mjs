// A park course's short name: what a chip or a one-line row shows where the
// full name ("Deep Run Park, 10 km (2 laps)") does not fit. One rule, from the
// course's own name and its race distance, with `short_name` in park.json as
// the explicit override where the rule reads badly, runs past the cap or two
// courses of one park would share a name.

export const SHORT_NAME_MAX = 32;

/** @type {Record<string, string>} */
export const DISTANCE_LABELS = {
	'5k': '5K',
	'10k': '10K',
	'15k': '15K',
	half: 'Half',
	marathon: 'Marathon',
	'50k': '50K',
	'50mi': '50 Mile',
	'100k': '100K',
};

const LAPS_NOTE = /\s*\(\d+ laps\)$/;
const DISTANCE_PHRASE = /,?\s+(\d+ (km|miles?)|half[- ]marathon( distance)?|marathon( distance)?)$/i;
const DESIGNATION =
	/\s+(National (Park|Wildlife Refuge|Recreation Area|Historical Park|Battlefield( Park)?|Monument|Forest|Preserve)|State (Park|Forest)|Regional Park|County Park|Park)$/;

/**
 * The place a course name states before its distance: the lap note and the
 * distance phrase come off the end, "X National Park, Y" keeps Y, and a
 * trailing designation ("State Park", "Park") is dropped.
 *
 * @param {string} name
 */
export function coursePlace(name) {
	const stem = name.replace(LAPS_NOTE, '').replace(DISTANCE_PHRASE, '').trim();
	const area = stem.match(/^.+? National Park, (.+)$/);
	if (area) return area[1];
	return stem.replace(DESIGNATION, '');
}

/**
 * @param {{ slug: string, name: string, race_distance?: string, short_name?: string }} course
 * @returns {string}
 */
export function courseShortName(course) {
	if (course.short_name !== undefined) return course.short_name;
	if (course.race_distance === undefined) return course.name;
	const label = DISTANCE_LABELS[course.race_distance];
	if (label === undefined) throw new Error(`${course.slug}: no short-name label for race distance ${course.race_distance}`);
	return `${coursePlace(course.name)} ${label}`;
}

/**
 * Short names for every course of one park, keyed by slug. Throws when one is
 * empty, untrimmed, over the cap or shared by two courses of the park.
 *
 * @param {{ slug: string, name: string, race_distance?: string, short_name?: string }[]} courses
 * @returns {Map<string, string>}
 */
export function parkShortNames(courses) {
	/** @type {Map<string, string>} */
	const bySlug = new Map();
	/** @type {Map<string, string>} */
	const taken = new Map();
	for (const course of courses) {
		const short = courseShortName(course);
		if (typeof short !== 'string' || short.length === 0 || short !== short.trim() || /\s{2,}/.test(short)) {
			throw new Error(`${course.slug}: short name ${JSON.stringify(short)} must be non-empty, trimmed and single-spaced`);
		}
		if (short.length > SHORT_NAME_MAX) {
			throw new Error(
				`${course.slug}: short name ${JSON.stringify(short)} is ${short.length} characters, over ${SHORT_NAME_MAX}; set "short_name" on the course in park.json`,
			);
		}
		const key = short.toLowerCase();
		const other = taken.get(key);
		if (other !== undefined) {
			throw new Error(
				`${course.slug}: short name ${JSON.stringify(short)} is also ${other}'s; set "short_name" on one of them in park.json`,
			);
		}
		taken.set(key, course.slug);
		bySlug.set(course.slug, short);
	}
	return bySlug;
}
