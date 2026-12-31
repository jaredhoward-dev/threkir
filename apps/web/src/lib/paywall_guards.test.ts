// What unlocks Pro, and what may be sold. The bypass is three independent
// conditions on both tiers, an unknown tier is locked, and the storefront
// only offers Pro where a Pro perk is actually live.

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync, readdirSync } from 'node:fs';
import { resolve } from 'node:path';

function read(...parts: string[]): string {
	return readFileSync(resolve(...parts), 'utf-8');
}

test('BYPASS_PAYWALL gate requires three independent conditions', () => {
	// Reason: BYPASS_PAYWALL is a dev-only escape hatch on the
	// /api/coach SvelteKit endpoint. Production runs in the AWS Lambda
	// wrapper which hardcodes false; this dev path is defence-in-depth
	// "in case the adapter changes." Each of the three conditions
	// closes a different shipped-bypass-by-mistake vector:
	//   1. NODE_ENV != 'production' guards a misbuilt prod artefact.
	//   2. Local Supabase URL guards a dev build pointed at prod.
	//   3. Literal 'true' guards an empty-string env var being truthy.
	// Loosening any one to "OR" rather than "AND" reintroduces the
	// risk and produces a release-build paywall bypass.
	const source = read('src/routes/api/coach/+server.ts');
	const fnMatch = source.match(
		/bypassPaywallEnabled\s*=\s*[^;]*?;/,
	);
	assert.ok(fnMatch, 'Could not locate bypassPaywallEnabled assignment in /api/coach/+server.ts.');
	const expr = fnMatch![0];
	assert.match(expr, /!isProdEnv/, 'BYPASS_PAYWALL must check NODE_ENV != production.');
	assert.match(expr, /isLocalSupabase/, 'BYPASS_PAYWALL must check the Supabase URL is local.');
	assert.match(
		expr,
		/BYPASS_PAYWALL\s*===\s*['"]true['"]/,
		'BYPASS_PAYWALL must check the env var is the literal string "true" — empty / "1" / "yes" must be off.',
	);
	// `&&` joins all three. Reject any `||` between the gates.
	assert.doesNotMatch(
		expr,
		/\|\|/,
		'BYPASS_PAYWALL gate must AND its three conditions, not OR — any single check passing alone is unsafe.',
	);
});

test('Client PUBLIC_BYPASS_PAYWALL gate requires three independent conditions', () => {
	// Reason: the client-side bypass in `#lib/settings/features.ts::bypassEnabled`
	// mirrors the server gate in `/api/coach/+server.ts`. Loosening any
	// one of (vite dev, local Supabase URL, literal 'true' env var) to
	// `||` re-opens the gate in production builds — a vendored
	// PUBLIC_BYPASS_PAYWALL=true env in a misbuilt artefact would
	// silently unlock Pro screens for free users.
	const source = read('src/lib/settings/features.ts');
	const block = source.match(/function bypassEnabled\([\s\S]*?\n\}/);
	assert.ok(block, 'Could not locate bypassEnabled() in features.ts.');
	const body = block![0];
	assert.match(body, /import\.meta\.env\.DEV/, 'bypassEnabled must check import.meta.env.DEV.');
	assert.match(body, /isLocalSupabase/, 'bypassEnabled must check the Supabase URL is local.');
	assert.match(
		body,
		/PUBLIC_BYPASS_PAYWALL\s*===\s*['"]true['"]/,
		'bypassEnabled must check the env var is the literal string "true".',
	);
	const envExpr = body.match(/envBypass\s*=\s*[\s\S]*?;/);
	assert.ok(envExpr, 'envBypass assignment not found.');
	assert.doesNotMatch(envExpr![0], /\|\|/, 'bypassEnabled gate must AND its three conditions, not OR.');
});

test('/settings/upgrade gates the Get Pro CTA on a live perk (never sells a hollow Pro)', () => {
	// Reason: Pro's flagged perks are the AI Coach (PUBLIC_COACH_ENABLED) and
	// server route generation (PUBLIC_ROUTE_GEN_ENABLED — decisions §204).
	// When both are off (rock-bottom deploy) a Pro subscription delivers
	// nothing. The storefront must not sell it: the purchasable "Get Pro" CTA
	// renders only on the `checkout` storefront (a live perk AND a usable web
	// checkout link), else the app-only note or
	// a "coming soon" teaser — and each flagged perk's bullet is gated on its
	// own flag so the card never advertises a dead feature. Un-gating this
	// re-introduces a hollow-subscription (consumer-protection / chargeback)
	// risk. See docs/features/paywall.md.
	const page = read('src/routes/settings/upgrade/+page.svelte');
	assert.match(
		page,
		/import \{ coachEnabled \} from '#lib\/coach\/coach_flag\.ts'/,
		'upgrade page must import coachEnabled from the fail-closed coach_flag gate.',
	);
	assert.match(
		page,
		/import \{ routeGenEnabled \} from '#lib\/routes\/route_gen_flag\.ts'/,
		'upgrade page must import routeGenEnabled from the fail-closed route_gen_flag gate.',
	);
	assert.match(
		page,
		/const proSellable = coachOn \|\| routeGenOn/,
		'proSellable must require at least one live perk (coachOn || routeGenOn).',
	);
	assert.match(
		page,
		/const storefront = proStorefront\(proSellable, webCheckoutAvailable\(\)\)/,
		'the storefront must derive from proSellable AND the fail-closed webCheckoutAvailable() gate.',
	);
	assert.match(
		page,
		/\{:else if storefront === 'checkout'\}[\s\S]*?upgrade\.getPro/,
		'the "Get Pro" CTA must live under the checkout storefront so it is hidden when every perk is off or web checkout is unavailable.',
	);
	// Coach live with no web checkout link (decisions § 1826): Pro is sold
	// through the iPhone app, and the card must say so rather than render a buy
	// button that cannot take payment.
	const appOnly = page.match(/\{:else if storefront === 'app_only'\}([\s\S]*?)\{:else\}/);
	assert.ok(appOnly, 'the Pro card must carry an app_only branch.');
	assert.match(appOnly![1], /upgrade\.proInIosApp/, 'the app_only branch must point at the iPhone app.');
	assert.doesNotMatch(appOnly![1], /<button/, 'the app_only branch must not render a purchase button.');
	assert.match(
		page,
		/\{:else\}[\s\S]*?upgrade\.proComingSoon/,
		'when no perk is live the Pro card must fall back to the upgrade.proComingSoon teaser.',
	);
	assert.match(
		page,
		/\{#if coachOn\}[\s\S]*?upgrade\.proFeatCoachTitle/,
		'the Coach perk bullet must be gated on coachOn so the card never advertises a dead Coach.',
	);
	assert.match(
		page,
		/\{#if routeGenOn\}[\s\S]*?upgrade\.proFeatRouteGenTitle/,
		'the route-generation perk bullet must be gated on routeGenOn so the card never advertises deferred engines.',
	);
	// The plate-photo logger is a Pro perk that runs on the Coach's key: its
	// bullet needs both flags, and it must not make Pro sellable on its own.
	assert.match(
		page,
		/const platePhotoOn = coachOn && platePhotoEnabled\(\)/,
		'the plate-photo perk must be gated on coachOn && platePhotoEnabled(), the gate the logger renders under.',
	);
	assert.match(
		page,
		/\{#if platePhotoOn\}[\s\S]*?upgrade\.proFeatPlatePhotoTitle/,
		'the plate-photo perk bullet must be gated on platePhotoOn so the card never advertises a dead logger.',
	);
	const flag = read('src/lib/coach/coach_flag.ts');
	assert.match(flag, /PUBLIC_COACH_ENABLED/, 'coach_flag must read PUBLIC_COACH_ENABLED.');
	const rgFlag = read('src/lib/routes/route_gen_flag.ts');
	assert.match(rgFlag, /PUBLIC_ROUTE_GEN_ENABLED/, 'route_gen_flag must read PUBLIC_ROUTE_GEN_ENABLED.');
});

test('/app-capabilities.json publishes the same perk flags and web-checkout gate the storefront reads', () => {
	// Reason: the native clients have no server-rendered env, so they learn
	// whether Pro is sellable by reading this prerendered manifest
	// (decisions §466). It must derive from the SAME fail-closed gates the
	// web card reads — a hand-rolled second source of truth would drift and
	// let mobile sell a hollow Pro after web stopped. Mobile fails closed on
	// a missing key, so dropping a field here disables selling rather than
	// enabling it, but the flags must stay wired.
	const manifest = read('src/routes/app-capabilities.json/+server.ts');
	assert.match(
		manifest,
		/import \{ coachEnabled \} from '#lib\/coach\/coach_flag\.ts'/,
		'the capability manifest must derive `coach` from the shared coachEnabled() gate.',
	);
	assert.match(
		manifest,
		/import \{ routeGenEnabled \} from '#lib\/routes\/route_gen_flag\.ts'/,
		'the capability manifest must derive `route_gen` from the shared routeGenEnabled() gate.',
	);
	assert.match(
		manifest,
		/coach: coachEnabled\(\)[\s\S]*?route_gen: routeGenEnabled\(\)/,
		'the manifest body must publish both flags under the `coach` / `route_gen` keys the mobile parser reads.',
	);
	// decisions § 1826: mobile falls back to the web page only when the
	// deploy can take a payment there, so `web_checkout` must come from the
	// same fail-closed gate the web buy button renders under.
	assert.match(
		manifest,
		/import \{ webCheckoutAvailable \} from '#lib\/billing\/revenuecat\.ts'/,
		'the capability manifest must derive `web_checkout` from the shared webCheckoutAvailable() gate.',
	);
	assert.match(
		manifest,
		/web_checkout: webCheckoutAvailable\(\)/,
		'the manifest body must publish `web_checkout` under the key the mobile parser reads.',
	);
	// The AI plan assistant: mobile offers the box (and follows the coach's
	// describe link) only when the web box itself would render.
	assert.match(
		manifest,
		/import \{ aiPlanEnabled \} from '#lib\/training\/ai_plan_flag\.ts'/,
		'the capability manifest must derive `ai_plan` from the shared aiPlanEnabled() gate.',
	);
	assert.match(
		manifest,
		/ai_plan: coachEnabled\(\) && aiPlanEnabled\(\)/,
		'the manifest must publish `ai_plan` as coachEnabled() && aiPlanEnabled(), the gate the web box renders under.',
	);
	// The plate-photo logger, under the same both-flags gate /nutrition/log
	// renders its control under.
	assert.match(
		manifest,
		/import \{ platePhotoEnabled \} from '#lib\/nutrition\/plate_photo_flag\.ts'/,
		'the capability manifest must derive `plate_photo` from the shared platePhotoEnabled() gate.',
	);
	assert.match(
		manifest,
		/plate_photo: coachEnabled\(\) && platePhotoEnabled\(\)/,
		'the manifest must publish `plate_photo` as coachEnabled() && platePhotoEnabled().',
	);
	assert.match(
		manifest,
		/export const prerender = true/,
		'the manifest must be prerendered — adapter-static drops any endpoint that is not.',
	);
	// Its short cache on the release is pinned by release_web_cache.test.ts.
});

test('isLocked() fails closed on unknown tier (default = locked)', () => {
	// Reason: a transient auth-store load shouldn't briefly unlock a
	// Pro-only screen. `isLocked(feature)` reads `auth.isPro`, which is
	// false during loading; the implementation must return `!isPro()` so
	// the gate stays armed until the profile lands. Pinned because a
	// subtle refactor (e.g. checking `auth.user.tier === 'free'`)
	// inverts to "default unlocked" when `auth.user` is null.
	const source = read('src/lib/settings/features.ts');
	const block = source.match(/export function isLocked[\s\S]*?\n\}/);
	assert.ok(block, 'Could not locate isLocked() in features.ts.');
	assert.match(
		block![0],
		/!isPro\(\)/,
		'isLocked() must return !isPro() for Pro-only keys so an unknown tier defaults to locked.',
	);
});

test('the race page offers "Tailor it with AI" only under the AI plan box gate', () => {
	// The action spends a Coach message on load (PlanEditor runs a handed
	// description once), so with either flag unset it must not render at all.
	const page = read('src/routes/races/[id]/+page.svelte');
	assert.match(page, /const showAiPlan = coachEnabled\(\) && aiPlanEnabled\(\);/);
	assert.match(page, /if \(!showAiPlan \|\| !planRace \|\| !planHref \|\| effortRead === 'reading'\) return null;/);
	assert.match(page, /\{#if aiHref\}\s*<a class="btn btn-outline" href=\{aiHref\} data-testid="race-detail-tailor-ai">/);
});

function latestFunctionBody(name: string): string {
	const dir = resolve('..', 'backend', 'supabase', 'migrations');
	const open = `create or replace function public.${name}(`;
	let body = '';
	for (const file of readdirSync(dir).sort()) {
		const sql = readFileSync(resolve(dir, file), 'utf-8');
		const at = sql.lastIndexOf(open);
		if (at === -1) continue;
		const end = sql.indexOf('\n$$;', at);
		assert.ok(end !== -1, `${file}: ${name} has no closing $$;`);
		body = sql.slice(at, end);
	}
	assert.ok(body, `no migration defines public.${name}`);
	return body;
}

test('the self-adjusting plan is a Pro perk the server gates, not a locked screen', () => {
	// Issue #1753: free runners keep the plan page and its re-plan
	// suggestions. Only the automatic write is Pro, so the gate is the RPC.
	// Putting the key in PRO_ONLY_FEATURES would hide a free screen behind
	// <ProGate>; dropping is_pro() from the RPC would give the perk away;
	// gating the revert would trap a lapsed subscriber in a changed week.
	const source = read('src/lib/settings/features.ts');
	const registry = source.match(/export const GATED_FEATURES[\s\S]*?\n\};/);
	assert.ok(registry, 'Could not locate GATED_FEATURES in features.ts.');
	assert.match(
		registry![0],
		/plan_auto_adjust: \{\s*label: 'features\.planAutoAdjust\.label',\s*description: 'features\.planAutoAdjust\.description',/,
		'plan_auto_adjust must be registered with its features.* label and description keys.',
	);
	const proOnly = source.match(/const PRO_ONLY_FEATURES = new Set<string>\(([\s\S]*?)\);/);
	assert.ok(proOnly, 'Could not locate PRO_ONLY_FEATURES in features.ts.');
	assert.doesNotMatch(
		proOnly![1],
		/plan_auto_adjust/,
		'plan_auto_adjust must stay out of PRO_ONLY_FEATURES: the plan page is free.',
	);

	const apply = latestFunctionBody('apply_plan_adjustment');
	assert.match(
		apply,
		/if not public\.is_pro\(\) then\s+raise exception using errcode = 'PADJ1', message = 'pro_required';/,
		'apply_plan_adjustment must refuse a free caller with PADJ1 pro_required.',
	);
	const firstWrite = apply.search(/^\s*(insert into|update|delete from)\s+\w/im);
	assert.ok(firstWrite !== -1, 'apply_plan_adjustment writes nothing.');
	assert.ok(
		apply.indexOf('public.is_pro()') < firstWrite,
		'apply_plan_adjustment must check is_pro() before its first write.',
	);
	assert.doesNotMatch(
		latestFunctionBody('revert_plan_adjustment'),
		/is_pro|PADJ1|pro_required/,
		'revert_plan_adjustment must never be Pro-gated.',
	);
});

test('the Pro card leads with the self-adjusting plan and states a trial only as the store offers it', () => {
	const page = read('src/routes/settings/upgrade/+page.svelte');
	const card = page.match(/<article class=\{\['tier tier-pro',[\s\S]*?<\/article>/);
	assert.ok(card, 'Could not locate the Pro card.');
	const first = card![0].match(/<ul class="tier-features">\s*<li[^>]*>([\s\S]*?)<\/li>/);
	assert.ok(first, 'The Pro card has no feature list.');
	assert.match(
		first![1],
		/upgrade\.proFeatPlanAdjustTitle/,
		'the first Pro bullet must be the plan that adjusts itself, ahead of the Coach.',
	);
	// The trial is a store introductory offer read at run time in the app
	// (decisions § 2615). Web has no checkout that carries one, so the page
	// may only say what the app will show, and only where it sends the buyer
	// to the app.
	const mentions = page.match(/upgrade\.proTrialNote/g) ?? [];
	assert.equal(mentions.length, 1, 'the trial note must render in exactly one place.');
	const appOnly = page.match(/\{:else if storefront === 'app_only'\}([\s\S]*?)\{:else\}/);
	assert.match(appOnly![1], /upgrade\.proTrialNote/, 'the trial note belongs to the app_only storefront.');
	const en = read('src/lib/i18n/locales/en.ts');
	const note = en.match(/"upgrade\.proTrialNote": "([^"]*)"/);
	assert.ok(note, 'en is missing upgrade.proTrialNote.');
	assert.match(note![1], /^If /, 'the trial note must be conditional on the store offering one.');
	assert.doesNotMatch(note![1], /\d/, 'the trial note must not promise a length or a price the store may not offer.');
});
