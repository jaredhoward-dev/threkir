/// One browser's tabs share one settings queue in `localStorage`, so the
/// drain and every send run under a Web Locks lock per user: one tab sends at
/// a time, and each reads the queue again once it holds the lock. Without the
/// API the caller's own in-tab order is all there is, as before.

interface LockManagerLike {
	request<T>(name: string, task: () => Promise<T>): Promise<T>;
}

export function settingsQueueLockName(userId: string): string {
	return `threkir-settings-queue-${userId}`;
}

function lockManager(): LockManagerLike | null {
	if (typeof navigator === 'undefined') return null;
	return (navigator as { locks?: LockManagerLike }).locks ?? null;
}

export async function underSettingsLock<T>(userId: string, task: () => Promise<T>): Promise<T> {
	const locks = lockManager();
	if (locks === null) return task();
	let started = false;
	const run = (): Promise<T> => {
		started = true;
		return task();
	};
	try {
		return await locks.request(settingsQueueLockName(userId), run);
	} catch (err) {
		// The request itself can be refused (an opaque origin, a document
		// being torn down). A task that ran owns its own failure.
		if (started) throw err;
		return task();
	}
}
