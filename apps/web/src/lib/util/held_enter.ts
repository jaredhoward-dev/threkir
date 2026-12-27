/// For the keydown of a button that moves on to the next thing and stays under
/// the focus (Skip, Complete, Move up). A browser clicks a focused button again
/// on every repeat of a held Enter, so one long press would act on several.
/// Space needs no guard: it clicks once, when it is released.
export function refuseHeldEnter(e: Pick<KeyboardEvent, 'key' | 'repeat' | 'preventDefault'>): void {
	if (e.repeat && e.key === 'Enter') e.preventDefault();
}
