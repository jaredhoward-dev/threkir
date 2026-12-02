/// Puts each listed course's park beside it, from the parks read once by
/// `fetchParks`, instead of embedding the park row in every course of the read
/// (decisions § 2733). A course whose park is not among `parks` is dropped:
/// RLS hides a pulled park, and a course shown without its park would link to
/// a page that is not there. Each course carries the same park object, so a
/// park with many courses is held once.
export function joinCourseParks<C extends { park_id: string }, P extends { id: string }>(
	courses: readonly C[],
	parks: readonly P[],
): (C & { park: P })[] {
	const byId = new Map(parks.map((p) => [p.id, p]));
	return courses.flatMap((c) => {
		const park = byId.get(c.park_id);
		return park ? [{ ...c, park }] : [];
	});
}
