import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { LEVEL_COPY, RUN_NOTES_COPY, TRAINING_READ } from './oauth/consent.ts';
import { guide } from './help/guides/connect-claude.ts';
import { guide as dataGuide } from './help/guides/your-data-and-privacy.ts';
import { translatableStrings } from './help/translate.ts';
import { SUPPORTED_LOCALES, type Locale } from './i18n/locale.ts';

/**
 * Text about a connected app is published before the ability it describes, so
 * its notice period can run (issue #1684, decisions § 3157). Until the ability
 * is on for everyone, each surface has to say "only once we switch it on": the
 * present tense would tell a runner that an app can do what it cannot.
 *
 * `null` is an ability with no switch yet. When it gets one, name it here; the
 * condition may go once `prod_config.json` has that switch on for everyone.
 *
 * A list is one sentence that needs several switches: it is off until all of
 * them are on. `planUpkeep` names races and goal times as well, which need
 * `mcp_race_write` to draft and `mcp_training_write` to save (decisions § 3229).
 *
 * `mcp_training_load_read` and `mcp_saved_routes` are built and named nowhere
 * here: `moreReads` and `moreHealthReads` each promise something else in the
 * same sentence (shoes and settings) that has no switch, so the condition
 * stays until all of the sentence has one (decisions § 3203, § 3218).
 *
 * The nutrition writes are three abilities, each with its own switches
 * (decisions § 3227, § 3228, § 3285). The Privacy Policy, the consent screen
 * (since page 5, decisions § 3571) and the help guide each give them a line
 * apiece; the health-data notice says all three in one sentence.
 *
 * `runNotes` is also each app's own choice, off until the runner turns it on
 * (decisions § 3551); its switch is named here once `prod_config.json` has it.
 *
 * `mcp_own_data_write` is built and named nowhere here either: `editOwn` covers
 * runs, routines, meals and more, and the switch opens gym workouts alone
 * (decisions § 3221).
 */
const ABILITIES = {
	sessionPlans: 'mcp_plan_write',
	gymRoutines: 'mcp_gym_write',
	food: 'mcp_food_write',
	training: 'mcp_training_write',
	goals: 'mcp_goal_write',
	// Also needs the runner's own yes for each app (decisions § 3550).
	runNotes: 'mcp_run_notes',
	gymWorkouts: 'mcp_gym_log_write',
	bodyWeight: null,
	moreReads: null,
	moreHealthReads: null,
	water: 'mcp_water_write',
	savedMealLog: ['mcp_saved_meals', 'mcp_food_log', 'mcp_food_write'],
	nutritionPlan: ['mcp_food_log', 'mcp_food_write'],
	planUpkeep: ['mcp_plan_upkeep', 'mcp_race_write', 'mcp_training_write'],
	// One switch for the list and the add; retiring an item and tagging a run
	// are edits, with a switch of their own (decisions § 3198).
	gearList: 'mcp_gear',
	gear: 'mcp_gear',
	gearEdit: 'mcp_gear_edit',
	// The units, first day of the week and default activity (decisions § 3269).
	settings: 'mcp_settings',
	levels: 'connected_app_levels',
	// Threkir's own question in the chat (decisions § 3563), first said on consent page 5; also needs a function key.
	chatQuestion: 'mcp_chat_question',
	editOwn: null,
	trash: 'recently_deleted',
} as const satisfies Record<string, string | readonly string[] | null>;
type Ability = keyof typeof ABILITIES;
/** A line or block that names several abilities keeps its condition while any of them is off. */
type Abilities = Ability | readonly Ability[];
const NUTRITION = ['water', 'savedMealLog', 'nutritionPlan'] as const satisfies readonly Ability[];

const APP_CONDITION: Record<Locale, RegExp> = {
	en: /once Threkir switches it on/,
	de: /erst,? wenn Threkir es freischaltet/i,
	fr: /quand Threkir l'active/,
	es: /cuando Threkir lo active/,
	ja: /Threkir ?が有効にした場合/,
	'pt-PT': /quando o Threkir o ativar/,
	'pt-BR': /quando o Threkir ativar/,
};
const LEGAL_CONDITION = /(once|unless|until) we switch ((it|each|that|editing and deleting|the levels) on|on (editing and deleting|the scores))/i;

const CONSENT_LINES: Record<string, Abilities> = {
	'oauthConsent.canRunNotes': 'runNotes',
	'oauthConsent.canMore': ['moreReads', 'gearList', 'settings'],
	'oauthConsent.canMoreHealth': 'moreHealthReads',
	'oauthConsent.changeSessionPlans': 'sessionPlans',
	'oauthConsent.changeGymRoutines': 'gymRoutines',
	'oauthConsent.changeGymWorkouts': 'gymWorkouts',
	'oauthConsent.changeFoodLog': 'food',
	'oauthConsent.changeFoodOwn': 'editOwn',
	'oauthConsent.changeAskInChat': 'chatQuestion',
	'oauthConsent.changeBodyWeight': 'bodyWeight',
	'oauthConsent.changeWater': 'water',
	'oauthConsent.changeSavedMeals': 'savedMealLog',
	'oauthConsent.changeNutritionPlan': 'nutritionPlan',
	'oauthConsent.changePlanUpkeep': 'planUpkeep',
	'oauthConsent.changeGear': 'gear',
	'oauthConsent.changeTraining': 'training',
	'oauthConsent.changeGoals': 'goals',
	'oauthConsent.cannotEditOwn': ['editOwn', 'gearEdit'],
};

const HELP_LINES: Record<string, Abilities> = {
	's1.b0.i5': 'runNotes',
	's1.b0.i6': 'moreReads',
	's1.b0.i7': 'moreHealthReads',
	's2.b1.i5': 'gymWorkouts',
	's2.b1.i6': 'bodyWeight',
	's2.b1.i7': ['planUpkeep', 'gear'],
	's2.b1.i8': 'water',
	's2.b1.i9': 'savedMealLog',
	's2.b1.i10': 'nutritionPlan',
	's3.b0': 'editOwn',
	's3.b1.i0': 'levels',
	's3.b1.i1': 'chatQuestion',
};

const DATA_GUIDE_TRASH = 's3.b0';

const PRIVACY_BLOCKS: Record<string, Abilities> = {
	'ai-connector-run-notes': 'runNotes',
	'ai-connector-writes-gym-workouts': 'gymWorkouts',
	'ai-connector-more-reads': ['moreReads', 'gearList'],
	'ai-connector-more-health-reads': 'moreHealthReads',
	'ai-connector-writes-weight': 'bodyWeight',
	'ai-connector-writes-water': 'water',
	'ai-connector-writes-saved-meals': 'savedMealLog',
	'ai-connector-writes-nutrition-plan': 'nutritionPlan',
	'ai-connector-writes-plan-upkeep': 'planUpkeep',
	'ai-connector-writes-gear': 'gear',
	'ai-connector-levels': 'levels',
	'ai-connector-earlier': 'levels',
	'ai-connector-edits': ['editOwn', 'gearEdit'],
	'ai-connector-approval': 'editOwn',
	'ai-connector-at-once': ['gearEdit', 'planUpkeep'],
	'ai-connector-trash': 'trash',
	'ai-connector-trash-retention': 'trash',
};

const NEW_ABILITY_WORDS =
	/log a gym workout|save a (body )?weight|titles? (and|or) (the )?notes|Recently deleted|editing and deleting|edit or delete (a run|routines you made|entries you|the ones you)|three levels|already connected|readiness|training load score|shoes? (and|or) (a )?bikes?|your saved routes|badges, streaks|saved meals|recipes|nutrition plan\b(?! you follow)|add water|rename or end a plan/i;

const repoRoot = resolve(import.meta.dirname, '..', '..', '..', '..');
const read = (path: string) => readFileSync(resolve(repoRoot, path), 'utf-8');
const { feature_flags: flags } = JSON.parse(read('apps/backend/ops/prod_config.json')) as {
	feature_flags: Record<string, { enabled: boolean }>;
};

function isOff(abilities: Abilities, switches = flags): boolean {
	return (typeof abilities === 'string' ? [abilities] : abilities).some((ability) => {
		const needs: string | readonly string[] | null = ABILITIES[ability];
		if (needs === null) return true;
		const names = typeof needs === 'string' ? [needs] : needs;
		for (const name of names) assert.ok(switches[name], `prod_config.json has no ${name}; re-anchor this guard`);
		return names.some((name) => switches[name]!.enabled !== true);
	});
}

type Block = { testid: string | null; text: string };

/** Each `<p>` and `<li>` of a page, whitespace collapsed and tags dropped. */
function blocksOf(page: string): Block[] {
	return [...page.matchAll(/<(p|li)\b([^>]*)>([\s\S]*?)<\/\1>/g)].map(([, , attrs, body]) => ({
		testid: /data-testid="([^"]+)"/.exec(attrs!)?.[1] ?? null,
		text: body!.split(/<[^>]+>/).join('').replace(/\s+/g, ' ').trim(),
	}));
}

/** The editing list is one sentence with its lead-in, which carries the condition for every item. */
function foldEditsList(page: string): string {
	const folded = page.replace(
		/(<p data-testid="ai-connector-edits">[\s\S]*?)<\/p>\s*<ul>([\s\S]*?)<\/ul>/,
		(_, lead: string, list: string) => `${lead} ${list.replace(/<\/?li>/g, ' ')}</p>`,
	);
	assert.notEqual(folded, page, '/privacy: no list after the ai-connector-edits lead-in');
	return folded;
}

const privacy = blocksOf(foldEditsList(read('apps/web/src/routes/privacy/+page.svelte')));
const notice = blocksOf(read('apps/web/src/routes/health-data-notice/+page.svelte'));

test('an ability with several switches is off until every one is on', () => {
	const names = ABILITIES.planUpkeep;
	const on = Object.fromEntries(names.map((name) => [name, { enabled: true }]));
	assert.equal(isOff('planUpkeep', on), false);
	for (const name of names) assert.equal(isOff('planUpkeep', { ...on, [name]: { enabled: false } }), true, name);
});

test('the Privacy Policy and health-data notice put each unreleased ability behind its switch', () => {
	for (const [testid, ability] of Object.entries(PRIVACY_BLOCKS)) {
		const block = privacy.find((b) => b.testid === testid);
		assert.ok(block, `/privacy has no ${testid}`);
		if (isOff(ability)) assert.match(block.text, LEGAL_CONDITION, testid);
	}
	const edits = notice.find((b) => b.testid === 'ai-connector-edits');
	assert.ok(edits, '/health-data-notice has no editing and deleting paragraph');
	if (isOff(['editOwn', 'gearEdit'])) assert.match(edits.text, LEGAL_CONDITION);
	const all = notice.map((b) => b.text).join(' ');
	if (isOff(['runNotes', 'moreReads', 'moreHealthReads', 'gearList'])) {
		assert.match(all, /Only once we switch each on, it can also read the titles and notes of your runs[^.]*badges, streaks and challenges[^.]*only with your health-data consent, your readiness and training load scores/);
	}
	if (isOff('levels')) assert.match(all, /Once we switch that choice on, anything new we switch on after it/);
	if (isOff('planUpkeep') || isOff('gear') || isOff(NUTRITION)) {
		assert.match(all, /Only once we switch each on, it can also mark a planned workout done[^.]*add shoes and bikes[^.]*only with your health-data consent, add water[^.]*create a nutrition plan/);
	}
	if (isOff('gymWorkouts') || isOff('bodyWeight')) {
		assert.match(all, /the only things it can change are [^.]*gym workouts and follow-along sessions[^.]*your body weight[^.]*, once we switch each on\./);
	}
});

test('no legal sentence names an unreleased ability without its condition', () => {
	if (!Object.keys(ABILITIES).some((a) => ABILITIES[a as Ability] === null)) return;
	for (const [page, blocks] of [['/privacy', privacy], ['/health-data-notice', notice]] as const) {
		const named = blocks.filter((b) => NEW_ABILITY_WORDS.test(b.text));
		assert.ok(named.length > 0, `${page}: found nothing to check`);
		for (const b of named) {
			assert.match(b.text, LEGAL_CONDITION, `${page} says this with no "once we switch it on": ${b.text}`);
		}
	}
});

test('every consent line that is not on yet says so, in every language', async () => {
	for (const key of TRAINING_READ.change) {
		assert.ok(CONSENT_LINES[key], `${key} is a new write: name its switch in CONSENT_LINES`);
	}
	const shown: readonly string[] = [...TRAINING_READ.can, ...TRAINING_READ.change, ...TRAINING_READ.cannot];
	for (const locale of SUPPORTED_LOCALES) {
		const catalogue = Object.values(await import(`./i18n/locales/${locale}.ts`))[0] as Record<string, string>;
		for (const [key, ability] of Object.entries(CONSENT_LINES)) {
			assert.ok(shown.includes(key), `${key} is not on the consent screen`);
			if (isOff(ability)) assert.match(catalogue[key] ?? '', APP_CONDITION[locale], `${locale} ${key}`);
		}
	}
});

test('the choice of editing and deleting says it does nothing yet, in every language', async () => {
	for (const locale of SUPPORTED_LOCALES) {
		const catalogue = Object.values(await import(`./i18n/locales/${locale}.ts`))[0] as Record<string, string>;
		for (const key of [LEVEL_COPY.edit.hint, 'connectedApps.levelEditConfirmBody']) {
			if (isOff('editOwn')) assert.match(catalogue[key] ?? '', APP_CONDITION[locale], `${locale} ${key}`);
		}
	}
});

test('the edit level says Threkir asks first for most changes and always before a plan is ended, and that the few done straight away can be undone', async () => {
	const { en } = await import('./i18n/locales/en.ts');
	const said = [
		en['oauthConsent.cannotEditOwn'],
		en[LEVEL_COPY.edit.hint],
		en['connectedApps.levelEditConfirmBody'],
		new Map(translatableStrings(guide)).get('s3.b1.i1') ?? '',
	];
	for (const line of said) {
		assert.match(line, /For most (of these )?changes,? Threkir (then )?asks you first/);
		assert.doesNotMatch(line, /before each/);
	}
	assert.match(
		said[1],
		/it always asks before a plan is ended, because that cannot be undone\. A few happen straight away, like retiring a shoe or renaming a saved route, and you can undo those\.$/,
	);
	for (const line of [said[0], said[2], said[3]]) {
		assert.match(
			line,
			/A few changes happen straight away\. You can undo these: retiring a shoe or bike, tagging a run with a shoe or bike, renaming a saved route, linking a run to it\. Ending a plan cannot be undone, so Threkir always asks you first: your plan ends only when you say yes\.$/,
		);
	}
});

test('the run notes choice says it waits for its switch and that notes can hold health details', async () => {
	const { en } = await import('./i18n/locales/en.ts');
	assert.match(en[RUN_NOTES_COPY.hint], /^Off unless you turn it on here/);
	assert.match(en[RUN_NOTES_COPY.hint], /notes can hold health details/);
	const policy = privacy.find((b) => b.testid === 'ai-connector-run-notes')?.text ?? '';
	assert.match(policy, /a separate choice for each app, off until you turn it on/);
	assert.match(policy, /notes can hold health details/);
	const told = notice.find((b) => b.testid === 'ai-connector-more')?.text ?? '';
	assert.match(told, /only for an assistant you turn that on for, a separate choice that is off until you do, because notes can hold health details/);
	assert.match(new Map(translatableStrings(guide)).get('s1.b0.i5') ?? '', /separate choice for each app, off until you turn it on[^.]*notes can hold health details/);
	for (const locale of SUPPORTED_LOCALES) {
		const catalogue = Object.values(await import(`./i18n/locales/${locale}.ts`))[0] as Record<string, string>;
		if (isOff('runNotes')) assert.match(catalogue[RUN_NOTES_COPY.hint] ?? '', APP_CONDITION[locale], locale);
	}
});

test('the question in the chat is promised only once it is switched on, and Threkir stays a place to answer', () => {
	const policy = privacy.find((b) => b.testid === 'ai-connector-approval')?.text ?? '';
	const told = notice.find((b) => b.testid === 'ai-connector-edits')?.text ?? '';
	for (const [page, text] of [['/privacy', policy], ['/health-data-notice', told]] as const) {
		assert.match(text, /you approve it in the chat or in Threkir/, page);
		assert.match(text, /the request waits in Threkir for 24 hours/, page);
		if (isOff('chatQuestion')) {
			assert.match(text, /Only once we switch it on, Threkir may (then )?show its own question in the chat/, page);
		}
	}
});

test('Threkir is said to ask only about what is filed as a request, and the rest is named', () => {
	const policy = privacy.find((b) => b.testid === 'ai-connector-approval')?.text ?? '';
	const atOnce = privacy.find((b) => b.testid === 'ai-connector-at-once')?.text ?? '';
	const told = notice.find((b) => b.testid === 'ai-connector-edits')?.text ?? '';
	for (const [page, text] of [['/privacy', policy], ['/health-data-notice', told]] as const) {
		assert.doesNotMatch(text, /asks you before each/, page);
		assert.doesNotMatch(text, /never from what the assistant sends/, page);
		assert.doesNotMatch(text, /before and after taken from our own records/, page);
		assert.match(text, /what it would\s+become is what the assistant asked for, as we stored it/i, page);
	}
	for (const [page, text] of [['/privacy', atOnce], ['/health-data-notice', told]] as const) {
		assert.match(text, /shoe or bike/, page);
		assert.match(text, /saved route/, page);
		assert.match(text, /we rely on the assistant telling us that you agreed/, page);
	}
	// Ending a plan is asked first, so it is not among what takes effect at once.
	assert.doesNotMatch(atOnce, /ends? a plan|ending a plan/);
	assert.doesNotMatch(told, /and ending a plan\. You can undo/);
	assert.match(policy, /Threkir also asks you before a training plan is ended/);
	assert.match(told, /before ending a plan, which cannot be undone/);
});

test('the help guide says the same of each new ability, in every language', async () => {
	for (const locale of SUPPORTED_LOCALES) {
		const text = locale === 'en'
			? guide
			: (await import(`./help/translations/${locale}/connect-claude.ts`)).translation;
		const strings = new Map(translatableStrings(text));
		for (const [path, ability] of Object.entries(HELP_LINES)) {
			if (isOff(ability)) assert.match(strings.get(path) ?? '', APP_CONDITION[locale], `${locale} ${path}`);
		}
	}
});

test('the data guide says Recently deleted waits for its switch, in every language', async () => {
	for (const locale of SUPPORTED_LOCALES) {
		const text = locale === 'en'
			? dataGuide
			: (await import(`./help/translations/${locale}/your-data-and-privacy.ts`)).translation;
		const said = new Map(translatableStrings(text)).get(DATA_GUIDE_TRASH) ?? '';
		assert.match(said, /28/, `${locale} ${DATA_GUIDE_TRASH}`);
		if (isOff('trash')) assert.match(said, APP_CONDITION[locale], `${locale} ${DATA_GUIDE_TRASH}`);
	}
});

test('the consent screen says this connection does not carry editing and deleting what the runner entered', async () => {
	const { en } = await import('./i18n/locales/en.ts');
	assert.ok(TRAINING_READ.cannot.includes('oauthConsent.cannotEditOwn'));
	const line = en['oauthConsent.cannotEditOwn'];
	assert.match(line, /^Edit or delete the runs, gym workouts, routines, finished follow-along sessions and meals you entered yourself/);
	assert.match(line, /no app gets it by itself/);
});

test('the levels are not on for everyone before Recently deleted', () => {
	// Allowing deletes promises a restore for 28 days (decisions § 3216).
	const on = (name: string) => {
		assert.ok(flags[name], `prod_config.json has no ${name}; re-anchor this guard`);
		return flags[name].enabled === true;
	};
	assert.ok(!on('connected_app_levels') || on('recently_deleted'));
});
