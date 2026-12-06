/// Whether a rest countdown at [secondsLeft] is worth a spoken update: each
/// whole minute, then 30, 10 and 5 seconds. The visible clock changes every
/// second, so it cannot be a live region, which a screen reader would read on
/// every tick over the rest of the page (#1374 A11Y-2). The mobile recorder's
/// race countdown speaks at the same short-range marks
/// (`isCountdownAnnouncementMark` in `a11y_announce.dart`).
export function isRestAnnouncementMark(secondsLeft: number): boolean {
	if (secondsLeft <= 0) return false;
	if (secondsLeft === 30 || secondsLeft === 10 || secondsLeft === 5) return true;
	return secondsLeft % 60 === 0;
}
