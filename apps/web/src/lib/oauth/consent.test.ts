import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import { en } from '../i18n/locales/en';
import {
	CONNECTOR_AGE_COPY,
	CONSENT_FAILURE_COPY,
	CONSENT_PAGE_VERSION,
	CONNECTOR_LEVELS,
	LEVEL_COPY,
	RUN_NOTES_COPY,
	TRAINING_READ,
	appLevel,
	appRunNotes,
	connectAtLevel,
	answerConsentRequest,
	checkBeforeLeaving,
	checkNameHost,
	classifyConsentError,
	connectorAge,
	consentFailureOf,
	isFollowableRedirect,
	listConnectedApps,
	groupConnectedApps,
	holdReadOnly,
	hostNotice,
	revokeConnectedAppGroup,
	loadConsentRequest,
	preselectedLevel,
	readConnectorLevels,
	readConnectorRunNotes,
	recordConsentPage,
	requestAppLevel,
	redirectHost,
	retryable,
	revokeConnectedApp,
	runNotesToSave,
	setConnectorLevels,
	setConnectorRunNotes,
	type OAuthServerClient,
} from './consent';

test('Auth errors map to the failure the screen explains', () => {
	assert.equal(classifyConsentError({ name: 'AuthApiError', status: 404, code: 'oauth_authorization_not_found' }), 'gone');
	assert.equal(
		classifyConsentError({ name: 'AuthApiError', status: 400, code: 'validation_failed', message: 'authorization request is no longer pending' }),
		'answered',
	);
	assert.equal(
		classifyConsentError({ name: 'AuthApiError', status: 400, code: 'validation_failed', message: 'authorization request cannot be processed' }),
		'answered',
	);
	assert.equal(classifyConsentError({ name: 'AuthApiError', status: 400, code: 'validation_failed', message: 'authorization_id is required' }), 'unknown');
	assert.equal(classifyConsentError({ name: 'AuthRetryableFetchError', status: 0 }), 'network');
	assert.equal(classifyConsentError(new TypeError('Failed to fetch')), 'network');
	assert.equal(classifyConsentError({ name: 'AuthSessionMissingError', status: 400 }), 'signedOut');
	assert.equal(classifyConsentError({ name: 'AuthApiError', status: 403, code: 'bad_jwt' }), 'signedOut');
	assert.equal(classifyConsentError(null), 'unknown');
});

test('only a failure a second try can fix offers a retry', () => {
	assert.deepEqual(
		(Object.keys(CONSENT_FAILURE_COPY) as (keyof typeof CONSENT_FAILURE_COPY)[]).filter(retryable).sort(),
		['network', 'unknown'],
	);
});

test('every failure and access line names an English message', () => {
	const keys = [
		...Object.values(CONSENT_FAILURE_COPY),
		...Object.values(CONNECTOR_AGE_COPY),
		TRAINING_READ.heading,
		...TRAINING_READ.can,
		...TRAINING_READ.change,
		...TRAINING_READ.cannot,
		'oauthConsent.changeHeading',
	];
	for (const k of keys) assert.ok(k in en, `${k} is missing from en.ts`);
});

test('the redirect host is shown for https and loopback http only', () => {
	assert.equal(redirectHost('https://claude.ai/api/mcp/auth_callback'), 'claude.ai');
	assert.equal(redirectHost('http://localhost:33418/callback'), 'localhost:33418');
	assert.equal(redirectHost('http://127.0.0.1/callback'), '127.0.0.1');
	assert.equal(redirectHost('http://evil.example/callback'), null);
	assert.equal(redirectHost('javascript:alert(1)'), null);
	assert.equal(redirectHost('cursor://callback'), null);
	assert.equal(redirectHost('not a url'), null);
	assert.equal(isFollowableRedirect('https://claude.ai/x?code=1&state=2'), true);
	assert.equal(isFollowableRedirect('data:text/html,hi'), false);
});

// The addresses each app documents, with their sources, are in
// docs/features/web_app_auth.md § Which apps can sign in.
test('the page follows every connected app back to its documented address', () => {
	for (const [uri, host] of [
		['https://claude.ai/api/mcp/auth_callback', 'claude.ai'],
		['https://chatgpt.com/connector/oauth/some-callback-id', 'chatgpt.com'],
		['https://chatgpt.com/connector_platform_oauth_redirect', 'chatgpt.com'],
		['https://www.cursor.com/agents/mcp/oauth/callback', 'www.cursor.com'],
		['http://localhost:8787/callback', 'localhost:8787'],
	]) {
		assert.equal(redirectHost(uri), host);
		assert.equal(isFollowableRedirect(`${uri}?code=c&state=s`), true, uri);
	}
});

type HostCase = [name: string, host: string, want: ReturnType<typeof checkNameHost>];

const checkAll = (cases: HostCase[]) => {
	for (const [name, host, want] of cases) assert.equal(checkNameHost(name, host), want, `${name} at ${host}`);
};

test('a client named for Claude is trusted only at a host Claude owns', () => {
	checkAll([
		['Claude', 'claude.ai', 'ok'],
		['Claude', 'www.claude.ai', 'ok'],
		['Anthropic Claude', 'claude.com', 'ok'],
		['Claude Code', 'localhost:33418', 'ok'],
		['Claude', 'claude.ai.evil.example', 'mismatch'],
		['claude', 'notclaude.ai', 'mismatch'],
		['Claude', 'chatgpt.com', 'mismatch'],
		['My running bot', 'bot.example', 'ok'],
	]);
});

test('a client named for ChatGPT is trusted only at chatgpt.com', () => {
	checkAll([
		['ChatGPT', 'chatgpt.com', 'ok'],
		['ChatGPT by OpenAI', 'chatgpt.com', 'ok'],
		['ChatGPT', 'localhost:1455', 'ok'],
		['ChatGPT', 'chatgpt.com.evil.example', 'mismatch'],
		['ChatGPT', 'notchatgpt.com', 'mismatch'],
		['ChatGPT by OpenAI', 'evil.example', 'mismatch'],
		// OpenAI documents ChatGPT's addresses, not every OpenAI product's.
		['OpenAI', 'chatgpt.com', 'ok'],
		['OpenAI', 'evil.example', 'unconfirmed'],
	]);
});

test('a client named for Grok is confirmed only where xAI documents a return address', () => {
	checkAll([
		['Grok Build', 'www.cursor.com', 'ok'],
		['Grok Build', 'localhost:8787', 'ok'],
		['Grok', '127.0.0.1:8787', 'ok'],
		['Grok', 'grok.com', 'unconfirmed'],
		['Grok', 'evil.example', 'unconfirmed'],
		['xAI', 'x.ai.evil.example', 'unconfirmed'],
		['x.ai connector', 'evil.example', 'unconfirmed'],
		['Grok', 'www.cursor.com.evil.example', 'unconfirmed'],
	]);
});

test('a brand name is read as the eye reads it: case, spacing, accents and lookalikes', () => {
	const E = 'evil.example';
	checkAll([
		['CLAUDE', E, 'mismatch'],
		['C l a u d e', E, 'mismatch'],
		['Cla-ude', E, 'mismatch'],
		['Cláude', E, 'mismatch'],
		['CIaude', E, 'mismatch'],
		['\u0421l\u0430ude', E, 'mismatch'],
		['\uFF23\uFF4C\uFF41\uFF55\uFF44\uFF45', E, 'mismatch'],
		['Chat GPT', E, 'mismatch'],
		['Chat\u0420T ChatG\u0420T', E, 'mismatch'],
		['C\u0397ATGPT', E, 'mismatch'],
		['OpenAl', E, 'unconfirmed'],
		['0pen AI', E, 'unconfirmed'],
		['Gr0k', E, 'unconfirmed'],
		['C1aude', E, 'mismatch'],
		['Claude1', E, 'mismatch'],
		['OpenA1', E, 'unconfirmed'],
		['Cla\u3164ude', E, 'mismatch'],
		['\u115FClaude\uFFA0', E, 'mismatch'],
		['A\u039DTHROPIC', E, 'mismatch'],
		['\u050Crok', E, 'unconfirmed'],
		['C\u0142aude', E, 'mismatch'],
		['Gr\u00F8k', E, 'unconfirmed'],
		['SuperGrok', E, 'unconfirmed'],
		['G r o k', E, 'unconfirmed'],
	]);
});

test('a word an app adds to a brand name does not hide the brand', () => {
	const E = 'evil.example';
	checkAll([
		['OpenAIBot', E, 'unconfirmed'],
		['openaibot', E, 'unconfirmed'],
		['xAIbot', E, 'unconfirmed'],
		['xAI Assistant', E, 'unconfirmed'],
		['ClaudeBot', E, 'mismatch'],
		['claudecode', E, 'mismatch'],
		['ClaudeAI', E, 'mismatch'],
		['MyClaude', E, 'mismatch'],
		['MyAnthropic', E, 'mismatch'],
		['claudedesktop', E, 'mismatch'],
		['CLAUDEDESKTOP', E, 'mismatch'],
		['claudepro', E, 'mismatch'],
		['claudeofficial', E, 'mismatch'],
		['claudemcp', E, 'mismatch'],
		['theanthropic', E, 'mismatch'],
		['chatgptdesktop', E, 'mismatch'],
		['mythrekirapp', E, 'mismatch'],
		['openaimcp', E, 'unconfirmed'],
		['openaidesktop', E, 'unconfirmed'],
		['getopenai', E, 'unconfirmed'],
		['openairesearch', E, 'unconfirmed'],
		['xaidesktop', E, 'unconfirmed'],
		['xaimcp', E, 'unconfirmed'],
		['grokdesktop', E, 'unconfirmed'],
	]);
});

test('a given name before Claude stops excusing it once an assistant word follows', () => {
	const E = 'evil.example';
	checkAll([
		['Jean-Claude AI', E, 'mismatch'],
		['Saint Claude AI', E, 'mismatch'],
		['Marie-Claude Running Assistant', E, 'mismatch'],
		['jeanclaudedesktop', E, 'mismatch'],
		['Jean-Claude Trail Team', E, 'ok'],
	]);
});

test('a client named for Threkir is trusted only at our own hosts', () => {
	checkAll([
		['Threkir Support', 'threkir.com', 'ok'],
		['Threkir', 'www.threkir.com', 'ok'],
		['Threkir Support', 'support.example', 'mismatch'],
		['Thr\u0435kir', 'support.example', 'mismatch'],
		['Threkir', 'threkir.com.evil.example', 'mismatch'],
		['Claude for Threkir', 'claude.ai', 'ok'],
	]);
});

test('an ordinary name that only contains a brand by accident is not judged', () => {
	checkAll([
		['Open Air Runners', 'club.example', 'ok'],
		['OpenAir', 'club.example', 'ok'],
		['ngrok tunnel', 'club.example', 'ok'],
		['Max AI Coach', 'club.example', 'ok'],
		['Big Rokka', 'club.example', 'ok'],
		['Taxaid', 'club.example', 'ok'],
		['Philanthropic Miles', 'club.example', 'ok'],
		['Misanthropic Runners', 'club.example', 'ok'],
		['Claudette Coach', 'club.example', 'ok'],
		['Jean-Claude Running', 'club.example', 'ok'],
		['Marie Claude', 'club.example', 'ok'],
		['Saint-Claude Trail', 'club.example', 'ok'],
		['Xalapa Runners', 'club.example', 'ok'],
		['Claudet Trail', 'club.example', 'ok'],
		['Camille Claudel Run', 'club.example', 'ok'],
		['Lycanthropic Night Run', 'club.example', 'ok'],
		['Open Alps', 'club.example', 'ok'],
		['openairkino', 'club.example', 'ok'],
		['OpenAid', 'club.example', 'ok'],
		['Xaime', 'club.example', 'ok'],
		// The words together still claim the brand.
		['Jean-Claude and Claude', 'club.example', 'mismatch'],
	]);
});

// The check this one replaced matched the two words anywhere in a name.
test('every name holding "claude" or "anthropic" is still judged, but for the ordinary names', () => {
	const affixes = [
		'', 'a', 'ai', 'app', 'bot', 'by', 'code', 'desktop', 'e', 'for', 'get', 'hq', 'inc', 'io', 'mcp', 'my', 'new', 'of',
		'official', 'pro', 's', 'support', 'team', 'the', 'x', 'z', '1', '365',
	];
	const missed: string[] = [];
	let names = 0;
	for (const brand of ['claude', 'Claude', 'CLAUDE', 'anthropic', 'Anthropic', 'ANTHROPIC']) {
		for (const before of affixes) {
			for (const after of affixes) {
				for (const gap of ['', ' ', '-', '_', '.']) {
					names++;
					const name = `${before}${gap}${brand}${gap}${after}`;
					if (checkNameHost(name, 'evil.example') !== 'mismatch') missed.push(name);
				}
			}
		}
	}
	assert.ok(names > 20_000);
	assert.deepEqual(missed, []);
});

test('a name claiming two brands is trusted at either and flagged anywhere else', () => {
	checkAll([
		['Claude and ChatGPT', 'chatgpt.com', 'ok'],
		['Claude and ChatGPT', 'claude.ai', 'ok'],
		['Grok and ChatGPT', 'evil.example', 'mismatch'],
	]);
});

function fakeClient(oauth: Partial<OAuthServerClient['auth']['oauth']>): OAuthServerClient {
	return { auth: { oauth: oauth as OAuthServerClient['auth']['oauth'] } };
}

test('a pending request loads as a question with the redirect host', async () => {
	const client = fakeClient({
		getAuthorizationDetails: async () => ({
			data: {
				authorization_id: 'a1',
				redirect_uri: 'https://claude.ai/api/mcp/auth_callback',
				client: { id: 'c1', name: ' Claude ', uri: '', logo_uri: '' },
				user: { id: 'u1', email: 'runner@test.com' },
				scope: 'openid',
			},
			error: null,
		}),
	});
	assert.deepEqual(await loadConsentRequest(client, 'a1', neverAsked), {
		kind: 'ask',
		authorizationId: 'a1',
		clientId: 'c1',
		clientName: 'Claude',
		host: 'claude.ai',
		scope: 'openid',
		email: 'runner@test.com',
	});
});

test('the line under the host: a warning, a caution, or the usual advice', () => {
	assert.equal(hostNotice('Claude', 'claude.ai'), 'checkHost');
	assert.equal(hostNotice('My bot', 'bot.example'), 'checkHost');
	assert.equal(hostNotice('Claude', 'other.example'), 'mismatch');
	assert.equal(hostNotice('Grok', 'other.example'), 'unconfirmed');
	for (const host of ['claude.ai', 'other.example', 'localhost:8787']) assert.equal(hostNotice(null, host), 'unknownApp');
});

type ConfirmRequest = Extract<Awaited<ReturnType<typeof loadConsentRequest>>, { kind: 'confirm' }>;

const answeredClient = (redirectUrl: string, names: string[] | null) =>
	fakeClient({
		getAuthorizationDetails: async () => ({ data: { redirect_url: redirectUrl }, error: null }),
		listGrants: async () =>
			names === null
				? { data: null, error: { name: 'AuthRetryableFetchError', status: 0 } as never }
				: {
						data: names.map((name, i) => ({
							client: { id: `c${i}`, name, uri: '', logo_uri: '' },
							scopes: [],
							granted_at: '2026-12-01T00:00:00Z',
						})),
						error: null,
					},
	});

const named = (data: string | null) => async () => ({ data, error: null });
const neverAsked = async (): Promise<never> => assert.fail('the name is asked for only when Auth names no app');

test('an app approved before is confirmed again by name, at the address it returns to now', async () => {
	const url = 'https://other.example/cb?code=x';
	for (const connected of [['Claude'], ['Claude', 'My bot'], ['My bot', '\u0421laude']]) {
		const request = await loadConsentRequest(answeredClient(url, connected), 'a1', named(' My\u200b  bot '));
		const { grants, ...rest } = request as ConfirmRequest;
		assert.deepEqual(rest, { kind: 'confirm', url, host: 'other.example', clientName: 'My bot' }, String(connected));
		assert.ok(grants);
	}
});

test('an approved app is let go only while the list of connected apps is as it was', async (t) => {
	t.mock.method(console, 'error', () => {});
	const url = 'https://other.example/cb?code=x';
	const open = async (names: string[] | null) => (await loadConsentRequest(answeredClient(url, names), 'a1', named('Claude'))) as ConfirmRequest;
	const now = (names: string[] | null) => answeredClient(url, names);
	const request = await open(['Claude', 'My bot']);
	assert.equal(await checkBeforeLeaving(now(['Claude', 'My bot']), request), 'leave');
	assert.equal(await checkBeforeLeaving(now(['Claude']), request), 'changed', 'one removed');
	assert.equal(await checkBeforeLeaving(now([]), request), 'changed', 'all removed');
	assert.equal(await checkBeforeLeaving(now(['Claude', 'My bot', 'Third']), request), 'changed', 'one added');
	assert.equal(await checkBeforeLeaving(now(null), request), 'unread');
	assert.equal(await checkBeforeLeaving(now(['Claude']), await open(null)), 'changed', 'nothing to compare with');
	assert.equal(await checkBeforeLeaving(now([]), await open([])), 'changed', 'removed before the page read the list');
});

test('an app approved before is not named, or guessed from the list, when the database cannot say', async (t) => {
	t.mock.method(console, 'error', () => {});
	const answers = [
		named(null),
		named(' \u200b'),
		async () => ({ data: null, error: { code: '42501' } }),
		async () => ({ data: null, error: { code: 'PGRST202' } }),
		async () => {
			throw new TypeError('Failed to fetch');
		},
	];
	for (const [i, read] of answers.entries()) {
		const request = await loadConsentRequest(answeredClient('https://other.example/cb?code=x', ['Claude']), 'a1', read);
		assert.equal(request.kind, 'confirm');
		assert.equal(request.clientName, null, `answer ${i}`);
		assert.ok(request.grants, 'the list the check before leaving compares with is still read');
	}
});

test('an approved request whose redirect the page will not follow is refused', async () => {
	await assert.rejects(
		loadConsentRequest(answeredClient('http://other.example/cb?code=x', ['Claude']), 'a1', neverAsked),
		(e) => consentFailureOf(e) === 'unsafeRedirect',
	);
});

test('the page leaves only from the answer the runner gives', () => {
	const page = readFileSync(new URL('../../routes/oauth/consent/+page.svelte', import.meta.url), 'utf-8');
	const load = page.slice(page.indexOf('async function load()'), page.indexOf('$effect('));
	const answer = page.slice(page.indexOf('async function answerAgain('), page.indexOf('</script>'));
	assert.ok(load.length > 0 && answer.length > 0);
	assert.doesNotMatch(load, /leave\(|location/);
	assert.match(answer, /if \(check === 'leave'\) \{\s*await recordPage\(\);\s*leave\(request\.url\);\s*\} else if/);
	assert.match(answer, /connectAtLevel\([\s\S]*if \('failure' in result\) view = \{ kind: 'failed', failure: result\.failure \};\s*else leave\(result\.url\);/, 'only once the level is in force');
	assert.equal(page.match(/recordPage(\(\)|,)/g)?.length, 2);
	assert.equal(answer.match(/leave\(/g)?.length, 3, 'the repeat answer, the denial and the first approval');
	assert.match(load, /await connectorAge\([\s\S]*age === 'ok' \? \{ kind: 'ask', request \}/, 'no question before the age check');
	assert.equal(page.match(/window\.location\.assign/g)?.length, 1);
});

test('a request whose redirect the page will not follow is refused before it is shown', async () => {
	const client = fakeClient({
		getAuthorizationDetails: async () => ({
			data: {
				authorization_id: 'a1',
				redirect_uri: 'http://evil.example/cb',
				client: { id: 'c1', name: 'Claude', uri: '', logo_uri: '' },
				user: { id: 'u1', email: 'e' },
				scope: '',
			},
			error: null,
		}),
	});
	await assert.rejects(loadConsentRequest(client, 'a1', neverAsked), (e) => consentFailureOf(e) === 'unsafeRedirect');
});

test('an Auth error surfaces as its classified failure', async () => {
	const client = fakeClient({
		getAuthorizationDetails: async () => ({
			data: null,
			error: { name: 'AuthApiError', status: 404, code: 'oauth_authorization_not_found' } as never,
		}),
	});
	await assert.rejects(loadConsentRequest(client, 'a1', neverAsked), (e) => consentFailureOf(e) === 'gone');
});

test('the age answer is one of three, and a failed or unknown one throws rather than lets on', async () => {
	assert.equal(await connectorAge(async () => ({ data: 'ok', error: null })), 'ok');
	assert.equal(await connectorAge(async () => ({ data: 'under_18', error: null })), 'under_18');
	assert.equal(await connectorAge(async () => ({ data: 'age_unconfirmed', error: null })), 'age_unconfirmed');
	await assert.rejects(connectorAge(async () => ({ data: null, error: null })));
	await assert.rejects(connectorAge(async () => ({ data: null, error: { code: '42501', message: 'x' } })));
});

test('approve and deny never let supabase-js redirect on its own', async () => {
	const seen: Array<[string, unknown]> = [];
	const client = fakeClient({
		approveAuthorization: async (_id, opts) => {
			seen.push(['approve', opts]);
			return { data: { redirect_url: 'https://claude.ai/cb?code=x' }, error: null };
		},
		denyAuthorization: async (_id, opts) => {
			seen.push(['deny', opts]);
			return { data: { redirect_url: 'https://claude.ai/cb?error=access_denied' }, error: null };
		},
	});
	assert.equal(await answerConsentRequest(client, 'a1', true), 'https://claude.ai/cb?code=x');
	assert.equal(await answerConsentRequest(client, 'a1', false), 'https://claude.ai/cb?error=access_denied');
	assert.deepEqual(seen, [
		['approve', { skipBrowserRedirect: true }],
		['deny', { skipBrowserRedirect: true }],
	]);
});

test('connected apps list newest first, and revoke names the client', async () => {
	let revoked: string | null = null;
	const grant = (id: string, at: string) => ({ client: { id, name: id, uri: '', logo_uri: '' }, scopes: [], granted_at: at });
	const client = fakeClient({
		listGrants: async () => ({ data: [grant('old', '2026-01-01T00:00:00Z'), grant('new', '2026-12-01T00:00:00Z')], error: null }),
		revokeGrant: async ({ clientId }) => {
			revoked = clientId;
			return { data: {}, error: null };
		},
	});
	assert.deepEqual((await listConnectedApps(client)).map((g) => g.client.id), ['new', 'old']);
	await revokeConnectedApp(client, 'new');
	assert.equal(revoked, 'new');
});

test('several grants named the same app are one row: newest date, every client id', () => {
	const grant = (id: string, name: string, at: string) => ({ client: { id, name, uri: '', logo_uri: '' }, scopes: [], granted_at: at });
	const apps = groupConnectedApps([
		grant('c1', 'Claude', '2026-12-01T00:00:00Z'),
		grant('x1', 'Other tool', '2026-11-01T00:00:00Z'),
		grant('c2', 'claude ', '2026-12-20T00:00:00Z'),
		grant('c3', 'Claude', '2026-10-01T00:00:00Z'),
		grant('nameless', '  ', '2026-09-01T00:00:00Z'),
	]);
	assert.deepEqual(apps, [
		{ name: 'Claude', clientIds: ['c1', 'c2', 'c3'], latestGrantedAt: '2026-12-20T00:00:00Z' },
		{ name: 'Other tool', clientIds: ['x1'], latestGrantedAt: '2026-11-01T00:00:00Z' },
		{ name: 'nameless', clientIds: ['nameless'], latestGrantedAt: '2026-09-01T00:00:00Z' },
	]);
});

test('removing an app row revokes every grant behind it, past one that fails', async () => {
	const seen: string[] = [];
	const client = fakeClient({
		revokeGrant: async ({ clientId }) => {
			seen.push(clientId);
			return clientId === 'c3'
				? { data: null, error: { name: 'AuthApiError', message: 'boom', status: 500 } as never }
				: { data: {}, error: null };
		},
	});
	assert.deepEqual(await revokeConnectedAppGroup(client, ['c1', 'c2']), { revoked: ['c1', 'c2'], error: null });
	const partial = await revokeConnectedAppGroup(client, ['c4', 'c3', 'c5']);
	assert.deepEqual(partial.revoked, ['c4', 'c5']);
	assert.ok(partial.error);
	assert.deepEqual(seen, ['c1', 'c2', 'c4', 'c3', 'c5']);
});

test('the Connected apps card shows the consent screen\'s own list, not a second one', () => {
	const read = (path: string) => readFileSync(new URL(`../../${path}`, import.meta.url), 'utf-8');
	for (const file of ['lib/components/ConnectedAppsCard.svelte', 'routes/oauth/consent/+page.svelte']) {
		assert.match(read(file), /<ConnectedAppAccess \/>/, `${file} must render the shared access list`);
	}
	const list = read('lib/components/ConnectedAppAccess.svelte');
	for (const part of ['can', 'change', 'cannot']) assert.ok(list.includes(`TRAINING_READ.${part} as key`), part);
	assert.ok(!('connectedApps.access' in en), 'a one-sentence summary of the access drifted from the list before');
	assert.doesNotMatch(en['connectedApps.description'], /allowed to read/);
	assert.doesNotMatch(en['oauthConsent.heading'], /read your training/);
});

test('the screen names plan notes and steps, and that a note mentioning heart rate is held back', () => {
	assert.ok(TRAINING_READ.can.includes('oauthConsent.canPlan'));
	const line = en['oauthConsent.canPlan'];
	assert.match(line, /past and upcoming workouts with their steps and notes/);
	assert.match(line, /a coach or a template/);
	assert.match(line, /mentions heart rate is held back/);
	assert.ok(TRAINING_READ.cannot.includes('oauthConsent.cannotHeartRate'));
});

test('the screen names the session plan writes, limited to the runner\'s own plans', () => {
	assert.ok(TRAINING_READ.change.includes('oauthConsent.changeSessionPlans'));
	const line = en['oauthConsent.changeSessionPlans'];
	assert.match(line, /session plans/);
	assert.match(line, /create, edit and delete/);
	assert.match(line, /once Threkir switches it on/);
	assert.match(en['oauthConsent.cannotChange'], /anything other than what is listed under “It can change”/);
});

test('the screen names food logging, behind its switch and health-data consent, and leaves the runner\'s own entries alone', () => {
	assert.ok(TRAINING_READ.change.includes('oauthConsent.changeFoodLog'));
	const line = en['oauthConsent.changeFoodLog'];
	assert.match(line, /once Threkir switches it on/);
	assert.match(line, /only if you've given health-data consent/);
	assert.match(line, /add entries to your food log/);
	assert.match(line, /change or delete entries it added itself in the last 30 days/);
	assert.ok(TRAINING_READ.change.includes('oauthConsent.changeFoodOwn'));
	const own = en['oauthConsent.changeFoodOwn'];
	assert.match(own, /once Threkir switches it on/);
	assert.match(own, /only if you've given health-data consent/);
	assert.match(own, /only for an app you let edit and delete/);
	assert.match(own, /ask to change or delete a food entry you logged yourself/);
	assert.match(own, /Nothing changes until you approve it/);
	assert.doesNotMatch(line, /logged yourself/, 'logging food and changing what the runner logged are two lines');
	assert.doesNotMatch(`${line}${own}`, /weight/, 'and body weight is a third');
	assert.match(en['oauthConsent.cannotEditOwn'], /meals you entered yourself/);
	assert.match(en['oauthConsent.cannotEditOwn'], /finished follow-along sessions/);
	assert.match(en['oauthConsent.cannotEditOwn'], /when you connect it or later in Settings/);
	assert.ok(en['oauthConsent.cannotChange'].includes(en['oauthConsent.changeHeading']),
		'the cannot line points at the change heading the screen shows');
});

test('the screen names the training writes: a run the runner reports, and changes to planned workouts', () => {
	assert.ok(TRAINING_READ.change.includes('oauthConsent.changeTraining'));
	const line = en['oauthConsent.changeTraining'];
	assert.match(line, /once Threkir switches it on/);
	assert.match(line, /log a run you tell it you did/);
	assert.match(line, /no GPS or heart rate/);
	assert.match(line, /remove a run it logged if you haven't changed it since/);
	assert.match(line, /move, edit, add or skip them/);
	assert.match(line, /can be undone/);
	assert.match(line, /goes to your coach first/);
	assert.match(line, /default visibility for new runs/);
	assert.match(line, /anyone can see it and your followers are notified/);
});

test('the screen names the goals it reads and the goal writes, behind their switch and the runner\'s yes', () => {
	assert.ok(TRAINING_READ.can.includes('oauthConsent.canGoals'));
	assert.match(en['oauthConsent.canGoals'], /weekly distance goal/);
	assert.match(en['oauthConsent.canGoals'], /goal race and target time/);
	assert.ok(TRAINING_READ.change.includes('oauthConsent.changeGoals'));
	const line = en['oauthConsent.changeGoals'];
	assert.match(line, /once Threkir switches it on/);
	assert.match(line, /only after you say yes/);
	assert.match(line, /set, change or remove/);
	assert.match(line, /can be undone/);
	assert.match(line, /change only through your plan/);
});

test('the screen names the gym reads and the routine writes, and leaves the runner\'s own routines alone', () => {
	assert.ok(TRAINING_READ.can.includes('oauthConsent.canGym'));
	assert.match(en['oauthConsent.canGym'], /sets, reps and loads/);
	assert.ok(TRAINING_READ.change.includes('oauthConsent.changeGymRoutines'));
	const line = en['oauthConsent.changeGymRoutines'];
	assert.match(line, /once Threkir switches it on/);
	assert.match(line, /create gym routines/);
	assert.match(line, /delete the ones it created/);
	assert.match(en['oauthConsent.cannotEditOwn'], /routines, .* you entered yourself/);
});

test('the screen names gym and session logging and body weight, each with its limit', () => {
	assert.ok(TRAINING_READ.change.includes('oauthConsent.changeGymWorkouts'));
	const log = en['oauthConsent.changeGymWorkouts'];
	assert.match(log, /log a gym workout you tell it you did/);
	assert.match(log, /follow-along session you finished/);
	assert.match(log, /remove one it logged if you haven't changed it since/);
	assert.match(log, /private unless you share it/);
	assert.ok(TRAINING_READ.change.includes('oauthConsent.changeBodyWeight'));
	const weight = en['oauthConsent.changeBodyWeight'];
	assert.match(weight, /only if you've given health-data consent/);
	assert.match(weight, /already on your account are not sent/);
	assert.ok(TRAINING_READ.can.includes('oauthConsent.canRunNotes'));
	const notes = en['oauthConsent.canRunNotes'];
	assert.match(notes, /mentions heart rate is held back/);
	assert.match(notes, /once Threkir switches it on, and only for an app you turn it on for/);
	assert.match(notes, /off for each app until you turn it on, when you connect it or later in Settings/);
	assert.match(notes, /Notes can hold health details/);
});

test('page 5 says Threkir may ask in the chat, that only the runner\'s answer counts, and that Threkir still works', () => {
	assert.equal(TRAINING_READ.change.at(-1), 'oauthConsent.changeAskInChat');
	const ask = en['oauthConsent.changeAskInChat'];
	assert.match(ask, /^Only once Threkir switches it on: /);
	assert.match(ask, /Threkir may ask you itself inside the chat/);
	assert.match(ask, /Only your own answer counts as a yes/);
	assert.match(ask, /approve it in the chat or in Threkir/);
});

test('the screen names the rest of the plan: scores, gear, routes, water, saved meals, plan upkeep and settings', () => {
	assert.match(en['oauthConsent.canMore'], /saved routes \(never the map\)/);
	assert.match(en['oauthConsent.canMoreHealth'], /only if you've given health-data consent: your readiness and training load scores \(not your heart rate\)/);
	assert.match(en['oauthConsent.changeWater'], /only if you've given health-data consent: add water you tell it you drank\.$/);
	assert.match(en['oauthConsent.changeSavedMeals'], /only if you've given health-data consent: log one of your saved meals or recipes\.$/);
	assert.match(en['oauthConsent.changeNutritionPlan'], /only if you've given health-data consent: create a nutrition plan\.$/);
	assert.ok(!('oauthConsent.changeNutrition' in en), 'water, saved meals and the nutrition plan are a line each since page 5');
	assert.match(en['oauthConsent.changePlanUpkeep'], /pause, resume or rename a plan/);
	assert.match(en['oauthConsent.changePlanUpkeep'], /It cannot delete a plan, and it can end one only if you approve it\./);
	assert.match(en['oauthConsent.changePlanUpkeep'], /cannot delete a plan/);
	assert.match(en['oauthConsent.cannotEditOwn'], /or change your shoes, bikes, saved routes, water, saved meals, recipes or settings\./);
	assert.doesNotMatch(en['oauthConsent.cannotEditOwn'], /nutrition plan/);
});

test('the page version is recorded for the approved request, and tried twice', async (t) => {
	t.mock.method(console, 'error', () => {});
	const sent: unknown[] = [];
	const answers: ({ error: unknown } | Error)[] = [{ error: { code: '500' } }, { error: null }];
	const record = async (args: unknown) => {
		sent.push(args);
		const a = answers.shift()!;
		if (a instanceof Error) throw a;
		return a;
	};
	const args = { p_authorization_id: 'a1', p_page_version: CONSENT_PAGE_VERSION };
	assert.equal(await recordConsentPage(record, 'a1'), true);
	assert.deepEqual(sent, [args, args]);
	answers.push(new Error('timed out'), { error: { code: '42501' } });
	assert.equal(await recordConsentPage(record, 'a1'), false, 'two failures are reported, never thrown');
	assert.equal(sent.length, 4);
});

test('the lines the page shows are the ones its version stands for', () => {
	const levels = CONNECTOR_LEVELS.flatMap((l) => [LEVEL_COPY[l].label, LEVEL_COPY[l].hint]);
	const lines = [...TRAINING_READ.can, ...TRAINING_READ.change, ...TRAINING_READ.cannot, ...levels].map((k) => `${k}=${en[k]}`);
	assert.deepEqual(
		[CONSENT_PAGE_VERSION, createHash('sha256').update(lines.join('\n')).digest('hex').slice(0, 16)],
		[5, '3adff3a7eb3941f8'],
		'What the page lists changed. If a web release has shown the old lines, raise CONSENT_PAGE_VERSION and private.mcp_newest_consent_page() together, and give anything newly listed that version in private.mcp_first_page_listing(). Then update the digest.',
	);
});

const levelRow = (client_id: string, level: string, page_version = CONSENT_PAGE_VERSION) => ({
	client_id,
	level,
	page_version,
	page_is_current: page_version === CONSENT_PAGE_VERSION,
});
const readLevels = (...rows: ReturnType<typeof levelRow>[]) =>
	readConnectorLevels(async () => ({ data: rows, error: null }));

test('levels read as off where they are not switched on or not there yet, and any other failure is one', async () => {
	for (const code of ['0A000', 'PGRST202']) {
		assert.equal(await readConnectorLevels(async () => ({ data: null, error: { code, message: 'x' } })), null, code);
	}
	await assert.rejects(readConnectorLevels(async () => ({ data: null, error: { code: '42501', message: 'x' } })));
	await assert.rejects(readLevels(levelRow('a', 'everything')), /unknown connector level/);
	assert.deepEqual(await readLevels(levelRow('a', 'edit')), [
		{ clientId: 'a', level: 'edit', pageVersion: CONSENT_PAGE_VERSION, pageIsCurrent: true },
	]);
});

test('a repeat request shows the level the database gives for its own app, and never one it did not answer', async (t) => {
	t.mock.method(console, 'error', () => {});
	for (const level of ['read', 'add', 'edit']) {
		assert.equal(await requestAppLevel(async () => ({ data: level, error: null })), level);
	}
	assert.equal(await requestAppLevel(async () => ({ data: null, error: { code: '0A000' } })), null, 'levels are not switched on');
	for (const [why, read] of [
		['refused', async () => ({ data: null, error: { code: '42501' } })],
		['a database without the function yet', async () => ({ data: null, error: { code: 'PGRST202' } })],
		['no answer', async () => ({ data: null, error: null })],
		['a level this page does not know', async () => ({ data: 'everything', error: null })],
		['a level beside an error', async () => ({ data: 'read', error: { code: '500' } })],
		['a failed request', async () => { throw new TypeError('Failed to fetch'); }],
	] as const) {
		assert.equal(await requestAppLevel(read), 'unread', why);
	}
	const page = readFileSync(new URL('../../routes/oauth/consent/+page.svelte', import.meta.url), 'utf-8');
	assert.match(page, /requestAppLevel\(\(\) =>\s*supabase\s*\.rpc\('connector_request_app_level', \{ p_authorization_id: authorizationId \}/);
	assert.match(page, /\{#if levelNow === 'unread'\}[\s\S]*oauthConsent\.levelUnread[\s\S]*\{:else\}\s*<p>\{m\(LEVEL_COPY\[levelNow\]\.label\)\}/);
	assert.doesNotMatch(page, /\bappLevel\b/, 'the other connected apps say nothing about this one');
});

test('the consent page never selects editing and deleting for the runner, and keeps an app read-only', async () => {
	const levels = (await readLevels(levelRow('r', 'read'), levelRow('a', 'add'), levelRow('e', 'edit')))!;
	assert.deepEqual(['r', 'a', 'e', 'new'].map((id) => preselectedLevel(levels, id)), ['read', 'add', 'add', 'add']);
});

test('an app row shows one level for all its connections, or none when they differ', async () => {
	const levels = (await readLevels(levelRow('a', 'edit'), levelRow('b', 'add'), levelRow('old', 'add', 1)))!;
	assert.deepEqual(appLevel(levels, ['a']), { level: 'edit', canEdit: true, olderPage: false });
	assert.deepEqual(appLevel(levels, ['a', 'b']), { level: null, canEdit: true, olderPage: false });
	assert.deepEqual(appLevel(levels, ['b', 'old']), { level: 'add', canEdit: false, olderPage: true });
	assert.equal(appLevel(levels, ['a', 'just connected'])?.canEdit, false, 'a connection the list lacks is not guessed at');
	assert.equal(appLevel(levels, ['gone']), null);
});

test('a level is saved for every connection, and only the database\'s own answer counts', async (t) => {
	t.mock.method(console, 'error', () => {});
	const sent: unknown[] = [];
	const set = (answer: (id: string) => { data: unknown; error: unknown }) => async (args: { p_client_id: string }) => {
		sent.push(args);
		return answer(args.p_client_id);
	};
	assert.equal(await setConnectorLevels(set(() => ({ data: 'read', error: null })), ['a', 'b'], 'read'), true);
	assert.deepEqual(sent, [{ p_client_id: 'a', p_level: 'read' }, { p_client_id: 'b', p_level: 'read' }]);
	assert.equal(await setConnectorLevels(set(() => ({ data: 'add', error: null })), ['a'], 'read'), false, 'another level in force');
	assert.equal(await setConnectorLevels(set((id) => ({ data: 'edit', error: id === 'b' ? { code: '55000' } : null })), ['a', 'b'], 'edit'), false);
	for (const fail of ['error', 'throw']) {
		sent.length = 0;
		const partly = set((id) => {
			if (id === 'a' && fail === 'throw') throw new Error('down');
			return { data: 'read', error: id === 'a' ? { code: '500' } : null };
		});
		assert.equal(await setConnectorLevels(partly, ['a', 'b', 'c'], 'read'), false, fail);
		assert.equal(sent.length, 3, `${fail}: the rest are still lowered`);
	}
	assert.equal(await setConnectorLevels(async () => { throw new Error('timed out'); }, ['a'], 'read'), false);
});

test('an app is let in at the level chosen for it, or its approval is taken back and the code kept', async (t) => {
	t.mock.method(console, 'error', () => {});
	const run = async (level: 'read' | 'add' | 'edit' | null, saves: boolean, revokeFailures = 0) => {
		const calls: string[] = [];
		const result = await connectAtLevel(
			{
				holdReadOnly: async () => { calls.push('hold'); return true; },
				approve: async () => { calls.push('approve'); return 'https://x.example/cb?code=1'; },
				recordPage: async () => { calls.push('page'); },
				saveLevel: async (l) => { calls.push(l); return saves; },
				saveRunNotes: async () => assert.fail('a choice nobody made was saved'),
				revoke: async () => { calls.push('revoke'); if (revokeFailures-- > 0) throw new Error('down'); },
			},
			level,
		);
		return { result, calls };
	};
	const url = { url: 'https://x.example/cb?code=1' };
	assert.deepEqual(await run('read', true), { result: url, calls: ['hold', 'approve', 'page', 'read'] });
	assert.deepEqual(await run('add', true), { result: url, calls: ['approve', 'page', 'add'] });
	assert.deepEqual(await run(null, false), { result: url, calls: ['approve', 'page'] });
	for (const level of ['read', 'add', 'edit'] as const) {
		assert.deepEqual((await run(level, false)).result, { failure: 'levelNotSaved' }, level);
		assert.deepEqual((await run(level, false, 1)).result, { failure: 'levelNotSaved' }, `${level}, second try`);
		assert.deepEqual((await run(level, false, 2)).result, { failure: 'levelNotUndone' }, `${level}, never`);
	}
});

test('nothing is approved until the database holds a read-only choice', async (t) => {
	t.mock.method(console, 'error', () => {});
	const sent: unknown[] = [];
	const answers = [
		async () => ({ error: { code: '500' } }),
		async () => { throw new Error('timed out'); },
	];
	for (const answer of answers) {
		const result = await connectAtLevel(
			{
				holdReadOnly: () => holdReadOnly((args) => { sent.push(args); return answer(); }, 'a1'),
				approve: async () => assert.fail('approved'),
				recordPage: async () => {},
				saveLevel: async () => true,
				saveRunNotes: async () => true,
				revoke: async () => {},
			},
			'read',
		);
		assert.deepEqual(result, { failure: 'levelNotSaved' });
	}
	assert.deepEqual(sent, [{ p_authorization_id: 'a1' }, { p_authorization_id: 'a1' }]);
	assert.equal(await holdReadOnly(async () => ({ error: null }), 'a1'), true);
});

test('the run notes choice is saved after the level, and a failed save takes the approval back', async (t) => {
	t.mock.method(console, 'error', () => {});
	const run = async (notes: boolean | null, o: { level?: boolean; notes?: boolean; revokeFailures?: number } = {}) => {
		const calls: string[] = [];
		let revokeFailures = o.revokeFailures ?? 0;
		const result = await connectAtLevel(
			{
				holdReadOnly: async () => true,
				approve: async () => { calls.push('approve'); return 'https://x.example/cb?code=1'; },
				recordPage: async () => { calls.push('page'); },
				saveLevel: async (l) => { calls.push(l); return o.level ?? true; },
				saveRunNotes: async (allowed) => { calls.push(`notes ${allowed}`); return o.notes ?? true; },
				revoke: async () => { calls.push('revoke'); if (revokeFailures-- > 0) throw new Error('down'); },
			},
			'add',
			notes,
		);
		return { result, calls };
	};
	const url = { url: 'https://x.example/cb?code=1' };
	assert.deepEqual(await run(true), { result: url, calls: ['approve', 'page', 'add', 'notes true'] });
	assert.deepEqual(await run(false), { result: url, calls: ['approve', 'page', 'add', 'notes false'] });
	assert.deepEqual(await run(null), { result: url, calls: ['approve', 'page', 'add'] }, 'nothing is written for a choice left alone');
	assert.deepEqual(await run(true, { notes: false }), {
		result: { failure: 'notesNotSaved' },
		calls: ['approve', 'page', 'add', 'notes true', 'revoke'],
	});
	assert.deepEqual((await run(true, { notes: false, revokeFailures: 1 })).result, { failure: 'notesNotSaved' });
	assert.deepEqual((await run(true, { notes: false, revokeFailures: 2 })).result, { failure: 'notesNotUndone' });
	assert.deepEqual(await run(true, { level: false }), {
		result: { failure: 'levelNotSaved' },
		calls: ['approve', 'page', 'add', 'revoke'],
	}, 'the notes choice is not saved for an app that is not let in');
	for (const failure of ['notesNotSaved', 'notesNotUndone'] as const) {
		assert.match(en[CONSENT_FAILURE_COPY[failure]], /run titles and notes/);
		assert.equal(retryable(failure), false);
	}
});

test('the run notes box is never ticked for the runner, and connecting again does not turn it on', () => {
	assert.equal(runNotesToSave(null, 'a', true), null, 'no choice to save while it is not switched on');
	assert.equal(runNotesToSave([], 'a', false), null, 'an app that stays off is not written');
	assert.equal(runNotesToSave([], 'a', true), true);
	assert.equal(runNotesToSave(['a'], 'a', true), true);
	assert.equal(runNotesToSave(['a'], 'a', false), false, 'approved with the box empty, so off is what holds');
	assert.equal(runNotesToSave(['b'], 'a', false), null, "another app's choice is not this one's");
	const page = readFileSync(new URL('../../routes/oauth/consent/+page.svelte', import.meta.url), 'utf-8');
	assert.match(page, /let notesTicked = \$state\(false\);/);
	assert.deepEqual(
		page.match(/notesTicked = [^;)]+/g),
		['notesTicked = $state(false', 'notesTicked = false', 'notesTicked = allowed'],
		'only the runner ticks it',
	);
	assert.match(page, /runNotesToSave\(notesAllowed, clientId, notesTicked\)/);
});

test('which apps may read run notes is read fail-closed, and no choice shows while it is off', async () => {
	const rows = [
		{ client_id: 'a', run_notes_allowed: true },
		{ client_id: 'b', run_notes_allowed: false },
		{ client_id: 'c', run_notes_allowed: 'true' as unknown as boolean },
	];
	assert.deepEqual(await readConnectorRunNotes(async () => ({ data: rows, error: null })), ['a']);
	assert.deepEqual(await readConnectorRunNotes(async () => ({ data: null, error: null })), []);
	for (const code of ['0A000', 'PGRST202']) {
		assert.equal(await readConnectorRunNotes(async () => ({ data: null, error: { code } })), null, code);
	}
	await assert.rejects(readConnectorRunNotes(async () => ({ data: null, error: { code: '42501', message: 'denied' } })));
});

test('the run notes choice is saved to every connection, and one failure is reported', async (t) => {
	t.mock.method(console, 'error', () => {});
	const sent: unknown[] = [];
	const ok = async (args: unknown) => { sent.push(args); return { error: null }; };
	assert.equal(await setConnectorRunNotes(ok, ['a', 'b'], true), true);
	assert.deepEqual(sent, [{ p_client_id: 'a', p_allowed: true }, { p_client_id: 'b', p_allowed: true }]);
	const ids: string[] = [];
	const partly = async (args: { p_client_id: string }) => {
		ids.push(args.p_client_id);
		if (args.p_client_id === 'a') return { error: { code: '500' } };
		if (args.p_client_id === 'b') throw new Error('timed out');
		return { error: null };
	};
	assert.equal(await setConnectorRunNotes(partly, ['a', 'b', 'c'], false), false);
	assert.deepEqual(ids, ['a', 'b', 'c'], 'the rest are still turned off');
});

test("an app row's run notes box is on when any of its connections may read them", () => {
	assert.deepEqual(appRunNotes([], ['a', 'b']), { on: false, mixed: false });
	assert.deepEqual(appRunNotes(['a', 'b'], ['a', 'b']), { on: true, mixed: false });
	assert.deepEqual(appRunNotes(['a'], ['a', 'b']), { on: true, mixed: true });
	assert.deepEqual(appRunNotes(['z'], ['a', 'b']), { on: false, mixed: false });
});

test('the run notes choice names health details and says it is off until turned on', () => {
	assert.match(en[RUN_NOTES_COPY.label], /run titles and notes/);
	assert.match(en[RUN_NOTES_COPY.hint], /^Off unless you turn it on here/);
	assert.match(en[RUN_NOTES_COPY.hint], /notes can hold health details/);
	const card = readFileSync(new URL('../components/ConnectedAppsCard.svelte', import.meta.url), 'utf-8');
	assert.match(card, /notesErrorFor = app\.name;[\s\S]*?await loadRunNotes\(\);/, 'a failed save asks what holds now');
	assert.match(card, /data-testid="connected-apps-run-notes-load-error"/);
});

test('the database knows the version the page records', () => {
	const dir = new URL('../../../../backend/supabase/migrations/', import.meta.url);
	const newest = readdirSync(dir)
		.filter((f) => f.endsWith('.sql'))
		.sort()
		.flatMap((f) => [
			...readFileSync(new URL(f, dir), 'utf-8').matchAll(
				/create or replace function private\.mcp_newest_consent_page\(\)[\s\S]*?as \$\$\s*select (\d+);/g,
			),
		])
		.at(-1);
	assert.equal(Number(newest?.[1]), CONSENT_PAGE_VERSION);
});
