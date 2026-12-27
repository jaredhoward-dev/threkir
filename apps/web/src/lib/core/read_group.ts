/**
 * Reads made together whose failures must not take each other down. A read that
 * answered resolves to `{ value }`, so an answer of null stays apart from a
 * failed read, which resolves to null and leaves the first error in `failure`
 * (decisions § 3416).
 */
export function readGroup() {
	let failure: unknown = null;
	return {
		get failure(): unknown {
			return failure;
		},
		async read<T>(pending: Promise<T>): Promise<{ value: T } | null> {
			try {
				return { value: await pending };
			} catch (e) {
				failure ??= e ?? new Error('read failed');
				return null;
			}
		}
	};
}
