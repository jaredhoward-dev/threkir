/// Fixed namespace for the ids of rows copied from another account's backup.
const COPY_NAMESPACE = 'c1f0f7c2-5d0f-5b0e-9a55-3a6f6f2f7d41';

/// The id a row from another account's backup gets in this one.
///
/// Its own id still belongs to that account, and the database refuses a second
/// row under it. Derived from the destination and the original rather than
/// drawn at random, so restoring the same file twice lands on the same copies.
/// A version-5 UUID, the same one `restoredCopyId` gives on the phone.
export async function restoredCopyId(userId: string, originalId: string): Promise<string> {
	const ns = Uint8Array.from(COPY_NAMESPACE.replace(/-/g, '').match(/../g)!, (h) => parseInt(h, 16));
	const name = new TextEncoder().encode(`${userId}/${originalId}`);
	const input = new Uint8Array(ns.length + name.length);
	input.set(ns);
	input.set(name, ns.length);
	const b = new Uint8Array(await crypto.subtle.digest('SHA-1', input)).slice(0, 16);
	b[6] = (b[6] & 0x0f) | 0x50;
	b[8] = (b[8] & 0x3f) | 0x80;
	const hex = Array.from(b, (n) => n.toString(16).padStart(2, '0')).join('');
	return [hex.slice(0, 8), hex.slice(8, 12), hex.slice(12, 16), hex.slice(16, 20), hex.slice(20)].join('-');
}
