/// A zip archive opened once and read by member path, on zip.js: the one zip
/// library the web bundle ships. The backup writer already used zip.js's
/// `ZipWriter`, so reading through it too keeps a second zip library (JSZip,
/// 28 KB gzipped) out of the code every reader downloads.
///
/// A missing member reads as null rather than throwing, so each caller decides
/// what an absent file means for its format.
///
/// Member paths are compared with `/` as the only separator. The zip format
/// asks for `/`, but some Windows tools write `\`, which would turn every
/// folder into part of one flat file name. A path is normalised when it is
/// listed and again when it is looked up, so either spelling finds the member.
///
/// Deflate packs up to about a thousand to one, so a small zip can unpack to
/// more than a tab can hold. What comes out is counted as it is inflated, and a
/// member past its limit, or an archive past its own, throws `ZipTooLargeError`
/// for that member alone. The size the zip declares only refuses sooner; zip.js
/// ends a member that grows past the size it declares.

import { BlobReader, Uint8ArrayReader, ZipReader, type FileEntry } from '@zip.js/zip.js';

import { gunzipBlob } from '../util/gunzip';
import { countingStream, MAX_MEMBER_BYTES, MIB, ZipTooLargeError } from './unpack_limit';

/// The most everything read from one archive may unpack to, wrapped zips
/// included: this many times the archive's own size, and never less than the
/// floor. GPX and TCX pack about 12 to one, a treadmill TCX about 40, FIT and
/// photos hardly at all.
export const MAX_ARCHIVE_RATIO = 64;
export const MIN_ARCHIVE_BYTES = 1024 * MIB;

/// A zip inside a zip is itself packed, so it unpacks to about its own size.
const MAX_WRAPPED_RATIO = 4;
const MIN_WRAPPED_BYTES = 1024 * MIB;

export interface ZipArchive {
	/** Every file member's path in archive order, `/`-separated; directory entries are left out. */
	readonly paths: readonly string[];
	has(path: string): boolean;
	/** The uncompressed size the zip declares for a member, in bytes; null when it is missing. */
	size(path: string): number | null;
	/** The first `maxBytes` of a member, inflating little past them; null when it is missing. */
	head(path: string, maxBytes: number): Promise<Uint8Array | null>;
	text(path: string): Promise<string | null>;
	bytes(path: string): Promise<Uint8Array | null>;
	blob(path: string): Promise<Blob | null>;
	/** A gzipped member, unpacked; it counts towards this archive's limit packed and unpacked. Null when it is missing or not whole gzip. */
	gunzipped(path: string): Promise<Blob | null>;
	/** A zip held in this one, read against what is left of this one's limit; null when it is missing. */
	nested(path: string): Promise<ZipArchive | null>;
}

export interface ZipLimits {
	memberBytes?: number;
	archiveBytes?: number;
}

type UnpackedEntry = Pick<FileEntry, 'uncompressedSize'> & {
	getData(into: WritableStream<Uint8Array>): Promise<unknown>;
};

/// What an archive has unpacked to so far. Reading a member again is not
/// counted again.
export class Unpacked {
	private readonly byMember = new Map<UnpackedEntry, number>();
	private total = 0;

	constructor(private readonly limit: number) {}

	/// Whether the archive is still inside its limit once `entry` holds `bytes`.
	admits(entry: UnpackedEntry, bytes: number): boolean {
		return this.total + Math.max(0, bytes - (this.byMember.get(entry) ?? 0)) <= this.limit;
	}

	note(entry: UnpackedEntry, bytes: number): void {
		const before = this.byMember.get(entry) ?? 0;
		if (bytes <= before) return;
		this.byMember.set(entry, bytes);
		this.total += bytes - before;
	}
}

/// Reads the central directory and nothing else; each member is inflated when
/// it is asked for. Rejects when the input is not a zip.
export async function openZip(input: Blob | Uint8Array | ArrayBuffer, limits: ZipLimits = {}): Promise<ZipArchive> {
	const size = input instanceof Blob ? input.size : input.byteLength;
	const archiveBytes = limits.archiveBytes ?? Math.max(MIN_ARCHIVE_BYTES, size * MAX_ARCHIVE_RATIO);
	return open(input, limits.memberBytes ?? MAX_MEMBER_BYTES, new Unpacked(archiveBytes));
}

async function open(input: Blob | Uint8Array | ArrayBuffer, memberBytes: number, unpacked: Unpacked): Promise<ZipArchive> {
	const reader =
		input instanceof Blob
			? new BlobReader(input)
			: new Uint8ArrayReader(input instanceof Uint8Array ? input : new Uint8Array(input));
	const entries = await new ZipReader(reader).getEntries();
	const files = new Map<string, FileEntry>();
	for (const entry of entries) {
		const path = withSlashes(entry.filename);
		if (!entry.directory && !path.endsWith('/') && !files.has(path)) files.set(path, entry);
	}
	const read = async <T>(path: string, get: (entry: FileEntry) => Promise<T>): Promise<T | null> => {
		const entry = files.get(withSlashes(path));
		return entry ? get(entry) : null;
	};
	const whole = (e: FileEntry) => blobOf(e, memberBytes, unpacked);
	return {
		paths: [...files.keys()],
		has: (path) => files.has(withSlashes(path)),
		size: (path) => files.get(withSlashes(path))?.uncompressedSize ?? null,
		head: (path, maxBytes) => read(path, (e) => headOf(e, maxBytes)),
		text: (path) => read(path, async (e) => (await whole(e)).text()),
		bytes: (path) => read(path, async (e) => new Uint8Array(await (await whole(e)).arrayBuffer())),
		blob: (path) => read(path, whole),
		gunzipped: (path) =>
			read(path, async (e) => {
				const packed = await whole(e);
				return gunzipBlob(packed, memberBytes, (held) => {
					const admitted = unpacked.admits(e, packed.size + held);
					unpacked.note(e, packed.size + held);
					if (!admitted) throw ZipTooLargeError.archive();
				});
			}),
		nested: (path) =>
			read(path, async (e) => {
				const wrapped = Math.max(MIN_WRAPPED_BYTES, e.compressedSize * MAX_WRAPPED_RATIO);
				return open(await blobOf(e, wrapped, unpacked), memberBytes, unpacked);
			}),
	};
}

/// Exported for the test that writes past what an entry declares.
export async function blobOf(entry: UnpackedEntry, maxBytes: number, unpacked: Unpacked): Promise<Blob> {
	if (entry.uncompressedSize > maxBytes) throw ZipTooLargeError.member(maxBytes);
	if (!unpacked.admits(entry, entry.uncompressedSize)) throw ZipTooLargeError.archive();
	let refusal: ZipTooLargeError | null = null;
	const { readable, writable } = countingStream((held) => {
		if (held > maxBytes) refusal = ZipTooLargeError.member(maxBytes);
		else if (!unpacked.admits(entry, held)) refusal = ZipTooLargeError.archive();
		unpacked.note(entry, held);
		if (refusal !== null) throw refusal;
	});
	const blob = new Response(readable).blob();
	// Awaited below; when the inflate fails first, its own error is the one to throw.
	blob.catch(() => {});
	try {
		await entry.getData(writable);
		return await blob;
	} catch (err) {
		throw refusal ?? err;
	}
}

/// Stops the inflate once `maxBytes` are out, so a member that unpacks to
/// gigabytes costs what its first chunks cost.
async function headOf(entry: FileEntry, maxBytes: number): Promise<Uint8Array> {
	const chunks: Uint8Array[] = [];
	let held = 0;
	const stop = new AbortController();
	const sink = new WritableStream<Uint8Array>({
		write(chunk) {
			chunks.push(chunk);
			held += chunk.length;
			if (held >= maxBytes) stop.abort();
		},
	});
	try {
		await entry.getData(sink, { signal: stop.signal });
	} catch (err) {
		if (!stop.signal.aborted) throw err;
	}
	const out = new Uint8Array(Math.min(held, maxBytes));
	let at = 0;
	for (const chunk of chunks) {
		if (at >= out.length) break;
		const part = chunk.subarray(0, out.length - at);
		out.set(part, at);
		at += part.length;
	}
	return out;
}

function withSlashes(path: string): string {
	return path.replaceAll('\\', '/');
}
