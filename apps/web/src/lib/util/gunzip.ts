import { countingStream, MAX_MEMBER_BYTES, ZipTooLargeError } from '../core/unpack_limit';

/// Gunzip a Blob using the browser-native `DecompressionStream`. Throws
/// `ZipTooLargeError` for one that unpacks past `maxBytes`, and the browser's
/// own error for one that is not whole gzip.
export async function gunzip(blob: Blob, maxBytes: number = MAX_MEMBER_BYTES): Promise<Blob> {
	let refusal: ZipTooLargeError | null = null;
	try {
		const stream = new Response(await blob.arrayBuffer())
			.body!.pipeThrough(new DecompressionStream('gzip'))
			.pipeThrough(
				countingStream((held) => {
					if (held <= maxBytes) return;
					refusal = ZipTooLargeError.member(maxBytes);
					throw refusal;
				}),
			);
		return await new Response(stream).blob();
	} catch (err) {
		throw refusal ?? err;
	}
}

/// `gunzip` for a member that may be corrupt: `null` then, so callers can
/// degrade gracefully instead of dropping the work item. Throws
/// `ZipTooLargeError` and nothing else.
///
/// Modern Strava exports gzip the inner GPX/TCX (`.gpx.gz`). On a corrupt
/// member the import must still persist the row trackless rather than
/// silently skip it while the caller counts it as imported (the
/// phantom-import bug — persona round-5 theme F / intermediate).
export async function gunzipBlob(blob: Blob, maxBytes: number = MAX_MEMBER_BYTES): Promise<Blob | null> {
	try {
		return await gunzip(blob, maxBytes);
	} catch (err) {
		if (err instanceof ZipTooLargeError) throw err;
		return null;
	}
}
