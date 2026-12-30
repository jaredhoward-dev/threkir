// The OAuth consent screen and the connected-apps card (issue #1650,
// decisions § 3032). Supabase Auth's OAuth 2.1 server sends a client's
// authorize request to /oauth/consent?authorization_id=…; the page reads the
// request, the runner approves or denies it, and Auth redirects back to the
// client. Every call goes through supabase-js with the runner's own session.

import { DEFAULT_SITE_URL } from '#lib/core/site_url.ts';
import type { AuthOAuthServerApi, OAuthGrant } from '@supabase/supabase-js';
import type { MessageKey } from '../i18n/messages';
import { dbError } from '../core/supabase_error';
import { clientDisplayName } from './client_name';

export type OAuthServerClient = { auth: { oauth: AuthOAuthServerApi } };

/// Why a consent request could not be shown or answered. `gone` is Auth's
/// `oauth_authorization_not_found`, which it answers for an unknown id, an
/// expired request and a request made for another account alike.
/// The last four are connectAtLevel()'s.
export type ConsentFailure =
	| 'missing' | 'gone' | 'answered' | 'signedOut' | 'network' | 'unsafeRedirect' | 'unknown'
	| ConnectFailure;

export type ConnectFailure = 'levelNotSaved' | 'levelNotUndone' | 'notesNotSaved' | 'notesNotUndone';

export function classifyConsentError(e: unknown): Exclude<ConsentFailure, 'missing' | 'unsafeRedirect' | ConnectFailure> {
	const err = (e ?? {}) as { name?: unknown; code?: unknown; status?: unknown; message?: unknown };
	if (err.name === 'AuthRetryableFetchError' || err.name === 'TypeError') return 'network';
	if (err.name === 'AuthSessionMissingError' || err.code === 'bad_jwt' || err.code === 'session_not_found') {
		return 'signedOut';
	}
	if (err.code === 'oauth_authorization_not_found' || err.status === 404) return 'gone';
	if (err.code === 'validation_failed' && typeof err.message === 'string' && /pending|cannot be processed/.test(err.message)) {
		return 'answered';
	}
	return 'unknown';
}

export const CONSENT_FAILURE_COPY: Record<ConsentFailure, MessageKey> = {
	missing: 'oauthConsent.errorMissing',
	gone: 'oauthConsent.errorGone',
	answered: 'oauthConsent.errorAnswered',
	signedOut: 'oauthConsent.errorSignedOut',
	network: 'oauthConsent.errorNetwork',
	unsafeRedirect: 'oauthConsent.errorUnsafeRedirect',
	unknown: 'oauthConsent.errorUnknown',
	levelNotSaved: 'oauthConsent.errorLevelNotSaved',
	levelNotUndone: 'oauthConsent.errorLevelNotUndone',
	notesNotSaved: 'oauthConsent.errorNotesNotSaved',
	notesNotUndone: 'oauthConsent.errorNotesNotUndone',
};

/// Whether retrying the same request can succeed.
export const retryable = (f: ConsentFailure): boolean => f === 'network' || f === 'unknown';

const LOOPBACK = new Set(['localhost', '127.0.0.1', '[::1]']);

/// The host a redirect sends the runner to, as the consent screen shows it:
/// the one fact about the client its registration cannot fake. Null for a URI
/// the page will not follow.
export function redirectHost(uri: string): string | null {
	let url: URL;
	try {
		url = new URL(uri);
	} catch {
		return null;
	}
	if (url.protocol === 'https:') return url.host || null;
	if (url.protocol === 'http:' && LOOPBACK.has(url.hostname)) return url.host;
	return null;
}

export const isFollowableRedirect = (uri: string): boolean => redirectHost(uri) !== null;

/// Letters that pass for a Latin one, folded to it. The common Cyrillic, Greek and
/// stroked or hooked Latin lookalikes, not every one Unicode holds.
const LOOKALIKES: Readonly<Record<string, string>> = {
	а: 'a', α: 'a', ɑ: 'a', с: 'c', ϲ: 'c', ҫ: 'c', ƈ: 'c', ԁ: 'd', đ: 'd', ð: 'd', ɗ: 'd', е: 'e', ε: 'e', ɛ: 'e',
	ɡ: 'g', ԍ: 'g', ǥ: 'g', ɠ: 'g', һ: 'h', н: 'h', ħ: 'h', к: 'k', κ: 'k', қ: 'k', ƙ: 'k', п: 'n', ո: 'n', η: 'n',
	о: 'o', ο: 'o', ø: 'o', ө: 'o', ɵ: 'o', р: 'p', ρ: 'p', ƥ: 'p', г: 'r', т: 't', τ: 't', ŧ: 't', ƭ: 't',
	υ: 'u', х: 'x', χ: 'x', ҳ: 'x',
	'|': 'l', ı: 'i', ɨ: 'i', ł: 'l', ƚ: 'l', і: 'i', ӏ: 'l', ι: 'i',
};

/// A name as the eye reads it: characters that draw nothing dropped, styled
/// letters, accents, case and lookalikes folded, and everything between words
/// a single space. i and l fold together, so OpenAl reads as OpenAI, unless
/// `keepI`.
function skeleton(text: string, keepI = false): string {
	const plain = text
		.normalize('NFKD')
		.replace(/[\p{M}\p{Default_Ignorable_Code_Point}]/gu, '')
		// Greek capitals eta and nu look like H and N, their small forms do not.
		.replace(/Η/g, 'h')
		.replace(/Ν/g, 'n')
		.replace(/(?<=\p{Ll})(?=\p{Lu})/gu, ' ')
		.toLowerCase();
	return [...plain]
		.map((c) => LOOKALIKES[c] ?? c)
		.join('')
		.replace(/i/g, keepI ? 'i' : 'l')
		.replace(/[^\p{L}\p{N}]+/gu, ' ')
		.trim();
}

/// A digit is either a letter in disguise ("C1aude") or a version ("Claude1"),
/// so a name is read both ways.
const readings = (name: string, keepI = false): string[] => [
	skeleton(name.replace(/0/g, 'o').replace(/1/g, keepI ? 'i' : 'l'), keepI),
	skeleton(name.replace(/\d/g, ' '), keepI),
];

/// The brand word in a skeleton, however its letters are spaced ("Chat GPT").
const spaced = (word: string): string => [...skeleton(word)].join(' ?');

/// Any of the words in a space-separated list. One string, not an array: a
/// quoted single word that is also an icon name pulls that icon into the font.
const anyOf = (words: string): string => `(?:${words.split(' ').map((w) => skeleton(w)).join('|')})`;

const START = '(?<!\\p{L})';
const WORD_END = '(?!\\p{L})';

/// The end of a brand word too short to match inside others: no letter
/// follows, or a word apps add to a name.
const END = `(?:${WORD_END}|(?=${anyOf(
	'agent ai api app assistant bot chat cloud code connector desktop grok help login max mcp mobile official plugin plus pro server support team web',
)}))`;

/// Claude matches inside any word but these: Claudette, Claudet, Claudel and
/// their like are people's names.
const CLAUDE = `${spaced('claude')}(?!${anyOf('tte ttes t l lle au')}${WORD_END})`;
/// Jean-Claude, Marie-Claude and Saint-Claude are a person or a town, until
/// the word goes on or a word for an assistant follows.
const CLAUDE_NAMES = `${START}${anyOf('jean marie saint')} ?`;
const ASSISTANT_WORD = `${START}${anyOf(
	'agent ai assistant bot chat chatbot code connector desktop gpt llm mcp haiku opus sonnet',
)}${WORD_END}`;
/// Philanthropic, misanthropic and lycanthropic end in the other brand word.
const ANTHROPIC = `(?<!${anyOf('phil mis lyc')})${spaced('anthropic')}`;

/// Dynamic client registration is open, so a client's name is whatever its
/// registrant typed. A name claiming a brand we know, sent to a host that brand
/// does not own, is the phishing shape the screen warns about. `complete` says
/// the brand documents every address its app returns to, which is what lets
/// the screen say another host is not the brand's; without it the screen says
/// only that it cannot confirm the host. Sources: docs/features/web_app_auth.md
/// § Which apps can sign in.
/// `literal` is matched with i and l kept apart.
const BRANDS: ReadonlyArray<{ name: RegExp; literal?: RegExp; hosts: readonly string[]; complete: boolean }> = [
	{ name: new RegExp(spaced('threkir'), 'u'), hosts: [new URL(DEFAULT_SITE_URL).hostname], complete: true },
	{
		name: new RegExp(
			`(?<!${CLAUDE_NAMES})${CLAUDE}|${CLAUDE}(?=\\p{L}|.*${ASSISTANT_WORD})|${ANTHROPIC}`,
			'u',
		),
		hosts: ['claude.ai', 'claude.com', 'anthropic.com'],
		complete: true,
	},
	{ name: new RegExp(spaced('chatgpt'), 'u'), hosts: ['chatgpt.com'], complete: true },
	{
		// Bounded, so an "Open Air" or "Open Alps" club is not OpenAI. Spelt out
		// in full it matches inside any word but OpenAir, OpenAid and OpenAim.
		name: new RegExp(`${START}${spaced('openai')}${END}`, 'u'),
		literal: /openai(?!r(?!esearch)|[dm]s?(?!\p{L}))/u,
		hosts: ['chatgpt.com'],
		complete: false,
	},
	{
		// Bounded, so neither ngrok nor a "Max AI" coach is Grok or xAI.
		name: new RegExp(`(?<!n)grok|${START}${spaced('grok')}|${START}${spaced('xai')}${END}`, 'u'),
		hosts: ['www.cursor.com'],
		complete: false,
	},
];

/// `mismatch`: the host is not the claimed brand's. `unconfirmed`: the brand
/// does not document where its app returns, so neither reading can be stated.
export type NameHostCheck = 'ok' | 'mismatch' | 'unconfirmed';

/// A loopback host is the runner's own machine (Claude Code, Grok Build): the
/// code goes to a program they run, never to a stranger's server, and any local
/// program may use any port, so it is never judged by name.
export function checkNameHost(clientName: string, host: string): NameHostCheck {
	const hostname = host.replace(/:\d+$/, '').toLowerCase();
	if (LOOPBACK.has(hostname)) return 'ok';
	const names = readings(clientName);
	const literalNames = readings(clientName, true);
	const claimed = BRANDS.filter(
		(b) => names.some((n) => b.name.test(n)) || literalNames.some((n) => b.literal?.test(n)),
	);
	if (claimed.length === 0) return 'ok';
	if (claimed.some((b) => b.hosts.some((h) => hostname === h || hostname.endsWith(`.${h}`)))) return 'ok';
	return claimed.some((b) => b.complete) ? 'mismatch' : 'unconfirmed';
}

/// The line under the host. `unknownApp` is a request Auth has already approved
/// whose app the database could not name either, so no name can be checked.
export type HostNotice = 'mismatch' | 'unconfirmed' | 'unknownApp' | 'checkHost';

export function hostNotice(clientName: string | null, host: string): HostNotice {
	if (clientName === null) return 'unknownApp';
	const check = checkNameHost(clientName, host);
	return check === 'ok' ? 'checkHost' : check;
}

/// What a grant lets a client do, one line each. Auth refuses custom scopes
/// today (supabase/auth#2977), so every grant carries the same access, and the
/// screen names all of it, including what only a server flag turns on: the
/// food log (`mcp_food_log`, decisions § 3038), the session plan writes
/// (`mcp_plan_write`, decisions § 3042), food logging (`mcp_food_write`
/// with `mcp_food_log` and health-data consent, decisions § 3044) and the
/// training writes (`mcp_training_write`, decisions § 3045), the goals
/// (`mcp_goal_write`, decisions § 3119), the gym routine writes
/// (`mcp_gym_write`, decisions § 3118) and gym workout logging
/// (`mcp_gym_log_write`, decisions § 3201). The lines with no flag here (run
/// notes, `canMore*`, body weight, nutrition, plan upkeep and gear) are named
/// before they are switched on (decisions § 3157; shoes and
/// bikes are built behind `mcp_gear`, decisions § 3198), as is the follow-along session in
/// `changeGymWorkouts`, and `cannotEditOwn` says this grant does not carry editing and deleting what the
/// runner entered.
///
/// An app approved on an older page is held to what that page listed (decisions
/// § 3189), so changing these lines, or the English text behind one, once
/// a release has shown them means a new CONSENT_PAGE_VERSION.
export type AccessLine = {
	heading: MessageKey;
	can: readonly MessageKey[];
	change: readonly MessageKey[];
	cannot: readonly MessageKey[];
};

/// Recorded with each approval. The database holds the app to that version on
/// every read and write, and refuses one above its own
/// private.mcp_newest_consent_page().
/// Page 5 (decisions § 3571) says that run titles and notes are each app's own
/// choice, gives food the runner logged a line apart from food the app logs,
/// gives water, saved meals and the nutrition plan a line each, and is the
/// first to say Threkir may ask about a change inside the chat.
export const CONSENT_PAGE_VERSION = 5;

/// How much one app may change (issue #1684 P3.2, decisions § 3216), narrowest
/// first. An app nobody chose for is at 'add', what `change` below lists.
export const CONNECTOR_LEVELS = ['read', 'add', 'edit'] as const;
export type ConnectorLevel = (typeof CONNECTOR_LEVELS)[number];

/// private.connector_edit_page(): the database refuses 'edit' to an app
/// approved on an older page, which did not offer it.
export const EDIT_LEVEL_PAGE = 3;

export const LEVEL_COPY: Record<ConnectorLevel, { label: MessageKey; hint: MessageKey }> = {
	read: { label: 'connectedApps.levelRead', hint: 'connectedApps.levelReadHint' },
	add: { label: 'connectedApps.levelAdd', hint: 'connectedApps.levelAddHint' },
	edit: { label: 'connectedApps.levelEdit', hint: 'connectedApps.levelEditHint' },
};

export const TRAINING_READ: AccessLine = {
	heading: 'oauthConsent.readHeading',
	can: [
		'oauthConsent.canRuns',
		'oauthConsent.canRunNotes',
		'oauthConsent.canMore',
		'oauthConsent.canWeekly',
		'oauthConsent.canPlan',
		'oauthConsent.canRaces',
		'oauthConsent.canRecords',
		'oauthConsent.canGoals',
		'oauthConsent.canSessions',
		'oauthConsent.canGym',
		'oauthConsent.canSessionCheckin',
		'oauthConsent.canFoodLog',
		'oauthConsent.canMoreHealth',
	],
	change: [
		'oauthConsent.changeSessionPlans',
		'oauthConsent.changeGymRoutines',
		'oauthConsent.changeGymWorkouts',
		'oauthConsent.changeFoodLog',
		'oauthConsent.changeFoodOwn',
		'oauthConsent.changeBodyWeight',
		'oauthConsent.changeWater',
		'oauthConsent.changeSavedMeals',
		'oauthConsent.changeNutritionPlan',
		'oauthConsent.changeTraining',
		'oauthConsent.changePlanUpkeep',
		'oauthConsent.changeGoals',
		'oauthConsent.changeGear',
		'oauthConsent.changeAskInChat',
	],
	cannot: [
		'oauthConsent.cannotTracks',
		'oauthConsent.cannotHeartRate',
		'oauthConsent.cannotHealth',
		'oauthConsent.cannotEditOwn',
		'oauthConsent.cannotChange',
	],
};

/// Reading run titles and notes is a choice of its own for each app (issue
/// #1684 P4.1b, decisions § 3551): off until the runner turns it on, whatever
/// the level, because a note can hold health details.
export const RUN_NOTES_COPY = {
	label: 'connectedApps.runNotesLabel',
	hint: 'connectedApps.runNotesHint',
} as const satisfies Record<string, MessageKey>;

/// Connected apps are for adults (decisions § 3114). The database answers for
/// the signed-in runner from their birth date and their 16+ confirmation, and
/// refuses the app's token itself, so this only decides what the page says.
export type ConnectorAge = 'ok' | 'under_18' | 'age_unconfirmed';

export const CONNECTOR_AGE_COPY: Record<Exclude<ConnectorAge, 'ok'>, MessageKey> = {
	under_18: 'oauthConsent.errorUnder18',
	age_unconfirmed: 'oauthConsent.errorAgeUnconfirmed',
};

/// Throws on a failed or unknown answer, so the page never offers Allow
/// without one.
export async function connectorAge(
	read: () => PromiseLike<{ data: unknown; error: unknown }>,
): Promise<ConnectorAge> {
	const { data, error } = await read();
	if (error) throw dbError(error);
	if (data === 'ok' || data === 'under_18' || data === 'age_unconfirmed') return data;
	throw new Error('unknown connector age state');
}

export type ConsentRequest =
	| { kind: 'ask'; authorizationId: string; clientId: string; clientName: string; host: string; scope: string; email: string }
	| { kind: 'confirm'; url: string; clientName: string | null; host: string; grants: string | null };

const unsafeRedirect = () => Object.assign(new Error('unsafe redirect'), { consentFailure: 'unsafeRedirect' as const });

/// The runner's grants as one comparable value, null when the list is empty:
/// the asking app was removed since.
async function readGrants(client: OAuthServerClient): Promise<string | null> {
	const list = await listConnectedApps(client);
	return list.length > 0 ? JSON.stringify(list.map((g) => [g.client.id, g.granted_at]).sort()) : null;
}

export type ReadRequestAppName = () => PromiseLike<{ data: string | null; error: unknown }>;

/// The app behind a request Auth approved by itself, whose answer carries no
/// client (decisions § 3405). Null when the database cannot say, and the page
/// then says it can't tell which app it is.
async function requestAppName(read: ReadRequestAppName): Promise<string | null> {
	try {
		const { data, error } = await read();
		if (!error) return clientDisplayName(data);
		console.error('oauth consent: app name not read', error);
	} catch (e) {
		console.error('oauth consent: app name not read', e);
	}
	return null;
}

export type ConfirmCheck = 'leave' | 'changed' | 'unread';

/// Asked when the runner allows an app approved before: it may have been
/// removed in another tab since the page opened, and the
/// page knows the app by a name others may share, so any change to the list refuses. A list that was
/// empty or could not be read when the page opened leaves nothing to compare
/// with and refuses too; one that cannot be read now is `unread`, and the runner can try again.
export async function checkBeforeLeaving(
	client: OAuthServerClient,
	request: Extract<ConsentRequest, { kind: 'confirm' }>,
): Promise<ConfirmCheck> {
	if (request.grants === null) return 'changed';
	try {
		return (await readGrants(client)) === request.grants ? 'leave' : 'changed';
	} catch (e) {
		console.error('oauth consent: connected apps not read', e);
		return 'unread';
	}
}

/// An app must be confirmed each time it returns to an address. For an app
/// approved before, Auth answers with the finished redirect instead of the
/// request's details; that is a question here too, and the URL, which carries
/// the code, is followed only when the runner says so.
export async function loadConsentRequest(
	client: OAuthServerClient,
	authorizationId: string,
	readAppName: ReadRequestAppName,
): Promise<ConsentRequest> {
	const { data, error } = await client.auth.oauth.getAuthorizationDetails(authorizationId);
	if (error) throw dbError(error);
	if (!data) throw new Error('empty authorization details');
	if ('redirect_url' in data) {
		const host = redirectHost(data.redirect_url);
		if (!host) throw unsafeRedirect();
		const [grants, clientName] = await Promise.all([
			readGrants(client).catch((e) => {
				console.error('oauth consent: connected apps not read', e);
				return null;
			}),
			requestAppName(readAppName),
		]);
		return { kind: 'confirm', url: data.redirect_url, clientName, host, grants };
	}
	const host = redirectHost(data.redirect_uri);
	if (!host) throw unsafeRedirect();
	return {
		kind: 'ask',
		authorizationId: data.authorization_id,
		clientId: data.client.id,
		clientName: clientDisplayName(data.client.name) ?? host,
		host,
		scope: data.scope,
		email: data.user.email,
	};
}

export async function answerConsentRequest(
	client: OAuthServerClient,
	authorizationId: string,
	approve: boolean,
): Promise<string> {
	const opts = { skipBrowserRedirect: true };
	const { data, error } = approve
		? await client.auth.oauth.approveAuthorization(authorizationId, opts)
		: await client.auth.oauth.denyAuthorization(authorizationId, opts);
	if (error) throw dbError(error);
	if (!data?.redirect_url) throw new Error('no redirect from consent');
	return data.redirect_url;
}

type RecordConsentPage = (args: {
	p_authorization_id: string;
	p_page_version: number;
}) => PromiseLike<{ error: unknown }>;

/// Called once Auth holds the approval and before the runner leaves with the
/// code. A record that fails twice does not undo what they allowed: the app
/// connects and reaches only what the oldest page listed.
export async function recordConsentPage(record: RecordConsentPage, authorizationId: string): Promise<boolean> {
	for (let attempt = 0; attempt < 2; attempt++) {
		try {
			const { error } = await record({ p_authorization_id: authorizationId, p_page_version: CONSENT_PAGE_VERSION });
			if (!error) return true;
			console.error('oauth consent: page version not recorded', error);
		} catch (e) {
			console.error('oauth consent: page version not recorded', e);
		}
	}
	return false;
}

export type ConnectorGrantLevel = {
	clientId: string;
	level: ConnectorLevel;
	pageVersion: number;
	pageIsCurrent: boolean;
};

const isLevel = (v: unknown): v is ConnectorLevel => (CONNECTOR_LEVELS as readonly unknown[]).includes(v);

type LevelRow = { client_id: string; level: string; page_version: number; page_is_current: boolean };

/// The level of each app the runner has connected, or null while levels are
/// not switched on for them (or the backend does not have them yet), when the
/// pages show no choice.
export async function readConnectorLevels(
	read: () => PromiseLike<{ data: LevelRow[] | null; error: unknown }>,
): Promise<ConnectorGrantLevel[] | null> {
	const { data, error } = await read();
	if (error) {
		const code = (error as { code?: unknown }).code;
		if (code === '0A000' || code === 'PGRST202') return null;
		throw dbError(error);
	}
	return (data ?? []).map((r) => {
		if (!isLevel(r.level)) throw new Error('unknown connector level');
		return { clientId: r.client_id, level: r.level, pageVersion: r.page_version, pageIsCurrent: r.page_is_current };
	});
}

/// How much the app behind a repeat request may change now, asked by the
/// request itself because Auth's answer names no app (decisions § 3543). Null
/// while levels are not switched on for this runner. Any other answer that is
/// not a level is `unread`, never a level the page would then be guessing at.
export async function requestAppLevel(
	read: () => PromiseLike<{ data: string | null; error: unknown }>,
): Promise<ConnectorLevel | 'unread' | null> {
	try {
		const { data, error } = await read();
		if (!error && isLevel(data)) return data;
		if ((error as { code?: unknown } | null)?.code === '0A000') return null;
		console.error('oauth consent: app level not read', error);
	} catch (e) {
		console.error('oauth consent: app level not read', e);
	}
	return 'unread';
}

/// What the consent page selects before the runner touches it. 'edit' is never
/// chosen for them, and an app they made read-only stays so.
export function preselectedLevel(levels: readonly ConnectorGrantLevel[], clientId: string): ConnectorLevel {
	return levels.find((l) => l.clientId === clientId)?.level === 'read' ? 'read' : 'add';
}

type SetConnectorLevel = (args: { p_client_id: string; p_level: ConnectorLevel }) => PromiseLike<{ data: unknown; error: unknown }>;

/// True only when the database answers that every connection is now at `level`.
/// Tries each one, so a failure does not leave the rest with more than chosen.
export async function setConnectorLevels(
	set: SetConnectorLevel,
	clientIds: readonly string[],
	level: ConnectorLevel,
): Promise<boolean> {
	let saved = true;
	for (const id of clientIds) {
		try {
			const { data, error } = await set({ p_client_id: id, p_level: level });
			if (!error && data === level) continue;
			console.error('connected apps: level not saved', error);
		} catch (e) {
			console.error('connected apps: level not saved', e);
		}
		saved = false;
	}
	return saved;
}

type HoldReadOnly = (args: { p_authorization_id: string }) => PromiseLike<{ error: unknown }>;

/// True only when the database answers that the app behind this request is
/// read-only.
export async function holdReadOnly(hold: HoldReadOnly, authorizationId: string): Promise<boolean> {
	try {
		const { error } = await hold({ p_authorization_id: authorizationId });
		if (!error) return true;
		console.error('oauth consent: read-only not held', error);
	} catch (e) {
		console.error('oauth consent: read-only not held', e);
	}
	return false;
}

type ConnectSteps = {
	/// Resolves true once the database holds the app to read-only.
	holdReadOnly: () => Promise<boolean>;
	approve: () => Promise<string>;
	recordPage: () => Promise<unknown>;
	saveLevel: (level: ConnectorLevel) => Promise<boolean>;
	saveRunNotes: (allowed: boolean) => Promise<boolean>;
	revoke: () => Promise<void>;
};

/// Approves an app at the level the runner chose, or not at all. The URL, which
/// carries the one-time code, comes back only once the level is in force; when
/// it could not be saved the approval is taken back. `level` null is a runner
/// with no levels to choose.
///
/// An approval with no level saved reads as 'add', and Auth lets the app back in
/// on a later request without asking again. So 'read' is in the database before
/// Auth is asked, wherever this page stops after that (decisions § 3236). The
/// other two need no such step: an unsaved one is 'add' or less.
///
/// `runNotes` is what to save for run titles and notes, null to leave what the
/// database holds. An unsaved one is off, so it needs no step before Auth
/// either; a save that fails takes the approval back, so the runner is never
/// told an app is connected as they chose when it is not.
export async function connectAtLevel(
	steps: ConnectSteps,
	level: ConnectorLevel | null,
	runNotes: boolean | null = null,
): Promise<{ url: string } | { failure: ConnectFailure }> {
	if (level === 'read' && !(await steps.holdReadOnly())) return { failure: 'levelNotSaved' };
	const url = await steps.approve();
	// The page first: the database refuses 'edit' to an app with none.
	await steps.recordPage();
	const levelSaved = level === null || (await steps.saveLevel(level));
	if (levelSaved && (runNotes === null || (await steps.saveRunNotes(runNotes)))) return { url };
	for (let attempt = 0; attempt < 2; attempt++) {
		try {
			await steps.revoke();
			return { failure: levelSaved ? 'notesNotSaved' : 'levelNotSaved' };
		} catch (e) {
			console.error('oauth consent: approval not taken back', e);
		}
	}
	return { failure: levelSaved ? 'notesNotUndone' : 'levelNotUndone' };
}

type RunNotesRow = { client_id: string; run_notes_allowed: boolean };

/// The connections that may read run titles and notes, or null while the
/// choice is not switched on for this runner (or the backend does not have it
/// yet), when the pages show none. Only a true from the database counts as on.
export async function readConnectorRunNotes(
	read: () => PromiseLike<{ data: RunNotesRow[] | null; error: unknown }>,
): Promise<string[] | null> {
	const { data, error } = await read();
	if (error) {
		const code = (error as { code?: unknown }).code;
		if (code === '0A000' || code === 'PGRST202') return null;
		throw dbError(error);
	}
	return (data ?? []).filter((r) => r.run_notes_allowed === true).map((r) => r.client_id);
}

/// What the consent page saves on approval. The box is never ticked for the
/// runner, so connecting again does not turn the choice on; an app that had it
/// on and is approved with the box empty has it turned off, because off is
/// what the page showed. Nothing is written for an app that stays off.
export function runNotesToSave(allowed: readonly string[] | null, clientId: string, ticked: boolean): boolean | null {
	if (allowed === null) return null;
	if (ticked) return true;
	return allowed.includes(clientId) ? false : null;
}

type SetConnectorRunNotes = (args: { p_client_id: string; p_allowed: boolean }) => PromiseLike<{ error: unknown }>;

/// True only when the database took the choice for every connection. Tries
/// each one, so a failure while turning it off does not leave the rest on.
export async function setConnectorRunNotes(
	set: SetConnectorRunNotes,
	clientIds: readonly string[],
	allowed: boolean,
): Promise<boolean> {
	let saved = true;
	for (const id of clientIds) {
		try {
			const { error } = await set({ p_client_id: id, p_allowed: allowed });
			if (!error) continue;
			console.error('connected apps: run notes choice not saved', error);
		} catch (e) {
			console.error('connected apps: run notes choice not saved', e);
		}
		saved = false;
	}
	return saved;
}

/// One app row's choice, over every connection behind it. On when any of them
/// may read, so the box never shows less than the app can reach and one click
/// stops them all; `mixed` says the rest may not.
export function appRunNotes(allowed: readonly string[], clientIds: readonly string[]): { on: boolean; mixed: boolean } {
	const count = clientIds.filter((id) => allowed.includes(id)).length;
	return { on: count > 0, mixed: count > 0 && count < clientIds.length };
}

/// One app row's level, over every connection behind it. `level` is null when
/// they differ. A connection the list does not have yet is not guessed at.
export type AppLevel = { level: ConnectorLevel | null; canEdit: boolean; olderPage: boolean };

export function appLevel(levels: readonly ConnectorGrantLevel[], clientIds: readonly string[]): AppLevel | null {
	const own = levels.filter((l) => clientIds.includes(l.clientId));
	if (own.length === 0) return null;
	return {
		level: own.every((l) => l.level === own[0].level) ? own[0].level : null,
		canEdit: own.length === clientIds.length && own.every((l) => l.pageVersion >= EDIT_LEVEL_PAGE),
		olderPage: own.some((l) => !l.pageIsCurrent),
	};
}

export function consentFailureOf(e: unknown): ConsentFailure {
	const tagged = (e as { consentFailure?: ConsentFailure } | null)?.consentFailure;
	return tagged ?? classifyConsentError(e);
}

/// ISO timestamps, compared by code unit as the phone does; a collation has no Dart twin.
function newestFirst(a: string, b: string): number {
	return a === b ? 0 : a < b ? 1 : -1;
}

export async function listConnectedApps(client: OAuthServerClient): Promise<OAuthGrant[]> {
	const { data, error } = await client.auth.oauth.listGrants();
	if (error) throw dbError(error);
	return [...(data ?? [])].sort((a, b) => newestFirst(a.granted_at, b.granted_at));
}

export async function revokeConnectedApp(client: OAuthServerClient, clientId: string): Promise<void> {
	const { error } = await client.auth.oauth.revokeGrant({ clientId });
	if (error) throw dbError(error);
}

/// One row per app on the Connected apps card. Supabase Auth registers a new
/// OAuth client each time an app signs up through dynamic client registration,
/// and Claude does that again for each place it connects from and each time
/// the connector is added again, so one runner can hold several
/// grants all named "Claude". They are one app to the runner: the row shows the
/// newest connection, how many there are, and removing it revokes every one.
export type ConnectedApp = {
	name: string;
	clientIds: string[];
	latestGrantedAt: string;
};

export function groupConnectedApps(grants: readonly OAuthGrant[]): ConnectedApp[] {
	const byName = new Map<string, ConnectedApp>();
	for (const g of grants) {
		const name = clientDisplayName(g.client.name) ?? g.client.id;
		const key = name.toLocaleLowerCase();
		const app = byName.get(key);
		if (!app) {
			byName.set(key, { name, clientIds: [g.client.id], latestGrantedAt: g.granted_at });
			continue;
		}
		app.clientIds.push(g.client.id);
		if (g.granted_at > app.latestGrantedAt) app.latestGrantedAt = g.granted_at;
	}
	return [...byName.values()].sort((a, b) => newestFirst(a.latestGrantedAt, b.latestGrantedAt));
}

/// Tries to revoke every grant behind one app row, past any that fails, and
/// returns the ids removed, so the card can drop exactly those, with the first
/// error.
export async function revokeConnectedAppGroup(
	client: OAuthServerClient,
	clientIds: readonly string[],
): Promise<{ revoked: string[]; error: unknown }> {
	const revoked: string[] = [];
	let failure: unknown = null;
	for (const id of clientIds) {
		try {
			await revokeConnectedApp(client, id);
			revoked.push(id);
		} catch (e) {
			failure ??= e;
		}
	}
	return { revoked, error: failure };
}
