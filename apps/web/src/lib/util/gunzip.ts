import { countingStream, MAX_MEMBER_BYTES, ZipTooLargeError } from '../core/zip_archive';

/// Gunzip a Blob using the browser-native `DecompressionStream` — no new
/// dependency. Returns `null` when decompression fails, so callers can degrade
/// gracefully instead of dropping the work item. Throws `ZipTooLargeError`, and
/// nothing else, for one that unpacks past `maxBytes`.
///
/// Modern Strava exports gzip the inner GPX/TCX (`.gpx.gz`). On a corrupt
/// member the import must still persist the row trackless rather than
/// silently skip it while the caller counts it as imported (the
/// phantom-import bug — persona round-5 theme F / intermediate).
export async function gunzipBlob(blob: Blob, maxBytes: number = MAX_MEMBER_BYTES): Promise<Blob | null> {
	let refusal: ZipTooLargeError | null = null;
	try {
		const buf = await blob.arrayBuffer();
		const stream = new Response(buf)
			.body!.pipeThrough(new DecompressionStream('gzip'))
			.pipeThrough(
				countingStream((held) => {
					if (held <= maxBytes) return;
					refusal = ZipTooLargeError.member(maxBytes);
					throw refusal;
				}),
			);
		return await new Response(stream).blob();
	} catch (_) {
		if (refusal !== null) throw refusal;
		return null;
	}
}
