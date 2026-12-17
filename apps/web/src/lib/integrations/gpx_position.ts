// Where a GPX point is: the one read of its `lat` / `lon`, for the points that
// draw a line and the ones that become course markers.

/**
 * Whether a parsed pair is a place. Finite is not enough: `lat="1e308"`
 * clears every NaN check and then overflows the haversine to NaN, so the
 * route saves with a NaN distance. GPX's `latitudeType`, the KML spec and
 * RFC 7946 all bound latitude to ±90 and longitude to ±180, so a value
 * outside that is a malformed file, not a coordinate. Same bound as the Dart
 * twin's `_isUsableLat` / `_isUsableLng` in packages/gpx_parser.
 */
export function isUsableLatLng(lat: number, lng: number): boolean {
	return (
		Number.isFinite(lat) &&
		Number.isFinite(lng) &&
		Math.abs(lat) <= 90 &&
		Math.abs(lng) <= 180
	);
}

/**
 * Validate a GPX `lat`/`lon` attribute pair. Returns `null` for a
 * missing or non-numeric coordinate so the caller can skip the point —
 * matching the TCX / KML paths and the Dart twin. The old code coerced
 * a missing attribute to `0`, inserting a phantom (0,0) "null island"
 * waypoint that added ~8,600 km of bogus distance into and out of the
 * Gulf of Guinea.
 */
export function validLatLon(
	latAttr: string | null | undefined,
	lonAttr: string | null | undefined,
): { lat: number; lng: number } | null {
	const lat = parseFloat(latAttr ?? '');
	const lng = parseFloat(lonAttr ?? '');
	if (!isUsableLatLng(lat, lng)) return null;
	return { lat, lng };
}

/** A GPX point element's position, or `null` when it names no place. */
export function gpxPosition(el: {
	getAttribute(name: string): string | null;
}): { lat: number; lng: number } | null {
	return validLatLon(el.getAttribute('lat'), el.getAttribute('lon'));
}
