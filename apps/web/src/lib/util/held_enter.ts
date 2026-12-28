/// For the keydown of a button that moves on to the next thing and stays under
/// the focus (Skip, Complete, Move up). A browser clicks a focused button again
/// on every repeat of a held Enter, so one long press would act on several.
/// Space needs no guard: it clicks once, when it is released.
export function refuseHeldEnter(e: Pick<KeyboardEvent, 'key' | 'repeat' | 'preventDefault'>): void {
	if (e.repeat && e.key === 'Enter') e.preventDefault();
}

/// For one button whose action changes under the focus (Start, then Done).
/// Space and a pointer click when they are let go, so a press begun as one
/// action could be let go as the next. `begin` notes what the button did when
/// the press began, and `counts` says whether a click still means that. A
/// click with no press before it (a screen reader's) counts.
export function pressMeaning() {
	let begun: string | null = null;
	return {
		begin(meaning: string): void {
			begun = meaning;
		},
		forget(): void {
			begun = null;
		},
		counts(meaning: string): boolean {
			const was = begun;
			begun = null;
			return was === null || was === meaning;
		}
	};
}
