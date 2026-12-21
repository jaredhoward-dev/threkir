/// A connected app picks its own name when it registers, so the name is text a
/// stranger wrote. Every place that shows it, or hands it to the Coach, reads
/// it through here: control, zero-width and text-direction characters are
/// removed, runs of space become one, and it is cut to 60 characters.
export const CLIENT_NAME_MAX = 60;

export function clientDisplayName(raw: string | null | undefined): string | null {
	const clean = (raw ?? '')
		.replace(/[\s\p{Zl}\p{Zp}]+/gu, ' ')
		.replace(/[\p{Cc}\p{Cf}\p{Co}\p{Cs}]/gu, '')
		.trim();
	const chars = [...clean];
	const name = chars.length > CLIENT_NAME_MAX ? `${chars.slice(0, CLIENT_NAME_MAX - 1).join('').trimEnd()}…` : clean;
	return name || null;
}
