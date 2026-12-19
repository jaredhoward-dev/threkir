/// Where an export's files sit inside the zip.
///
/// Strava puts `activities.csv` at the root. Unpacking the download and
/// zipping the folder again, which a Mac does for you when a browser has
/// already unpacked it, puts everything one folder down, and the paths the
/// csv names are still written from the export's own root.

/// The folder the export sits in: `''` at the root, `name/` one level down,
/// or null when the zip holds no export. `__MACOSX` is where a Mac keeps its
/// own copies of file attributes.
export function stravaArchiveRoot(paths: readonly string[]): string | null {
	if (paths.includes('activities.csv')) return '';
	const nested = paths.filter((p) => /^(?!__MACOSX\/)[^/]+\/activities\.csv$/.test(p));
	return nested.length === 1 ? nested[0].slice(0, -'activities.csv'.length) : null;
}
