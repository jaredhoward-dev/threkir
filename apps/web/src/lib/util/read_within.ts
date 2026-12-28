/// How long a page waits for a read before treating it as failed. The phone's
/// `kBackendLoadTimeout` is the same.
export const READ_WAIT_MS = 15_000;

/// The answer of [read], or a rejection once [ms] have passed without one, so
/// a control that waits for a read is never held back by a connection that
/// hangs. An answer that comes later is dropped.
export async function readWithin<T>(read: Promise<T>, ms: number = READ_WAIT_MS): Promise<T> {
	let timer: ReturnType<typeof setTimeout> | undefined;
	const late = new Promise<never>((_, reject) => {
		timer = setTimeout(() => reject(new Error(`no answer within ${ms} ms`)), ms);
	});
	try {
		return await Promise.race([read, late]);
	} finally {
		clearTimeout(timer);
	}
}
