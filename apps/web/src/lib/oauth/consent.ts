// The OAuth consent screen and the connected-apps card (issue #1650,
// decisions § 3032). Supabase Auth's OAuth 2.1 server sends a client's
// authorize request to /oauth/consent?authorization_id=…; the page reads the
// request, the runner approves or denies it, and Auth redirects back to the
// client. Every call goes through supabase-js with the runner's own session.

import type { AuthOAuthServerApi, OAuthGrant } from '@supabase/supabase-js';
import type { MessageKey } from '../i18n/messages';
import { dbError } from '../core/supabase_error';
import { clientDisplayName } from './client_name';

export type OAuthServerClient = { auth: { oauth: AuthOAuthServerApi } };

/// Why a consent request could not be shown or answered. `gone` is Auth's
/// `oauth_authorization_not_found`, which it answers for an unknown id, an
/// expired request and a request made for another account alike.
export type ConsentFailure = 'missing' | 'gone' | 'answered' | 'signedOut' | 'network' | 'unsafeRedirect' | 'unknown';

export function classifyConsentError(e: unknown): Exclude<ConsentFailure, 'missing' | 'unsafeRedirect'> {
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

/// Letters that pass for a Latin one, folded to it; i, l, 1 and | fold
/// together, so OpenAl reads as OpenAI. The common Cyrillic and Greek
/// lookalikes, not every one Unicode holds.
const LOOKALIKES: Readonly<Record<string, string>> = {
	а: 'a', α: 'a', ɑ: 'a', с: 'c', ϲ: 'c', ԁ: 'd', е: 'e', ε: 'e', ɡ: 'g', һ: 'h', н: 'h',
	к: 'k', κ: 'k', п: 'n', ո: 'n', η: 'n', о: 'o', ο: 'o', '0': 'o', р: 'p', ρ: 'p', г: 'r',
	т: 't', τ: 't', υ: 'u', х: 'x', χ: 'x',
	i: 'l', '1': 'l', '|': 'l', ı: 'l', і: 'l', ӏ: 'l', ι: 'l',
};

/// A name as the eye reads it: styled letters, accents, case and lookalikes
/// folded, and everything between words a single space.
function skeleton(text: string): string {
	const plain = text
		.normalize('NFKD')
		.replace(/\p{M}/gu, '')
		// Greek capital eta looks like H, its small form like n.
		.replace(/Η/g, 'h')
		.toLowerCase();
	return [...plain]
		.map((c) => LOOKALIKES[c] ?? c)
		.join('')
		.replace(/[^\p{L}\p{N}]+/gu, ' ')
		.trim();
}

/// The brand word in a skeleton, however its letters are spaced ("Chat GPT").
const spaced = (word: string): string => [...skeleton(word)].join(' ?');

const NOT_AFTER_LETTER = '(?<!\\p{L})';
const NOT_BEFORE_LETTER = '(?!\\p{L})';

/// Dynamic client registration is open, so a client's name is whatever its
/// registrant typed. A name claiming a brand we know, sent to a host that brand
/// does not own, is the phishing shape the screen warns about. `complete` says
/// the brand documents every address its app returns to, which is what lets
/// the screen say another host is not the brand's; without it the screen says
/// only that it cannot confirm the host. Sources: docs/features/web_app_auth.md
/// § Which apps can sign in.
const BRANDS: ReadonlyArray<{ name: RegExp; hosts: readonly string[]; complete: boolean }> = [
	{
		name: new RegExp(`${spaced('claude')}|${spaced('anthropic')}`, 'u'),
		hosts: ['claude.ai', 'claude.com', 'anthropic.com'],
		complete: true,
	},
	{ name: new RegExp(spaced('chatgpt'), 'u'), hosts: ['chatgpt.com'], complete: true },
	{
		// Bounded, so an "Open Air" club is not OpenAI.
		name: new RegExp(`${NOT_AFTER_LETTER}${spaced('openai')}${NOT_BEFORE_LETTER}`, 'u'),
		hosts: ['chatgpt.com'],
		complete: false,
	},
	{
		// Bounded, so neither ngrok nor a "Max AI" coach is Grok or xAI.
		name: new RegExp(
			`(?<!n)grok|${NOT_AFTER_LETTER}${spaced('grok')}|${NOT_AFTER_LETTER}${spaced('xai')}${NOT_BEFORE_LETTER}`,
			'u',
		),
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
	const name = skeleton(clientName);
	const claimed = BRANDS.filter((b) => b.name.test(name));
	if (claimed.length === 0) return 'ok';
	if (claimed.some((b) => b.hosts.some((h) => hostname === h || hostname.endsWith(`.${h}`)))) return 'ok';
	return claimed.some((b) => b.complete) ? 'mismatch' : 'unconfirmed';
}

/// What a grant lets a client do, one line each. Auth refuses custom scopes
/// today (supabase/auth#2977), so every grant carries the same access, and the
/// screen names all of it, including what only a server flag turns on: the
/// food log (`mcp_food_log`, decisions § 3038), the session plan writes
/// (`mcp_plan_write`, decisions § 3042), food logging (`mcp_food_write`
/// with `mcp_food_log` and health-data consent, decisions § 3044) and the
/// training writes (`mcp_training_write`, decisions § 3045), the goals
/// (`mcp_goal_write`, decisions § 3119) and the gym routine writes
/// (`mcp_gym_write`, decisions § 3118). A runner approves the whole of it
/// once, so a flag switched on later reaches nothing they were not shown.
export type AccessLine = {
	heading: MessageKey;
	can: readonly MessageKey[];
	change: readonly MessageKey[];
	cannot: readonly MessageKey[];
};

export const TRAINING_READ: AccessLine = {
	heading: 'oauthConsent.readHeading',
	can: [
		'oauthConsent.canRuns',
		'oauthConsent.canWeekly',
		'oauthConsent.canPlan',
		'oauthConsent.canRaces',
		'oauthConsent.canRecords',
		'oauthConsent.canGoals',
		'oauthConsent.canSessions',
		'oauthConsent.canGym',
		'oauthConsent.canSessionCheckin',
		'oauthConsent.canFoodLog',
	],
	change: [
		'oauthConsent.changeSessionPlans',
		'oauthConsent.changeGymRoutines',
		'oauthConsent.changeFoodLog',
		'oauthConsent.changeTraining',
		'oauthConsent.changeGoals',
	],
	cannot: ['oauthConsent.cannotTracks', 'oauthConsent.cannotHeartRate', 'oauthConsent.cannotHealth', 'oauthConsent.cannotChange'],
};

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
	| { kind: 'ask'; authorizationId: string; clientName: string; host: string; scope: string; email: string }
	| { kind: 'redirect'; url: string };

export async function loadConsentRequest(client: OAuthServerClient, authorizationId: string): Promise<ConsentRequest> {
	const { data, error } = await client.auth.oauth.getAuthorizationDetails(authorizationId);
	if (error) throw dbError(error);
	if (!data) throw new Error('empty authorization details');
	if ('redirect_url' in data) return { kind: 'redirect', url: data.redirect_url };
	const host = redirectHost(data.redirect_uri);
	if (!host) throw Object.assign(new Error('unsafe redirect'), { consentFailure: 'unsafeRedirect' as const });
	return {
		kind: 'ask',
		authorizationId: data.authorization_id,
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

export function consentFailureOf(e: unknown): ConsentFailure {
	const tagged = (e as { consentFailure?: ConsentFailure } | null)?.consentFailure;
	return tagged ?? classifyConsentError(e);
}

export async function listConnectedApps(client: OAuthServerClient): Promise<OAuthGrant[]> {
	const { data, error } = await client.auth.oauth.listGrants();
	if (error) throw dbError(error);
	return [...(data ?? [])].sort((a, b) => b.granted_at.localeCompare(a.granted_at));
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
	return [...byName.values()].sort((a, b) => b.latestGrantedAt.localeCompare(a.latestGrantedAt));
}

/// Revokes every grant behind one app row. Stops at the first failure and
/// returns the ids already removed, so the card can drop exactly those.
export async function revokeConnectedAppGroup(
	client: OAuthServerClient,
	clientIds: readonly string[],
): Promise<{ revoked: string[]; error: unknown }> {
	const revoked: string[] = [];
	for (const id of clientIds) {
		try {
			await revokeConnectedApp(client, id);
		} catch (error) {
			return { revoked, error };
		}
		revoked.push(id);
	}
	return { revoked, error: null };
}
