type KeyedStore = Pick<Storage, 'length' | 'key' | 'removeItem'>;

/// Removes everything this browser keeps under an account's own keys, once the
/// server has confirmed the account deleted (decisions § 3177). Every such key
/// holds the user id, so a key added later is covered without a list here.
/// Each removal is tried on its own; the first failure is thrown at the end.
export function forgetAccount(store: KeyedStore, userId: string): void {
	if (!userId) return;
	const keys: string[] = [];
	for (let i = 0; i < store.length; i++) {
		const key = store.key(i);
		if (key?.includes(userId)) keys.push(key);
	}
	const failures: unknown[] = [];
	for (const key of keys) {
		try {
			store.removeItem(key);
		} catch (e) {
			failures.push(e);
		}
	}
	if (failures.length > 0) throw failures[0];
}
