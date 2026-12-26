import type { Component } from 'svelte';
import { auth } from '#lib/stores/auth.svelte.ts';

/// "Threkir may still be listed at Strava", held outside the Integrations
/// page: the revoke answers after a round trip to Strava, and the runner may
/// have left the page by then (decisions § 3356). It lives in this tab and is
/// only for the account that disconnected; `integrations.revoke_unconfirmed_at`
/// is what brings it back after the tab is gone (decisions § 3380). The page
/// hands the dialog over rather than the root layout importing it, so no other
/// reader downloads it and leaving mid-disconnect needs no further fetch.
class StravaGrantNotice {
	#owner = $state.raw<string | null>(null);
	#dialog = $state.raw<Component | null>(null);

	get open(): boolean {
		return this.#owner !== null && this.#owner === auth.user?.id;
	}
	get dialog(): Component | null {
		return this.#dialog;
	}

	show(ownerId: string | null, dialog: Component): void {
		this.#dialog = dialog;
		this.#owner = ownerId;
	}

	dismiss(): void {
		this.#owner = null;
	}
}

export const stravaGrantNotice = new StravaGrantNotice();
