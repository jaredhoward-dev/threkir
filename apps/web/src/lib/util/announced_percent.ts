/// The percentage a live region says for work that is `progress` (0 to 1) done:
/// quarters only, so a render is a few messages and not a hundred. Never 100,
/// because the finished line says that.
export function announcedPercent(progress: number): number {
	const quarters = Math.floor((Number.isFinite(progress) ? progress : 0) * 4);
	return Math.min(3, Math.max(0, quarters)) * 25;
}
