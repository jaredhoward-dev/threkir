<script lang="ts">
	import { onMount } from 'svelte';
	import { page } from '$app/state';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { sessionRepeatWords, sessionStepLabel } from '#lib/social/session_step_label.ts';
	import { groupSessionStepsByRound } from '#lib/social/session_step_rounds.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import SharePageShell from '#lib/components/SharePageShell.svelte';
	import ShareUnread from '#lib/components/ShareUnread.svelte';
	import { expandSessionSteps, type SessionStep } from '#lib/social/session_steps.ts';
	import {
		buildSessionJsonLd,
		buildSessionShareCanonical,
		buildSessionShareDescription,
		buildSessionShareTitle,
		sessionEstimatedMinutes
	} from '#lib/share/share_session_meta.ts';
	import { shareRefFromSearch, shareSignupHref } from '#lib/share/share_ref.ts';
	import { recordShareView } from '#lib/share/share_attribution.ts';

	let { data } = $props();

	let signupHref = $derived(
		shareSignupHref(`/share/session/${data.id}`, shareRefFromSearch(page.url.search))
	);

	onMount(() => {
		if (data.sharedSession) void recordShareView('session', data.id);
	});

	let hasSession = $derived(!!data.sharedSession);
	let athlete = $derived(data.displayName ?? '');
	let heroTitle = $derived((data.sharedSession?.title ?? '').trim());

	let title = $derived(buildSessionShareTitle(data.sharedSession, data.displayName));
	let description = $derived(buildSessionShareDescription(data.sharedSession, data.displayName));
	let canonicalUrl = $derived(buildSessionShareCanonical(data.siteUrl, data.id));
	let jsonLd = $derived(
		buildSessionJsonLd(data.sharedSession, {
			id: data.id,
			base: data.siteUrl,
			displayName: data.displayName
		})
	);

	// Expand blocks → items into ordered steps (per-side split into L/R) via the
	// shared parity helper, exactly as the owner's /sessions/[id] read view does.
	let expanded = $derived.by(() => {
		if (!data.sharedSession) return { steps: [] as SessionStep[], totalS: 0 };
		return expandSessionSteps({
			blocks: data.sharedSession.blocks,
			items: data.sharedSession.items.map((it) => ({
				id: it.id,
				block_id: it.block_id,
				position: it.position,
				movement_name: it.movement_name,
				kind: it.kind,
				duration_s: it.duration_s,
				reps: it.reps,
				per_side: it.per_side,
				tempo: it.tempo,
				cue: it.cue,
				repeats: it.repeats,
				rest_s: it.rest_s,
				side_order: it.side_order
			}))
		});
	});

	/// The words for a movement's repeats, under the first step of each run of
	/// it, keyed by that step.
	let repeatLines = $derived.by(() => {
		const items = new Map((data.sharedSession?.items ?? []).map((it) => [it.id, it]));
		const lines = new Map<string, string>();
		let last = '';
		for (const step of expanded.steps) {
			const id = `${step.itemId.replace(/:rest$/, '')}:${step.round}`;
			const item = items.get(step.itemId);
			if (item && id !== last) {
				const line = sessionRepeatWords(m, {
					kind: item.kind,
					perSide: item.per_side,
					repeats: item.repeats,
					restS: item.rest_s,
					sideOrder: item.side_order
				});
				if (line) lines.set(step.key, line);
			}
			last = id;
		}
		return lines;
	});

	let estMinutes = $derived(sessionEstimatedMinutes(data.sharedSession));

	const stepLabel = (step: SessionStep) => sessionStepLabel(m, step);
</script>

<svelte:head>
	<title>{title}</title>
	<meta name="description" content={description} />
	<link rel="canonical" href={canonicalUrl} />
	<meta property="og:title" content={title} />
	<meta property="og:description" content={description} />
	<meta property="og:type" content="article" />
	<meta property="og:url" content={canonicalUrl} />
	<meta property="og:site_name" content="Threkir" />
	<meta property="og:image" content="/og-default.png?v=8d3a97552b" />
	<meta property="og:image:width" content="1200" />
	<meta property="og:image:height" content="630" />
	<meta name="twitter:card" content="summary_large_image" />
	<meta name="twitter:title" content={title} />
	<meta name="twitter:description" content={description} />
	<meta name="twitter:image" content="/og-default.png?v=8d3a97552b" />
	{@html `<script type="application/ld+json">${jsonLd}</script>`}
</svelte:head>

<SharePageShell appHref={`/sessions/${data.id}`}>
	{#if hasSession}
		<section class="hero">
			<p class="kicker">{m('shareSession.heroKicker')}</p>
			<h1>
				{#if heroTitle}{heroTitle}{:else if athlete}{m('shareSession.heroAthleteSession', { name: athlete })}{:else}{m('shareSession.heroPublicSession')}{/if}
			</h1>
			<p class="subtitle">
				{#if data.sharedSession!.discipline}{data.sharedSession!.discipline}{/if}
				{#if data.sharedSession!.equipment}· {data.sharedSession!.equipment}{/if}
				{#if estMinutes > 0}· {m('session.estDuration', { minutes: estMinutes })}{/if}
			</p>
		</section>

		<main class="content" id="main-content">
			<div class="summary-grid">
				<div class="summary-stat">
					<span class="summary-value">{data.sharedSession!.items.length}</span>
					<span class="summary-label">{m('shareSession.movementsLabel')}</span>
				</div>
				{#if estMinutes > 0}
					<div class="summary-stat">
						<span class="summary-value">{estMinutes}</span>
						<span class="summary-label">{m('shareSession.minutesLabel')}</span>
					</div>
				{/if}
			</div>

			<section class="sequence">
				<h2>{m('session.steps')}</h2>
				<div data-testid="session-steps">
					{#each groupSessionStepsByRound(expanded.steps) as group (group.key)}
						{#if group.showHeading}
							<h3 class="round-heading" data-testid="session-round-heading">
								{m('session.run.round', { round: group.round, total: group.roundCount })}
							</h3>
						{/if}
						<ol class="steps">
							{#each group.steps as step (step.key)}
								<li>
									<span class="step-label">{stepLabel(step)}</span>
									{#if repeatLines.has(step.key)}
										<span class="step-cue" data-testid="session-item-repeats">
											{repeatLines.get(step.key)}
										</span>
									{/if}
									{#if step.cue}<span class="step-cue">{step.cue}</span>{/if}
								</li>
							{/each}
						</ol>
					{/each}
				</div>
			</section>
		</main>
	{:else if data.unread}
		<ShareUnread />
	{:else}
		<main class="content" id="main-content">
			<div class="notfound-card">
				<p class="kicker">{m('shareSession.notFoundKicker')}</p>
				<h1>{m('shareSession.notFoundTitle')}</h1>
				<p class="notfound-sub">{m('shareSession.notFoundSub')}</p>
				<div class="notfound-actions">
					<a class="btn btn-primary" href="/login">{m('shareSession.signIn')}</a>
					<a class="btn btn-outline" href="/">{m('shareSession.goToThrekir')}</a>
				</div>
			</div>
		</main>
	{/if}

	{#if !auth.loggedIn && hasSession}
		<section class="signup-cta" aria-labelledby="signup-cta-heading">
			<p class="kicker">{m('shareSession.ctaKicker')}</p>
			<h2 id="signup-cta-heading">{m('shareSession.ctaHeading')}</h2>
			<p class="signup-sub">{m('shareSession.ctaSub')}</p>
			<a class="btn btn-primary" href={signupHref}>{m('shareSession.ctaButton')}</a>
		</section>
	{/if}
</SharePageShell>

<style>
	.hero {
		max-width: 48rem;
		margin: 0 auto;
		width: 100%;
		padding: var(--space-xl) var(--space-md) var(--space-md);
		text-align: center;
	}

	.kicker {
		text-transform: uppercase;
		letter-spacing: 0.1em;
		font-size: 0.75rem;
		font-weight: 700;
		color: var(--color-text-tertiary);
		margin: 0 0 var(--space-sm);
	}

	.hero h1 {
		font-size: 2rem;
		font-weight: 800;
		margin: 0 0 var(--space-sm);
		line-height: 1.15;
	}

	.hero .subtitle {
		font-size: 0.95rem;
		color: var(--color-text-secondary);
		margin: 0;
	}

	.content {
		max-width: 48rem;
		margin: 0 auto;
		width: 100%;
		padding: var(--space-md);
	}

	.summary-grid {
		display: grid;
		grid-template-columns: repeat(auto-fit, minmax(min(7rem, 100%), 1fr));
		gap: var(--space-sm);
		margin-bottom: var(--space-lg);
	}
	.summary-stat {
		display: flex;
		flex-direction: column;
		gap: var(--space-2xs);
		padding: var(--space-md) var(--space-lg);
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
	}
	.summary-value {
		font-size: 1.35rem;
		font-weight: 700;
		color: var(--color-text);
		font-variant-numeric: tabular-nums;
		line-height: 1.1;
	}
	.summary-label {
		font-size: 0.72rem;
		text-transform: uppercase;
		letter-spacing: 0.05em;
		color: var(--color-text-tertiary);
	}

	.sequence {
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		padding: var(--space-md) var(--space-lg);
	}
	.sequence h2 {
		margin: 0 0 var(--space-sm);
		font-size: 1.1rem;
		font-weight: 600;
	}
	.steps {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
	}
	.steps li {
		display: flex;
		flex-direction: column;
		gap: var(--space-2xs);
		padding: var(--space-xs) 0;
	}
	.steps li + li {
		border-top: 1px solid var(--color-border);
	}
	.round-heading {
		font-size: 0.95rem;
		font-weight: 600;
		margin: var(--space-sm) 0 0;
		color: var(--color-text-secondary);
	}
	.step-label {
		font-weight: 500;
		color: var(--color-text);
	}
	.step-cue {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}

	.notfound-card {
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		padding: var(--space-xl) var(--space-lg);
		margin-top: var(--space-xl);
		text-align: center;
	}
	.notfound-card h1 {
		font-size: 1.4rem;
		font-weight: 700;
		margin: 0 0 var(--space-sm);
	}
	.notfound-sub {
		font-size: 0.9rem;
		color: var(--color-text-secondary);
		max-width: 28rem;
		margin: 0 auto var(--space-lg);
		line-height: 1.5;
	}
	.notfound-actions {
		display: flex;
		gap: var(--space-sm);
		justify-content: center;
		flex-wrap: wrap;
	}

	.signup-cta {
		max-width: 48rem;
		margin: 0 auto;
		width: 100%;
		padding: var(--space-lg) var(--space-md) var(--space-xl);
		text-align: center;
	}
	.signup-cta h2 {
		font-size: 1.4rem;
		font-weight: 700;
		margin: 0 0 var(--space-sm);
	}
	.signup-cta .signup-sub {
		font-size: 0.9rem;
		color: var(--color-text-secondary);
		max-width: 32rem;
		margin: 0 auto var(--space-md);
		line-height: 1.5;
	}

	@media (min-width: 48rem) {
		.hero {
			padding: var(--space-2xl) var(--space-xl) var(--space-lg);
		}
		.hero h1 {
			font-size: 2.5rem;
		}
		.content {
			padding: var(--space-md) var(--space-xl);
		}
		.signup-cta {
			padding: var(--space-xl) var(--space-xl) var(--space-2xl);
		}
		.signup-cta h2 {
			font-size: 1.6rem;
		}
	}
</style>
