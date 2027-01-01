<script lang="ts">
	import { onMount, tick, untrack } from 'svelte';
	import { page } from '$app/state';
	import { activeFormatLocale } from '#lib/format/time.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import {
		fetchRunsForRecap,
		fetchRecapExtras,
		type RecapCounts,
		fetchRecapParkCourses,
		publishRecap,
		type RecapRun
	} from '#lib/core/data.ts';
	import { recapParkSummary, type RecapParkSummary } from '#lib/parks/park_courses.ts';
	import { buildYearInRunningRecap, type YearInRunningRecap } from '#lib/runs/recap.ts';
	import { buildRecapShareSvg } from '#lib/share/recap_share_image.ts';
	import { recapCardText } from '#lib/share/recap_card_text.ts';
	import { recapCardLayout, type RecapCardAspect } from '#lib/share/recap_card_layout.ts';
	import { buildRecapShareCanonical } from '#lib/share/share_recap_meta.ts';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import SignInUnread from '#lib/components/SignInUnread.svelte';
	import { isSignInUnread } from '#lib/core/supabase_error.ts';
	import RecapView from '#lib/components/RecapView.svelte';
	import { rasterizeSvgToPng } from '#lib/format/svg_raster.ts';
	import { fmtKm, getUnit } from '#lib/format/units.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { m as t } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import type { Run } from '#lib/types.ts';

	let runs = $state<RecapRun[]>([]);
	let extras = $state<RecapCounts>({
		photoCount: 0,
		personalRecordCount: 0
	});
	let loading = $state(true);
	let loadError = $state<string | null>(null);
	let readUnread = $state(false);
	let parkSummary = $state<RecapParkSummary>(recapParkSummary([]));
	let recap = $state<YearInRunningRecap | null>(null);
	let publishing = $state(false);

	let year = $derived(parseInt(page.params.year ?? '0', 10));
	/// `?video=1` is the phone's Video share option handing the slideshow
	/// export to the browser (decisions § 2269).
	const videoRequested = $derived(page.url.searchParams.get('video') === '1');
	let valid = $derived(!Number.isNaN(year) && year >= 2010 && year <= 2100);

	onMount(load);
	// In an open app the profile is read again when the sign-in comes back.
	$effect(() => {
		if (auth.user && untrack(() => readUnread)) void untrack(load);
	});

	async function load() {
		loading = true;
		loadError = null;
		readUnread = false;
		await auth.ready();
		if (!auth.user) {
			loading = false;
			return;
		}
		const yr = year;
		// L4: the park card is auxiliary, so its failure leaves the card off
		// and the rest of the recap untouched.
		if (valid) {
			fetchRecapParkCourses(new Date(yr, 0, 1).toISOString(), new Date(yr + 1, 0, 1).toISOString())
				.then((rows) => (parkSummary = recapParkSummary(rows)))
				.catch((e) => console.warn('recap park courses read failed', e));
		}
		try {
			[runs, extras] = await Promise.all([
				valid ? fetchRunsForRecap(yr) : Promise.resolve([] as RecapRun[]),
				valid ? fetchRecapExtras(yr) : Promise.resolve({ photoCount: 0, personalRecordCount: 0 })
			]);
		} catch (e) {
			readUnread = isSignInUnread(e);
			loadError = errorCopy(e, t, 'recap: loadError');
		}
		loading = false;
	}

	async function reloadExtras() {
		extras = await fetchRecapExtras(year);
	}

	$effect(() => {
		if (!valid) return;
		recap = buildYearInRunningRecap(runs, year, {
			photoCount: extras.photoCount ?? undefined,
			personalRecordCount: extras.personalRecordCount ?? undefined,
			parkCourseCount: parkSummary.courseCount,
			parkCount: parkSummary.parkCount
		});
	});

	async function shareRecap(aspect: RecapCardAspect = 'square') {
		if (!recap) return;
		const lines = [
			t('recap.shareTitle', { year: recap.year }),
			'',
			t('recap.shareDistance', { distance: fmtKm(recap.totalDistanceM), n: recap.runCount }),
			t('recap.shareLongest', { distance: fmtKm(recap.longestRunM) }),
			t('recap.shareStreak', { n: recap.bestStreakDays }),
			t('recap.shareTopWeek', { distance: fmtKm(recap.topWeek?.distanceM ?? 0) })
		];
		const text = lines.join('\n');

		try {
			const layout = recapCardLayout(aspect);
			const card = recapCardText(recap, getUnit(), t, { locale: activeFormatLocale() });
			const svg = buildRecapShareSvg(card, { aspect });
			const blob = await rasterizeSvgToPng(svg, layout.width, layout.height);
			const name = `threkir-${recap.year}${aspect === 'story' ? '-story' : ''}.png`;
			const file = new File([blob], name, { type: 'image/png' });
			if (navigator.canShare?.({ files: [file] })) {
				await navigator.share({
					files: [file],
					title: t('recap.shareTitle', { year: recap.year }),
					text
				});
				return;
			}
			const dl = URL.createObjectURL(blob);
			const a = document.createElement('a');
			a.href = dl;
			a.download = name;
			a.click();
			URL.revokeObjectURL(dl);
			return;
		} catch (err) {
			console.warn('recap card share failed, falling back to text', err);
		}

		if (navigator.share) {
			try {
				await navigator.share({ title: t('recap.shareTitle', { year: recap.year }), text });
				return;
			} catch (_) {
				// fall through to clipboard
			}
		}
		await navigator.clipboard.writeText(text);
		showToast(t('recap.copiedToClipboard'), 'success');
	}

	async function publishAndShareLink() {
		if (!recap || publishing) return;
		publishing = true;
		try {
			// A published snapshot is frozen, so a count nobody could read must
			// not go out as a zero.
			if (extras.photoCount === null || extras.personalRecordCount === null) {
				await reloadExtras();
				await tick();
				if (extras.photoCount === null || extras.personalRecordCount === null) {
					showToast(t('recap.publishFailed'), 'error');
					return;
				}
			}
			const id = await publishRecap('year', String(recap.year), recap);
			if (!id) {
				showToast(t('recap.publishFailed'), 'error');
				return;
			}
			const url = buildRecapShareCanonical(location.origin, id);
			if (navigator.share) {
				try {
					await navigator.share({ title: t('recap.shareTitle', { year: recap.year }), url });
					return;
				} catch (_) {
					// fall through to clipboard
				}
			}
			await navigator.clipboard.writeText(url);
			showToast(t('recap.publishedLinkCopied'), 'success');
		} catch (err) {
			console.warn('recap publish failed', err);
			showToast(t('recap.publishFailed'), 'error');
		} finally {
			publishing = false;
		}
	}
</script>

<svelte:head>
	<title>{t('recap.pageTitle', { year })}</title>
</svelte:head>

<div class="page">
	{#if !valid}
		<p class="muted">{t('recap.invalidYear')}</p>
	{:else if loading || auth.checkingSignIn}
		<p class="muted">{t('recap.loadingYear')}</p>
	{:else if auth.signInUnread || readUnread}
		<SignInUnread missing={t('runs.loadFailed')} />
	{:else if !auth.user}
		<p class="muted">{t('recap.signInPrompt')}</p>
	{:else if loadError}
		<EmptyState
			icon="error"
			tone="danger"
			title={t('runs.loadFailed')}
			text={loadError}
			role="alert"
			data-testid="recap-load-error"
		>
			{#snippet actions()}
				<button type="button" class="btn btn-primary" data-testid="recap-load-retry" onclick={handsFocus(load, ['[data-testid="recap-load-retry"]', '#main-content h1'])}>
					{t('runs.retry')}
				</button>
			{/snippet}
		</EmptyState>
	{:else if recap == null || recap.runCount === 0}
		<header class="hero-empty">
			<p class="kicker">{year}</p>
			<h1>{t('recap.noRunsYet', { year })}</h1>
			<p class="empty-sub">
				{t('recap.emptySub')}
			</p>
		</header>
	{:else}
		<RecapView
			{recap}
			kicker={t('recap.heroKicker', { year: recap.year })}
			shareLabel={t('recap.shareMyYear', { year: recap.year })}
			onshare={() => shareRecap()}
			onsharestory={() => shareRecap('story')}
			onpublish={publishAndShareLink}
			{publishing}
			unread={{ photos: extras.photoCount === null, records: extras.personalRecordCount === null }}
			onretryunread={reloadExtras}
			parks={parkSummary.parks}
			video={{
				title: t('recap.shareTitle', { year: recap.year }),
				fileStem: `recap ${recap.year}`,
				autoStart: videoRequested,
			}}
		/>
	{/if}
</div>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
		max-width: 72rem;
		margin: 0 auto;
	}
	.muted {
		color: var(--color-text-secondary);
	}
	.hero-empty {
		position: relative;
		padding: var(--space-2xl) var(--space-xl);
		text-align: center;
		background: var(--color-bg-secondary);
		color: var(--color-text);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-xl);
		margin-bottom: var(--space-xl);
	}
	.hero-empty .kicker {
		text-transform: uppercase;
		letter-spacing: 0.12em;
		font-size: 0.78rem;
		font-weight: 700;
		color: var(--color-text-tertiary);
		margin: 0 0 var(--space-md);
	}
	.hero-empty h1 {
		font-size: 2rem;
	}
	.empty-sub {
		max-width: 32rem;
		margin: 0 auto;
		color: var(--color-text-secondary);
		line-height: 1.5;
	}
</style>
