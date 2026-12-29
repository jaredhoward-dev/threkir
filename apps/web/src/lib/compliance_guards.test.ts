import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readdirSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';

/**
 * Guards for the compliance docs that audit/gdpr + audit/third-party-data-flows
 * (2026-05-30) graded Critical: the published sub-processor disclosure had
 * `TODO` placeholders where a region / DPA must appear. A `TODO` in the Privacy
 * Policy's sub-processor table is an Art 13(1)(e/f) transparency failure and a
 * store-review reject trigger, so these pin the resolved values in place. The
 * regions are sourced from config (apps/backend/deployment.md + the fly.toml
 * primary_region) — if the deployment region changes, update both the config
 * and the row, and these guards confirm they stay in lockstep.
 */

const repoRoot = resolve(import.meta.dirname, '..', '..', '..', '..');
const subProcessors = readFileSync(
	resolve(repoRoot, 'docs', 'compliance', 'sub-processors.md'),
	'utf-8',
);

/** The single markdown table row whose first cell contains `label`. */
function rowFor(label: string): string {
	const line = subProcessors
		.split('\n')
		.find((l) => l.trimStart().startsWith('|') && l.includes(label));
	assert.ok(line, `sub-processors.md must have a table row for ${label}`);
	return line!;
}

test('Supabase sub-processor row declares a concrete region (not TODO)', () => {
	const row = rowFor('**Supabase**');
	assert.ok(
		!/TODO/i.test(row),
		`Supabase row must not carry a TODO region — Art 13(1)(f). Got: ${row}`,
	);
	assert.ok(
		row.includes('eu-west-2'),
		`Supabase row must name the deployment region (eu-west-2, per apps/backend/deployment.md). Got: ${row}`,
	);
});

test('Fly.io sub-processor row declares a concrete region (not TODO)', () => {
	const row = rowFor('**Fly.io**');
	assert.ok(
		!/TODO/i.test(row),
		`Fly.io row must not carry a TODO region — run tracks transit it. Got: ${row}`,
	);
	assert.ok(
		row.includes('lhr'),
		`Fly.io row must name the primary_region (lhr, per apps/job_worker/fly.toml). Got: ${row}`,
	);
});

test('transactional-email sub-processor is resolved, not a TODO provider', () => {
	const row = rowFor('transactional email');
	assert.ok(
		!/TODO/i.test(row),
		`The auth transactional-email row must be resolved (no TODO provider/region/DPA). ` +
			`config.toml declares no custom SMTP, so it defaults to Supabase's managed ` +
			`sender under the Supabase DPA — keep that documented. Got: ${row}`,
	);
});

test('the sub-processor table carries no unresolved region placeholder', () => {
	// Belt-and-braces against the Critical: ANY TODO that gates a region
	// value, however worded ("which region", "which API region", …). The
	// pattern is deliberately loose around the middle so a word insertion
	// can't slip a live placeholder past the guard. The Sentry row's
	// "US (default) — verify project region" is intentionally NOT matched
	// (it states a region + a verify action, no TODO keyword).
	const offenders = subProcessors
		.split('\n')
		.filter((l) => /TODO/i.test(l) && /region/i.test(l));
	assert.deepEqual(
		offenders,
		[],
		`sub-processors.md still has TODO placeholder(s) gating a region:\n  ${offenders.join('\n  ')}`,
	);
});

// Legal-page launch invariant (audit-findings 2026-05-30 High, gdpr):
// these pages carry TODO placeholders (controller identity, Art 27 reps,
// governing law) that only counsel + the registered legal entity can
// fill. The draft/operative switch is the literal `<div class="draft-
// banner">` element — while it's present the TODOs are an honest draft;
// once it's removed the page is live and must contain none.
const legalPages = [
	{ name: 'Privacy Policy', file: ['apps', 'web', 'src', 'routes', 'privacy', '+page.svelte'] },
	{ name: 'Terms of Service', file: ['apps', 'web', 'src', 'routes', 'terms', '+page.svelte'] },
	{ name: 'Cookie Notice', file: ['apps', 'web', 'src', 'routes', 'cookie-notice', '+page.svelte'] },
];
for (const { name, file } of legalPages) {
	test(`${name}: an operative (non-draft) page has no TODO placeholders`, () => {
		const src = readFileSync(resolve(repoRoot, ...file), 'utf-8');
		// The banner DIV (not the `.draft-banner` CSS rule) is the
		// operative/draft switch; removing it publishes the page.
		const isDraft = src.includes('<div class="draft-banner">');
		if (isDraft) return; // honest placeholder state — allowed
		assert.ok(
			!/TODO/i.test(src),
			`${name} has the draft banner removed (operative) but still contains TODO ` +
				`placeholders — fill the controller identity / governing law / Art 27 ` +
				`representative(s) before publishing, or restore the draft banner.`,
		);
	});
}

/**
 * The scraping integrations were removed on a legal memo: parkrun-import
 * scraped parkrun against its terms and accepted anyone's athlete number, and
 * UltraSignup's results leg read the site's internal name-keyed feed. Neither
 * may come back through a catalogue entry or a stray invoke.
 */
function sourceFiles(dir: string): string[] {
	return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
		const path = resolve(dir, entry.name);
		if (entry.isDirectory()) return sourceFiles(path);
		return /\.(ts|svelte)$/.test(entry.name) && !entry.name.endsWith('.test.ts') ? [path] : [];
	});
}

test('no integration card offers a scraped provider', () => {
	const availability = readFileSync(
		resolve(repoRoot, 'apps/web/src/lib/integrations/availability.ts'),
		'utf-8',
	);
	const providers = [...availability.matchAll(/\{\s*provider:\s*'([a-z]+)'/g)].map((m) => m[1]);
	assert.ok(providers.includes('strava'), 'read no catalogue out of availability.ts — re-anchor this guard');
	for (const scraped of ['parkrun', 'ultrasignup']) {
		assert.ok(!providers.includes(scraped), `${scraped} is back in the integration catalogue`);
	}
});

test('no web source invokes a scraping leg', () => {
	const src = resolve(repoRoot, 'apps/web/src');
	for (const file of sourceFiles(src)) {
		const text = readFileSync(file, 'utf-8');
		assert.ok(!text.includes('parkrun-import'), `${file} reaches the removed parkrun-import function`);
		assert.ok(
			!/ultraSignUp(FirstName|LastName|PersonId)/.test(text),
			`${file} sends an UltraSignup person to the removed results leg`,
		);
	}
});

/**
 * The Claude connector (issue #1650) hands training data to an assistant the
 * runner chose, which is not our sub-processor, so the Privacy Policy is the
 * only place the runner learns what crosses and what never does. Each phrase
 * below is a promise the consent screen and the `mcp` function also make; if
 * one goes, the published scope has drifted from the code.
 */
test('the Privacy Policy discloses the AI assistant connection, its limits and its revocation', () => {
	const privacy = readFileSync(resolve(repoRoot, 'apps/web/src/routes/privacy/+page.svelte'), 'utf-8')
		.replace(/\s+/g, ' ');
	assert.ok(privacy.includes('<h3 id="ai-connectors">'), 'no #ai-connectors section on /privacy');
	for (const phrase of [
		'This is off until you connect it yourself',
		"approve it on Threkir's consent screen",
		'whether you finished or did not finish (DNF)',
		'It never receives your GPS tracks or any location coordinates, your heart rate, runs imported from Strava or Garmin, data from Apple Health or Health Connect, or anything about your payments or subscription',
		'each with its date, targets, steps and notes, whether it was done, skipped or missed, and which of your runs completed it',
		'The notes can be ones you wrote or ones a coach or the author of a template wrote',
		'A note that mentions heart rate is held back whole, and heart-rate targets are never sent',
		'If a run the assistant cannot read completed a workout, it learns only that the workout was done',
		'It can change only the following, each only once we switch it on, and only when you ask it to',
		'it can log a run, walk, hike or ride you tell it you did, with its date, distance, time and climb but no GPS track or heart rate, saved with your default visibility for new runs',
		'it can change your planned workouts: move, edit, add or skip them',
		'the change goes to your coach first unless you choose to apply it yourself',
		'It can remove a run it logged if you have not changed it since',
		'It cannot edit or delete any other run, unless we switch on editing and deleting (below) and you allow it',
		'It does not receive the titles or notes of your runs until we switch that on',
		'only if you have given health-data consent: it can log a meal',
		'It can change or delete an entry it added in the last 30 days',
		'It cannot edit or delete entries you logged yourself, unless we switch on editing and deleting (below) and you allow it',
		'send only the targets, never those details, though your protein target follows your weight',
		'and, when it tries to log a run, that one of them overlaps it',
		'that one of them completed a planned workout, which tells it one happened that day',
		'you can undo it until the workout is done or changed again',
		'Without that consent, or once you withdraw it, it cannot add, change or delete anything in your food log',
		'It cannot change club plans, a plan someone shared with you, or anything in your account that this section does not list',
		'Deleting a plan does not delete the follow-along sessions you already did with it',
		'the gym workouts you logged, each with its date, title, duration and every set (exercise, set type, reps, load, effort and time)',
		'it can create a gym routine, with its exercises and each set\'s reps, load, effort and rest, and delete a routine it created',
		'It cannot edit or delete routines you made, unless we switch on editing and deleting (below) and you allow it',
		'It can remove one it logged if you have not changed it since',
		'it can save a weight you tell it. It is not sent the weights on your account',
		'read only; add, which lets it log new things, undo what it added and make the other changes listed above; or add, edit and delete',
		'it can create a nutrition plan when you follow none. It cannot change or replace a plan you already have',
		'and change or delete your saved meals and recipes. It cannot change your nutrition plan',
		'Once we switch the levels on, an assistant that is already connected gains nothing new by itself. If we then switch on something its consent screen did not list, to read or to change, it stays off for that assistant until you connect it again or allow it under Connected apps',
		'the name and distance of your saved routes, never their map or coordinates',
		'only if you have given health-data consent</strong>: your readiness and training load scores, but not the heart rate they may be worked out from',
		'what it gets leaves those activities out too, so it can differ from what you see in Threkir',
		'pause, resume or rename a plan; and add or change a race and its goal time',
		'It cannot delete a plan, and it can end one only if you approve it',
		'Threkir also asks you before a training plan is ended, because an ended plan cannot be made active again',
		'It cannot change any other setting, except the five named under editing and deleting (below)',
		'your distance, pace and weight units, the first day of your week and your default activity',
		'That record will be in your data export and deleted with your account too, and any health data in it is erased if you withdraw health-data consent',
		'correct the distance, time or start of a run you typed in by hand, but not of a recorded run',
		'it cannot edit or delete an activity that came from Strava, Garmin, Apple Health or Health Connect',
		'and you approve it in the chat or in Threkir',
		'The request is saved in Threkir first. Only once we switch it on, Threkir may then show its own question in the chat',
		'asks you before a change or delete to what you entered yourself in these kinds: your runs, gym workouts, gym routines, finished follow-along sessions, meals, water, saved meals, recipes and the five settings',
		'The question shows what is there now, which comes from our own records, and what it would become, or what would be deleted',
		'What it would become is what the assistant asked for, as we stored it, and the question marks that text as coming from the app, not from Threkir',
		"Threkir's own question covers only the kinds named in the paragraph above. Nothing else a connected assistant changes is filed as a request: it takes effect at once",
		'For an assistant with the add level, that is everything in the list under "It can change only the following"',
		'setting or removing a goal, editing or deleting one of your session plans, and changing or removing what the assistant added itself',
		'it is also these four: retiring a shoe or bike or bringing it back, setting which shoe or bike you used for a run, renaming a saved route, and linking a run to a saved route. You can undo all four. Threkir does not ask you about any of these itself',
		'Threkir does not ask you about any of these itself. The assistant must ask you first, and at most we rely on the assistant telling us that you agreed. We cannot check that it asked',
		'the question describes that part without quoting it, and the full before and after are in Threkir',
		'Only your own answer counts. The assistant telling us that you agreed is not enough',
		'nothing changes: the request waits in Threkir for 24 hours',
		'we cannot check that it does so honestly',
		'It leaves your lists, totals and records, and any public page, at once',
		'For 28 days you can restore it, or delete it for good without waiting',
		'Until it is erased it is in your data export, and deleting your account erases it too',
		'If you withdraw health-data consent, we erase at once the meals held there',
		'is not one of our sub-processors',
		'we do not send it anything on our own initiative',
		'Settings → Integrations → Connected apps',
		'Your food log, only if you have given health-data consent',
		'This is health data; without that consent, or once you withdraw it, the assistant cannot read it',
		'Your session check-in scores, only if you have given health-data consent',
		'A check-in score is health data; without that consent, or once you withdraw it, the assistant cannot read it',
		'We keep a record of which tools a connected assistant used and when, and whether each call worked, for 90 days',
		'never what it read or what you asked it',
		'The record is in your data export and is deleted with your account',
		'your weekly distance goal, your other run goals (their period, title and targets), and the goal race and target time of each active or paused training plan',
		'after you say yes in the chat, it can set, change or remove your weekly distance goal and your other run goals',
		"It cannot change your plan's goal race or target time except by changing the plan",
		'A goal title that mentions heart rate is held back whole',
	]) {
		assert.ok(privacy.includes(phrase), `/privacy no longer says: ${phrase}`);
	}
	const notice = readFileSync(resolve(repoRoot, 'apps/web/src/routes/health-data-notice/+page.svelte'), 'utf-8')
		.replace(/\s+/g, ' ');
	assert.ok(notice.includes('href="/privacy#ai-connectors"'), '/health-data-notice does not point at the connector section');
	assert.ok(
		notice.includes('only if you have given health-data consent, your food log'),
		'/health-data-notice no longer says the food log reaches a connected assistant only with health-data consent',
	);
	assert.ok(
		notice.includes('Apart from what the next two paragraphs describe, the only things it can change are your own session plans,') && notice.includes('your food log (it can add entries, and change or delete the ones it added in the last 30 days)') && notice.includes('which it can move, edit, add, skip or bring back'),
		'/health-data-notice no longer names what the assistant can change, food logging with consent included',
	);
	assert.ok(
		notice.includes('your gym routines (it can create one, and delete one it created)') && notice.includes('gym log (your logged gym workouts with their sets, reps and loads, and your gym routines)'),
		'/health-data-notice no longer names the gym log reads and the routine writes',
	);
	assert.ok(
		notice.includes("training plans with their workouts' steps and notes (a note that mentions heart rate is held back)"),
		'/health-data-notice no longer says plan notes reach a connected assistant, less any that mention heart rate',
	);
	assert.ok(
		notice.includes('What an assistant deletes is kept for 28 days in Recently deleted') && notice.includes('If you withdraw health-data consent, we erase at once the meals held there'),
		'/health-data-notice no longer says how long deleted items are kept and that withdrawing consent erases the health data among them',
	);
	assert.ok(
		notice.includes('and you approve it in the chat or in Threkir. Only once we switch it on, Threkir may show its own question in the chat. What is there now is taken from our own records; what it would become is what the assistant asked for, as we stored it, and the question marks it as coming from the app') && notice.includes('Threkir does not ask you itself about anything else an assistant changes. That is everything the two paragraphs above list, such as changes to your planned workouts, goals and session plans, and, for an assistant you allow to edit and delete, four more: retiring a shoe or bike, setting which shoe or bike you used for a run, renaming a saved route, and linking a run to a saved route. You can undo all four. All of those take effect at once') && notice.includes('and before ending a plan, which cannot be undone, and you approve it in the chat or in Threkir') && notice.includes('we rely on the assistant telling us that you agreed') && notice.includes('Only your own answer counts, and a question you do not answer changes nothing: the request waits in Threkir for 24 hours'),
		'/health-data-notice no longer says a change is approved in the chat or in Threkir, and that an unanswered question changes nothing',
	);
	assert.ok(
		notice.includes("anything new we switch on after it that an assistant's consent screen did not list stays off until you connect that assistant again or allow it under Connected apps"),
		'/health-data-notice no longer says an earlier connection gains nothing new by itself',
	);
	assert.ok(!privacy.includes('It can only read'), '/privacy still says the assistant can only read');
	for (const [page, text] of [['/privacy', privacy], ['/health-data-notice', notice]] as const) {
		assert.doesNotMatch(text, /(edit|change|delete)[^.]*recipes and nutrition plan/, `${page} says an assistant can change a nutrition plan, which no tool does`);
		assert.ok(!text.includes('which one you used'), `${page} again says "which one" for a shoe or bike`);
	}
	assert.ok(
		notice.includes('and the check-in scores you gave before a follow-along session, and only after'),
		'/health-data-notice no longer says session check-in scores reach a connected assistant only with health-data consent',
	);
	assert.ok(
		notice.includes('Settings → Integrations → Connected apps'),
		'/health-data-notice no longer names where the Connected apps card lives',
	);
});

/** Every stored column (a new one needs a sentence on both pages first), and the words that tell a reader it is kept. */
const KEPT_PAYMENT = {
	unmatched_payments: {
		id: ['the ID of the deleted registration or donation'],
		record_id: ['the ID of the deleted registration or donation'],
		stripe_payment_intent_id: ["Stripe's ID for the payment"],
		amount_cents: ['the amount and currency'],
		currency: ['the amount and currency'],
		reason: ['why we hold'],
		state: ['its status'],
		created_at: ['recorded, last changed and refunded'],
		state_changed_at: ['recorded, last changed and refunded'],
		event_id: ["the event's ID and the date you paid for"],
		instance_start: ["the event's ID and the date you paid for"],
		paid_event_id: ["the event's ID and the date you paid for, for as long as we keep the record"],
		paid_instance_start: ["the event's ID and the date you paid for, for as long as we keep the record"],
		refunded_at: ['recorded, last changed and refunded'],
		part_refunded_at: ['recorded, last changed and refunded'],
		failed_refund_ids: ['each refund that failed', 'Stripe ID, date and amount'],
		failed_refund_at: ['each refund that failed', 'Stripe ID, date and amount'],
		failed_refund_cents: ['each refund that failed', 'Stripe ID, date and amount'],
	},
	payment_problem_settlements: {
		problem_id: ['the ID of the deleted registration or donation'],
		reason: ['kind of problem'],
		settled_at: ['the date and a short note of what was done'],
		note: ['the date and a short note of what was done'],
	},
} as const;

test('/privacy and /delete-account say a second payment is recorded while its registration still exists', () => {
	const read = (path: string) => readFileSync(resolve(repoRoot, path), 'utf-8');
	const second = read('apps/web/src/routes/privacy/+page.svelte').match(/<li data-testid="unmatched-payment-record">.*<\/li>/)?.[0] ?? '';
	for (const phrase of ['whether or not you delete your account', 'until it is refunded, or a person has sorted it out, and for 180 days afterwards', "Stripe's ID for the payment", 'the amount and currency', "the event's ID and the date of the registration", 'The host is told how many second payments are still owed for that date, and never whose they are']) {
		assert.ok(second.includes(phrase), `/privacy section 7 no longer says: ${phrase}`);
	}
	const body = read('apps/web/src/lib/i18n/locales/en.ts').match(/"deleteAccount\.s4KeptPaymentBody": "(.*)"/)?.[1] ?? '';
	assert.ok(body.includes('If you paid twice for a registration, or we could not match a payment to a registration or donation, we keep the same kind of record'));
});

test('/privacy and /delete-account name everything kept about a payment after its record is deleted', () => {
	const read = (path: string) => readFileSync(resolve(repoRoot, path), 'utf-8');
	const types = read('apps/web/src/lib/database.types.ts');
	const pages = {
		'/privacy': read('apps/web/src/routes/privacy/+page.svelte').match(/<li data-testid="kept-payment-record">.*<\/li>/)?.[0],
		'/delete-account': read('apps/web/src/lib/i18n/locales/en.ts').match(/"deleteAccount\.s4KeptPaymentBody": "(.*)"/)?.[1],
	};
	for (const [table, told] of Object.entries(KEPT_PAYMENT)) {
		const row = types.match(new RegExp(`^ {6}${table}: \\{\\n {8}Row: \\{\\n([\\s\\S]*?)\\n {8}\\}`, 'm'))?.[1];
		assert.ok(row, `${table} is not in database.types.ts`);
		const untold = [...row.matchAll(/^\s*(\w+):/gm)].map((c) => c[1]).filter((c) => !(c in told));
		assert.deepEqual(untold, [], `${table} keeps something neither page mentions`);
		for (const [page, text] of Object.entries(pages)) {
			for (const phrase of Object.values(told).flat()) {
				assert.ok(text?.includes(phrase), `${page} no longer says: ${phrase}`);
			}
		}
	}
});
