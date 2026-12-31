/// `bytes`, a zip, with the central directory declaring `size` for `path`: a
/// member too large to open, without a test having to build one.
export function declaringSize(bytes: Uint8Array, path: string, size: number): Uint8Array<ArrayBuffer> {
	const out = new Uint8Array(bytes);
	const view = new DataView(out.buffer);
	for (let i = 0; i + 46 <= out.length; i++) {
		if (view.getUint32(i, true) !== 0x02014b50) continue;
		const name = new TextDecoder().decode(out.subarray(i + 46, i + 46 + view.getUint16(i + 28, true)));
		if (name === path) view.setUint32(i + 24, size, true);
	}
	return out;
}
