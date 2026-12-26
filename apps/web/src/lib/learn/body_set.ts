/// Which languages' guide bodies this tab holds. A language is one chunk of
/// every guide's body, fetched the first time a guide is read in it: callers
/// that ask while it is in flight share the request, a loaded language is kept
/// for the tab, and a failed one is kept only as a failure, so the next ask
/// tries again. Pure: `bodies.svelte.ts` binds it to the built chunks.

export type GuideBodies<C> = Readonly<Record<string, C>>;
export type BodyLoaders<C> = Readonly<Record<string, () => Promise<GuideBodies<C>>>>;

export class GuideBodySet<C> {
	readonly #loaders: BodyLoaders<C>;
	readonly #onChange: () => void;
	readonly #onError: (locale: string, e: unknown) => void;
	readonly #loaded = new Map<string, GuideBodies<C>>();
	readonly #pending = new Map<string, Promise<boolean>>();
	readonly #failed = new Set<string>();

	constructor(options: {
		loaders: BodyLoaders<C>;
		onChange: () => void;
		onError: (locale: string, e: unknown) => void;
	}) {
		this.#loaders = options.loaders;
		this.#onChange = options.onChange;
		this.#onError = options.onError;
	}

	body(slug: string, locale: string): C | null {
		return this.#loaded.get(locale)?.[slug] ?? null;
	}

	failed(locale: string): boolean {
		return this.#failed.has(locale);
	}

	/// Resolves to whether `locale`'s bodies are there. Never rejects.
	load(locale: string): Promise<boolean> {
		if (this.#loaded.has(locale)) return Promise.resolve(true);
		const inFlight = this.#pending.get(locale);
		if (inFlight) return inFlight;
		const request = Promise.resolve()
			.then(() => {
				const load = this.#loaders[locale];
				if (!load) throw new Error(`no guide bodies in ${locale}`);
				return load();
			})
			.then(
				(bodies) => {
					this.#loaded.set(locale, bodies);
					this.#failed.delete(locale);
					return true;
				},
				(e: unknown) => {
					this.#failed.add(locale);
					this.#onError(locale, e);
					return false;
				},
			)
			.finally(() => {
				this.#pending.delete(locale);
				this.#onChange();
			});
		this.#pending.set(locale, request);
		return request;
	}

	/// `locale`'s bodies, or English when they cannot be had. Resolves to
	/// whether `locale`'s own are there.
	async loadOrEnglish(locale: string, english: string): Promise<boolean> {
		if (await this.load(locale)) return true;
		if (locale !== english) await this.load(english);
		return false;
	}
}
