// Run: node --test .github/actions/store-backend-link/link.test.mjs
// Stdlib only. Every server here listens on loopback on a port the OS picks.

import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { after, before, test } from 'node:test';
import { TOKEN_HEADER, createGate, createProxy, generateKeys, open, seal, tokenMatches } from './link.mjs';

const TOKEN = 'a'.repeat(64);
const URL_OK = 'https://four-plain-words-here.trycloudflare.com';

/** @param {import('node:http').Server} server */
function listen(server) {
	return new Promise((resolve) => {
		server.listen(0, '127.0.0.1', () => {
			const address = server.address();
			resolve(typeof address === 'object' && address !== null ? address.port : 0);
		});
	});
}

/** @type {import('node:http').Server} */
let stack;
/** @type {import('node:http').Server} */
let gate;
/** @type {import('node:http').Server} */
let forwarder;
let gatePort = 0;
let forwarderPort = 0;
/** @type {{ method?: string, url?: string, headers: import('node:http').IncomingHttpHeaders, body: string }[]} */
const seen = [];

before(async () => {
	stack = createServer((req, res) => {
		let body = '';
		req.on('data', (chunk) => (body += chunk));
		req.on('end', () => {
			seen.push({ method: req.method, url: req.url, headers: req.headers, body });
			res.writeHead(req.url === '/missing' ? 404 : 200, { 'content-type': 'application/json', 'x-stack': 'yes' });
			res.end(JSON.stringify({ echoed: body }));
		});
	});
	const stackPort = await listen(stack);
	gate = createGate({ token: TOKEN, upstreamPort: stackPort });
	gatePort = await listen(gate);
	// The real forwarder speaks https to the tunnel; the same proxy over http
	// stands in for it, with the forwarder's own admit rule.
	forwarder = createProxy({
		target: new URL(`http://127.0.0.1:${gatePort}`),
		admit: (headers) => ({ ...headers, [TOKEN_HEADER]: TOKEN }),
	});
	forwarderPort = await listen(forwarder);
});

after(() => {
	for (const server of [forwarder, gate, stack]) {
		server.closeAllConnections();
		server.close();
	}
});

test('the gate refuses a request without the token, and the stack never sees it', async () => {
	const before = seen.length;
	const bare = await fetch(`http://127.0.0.1:${gatePort}/auth/v1/health`);
	assert.equal(bare.status, 403);
	const wrong = await fetch(`http://127.0.0.1:${gatePort}/rest/v1/runs`, { headers: { [TOKEN_HEADER]: 'b'.repeat(64) } });
	assert.equal(wrong.status, 403);
	assert.equal(seen.length, before);
});

test('a request through the forwarder reaches the stack as a local one', async () => {
	const answer = await fetch(`http://127.0.0.1:${forwarderPort}/rest/v1/rpc/happening_near?limit=3`, {
		method: 'POST',
		headers: { apikey: 'anon', 'content-type': 'application/json', 'x-forwarded-host': 'evil.example', 'cf-connecting-ip': '203.0.113.9' },
		body: JSON.stringify({ lat: 1 }),
	});
	assert.equal(answer.status, 200);
	assert.equal(answer.headers.get('x-stack'), 'yes');
	assert.deepEqual(await answer.json(), { echoed: '{"lat":1}' });
	const request = seen.at(-1);
	assert.ok(request);
	assert.equal(request.method, 'POST');
	assert.equal(request.url, '/rest/v1/rpc/happening_near?limit=3');
	assert.equal(request.headers.apikey, 'anon');
	assert.equal(request.headers.host, `127.0.0.1:${/** @type {import('node:net').AddressInfo} */ (stack.address()).port}`);
	assert.equal(request.headers[TOKEN_HEADER], undefined, 'the token stops at the gate');
	assert.equal(request.headers['x-forwarded-host'], undefined);
	assert.equal(request.headers['cf-connecting-ip'], undefined);
});

test("the stack's own status comes back unchanged", async () => {
	const answer = await fetch(`http://127.0.0.1:${forwarderPort}/missing`);
	assert.equal(answer.status, 404);
});

test('an upstream that is down answers 502, not a hang', async () => {
	const dead = createServer();
	const deadPort = await listen(dead);
	await new Promise((resolve) => dead.close(resolve));
	const orphan = createGate({ token: TOKEN, upstreamPort: deadPort });
	const orphanPort = await listen(orphan);
	try {
		const answer = await fetch(`http://127.0.0.1:${orphanPort}/auth/v1/health`, { headers: { [TOKEN_HEADER]: TOKEN } });
		assert.equal(answer.status, 502);
	} finally {
		orphan.closeAllConnections();
		orphan.close();
	}
});

test('the token opens only with the private key it was sealed to', () => {
	const mine = generateKeys();
	const other = generateKeys();
	const endpoint = seal({ publicKey: mine.publicKey, url: URL_OK, anonKey: 'anon.jwt', token: TOKEN });
	assert.ok(!JSON.stringify(endpoint).includes(TOKEN), 'the endpoint file never holds the token in the clear');
	assert.deepEqual(open({ privateKey: mine.privateKey, endpoint }), { url: URL_OK, anonKey: 'anon.jwt', token: TOKEN });
	assert.throws(() => open({ privateKey: other.privateKey, endpoint }));
});

test('seal and open refuse anything that is not a quick tunnel URL or a 64-hex token', () => {
	const { publicKey, privateKey } = generateKeys();
	assert.throws(() => seal({ publicKey, url: 'http://127.0.0.1:24321', anonKey: 'k', token: TOKEN }), /quick tunnel/);
	assert.throws(() => seal({ publicKey, url: 'https://x.trycloudflare.com.evil.example', anonKey: 'k', token: TOKEN }), /quick tunnel/);
	assert.throws(() => seal({ publicKey, url: URL_OK, anonKey: 'k', token: 'short' }), /64 hex/);
	assert.throws(() => seal({ publicKey, url: URL_OK, anonKey: '', token: TOKEN }), /anon key/);
	const endpoint = seal({ publicKey, url: URL_OK, anonKey: 'k', token: TOKEN });
	assert.throws(() => open({ privateKey, endpoint: { ...endpoint, url: 'https://evil.example' } }), /quick tunnel/);
	assert.throws(() => open({ privateKey, endpoint: null }), /not an object/);
});

test('tokenMatches takes only the exact token', () => {
	assert.equal(tokenMatches(TOKEN, TOKEN), true);
	assert.equal(tokenMatches(`${TOKEN}0`, TOKEN), false);
	assert.equal(tokenMatches(undefined, TOKEN), false);
	assert.equal(tokenMatches([TOKEN, TOKEN], TOKEN), false);
});
