/**
 * The reopening day of a seasonal course, for its status line (decisions
 * § 2660). `season_reopens_on` is a park-local calendar day, so it is read and
 * formatted at UTC midnight: formatting it in the reader's zone would show the
 * day before to anyone west of UTC. Null unless the course is seasonal and has
 * a well-formed day.
 */
export function seasonReopensLabel(
	course: { status: string; season_reopens_on: string | null } | null | undefined,
	locale: string | undefined,
): string | null {
	if (course?.status !== 'seasonal' || !course.season_reopens_on) return null;
	if (!/^\d{4}-\d{2}-\d{2}$/.test(course.season_reopens_on)) return null;
	const day = new Date(`${course.season_reopens_on}T00:00:00Z`);
	if (Number.isNaN(day.getTime())) return null;
	return day.toLocaleDateString(locale, { dateStyle: 'medium', timeZone: 'UTC' });
}
