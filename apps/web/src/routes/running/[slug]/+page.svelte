<script lang="ts">
	import SeoHead from '#lib/components/SeoHead.svelte';
	import LearnPage from '#lib/components/LearnPage.svelte';
	import LearnBreadcrumb from '#lib/components/LearnBreadcrumb.svelte';
	import LearnCta from '#lib/components/LearnCta.svelte';
	import GuideCard from '#lib/components/GuideCard.svelte';
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { getGuide } from '#lib/learn/guides.ts';
	import { getLandingPage } from '#lib/running/landing_pages.ts';
	import { isLive, PLATFORMS, platformStatusLabelKey, platformStoreHref } from '#lib/marketing/platforms.ts';
	import { normaliseSiteUrl } from '#lib/share/share_meta.ts';
	import { buildGuideTitle } from '#lib/learn/learn_meta.ts';

	let { data } = $props();

	// Resolved in the component rather than passed through load: the body is a
	// Svelte component, which SvelteKit cannot serialise into page data.
	const landing = $derived(getLandingPage(data.slug)!);
	const Body = $derived(landing.component);
	const canonical = $derived(`${normaliseSiteUrl(data.siteUrl)}/running/${landing.slug}`);
	const guides = $derived(landing.guides.map((slug) => getGuide(slug)).filter((g) => g !== null));
	const stores = PLATFORMS.filter((p) => isLive(p) && platformStoreHref(p));
</script>

<SeoHead title={buildGuideTitle(landing.title)} description={landing.description} {canonical} />
<svelte:head>
	<!-- Draft copy until the owner approves it (`approved` in the page's
	     frontmatter); the sitemap leaves it out for the same reason. -->
	{#if !landing.approved}
		<meta name="robots" content="noindex" />
	{/if}
</svelte:head>

<LearnPage width="prose">
	<main id="main-content">
		<article class="landing-article">
			<div class="learn-band">
				<header class="article-head learn-column">
					<LearnBreadcrumb crumbs={[{ href: '/', label: m('learn.breadcrumbHome') }]} />
					<h1>{landing.title}</h1>
					<p class="lead">{landing.description}</p>
				</header>
			</div>

			<div class="article-body learn-column">
				<div class="prose">
					<Body />
				</div>

				<section class="stores" aria-labelledby="stores-heading">
					<h2 id="stores-heading">{m('landing.appsSectionTitle')}</h2>
					<ul>
						{#each stores as platform (platform.name)}
							<li>
								<a href={platformStoreHref(platform)}>
									<span class="store-name">{platform.name}</span>
									<span class="store-status">{m(platformStatusLabelKey(platform))}</span>
								</a>
							</li>
						{/each}
					</ul>
				</section>

				<LearnCta feature={landing.ctaFeature} />

				{#if guides.length}
					<section class="related" aria-labelledby="related-heading">
						<SectionHeader label={m('learn.keepReading')} id="related-heading" class="learn-related-head" />
						<div class="related-grid">
							{#each guides as guide (guide.slug)}
								<GuideCard {guide} />
							{/each}
						</div>
					</section>
				{/if}
			</div>
		</article>
	</main>
</LearnPage>

<style>
	.article-head {
		padding: var(--space-xl) var(--space-md) var(--space-lg);
	}

	.article-body {
		padding: var(--space-xl) var(--space-md);
	}

	.landing-article h1 {
		font-size: 2rem;
		font-weight: 800;
		line-height: 1.15;
		margin: 0 0 var(--space-sm);
		color: var(--color-text);
	}

	.lead {
		font-size: 1.05rem;
		line-height: 1.6;
		color: var(--color-text-secondary);
		margin: 0 0 var(--space-md);
	}

	.prose {
		font-size: 1.02rem;
		line-height: 1.7;
		color: var(--color-text);
	}

	.prose :global(h2) {
		font-size: 1.4rem;
		font-weight: 700;
		margin: var(--space-xl) 0 var(--space-sm);
		color: var(--color-text);
	}

	.prose :global(p) {
		margin: 0 0 var(--space-md);
	}

	.stores {
		margin-block-start: var(--space-xl);
	}

	.stores h2 {
		font-size: 1.2rem;
		font-weight: 700;
		margin: 0 0 var(--space-sm);
		color: var(--color-text);
	}

	.stores ul {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
		list-style: none;
		margin: 0;
		padding: 0;
	}

	.stores a {
		display: inline-flex;
		gap: var(--space-xs);
		align-items: baseline;
		padding: var(--space-xs) var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		color: var(--color-text);
		text-decoration: none;
	}

	.store-name {
		font-weight: 700;
	}

	.store-status {
		color: var(--color-text-secondary);
		font-size: 0.85rem;
	}

	@media (min-width: 48rem) {
		.article-head {
			padding-block: var(--space-2xl) var(--space-lg);
		}
		.article-body {
			padding-block: var(--space-2xl);
		}
		.landing-article h1 {
			font-size: 2.4rem;
		}
	}

	.related {
		margin-block-start: var(--space-2xl);
		padding-block-start: var(--space-xl);
		border-block-start: 1px solid var(--color-border);
	}

	:global(.learn-related-head) {
		margin-bottom: var(--space-md);
	}

	.related-grid {
		display: grid;
		grid-template-columns: repeat(auto-fit, minmax(min(15rem, 100%), 1fr));
		gap: var(--space-md);
	}
</style>
