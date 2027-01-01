<script lang="ts">
	import { settingRowId } from '#lib/settings/settings_search.ts';
	import ListRow from '#lib/components/ListRow.svelte';
	import { onMount } from 'svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import {
		fetchMySafetyContacts,
		addSafetyContact,
		removeSafetyContact,
		fetchPendingSafetyRequests,
		fetchSafetyContactOf,
		confirmSafetyRequest,
		declineSafetyRequest,
		setSafetySmsOptIn,
		type SafetyContact,
		type PendingSafetyRequest,
		type SafetyContactOf,
	} from '#lib/core/data.ts';
	import { SvelteSet } from 'svelte/reactivity';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import SkeletonBlock from '#lib/components/SkeletonBlock.svelte';
	import { effective, loadSettings, peekCachedSettings, updateUniversal, type LoadedSettings, type PrefsBag } from '#lib/settings/settings.ts';
	import { onSettingsReadAgain } from '#lib/settings/settings_refresh.ts';
	import { isOffRouteEscalationEnabled } from '#lib/safety/off_route_flag.ts';
	import { normaliseE164 } from '#lib/safety/e164.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	let contacts = $state<SafetyContact[]>([]);
	let pending = $state<PendingSafetyRequest[]>([]);
	let loading = $state(true);
	let loadError = $state<string | null>(null);
	let email = $state('');
	let phone = $state('');
	let adding = $state(false);
	// In-flight guard for an incoming-request response so a double-click
	// can't fire confirm/decline twice.
	let respondingId = $state<string | null>(null);
	let confirmingRemove = $state<SafetyContact | null>(null);
	let contactOf = $state<SafetyContactOf[]>([]);
	// In-flight guard for the contact-of controls, kept separate from
	// `respondingId` so a pending-request response and a consent change
	// can't disable each other's list.
	let contactOfBusyId = $state<string | null>(null);
	let confirmingWithdraw = $state<SafetyContactOf | null>(null);
	// Per-request SMS opt-in choice, keyed by request id. Only meaningful
	// when the request's owner stored a phone (has_phone).
	let smsOptIn = new SvelteSet<string>();

	// Mirror the server-side CHECK so the user gets an inline message before
	// a round trip that would 23514.
	const emailRe = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;

	async function reload() {
		const [c, p, co] = await Promise.all([
			fetchMySafetyContacts(),
			fetchPendingSafetyRequests(),
			fetchSafetyContactOf(),
		]);
		// A failed read is not an empty list: keep the last good one.
		if (!c.error) contacts = c.contacts;
		if (!p.error) pending = p.requests;
		if (!co.error) contactOf = co.relationships;
		const failure = c.error ?? p.error ?? co.error;
		loadError = failure ? errorCopy(failure, m, 'settings/safety: loadError') : null;
	}

	// Overdue escalation (docs/features/safety.md): a universal pref holding
	// the silence window in minutes; null/'off' = escalation disabled
	// (fail-closed — the backend scan requires the pref).
	let overdueMinutes = $state('off');
	const OVERDUE_CHOICES = ['15', '30', '60', '120'];

	// Off-route → auto-notify escalation (docs/features/safety.md): an opt-in
	// universal pref (default off), gated behind the deploy flag so the whole
	// surface stays hidden until owner + CISO + counsel sign-off.
	const offRouteEnabled = isOffRouteEscalationEnabled();
	let offRouteAlerts = $state(false);

	// Neither control is drawn from a bag that is not the account's: "Off"
	// would read as the saved choice, and a save would replace the real one.
	let choices = $state<'loading' | 'ready' | 'failed'>('loading');
	async function loadChoices() {
		if (!auth.user) return;
		show(await loadSettings(auth.user.id));
	}

	onMount(() => onSettingsReadAgain(show));

	function show(settings: LoadedSettings) {
		if (settings.universalUnknown) {
			if (choices !== 'ready') choices = 'failed';
			return;
		}
		const v = effective<number>(settings, 'safety_overdue_minutes');
		overdueMinutes = v && Number.isFinite(v) ? String(v) : 'off';
		offRouteAlerts = effective<boolean>(settings, 'safety_off_route_alerts') === true;
		choices = 'ready';
	}

	onMount(async () => {
		await auth.ready();
		if (!auth.user) return;
		await Promise.all([reload(), loadChoices()]);
		loading = false;
	});

	/// What stands after a refused save. A control left on the refused value
	/// would say the safety net is set when it is not, and a value remembered
	/// here can be that one: settings read again mid-save carry the change.
	function showKept() {
		if (auth.user) show(peekCachedSettings(auth.user.id));
	}

	/// A change that only waits on this browser is not watching over anyone yet.
	async function saveChoice(changes: PrefsBag, done: 'safety.offRouteSaved' | 'safety.overdueSaved') {
		let queued = false;
		await updateUniversal(auth.user!.id, changes, () => (queued = true));
		if (queued) showToast(m('common.savedOnBrowser'), 'info', 8000);
		else showToast(m(done), 'success');
	}

	async function saveOffRoute() {
		if (!auth.user) return;
		try {
			await saveChoice({ safety_off_route_alerts: offRouteAlerts }, 'safety.offRouteSaved');
		} catch (e) {
			showKept();
			showToast(m('safety.settingSaveFailed', { error: errorCopy(e, m, 'safety.settingSaveFailed') }), 'error');
		}
	}

	async function saveOverdue() {
		if (!auth.user) return;
		try {
			await saveChoice(
				{ safety_overdue_minutes: overdueMinutes === 'off' ? null : Number(overdueMinutes) },
				'safety.overdueSaved',
			);
		} catch (e) {
			showKept();
			showToast(m('safety.settingSaveFailed', { error: errorCopy(e, m, 'safety.settingSaveFailed') }), 'error');
		}
	}

	async function handleAdd() {
		if (adding) return;
		const value = email.trim();
		if (!emailRe.test(value)) {
			showToast(m('safety.invalidEmail'), 'error');
			return;
		}
		// A pasted `+44 7700 900123` is a valid number that is merely
		// punctuated; normalise before grading so only a genuinely
		// unreachable entry is refused.
		const phoneValue = normaliseE164(phone);
		if (phone.trim() && phoneValue === null) {
			showToast(m('safety.invalidPhone'), 'error');
			return;
		}
		adding = true;
		try {
			await addSafetyContact(value, phoneValue);
			email = '';
			phone = '';
			await reload();
			showToast(m('safety.addedToast'), 'success');
		} catch (e) {
			showToast(m('safety.addFailed', { error: errorCopy(e, m, 'safety.addFailed') }), 'error');
		} finally {
			adding = false;
		}
	}

	async function handleRemove(c: SafetyContact) {
		try {
			await removeSafetyContact(c.id);
			await reload();
			showToast(m('safety.removedToast'), 'info');
		} catch (e) {
			showToast(m('safety.removeFailed', { error: errorCopy(e, m, 'safety.removeFailed') }), 'error');
		} finally {
			confirmingRemove = null;
		}
	}

	type Standing = 'open' | 'contact' | 'gone' | 'unread';

	/// An answer that is not a clear yes proves nothing: the server may have
	/// saved it and lost the reply, or matched no row. Only a fresh read says
	/// what holds now, so the page reports that and never guesses.
	async function readStanding(id: string): Promise<Standing> {
		try {
			const [p, co] = await Promise.all([fetchPendingSafetyRequests(), fetchSafetyContactOf()]);
			if (p.error || co.error) return 'unread';
			pending = p.requests;
			contactOf = co.relationships;
		} catch {
			return 'unread';
		}
		if (pending.some((r) => r.id === id)) return 'open';
		return contactOf.some((r) => r.id === id) ? 'contact' : 'gone';
	}

	const sayFailed = (
		key:
			| 'safety.confirmFailed'
			| 'safety.declineFailed'
			| 'safety.answerUnread'
			| 'safety.contactOfSmsFailed'
			| 'safety.contactOfWithdrawFailed',
		failure: unknown,
	) => showToast(m(key, { error: errorCopy(failure, m, key) }), 'error', 8000);

	async function handleConfirm(req: PendingSafetyRequest) {
		if (respondingId) return;
		respondingId = req.id;
		try {
			let failure: unknown;
			const yes = await confirmSafetyRequest(req.id, req.has_phone && smsOptIn.has(req.id)).catch(
				(e) => void (failure = e),
			);
			const standing = yes ? 'contact' : await readStanding(req.id);
			if (standing === 'contact') {
				smsOptIn.delete(req.id);
				pending = pending.filter((r) => r.id !== req.id);
				showToast(m('safety.confirmedToast'), 'success');
				if (yes) await reload();
			} else if (standing === 'gone') {
				showToast(m('safety.confirmGone'), 'error', 8000);
			} else {
				sayFailed(standing === 'open' ? 'safety.confirmFailed' : 'safety.answerUnread', failure);
			}
		} finally {
			respondingId = null;
		}
	}

	async function handleDecline(req: PendingSafetyRequest) {
		if (respondingId) return;
		respondingId = req.id;
		try {
			let failure: unknown;
			if (await declineSafetyRequest(req.id).catch((e) => void (failure = e))) {
				pending = pending.filter((r) => r.id !== req.id);
				showToast(m('safety.declinedToast'), 'info');
				await reload();
				return;
			}
			const standing = await readStanding(req.id);
			if (standing === 'open') sayFailed('safety.declineFailed', failure);
			else if (standing === 'unread') sayFailed('safety.answerUnread', failure);
			else showToast(m('safety.requestGone'), 'info', 8000);
		} finally {
			respondingId = null;
		}
	}

	async function handleSmsToggle(rel: SafetyContactOf, next: boolean, input: HTMLInputElement) {
		if (contactOfBusyId) return;
		contactOfBusyId = rel.id;
		try {
			let failure: unknown;
			const ok = await setSafetySmsOptIn(rel.id, next).catch((e) => void (failure = e));
			if (failure) {
				// The server may have saved it before the answer was lost.
				const standing = await readStanding(rel.id);
				const held = contactOf.find((r) => r.id === rel.id);
				if (standing === 'unread' || (held && (held.sms_opt_in_at !== null) !== next)) {
					input.checked = !next;
					sayFailed(standing === 'unread' ? 'safety.answerUnread' : 'safety.contactOfSmsFailed', failure);
					return;
				}
				if (!held) {
					showToast(m('safety.contactOfSmsNoChange'), 'error');
					return;
				}
			} else {
				await reload();
			}
			// A consent control must never read as a state the server didn't
			// record. Svelte skips re-writing `checked` when the derived value
			// is unchanged, so a refused write would leave the user's click
			// standing in the DOM — re-assert it from the reloaded row.
			const after = contactOf.find((r) => r.id === rel.id);
			input.checked = after ? after.sms_opt_in_at !== null : next;
			if (!ok && !failure) {
				showToast(m('safety.contactOfSmsNoChange'), 'error');
				return;
			}
			showToast(
				m(next ? 'safety.contactOfSmsOnToast' : 'safety.contactOfSmsOffToast'),
				'success',
			);
		} finally {
			contactOfBusyId = null;
		}
	}

	/// Withdrawing from a relationship you are the CONTACT of is
	/// `decline_safety_contact`, never `removeSafetyContact` — the latter is
	/// scoped to `owner_id` and would silently match nothing here (§720).
	async function handleWithdraw(rel: SafetyContactOf) {
		if (contactOfBusyId) return;
		contactOfBusyId = rel.id;
		try {
			let failure: unknown;
			const yes = await declineSafetyRequest(rel.id).catch((e) => void (failure = e));
			const standing = yes ? 'gone' : await readStanding(rel.id);
			if (standing === 'gone') {
				contactOf = contactOf.filter((r) => r.id !== rel.id);
				showToast(m('safety.contactOfWithdrawnToast'), 'info');
				if (yes) await reload();
			} else {
				sayFailed(
					standing === 'unread' ? 'safety.answerUnread' : 'safety.contactOfWithdrawFailed',
					failure,
				);
			}
		} finally {
			contactOfBusyId = null;
			confirmingWithdraw = null;
		}
	}
</script>

<svelte:head>
	<title>{m('safety.title')}</title>
</svelte:head>

<div class="page">
	<PageHeader kicker={m('safety.kicker')} title={m('safety.title')} subtitle={m('safety.intro')} />

	<section class="card">
		<form
			class="add-row"
			onsubmit={(e) => {
				e.preventDefault();
				handleAdd();
			}}
		>
			<label id={settingRowId('safety.addLabel')} class="field">
				<span class="label-text">{m('safety.addLabel')}</span>
				<input
					type="email"
					bind:value={email}
					placeholder="partner@example.com"
					autocomplete="email"
					data-testid="safety-email-input"
				/>
			</label>
			<label class="field">
				<span class="label-text">{m('safety.phoneLabel')}</span>
				<input
					type="tel"
					bind:value={phone}
					placeholder="+447700900123"
					autocomplete="tel"
					inputmode="tel"
					data-testid="safety-phone-input"
				/>
			</label>
			<button type="submit" class="btn-primary" aria-disabled={adding} data-testid="safety-add-button">
				{#if adding}
					<span class="material-symbols spin" aria-hidden="true">progress_activity</span>
					{m('safety.adding')}
				{:else}
					<span class="material-symbols" aria-hidden="true">person_add</span>
					{m('safety.addButton')}
				{/if}
			</button>
		</form>
		<p class="phone-hint">{m('safety.phoneHint')}</p>

		{#if loading}
			<div class="skel-list" aria-hidden="true">
				<SkeletonBlock height="3.25rem" radius="var(--radius-md)" />
				<SkeletonBlock height="3.25rem" radius="var(--radius-md)" />
			</div>
			<p class="visually-hidden" role="status">{m('safety.loading')}</p>
		{:else if loadError}
			<div class="error-banner" role="alert" data-testid="safety-load-error">
				<span class="material-symbols" aria-hidden="true">error</span>
				<div>
					<strong>{m('safety.loadError')}</strong>
					<span class="error-detail">{loadError}</span>
				</div>
				<button
					class="btn btn-outline"
					onclick={handsFocus(reload, ['[data-testid="safety-load-retry"]', '[data-testid="safety-contact-list"]'])}
					data-testid="safety-load-retry">{m('safety.retry')}</button
				>
			</div>
		{:else}
			<ul class="contact-list" data-testid="safety-contact-list">
				{#each contacts as c (c.id)}
					<li class="contact" data-testid="safety-contact">
						<div class="who">
							<span class="email">{c.contact_email}</span>
							<span class={[
								'badge',
								{ confirmed: c.confirmed_at, pending: !c.confirmed_at },
							]}>
								<span class="material-symbols" aria-hidden="true">
									{c.confirmed_at ? 'check_circle' : 'schedule'}
								</span>
								{c.confirmed_at ? m('safety.statusConfirmed') : m('safety.statusPending')}
							</span>
							{#if c.sms_opt_in_at}
								<span class="badge sms" data-testid="safety-sms-badge">
									<span class="material-symbols" aria-hidden="true">sms</span>
									{m('safety.smsBadge')}
								</span>
							{/if}
						</div>
						<button
							class="btn-danger btn-sm"
							onclick={() => (confirmingRemove = c)}
							aria-label={m('safety.remove')}
						>
							<span class="material-symbols" aria-hidden="true">delete</span>
							{m('safety.remove')}
						</button>
					</li>
				{:else}
					<li class="empty-state" data-testid="safety-empty">
						<span class="material-symbols" aria-hidden="true">shield_person</span>
						<p class="empty-title">{m('safety.empty')}</p>
						<p class="empty-hint">{m('safety.emptyHint')}</p>
					</li>
				{/each}
			</ul>
		{/if}
	</section>

	<section class="card" data-testid="safety-overdue-card">
		<header class="section-head">
			<h2 id={settingRowId('safety.overdueTitle')}>{m('safety.overdueTitle')}</h2>
			<p class="tagline">{m('safety.overdueIntro')}</p>
		</header>
		{#if choices === 'loading'}
			<SkeletonBlock height="3.25rem" radius="var(--radius-md)" />
		{:else if choices === 'failed'}
			<div class="error-banner" role="alert" data-testid="safety-choices-error">
				<span class="material-symbols" aria-hidden="true">error</span>
				<div><strong>{m('profile.sectionLoadError')}</strong></div>
				<button
					class="btn btn-outline"
					onclick={handsFocus(loadChoices, ['[data-testid="safety-choices-retry"]', '[data-testid="safety-overdue-select"]'])}
					data-testid="safety-choices-retry">{m('safety.retry')}</button
				>
			</div>
		{:else}
			<label class="field overdue-field">
				<span class="label-text">{m('safety.overdueLabel')}</span>
				<select bind:value={overdueMinutes} onchange={saveOverdue} data-testid="safety-overdue-select">
					<option value="off">{m('safety.overdueOff')}</option>
					{#each OVERDUE_CHOICES as minutes (minutes)}
						<option value={minutes}>{m('safety.overdueMinutesOption', { minutes })}</option>
					{/each}
				</select>
			</label>
		{/if}
		<p class="overdue-note">{m('safety.overdueNote')}</p>
	</section>

	{#if offRouteEnabled}
		{#if choices === 'ready'}
			<section class="card" data-testid="safety-off-route-card">
				<header class="section-head">
					<h2 id={settingRowId('safety.offRouteTitle')}>{m('safety.offRouteTitle')}</h2>
					<p class="tagline" id="safety-off-route-intro">{m('safety.offRouteIntro')}</p>
				</header>
				<ListRow
					kind="toggle"
					title={m('safety.offRouteLabel')}
					bind:checked={offRouteAlerts}
					onchange={saveOffRoute}
					describedby="safety-off-route-intro"
					testid="safety-off-route-toggle"
				/>
				<p class="overdue-note">{m('safety.offRouteNote')}</p>
			</section>
		{/if}
	{/if}

	{#if pending.length > 0}
		<section class="card incoming" data-testid="safety-incoming">
			<header class="section-head">
				<h2 id={settingRowId('safety.incomingTitle')}>{m('safety.incomingTitle')}</h2>
				<p class="tagline">{m('safety.incomingIntro')}</p>
			</header>
			<ul class="contact-list">
				{#each pending as req (req.id)}
					<li class="contact incoming-req">
						<span class="who">
							<span class="material-symbols req-icon" aria-hidden="true">person</span>
							{m('safety.incomingFrom', { name: req.owner_name || m('safety.unknownRunner') })}
						</span>
						{#if req.has_phone}
							<label class="sms-opt">
								<input
									type="checkbox"
									checked={smsOptIn.has(req.id)}
									onchange={(e) => {
										if ((e.currentTarget as HTMLInputElement).checked) smsOptIn.add(req.id);
										else smsOptIn.delete(req.id);
									}}
									data-testid="safety-confirm-sms"
								/>
								<span>{m('safety.confirmSmsLabel')}</span>
							</label>
						{/if}
						<span class="actions">
							<button class="btn-primary btn-sm" onclick={handsFocus(() => handleConfirm(req))} aria-disabled={respondingId !== null} data-testid="safety-confirm-request">
								{m('safety.confirm')}
							</button>
							<button class="btn-outline btn-sm" onclick={handsFocus(() => handleDecline(req))} aria-disabled={respondingId !== null}>
								{m('safety.decline')}
							</button>
						</span>
					</li>
				{/each}
			</ul>
		</section>
	{/if}

	{#if contactOf.length > 0}
		<section class="card" data-testid="safety-contact-of">
			<header class="section-head">
				<h2 id={settingRowId('safety.contactOfTitle')}>{m('safety.contactOfTitle')}</h2>
				<p class="tagline">{m('safety.contactOfIntro')}</p>
			</header>
			<ul class="contact-list">
				{#each contactOf as rel (rel.id)}
					<li class="contact" data-testid="safety-contact-of-row">
						<div class="who">
							<span class="email">
								{m('safety.contactOfFor', {
									name: rel.owner_name || m('safety.unknownRunner'),
								})}
							</span>
							{#if rel.has_phone}
								<label class="sms-opt">
									<input
										type="checkbox"
										checked={rel.sms_opt_in_at !== null}
										aria-disabled={contactOfBusyId !== null}
										onclick={(e) => {
											if (contactOfBusyId !== null) e.preventDefault();
										}}
										onchange={(e) =>
											handleSmsToggle(
												rel,
												(e.currentTarget as HTMLInputElement).checked,
												e.currentTarget as HTMLInputElement,
											)}
										data-testid="safety-contact-of-sms"
									/>
									<span>{m('safety.contactOfSmsLabel')}</span>
								</label>
							{:else}
								<span class="no-phone">{m('safety.contactOfNoPhone')}</span>
							{/if}
						</div>
						<button
							class="btn-danger btn-sm"
							onclick={() => (confirmingWithdraw = rel)}
							disabled={contactOfBusyId !== null}
							data-testid="safety-contact-of-withdraw"
						>
							<span class="material-symbols" aria-hidden="true">person_remove</span>
							{m('safety.contactOfWithdraw')}
						</button>
					</li>
				{/each}
			</ul>
		</section>
	{/if}
</div>

<ConfirmDialog
	open={confirmingRemove !== null}
	title={m('safety.title')}
	message={m('safety.removeConfirm')}
	confirmLabel={m('safety.remove')}
	danger
	onconfirm={() => {
		if (confirmingRemove) return handleRemove(confirmingRemove);
	}}
	oncancel={() => (confirmingRemove = null)}
/>

<ConfirmDialog
	open={confirmingWithdraw !== null}
	data-testid="safety-withdraw-dialog"
	title={m('safety.contactOfTitle')}
	message={m('safety.contactOfWithdrawConfirm')}
	confirmLabel={m('safety.contactOfWithdraw')}
	danger
	onconfirm={() => {
		if (confirmingWithdraw) return handleWithdraw(confirmingWithdraw);
	}}
	oncancel={() => (confirmingWithdraw = null)}
/>

<style>
	.page { padding: var(--page-padding-y) var(--page-padding-x); max-width: 48rem; }
	.tagline {
		color: var(--color-text-secondary);
		margin: 0;
		line-height: 1.5;
		max-width: 40rem;
	}
	.card {
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		padding: var(--space-lg);
		margin-bottom: var(--space-xl);
	}

	.error-banner {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-md);
		padding: var(--space-md) var(--space-lg);
		background: rgba(239, 68, 68, 0.08);
		border: 1px solid rgba(239, 68, 68, 0.3);
		border-radius: var(--radius-md);
		color: var(--color-text);
	}
	.error-banner > div {
		flex: 1 1 10rem;
		display: flex;
		flex-direction: column;
		gap: 0.15rem;
	}
	.error-detail {
		font-size: 0.78rem;
		color: var(--color-text-tertiary);
	}
	.error-banner .material-symbols {
		color: var(--color-danger-text);
		font-size: 1.4rem;
	}

	.add-row {
		display: flex;
		flex-wrap: wrap;
		align-items: flex-end;
		gap: var(--space-md);
		padding-bottom: var(--space-lg);
		margin-bottom: var(--space-lg);
		border-bottom: 1px solid var(--color-border);
	}
	.field {
		display: flex;
		flex-direction: column;
		gap: var(--space-2xs);
		flex: 1;
		min-width: 0;
	}
	.add-row .field {
		flex: 1 1 min(12rem, 100%);
	}
	.label-text {
		font-size: 0.82rem;
		font-weight: 500;
		color: var(--color-text-secondary);
	}
	.add-row input {
		width: 100%;
		padding: var(--space-sm) var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		font-size: 0.9rem;
		background: var(--color-bg);
	}

	.contact-list {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
	}
	.contact {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-md);
		padding: var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-bg-tertiary);
	}
	.who {
		flex: 1 1 min(10rem, 100%);
		display: flex;
		flex-direction: column;
		gap: var(--space-2xs);
		min-width: 0;
	}
	.email {
		font-weight: 600;
		overflow-wrap: anywhere;
	}
	.badge {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		align-self: flex-start;
		font-size: 0.75rem;
		font-weight: 600;
		padding: 0.15rem 0.5rem;
		border-radius: var(--radius-pill);
		line-height: 1.4;
	}
	.badge .material-symbols { font-size: 0.95rem; }
	.badge.confirmed {
		color: var(--color-primary-text);
		background: var(--color-primary-light);
	}
	.badge.pending {
		color: var(--color-warning-text);
		background: color-mix(in srgb, var(--color-warning) 15%, transparent);
	}
	.badge.sms {
		color: var(--color-primary-text);
		background: var(--color-primary-light);
	}
	.who .badge + .badge { margin-top: var(--space-2xs); }
	.actions {
		display: flex;
		gap: var(--space-sm);
		flex-shrink: 0;
	}
	.phone-hint {
		margin: 0 0 var(--space-lg);
		font-size: 0.82rem;
		line-height: 1.5;
		color: var(--color-text-secondary);
	}
	.no-phone {
		font-size: 0.82rem;
		line-height: 1.5;
		color: var(--color-text-secondary);
	}
	.incoming-req { flex-wrap: wrap; }
	.sms-opt {
		display: inline-flex;
		align-items: center;
		gap: var(--space-2xs);
		font-size: 0.84rem;
		color: var(--color-text-secondary);
		cursor: pointer;
	}

	.empty-state {
		display: flex;
		flex-direction: column;
		align-items: center;
		text-align: center;
		gap: var(--space-2xs);
		padding: var(--space-xl) var(--space-md);
		color: var(--color-text-secondary);
	}
	.empty-state .material-symbols {
		font-size: 2.25rem;
		color: var(--color-text-tertiary);
		margin-bottom: var(--space-2xs);
	}
	.empty-title { margin: 0; font-weight: 600; color: var(--color-text); }
	.empty-hint { margin: 0; font-size: 0.86rem; line-height: 1.5; max-width: 30rem; }

	.overdue-field { max-width: 20rem; }
	.overdue-field select {
		padding: var(--space-sm) var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		font-size: 0.9rem;
		background: var(--color-bg);
		color: var(--color-text);
	}
	.overdue-note {
		margin: var(--space-md) 0 0;
		font-size: 0.82rem;
		line-height: 1.5;
		color: var(--color-text-secondary);
	}

	.section-head { margin-bottom: var(--space-md); }
	.section-head h2 { margin: 0 0 var(--space-2xs); font-size: 1.05rem; }
	.incoming .who {
		flex-direction: row;
		align-items: center;
		gap: var(--space-sm);
	}
	.req-icon {
		font-size: 1.3rem;
		color: var(--color-text-tertiary);
		flex-shrink: 0;
	}

	.skel-list { display: flex; flex-direction: column; gap: var(--space-sm); }

	.material-symbols {
		font-family: 'Material Symbols Outlined', system-ui;
		font-weight: normal;
		font-style: normal;
		display: inline-block;
		line-height: 1;
	}
	.spin { animation: spin 0.9s linear infinite; }
	@keyframes spin { to { transform: rotate(360deg); } }

	@media (prefers-reduced-motion: reduce) {
		.spin { animation: none; }
	}
</style>
