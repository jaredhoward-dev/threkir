import { onDestroy, onMount, tick } from 'svelte';
import { beforeNavigate } from '$app/navigation';
import { auth } from '#lib/stores/auth.svelte.ts';
import { m, currentLocale } from '#lib/i18n/store.svelte.ts';
import { errorCopy } from '#lib/i18n/error_copy.ts';
import { showToast } from '#lib/stores/toast.svelte.ts';
import {
	loadSettings,
	updateUniversal,
	effective,
	effectivePreferredUnit,
	type LoadedSettings,
	type PrefsBag,
} from './settings';
import { PrefsSaveQueue, type PrefsSaveStatus } from './prefs_save_queue';
import { SettingsRefreshGate, onSettingsReadAgain, typingIn, type PutSettings } from './settings_refresh';

export type PrefsLoadPhase = 'loading' | 'ready' | 'failed';

export interface PrefsLoadContext {
	userId: string;
	settings: LoadedSettings;
	preferredUnit: 'km' | 'mi';
}

/// Load + auto-save for one preferences page. Call during component init.
///
/// A failed read must NOT fall back to showing form defaults: the runner
/// could then overwrite their real prefs (including the Art 9 consent-derived
/// fields on the body page) with defaults. So a throw from `load` leaves the
/// page in `failed`, as does a bag that is not the account's
/// (`universalUnknown`), where the shell renders an alert with Retry instead of the
/// form, and every persist path stays unreachable until a reload succeeds.
///
/// `load` reads everything the page shows and assigns nothing; the function
/// it returns does every assignment, synchronously. It runs again, on the
/// form as it stands, when the settings changed in another tab or under
/// Waiting for you (decisions § 3573), and what it read is dropped when an
/// edit began meanwhile or the read was sent before the tab's last save was
/// answered (decisions § 3578). `editing` names unsaved work the save queue cannot
/// see: a direct write in flight, an open dialog, a form saved by a button.
export function createPrefsPage(
	load: (ctx: PrefsLoadContext) => Promise<PutSettings>,
	opts: { editing?: () => boolean } = {},
) {
	const state = $state({
		phase: 'loading' as PrefsLoadPhase,
		error: null as string | null,
		status: 'idle' as PrefsSaveStatus,
	});

	const queue = new PrefsSaveQueue({
		write: async (batch) => {
			const uid = auth.user?.id;
			if (!uid) return;
			let queued = false;
			await updateUniversal(uid, batch, () => (queued = true));
			if (!queued) return;
			showToast(m('common.savedOnBrowser'), 'info', 8000);
			return 'queued';
		},
		onStatus: (status) => {
			state.status = status;
			gate.editEnded();
		},
		onError: (e) => showToast(m('prefs.saveFailed', { error: errorCopy(e, m, 'prefs.saveFailed') }), 'error'),
	});

	function save(changes: PrefsBag) {
		if (!auth.user) return;
		queue.enqueue(changes);
	}

	// A change made just before leaving would otherwise wait out the debounce
	// on a page that no longer exists; the write-through cache keeps it even
	// if the network leg is cut short by the navigation.
	beforeNavigate(() => {
		void queue.flush();
	});

	async function readSettings(userId: string): Promise<LoadedSettings> {
		const settings = await loadSettings(userId);
		if (settings.universalUnknown) throw new Error('settings not read from the server');
		return settings;
	}

	async function reload() {
		const user = auth.user;
		if (!user) return;
		state.phase = 'loading';
		state.error = null;
		try {
			const settings = await readSettings(user.id);
			const put = await load({
				userId: user.id,
				settings,
				preferredUnit: effectivePreferredUnit(settings, user.preferred_unit),
			});
			put();
			// The server localises email by this key (decisions § 120); write it
			// once for a runner who never opened the language picker.
			if (effective<string>(settings, 'locale') == null) save({ locale: currentLocale() });
			state.phase = 'ready';
		} catch (e) {
			console.warn('Settings load failed', e);
			state.error = errorCopy(e, m, 'settings/prefs_page: error');
			state.phase = 'failed';
			return;
		}
		await tick();
		const anchor = location.hash.slice(1);
		if (anchor) document.getElementById(anchor)?.scrollIntoView();
	}

	async function read(heard: LoadedSettings | null): Promise<PutSettings | null> {
		const user = auth.user;
		if (!user || state.phase !== 'ready') return null;
		const settings = heard ?? (await readSettings(user.id));
		if (auth.user?.id !== user.id) return null;
		const put = await load({
			userId: user.id,
			settings,
			preferredUnit: effectivePreferredUnit(settings, auth.user.preferred_unit),
		});
		return () => {
			if (auth.user?.id === user.id && state.phase === 'ready') put();
		};
	}

	const gate = new SettingsRefreshGate({
		editing: () =>
			state.status === 'saving' ||
			queue.unsaved ||
			typingIn(document.activeElement) ||
			opts.editing?.() === true,
		read,
	});
	const stopFollowing = onSettingsReadAgain(
		(settings, readStarted) => {
			if (state.phase === 'ready') gate.changed(settings, readStarted);
		},
		() => state.phase === 'ready' && gate.editing,
	);
	// focusout runs before the browser moves the focus on.
	const onFocusOut = () => setTimeout(() => gate.editEnded(), 0);

	onMount(async () => {
		document.addEventListener('focusout', onFocusOut);
		await auth.ready();
		if (!auth.user) return;
		await reload();
	});

	onDestroy(() => {
		stopFollowing();
		if (typeof document !== 'undefined') document.removeEventListener('focusout', onFocusOut);
	});

	return {
		get phase() {
			return state.phase;
		},
		get error() {
			return state.error;
		},
		get status() {
			return state.status;
		},
		/// Callers that set the status themselves (a direct column write
		/// before the bag write) report it through here.
		set status(next: PrefsSaveStatus) {
			state.status = next;
			gate.editEnded();
		},
		save,
		flush: () => queue.flush(),
		reload,
		/// For work `editing` names: call when it begins, and when it is saved
		/// or thrown away.
		editEnded: () => gate.editEnded(),
	};
}
