/// How much one packed file may unpack to, for zip members and gzipped tracks
/// alike. Apart from `zip_archive.ts` so that reading a track loads no zip
/// library.

import { AppError } from './app_error';

export const MIB = 1024 * 1024;

/// The most one file may unpack to. A TCX, the most verbose activity file, is
/// about 710 bytes a point as Garmin writes it, so one recorded every second
/// for 112 hours, the Moab 240's cutoff, is 273 MB.
export const MAX_MEMBER_BYTES = 320 * MIB;

/// `message` says "too large", which is how `classifyImportFailure` files it.
export class ZipTooLargeError extends AppError {
	static member(limit: number): ZipTooLargeError {
		const mb = Math.round(limit / MIB);
		return new ZipTooLargeError('importZip.fileTooLarge', {
			params: { limit: mb },
			message: `File too large: it unpacks to more than ${mb} MB`,
		});
	}

	static archive(): ZipTooLargeError {
		return new ZipTooLargeError('importZip.archiveTooLarge', {
			message: 'Archive too large: it unpacks to more than can be read',
		});
	}
}

/// Passes bytes through, telling `check` how many have come so far before each
/// chunk goes on. A `check` that throws ends the stream there.
export function countingStream(check: (held: number) => void): TransformStream<Uint8Array, Uint8Array<ArrayBuffer>> {
	let held = 0;
	return new TransformStream({
		transform(chunk, controller) {
			held += chunk.length;
			check(held);
			controller.enqueue(chunk as Uint8Array<ArrayBuffer>);
		},
	});
}
