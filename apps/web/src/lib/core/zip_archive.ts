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

import {
	BlobReader,
	BlobWriter,
	TextWriter,
	Uint8ArrayReader,
	Uint8ArrayWriter,
	ZipReader,
	type FileEntry,
} from '@zip.js/zip.js';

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
}

/// Reads the central directory and nothing else; each member is inflated when
/// it is asked for. Rejects when the input is not a zip.
export async function openZip(input: Blob | Uint8Array | ArrayBuffer): Promise<ZipArchive> {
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
	return {
		paths: [...files.keys()],
		has: (path) => files.has(withSlashes(path)),
		size: (path) => files.get(withSlashes(path))?.uncompressedSize ?? null,
		head: (path, maxBytes) => read(path, (e) => headOf(e, maxBytes)),
		text: (path) => read(path, (e) => e.getData(new TextWriter())),
		bytes: (path) => read(path, (e) => e.getData(new Uint8ArrayWriter())),
		blob: (path) => read(path, (e) => e.getData(new BlobWriter())),
	};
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
