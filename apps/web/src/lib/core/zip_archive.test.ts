// Invocation: npx tsx --test src/lib/core/zip_archive.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { gzipSync } from 'node:zlib';
import JSZip from 'jszip';

import { countingStream, MAX_MEMBER_BYTES, ZipTooLargeError } from './unpack_limit';
import { blobOf, MIN_ARCHIVE_BYTES, openZip, Unpacked } from './zip_archive';
import { classifyImportFailure } from '../integrations/import_failures';

async function fixture(): Promise<Uint8Array> {
	const inner = new JSZip();
	inner.file('activity.fit', new Uint8Array([14, 16, 1, 2]));
	const zip = new JSZip();
	zip.folder('activities');
	zip.file('activities.csv', 'Activity ID,Activity Name\n1,Morning Run — café\n');
	zip.file('activities/1.gpx', '<gpx/>');
	zip.file('activities/2.zip', await inner.generateAsync({ type: 'uint8array' }));
	return zip.generateAsync({ type: 'uint8array', compression: 'DEFLATE' });
}

test('lists file members only, and reads them as text, bytes and a blob', async () => {
	const zip = await openZip(await fixture());
	assert.deepEqual([...zip.paths].sort(), ['activities.csv', 'activities/1.gpx', 'activities/2.zip']);
	assert.equal(zip.has('activities/'), false, 'a directory entry is not a member');
	assert.equal(await zip.text('activities.csv'), 'Activity ID,Activity Name\n1,Morning Run — café\n');
	assert.equal(await (await zip.blob('activities/1.gpx'))!.text(), '<gpx/>');
	const inner = await openZip((await zip.blob('activities/2.zip'))!);
	assert.deepEqual(await inner.bytes('activity.fit'), new Uint8Array([14, 16, 1, 2]));
});

test('reads the same archive from a Blob and an ArrayBuffer', async () => {
	const bytes = await fixture();
	const copy = new Uint8Array(bytes);
	for (const input of [new Blob([copy]), copy.buffer]) {
		assert.equal((await (await openZip(input)).text('activities/1.gpx')), '<gpx/>');
	}
});

test('a missing member reads as null in every form', async () => {
	const zip = await openZip(await fixture());
	assert.equal(zip.has('nope.json'), false);
	assert.equal(await zip.text('nope.json'), null);
	assert.equal(await zip.bytes('nope.json'), null);
	assert.equal(await zip.blob('nope.json'), null);
});

async function backslashFixture(): Promise<Uint8Array> {
	const zip = new JSZip();
	zip.file('export_1\\', '');
	zip.file('export_1\\activities.csv', 'Activity ID\n1\n');
	zip.file('export_1\\activities\\1.gpx', '<gpx/>');
	zip.file('export_1/media/a.jpg', 'a');
	return zip.generateAsync({ type: 'uint8array' });
}

test('backslash member names are listed with slashes, and a folder written that way is no member', async () => {
	const zip = await openZip(await backslashFixture());
	assert.deepEqual([...zip.paths].sort(), [
		'export_1/activities.csv',
		'export_1/activities/1.gpx',
		'export_1/media/a.jpg',
	]);
	assert.equal(zip.has('export_1/'), false);
});

test('a backslash-named member is found by either spelling, in every form', async () => {
	const zip = await openZip(await backslashFixture());
	for (const path of ['export_1/activities/1.gpx', 'export_1\\activities\\1.gpx', 'export_1\\activities/1.gpx']) {
		assert.equal(zip.has(path), true, path);
		assert.equal(await zip.text(path), '<gpx/>', path);
		assert.deepEqual(await zip.bytes(path), new TextEncoder().encode('<gpx/>'), path);
		assert.equal(await (await zip.blob(path))!.text(), '<gpx/>', path);
	}
	assert.equal(zip.has('export_1\\media\\a.jpg'), true, 'a slash-named member asked for with backslashes');
});

test('two members whose names differ only by separator are one path, and the first is read', async () => {
	const zip = new JSZip();
	zip.file('a/b.txt', 'first');
	zip.file('a\\b.txt', 'second');
	const archive = await openZip(await zip.generateAsync({ type: 'uint8array' }));
	assert.deepEqual(archive.paths, ['a/b.txt']);
	assert.equal(await archive.text('a\\b.txt'), 'first');
});

test('input that is not a zip rejects', async () => {
	await assert.rejects(openZip(new TextEncoder().encode('not a zip at all')));
});

const zeros = (n: number) => new Uint8Array(n);

/// The archive with every size it declares for its members' contents set to 1.
function understated(bytes: Uint8Array): Uint8Array {
	const out = bytes.slice();
	const view = new DataView(out.buffer);
	for (let i = 0; i + 4 <= out.length; i++) {
		const sig = view.getUint32(i, true);
		if (sig === 0x04034b50) view.setUint32(i + 22, 1, true);
		if (sig === 0x02014b50) view.setUint32(i + 24, 1, true);
	}
	return out;
}

async function deflated(files: Record<string, Uint8Array>): Promise<Uint8Array> {
	const zip = new JSZip();
	for (const [path, body] of Object.entries(files)) zip.file(path, body);
	return zip.generateAsync({ type: 'uint8array', compression: 'DEFLATE' });
}

const tooLarge = (key: string) => (err: unknown) => {
	assert.ok(err instanceof ZipTooLargeError, String(err));
	assert.equal(err.key, key);
	assert.equal(classifyImportFailure(err).reason, 'too_large');
	return true;
};

test('a member past the limit is refused in every form, and the others are still read', async () => {
	const zip = await openZip(await deflated({ 'big.gpx': zeros(200_001), 'fits.gpx': zeros(200_000) }), { memberBytes: 200_000 });
	for (const read of [zip.text, zip.bytes, zip.blob]) {
		await assert.rejects(read('big.gpx'), tooLarge('importZip.fileTooLarge'));
		assert.notEqual(await read('fits.gpx'), null);
	}
});

test('a member that declares less than it holds is not read past what it declares', async () => {
	const zip = await openZip(understated(await deflated({ 'big.gpx': zeros(5_000_000) })), { memberBytes: 200_000 });
	assert.equal(zip.size('big.gpx'), 1);
	await assert.rejects(zip.blob('big.gpx'), /Invalid uncompressed size|too large/);
});

test('what comes out is counted before it goes on, whatever was declared', async () => {
	const passed: number[] = [];
	const source = new Blob([zeros(300_000)]).stream().pipeThrough(
		countingStream((held) => {
			if (held > 200_000) throw ZipTooLargeError.member(200_000);
			passed.push(held);
		}),
	);
	await assert.rejects(new Response(source).blob(), ZipTooLargeError);
	assert.ok(passed.every((held) => held <= 200_000));
});

/// An entry that writes `chunks` pieces of 50,000 bytes, whatever it declares,
/// which zip.js itself would stop: the limit has to hold without that.
function writing(chunks: number, declared: number) {
	const entry = {
		uncompressedSize: declared,
		written: 0,
		async getData(into: WritableStream<Uint8Array>) {
			const writer = into.getWriter();
			for (; entry.written < chunks; entry.written++) await writer.write(zeros(50_000));
			await writer.close();
		},
	};
	return entry;
}

test('a member that goes on past what it declares is stopped at the limit', async () => {
	const over = writing(1000, 1);
	await assert.rejects(blobOf(over, 200_000, new Unpacked(1e9)), tooLarge('importZip.fileTooLarge'));
	assert.ok(over.written < 10, `${over.written} pieces were written`);
	assert.equal((await blobOf(writing(4, 1), 200_000, new Unpacked(1e9))).size, 200_000);
});

test('and at the limit of the archive, which what it wrote has used up', async () => {
	const unpacked = new Unpacked(200_000);
	await blobOf(writing(2, 1), 1e9, unpacked);
	const over = writing(1000, 1);
	await assert.rejects(blobOf(over, 1e9, unpacked), tooLarge('importZip.archiveTooLarge'));
	assert.ok(over.written < 10, `${over.written} pieces were written`);
	await assert.rejects(blobOf(writing(1, 1), 1e9, unpacked), tooLarge('importZip.archiveTooLarge'));
});

test('the archive has a limit of its own, which reading a member again does not use up', async () => {
	const zip = await openZip(await deflated({ a: zeros(60_000), b: zeros(60_000), c: zeros(30_000) }), { archiveBytes: 100_000 });
	for (let i = 0; i < 3; i++) assert.equal((await zip.bytes('a'))!.length, 60_000);
	await assert.rejects(zip.bytes('b'), tooLarge('importZip.archiveTooLarge'));
	assert.equal((await zip.bytes('c'))!.length, 30_000, 'one that still fits is read');
});

test('a wrapped zip is read against what is left of the limit of the one that holds it', async () => {
	const inner = await deflated({ 'a.gpx': zeros(60_000), 'b.gpx': zeros(60_000) });
	const zip = await openZip(await deflated({ 'one.zip': inner, 'two.zip': inner }), { archiveBytes: 130_000, memberBytes: 100_000 });
	const one = (await zip.nested('one.zip'))!;
	assert.equal((await one.bytes('a.gpx'))!.length, 60_000);
	assert.equal((await one.bytes('b.gpx'))!.length, 60_000);
	const two = (await zip.nested('two.zip'))!;
	await assert.rejects(two.bytes('a.gpx'), tooLarge('importZip.archiveTooLarge'));
	assert.equal(await zip.nested('none.zip'), null);
});

test('a gzipped member spends the limit of the archive by what it unpacks to, once', async () => {
	const packed = gzipSync(zeros(60_000));
	const bytes = await deflated({ 'a.gz': packed, 'b.gz': packed, 'bad.gz': zeros(10) });
	const zip = await openZip(bytes, { archiveBytes: 100_000 });
	for (let i = 0; i < 3; i++) assert.equal((await zip.gunzipped('a.gz'))!.size, 60_000);
	assert.equal(await zip.gunzipped('bad.gz'), null);
	assert.equal(await zip.gunzipped('none.gz'), null);
	await assert.rejects(zip.gunzipped('b.gz'), tooLarge('importZip.archiveTooLarge'));
	const small = await openZip(bytes, { memberBytes: 50_000 });
	await assert.rejects(small.gunzipped('a.gz'), tooLarge('importZip.fileTooLarge'));
});

test('the limits hold the longest race recorded every second, and a small archive of text', () => {
	const pointsIn112Hours = 112 * 3600;
	assert.ok(pointsIn112Hours * 710 < MAX_MEMBER_BYTES);
	assert.ok(MIN_ARCHIVE_BYTES >= 3 * MAX_MEMBER_BYTES);
});

test('no shipped module imports JSZip: zip reads go through openZip', () => {
	const src = resolve(import.meta.dirname, '../..');
	const offenders = (readdirSync(src, { recursive: true }) as string[])
		.filter((f) => /\.(ts|svelte)$/.test(f) && !/\.test\.ts$/.test(f))
		.filter((f) => /from ['"]jszip['"]|import\(['"]jszip['"]\)/.test(readFileSync(resolve(src, f), 'utf-8')));
	assert.deepEqual(offenders, [], 'read zips with openZip (core/zip_archive.ts)');
	const pkg = JSON.parse(readFileSync(resolve(src, '../package.json'), 'utf-8'));
	assert.equal(pkg.dependencies.jszip, undefined, 'jszip is a test-fixture devDependency only');
});
