/// The id an archive photo is stored under: the same file on the same run
/// always gives the same one, so an import that was cut off between uploading
/// a photo and recording it does not add that photo twice when it is run again.
export async function stravaPhotoId(runId: string, archivePath: string): Promise<string> {
	const digest = new Uint8Array(
		await crypto.subtle.digest('SHA-256', new TextEncoder().encode(`${runId}\n${archivePath}`)),
	).slice(0, 16);
	// Version 8 (caller-defined) and the RFC 9562 variant bits.
	digest[6] = (digest[6] & 0x0f) | 0x80;
	digest[8] = (digest[8] & 0x3f) | 0x80;
	const hex = Array.from(digest, (b) => b.toString(16).padStart(2, '0')).join('');
	return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}
