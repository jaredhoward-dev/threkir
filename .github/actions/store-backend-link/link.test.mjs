// Run: node --test .github/actions/store-backend-link/link.test.mjs
// Stdlib only. Every server here listens on loopback on a port the OS picks.

import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { once } from 'node:events';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { createServer, request } from 'node:http';
import { createServer as createTlsServer } from 'node:https';
import { connect } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, test } from 'node:test';
import { getCACertificates, setDefaultCACertificates } from 'node:tls';
import {
	TOKEN_HEADER,
	createForwarder,
	createGate,
	generateKeys,
	listenForwarder,
	listenGate,
	open,
	seal,
	tokenMatches,
} from './link.mjs';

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
	forwarder = createForwarder({ token: TOKEN, url: `http://127.0.0.1:${gatePort}` });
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

/**
 * An upstream that misbehaves, behind the real gate behind the real
 * forwarder: what the app's requests cross, less the tunnel.
 *
 * @param {import('node:http').RequestListener} upstream
 * @param {(context: { port: number, forwarderLog: string[], gateLog: string[] }) => Promise<void>} body
 */
async function throughTheLink(upstream, body) {
	/** @type {string[]} */
	const forwarderLog = [];
	/** @type {string[]} */
	const gateLog = [];
	const far = createServer(upstream);
	const middle = createGate({ token: TOKEN, upstreamPort: await listen(far), log: (line) => gateLog.push(line) });
	const near = createForwarder({
		token: TOKEN,
		url: `http://127.0.0.1:${await listen(middle)}`,
		log: (line) => forwarderLog.push(line),
	});
	try {
		await body({ port: await listen(near), forwarderLog, gateLog });
		assert.ok(![...forwarderLog, ...gateLog].some((line) => line.includes(TOKEN)), 'the token is never logged');
	} finally {
		for (const server of [near, middle, far]) {
			server.closeAllConnections();
			server.close();
		}
	}
}

/**
 * @param {() => boolean} condition
 * @param {string} what
 */
async function until(condition, what) {
	const deadline = Date.now() + 2_000;
	while (!condition()) {
		if (Date.now() > deadline) assert.fail(`not within 2 s: ${what}`);
		await new Promise((resolve) => setTimeout(resolve, 10));
	}
}

for (const framing of ['chunked', 'content-length']) {
	test(`an upstream reset part-way through a ${framing} response ends the client's request`, async () => {
		await throughTheLink(
			(req, res) => {
				res.writeHead(200, framing === 'chunked' ? {} : { 'content-length': '1000' });
				res.write('partial');
				setTimeout(() => req.socket.destroy(), 50);
			},
			async ({ port, forwarderLog, gateLog }) => {
				const answer = await fetch(`http://127.0.0.1:${port}/half`, { signal: AbortSignal.timeout(2_000) });
				assert.equal(answer.status, 200);
				await assert.rejects(answer.text(), (/** @type {Error} */ error) => error.name !== 'TimeoutError');
				await until(() => forwarderLog.length > 0 && gateLog.length > 0, 'both ends log the broken response');
				assert.equal(gateLog.length, 1);
				assert.match(gateLog[0], /^200 GET \/half broke off after \d+ ms: the upstream \(/);
				assert.equal(forwarderLog.length, 1);
				assert.match(forwarderLog[0], /^200 GET \/half broke off after \d+ ms: the upstream \(/);
			},
		);
	});
}

test('an upstream reset while the request body is still arriving answers 502', async () => {
	await throughTheLink(
		(req) => {
			req.once('data', () => req.socket.destroy());
		},
		async ({ port, gateLog }) => {
			/** @type {number | undefined} */
			let status;
			const client = request({ host: '127.0.0.1', port, method: 'POST', path: '/upload' }, (answer) => {
				status = answer.statusCode;
				answer.resume();
			});
			client.on('error', () => {});
			client.write('first part');
			await until(() => status !== undefined, 'the client hears about it with its body unfinished');
			assert.equal(status, 502);
			assert.deepEqual(gateLog, ['502 POST /upload upstream failed: socket hang up']);
			client.destroy();
		},
	);
});

test('a client that leaves part-way through its body is dropped at the far end too', async () => {
	let farEndClosed = false;
	let arrived = false;
	await throughTheLink(
		(req, res) => {
			req.once('data', () => (arrived = true));
			res.on('close', () => (farEndClosed = true));
		},
		async ({ port, forwarderLog, gateLog }) => {
			const client = connect(port, '127.0.0.1');
			client.write('POST /upload HTTP/1.1\r\nhost: localhost\r\ncontent-length: 1000\r\n\r\nfirst part');
			await until(() => arrived, 'the body starts to arrive');
			client.destroy();
			await until(() => farEndClosed, 'the stack sees the request end');
			await until(() => gateLog.length > 0, 'the gate logs it');
			assert.equal(forwarderLog.length, 1);
			assert.match(forwarderLog[0], /^--- POST \/upload broke off after \d+ ms: the client left$/);
			assert.equal(gateLog.length, 1);
		},
	);
});

test('a client that leaves part-way through a response is dropped at the far end too', async () => {
	let farEndClosed = false;
	await throughTheLink(
		(_req, res) => {
			res.write('partial');
			res.on('close', () => (farEndClosed = true));
		},
		async ({ port, forwarderLog }) => {
			const client = request({ host: '127.0.0.1', port, path: '/long' }, (answer) => {
				answer.on('error', () => {});
				answer.once('data', () => client.destroy());
			});
			client.on('error', () => {});
			client.end();
			await until(() => farEndClosed, 'the stack sees the request end');
			assert.equal(forwarderLog.length, 1);
			assert.match(forwarderLog[0], /^200 GET \/long broke off after \d+ ms: the client left$/);
		},
	);
});

test('an answer sent before the request body has finished still arrives whole', async () => {
	await throughTheLink(
		(req, res) => {
			res.writeHead(413, { connection: 'close' });
			res.end('too large', () => req.socket.destroySoon());
		},
		async ({ port }) => {
			let text = '';
			let ended = false;
			const client = request({ host: '127.0.0.1', port, method: 'POST', path: '/upload' }, (answer) => {
				assert.equal(answer.statusCode, 413);
				answer.on('data', (chunk) => (text += chunk));
				answer.on('end', () => (ended = true));
			});
			client.on('error', () => {});
			client.write('first part');
			await until(() => ended, 'the refusal arrives');
			assert.equal(text, 'too large');
			client.destroy();
		},
	);
});

test('the forwarder adds the token, keeps the app headers and drops the proxy ones', async () => {
	/** @type {import('node:http').IncomingHttpHeaders | undefined} */
	let got;
	const far = createServer((req, res) => {
		got = req.headers;
		res.writeHead(200, { 'x-stack': 'yes', 'cf-ray': 'abc', 'x-forwarded-for': '203.0.113.9' });
		res.end();
	});
	const farPort = await listen(far);
	const near = createForwarder({ token: TOKEN, url: `http://127.0.0.1:${farPort}` });
	try {
		const answer = await fetch(`http://127.0.0.1:${await listen(near)}/rest/v1/runs`, {
			headers: {
				apikey: 'anon',
				authorization: 'Bearer user',
				prefer: 'count=exact',
				'x-real-ip': '203.0.113.9',
				'x-forwarded-host': 'evil.example',
				'cf-connecting-ip': '203.0.113.9',
				[TOKEN_HEADER]: 'b'.repeat(64),
			},
		});
		assert.ok(got);
		assert.equal(got[TOKEN_HEADER], TOKEN, "the run's token replaces one the caller sent");
		assert.equal(got.host, `127.0.0.1:${farPort}`, 'the tunnel routes on its own hostname');
		assert.equal(got.apikey, 'anon');
		assert.equal(got.authorization, 'Bearer user');
		assert.equal(got.prefer, 'count=exact');
		for (const name of ['x-real-ip', 'x-forwarded-host', 'cf-connecting-ip']) assert.equal(got[name], undefined, name);
		assert.equal(answer.headers.get('x-stack'), 'yes');
		assert.equal(answer.headers.get('cf-ray'), null);
		assert.equal(answer.headers.get('x-forwarded-for'), null);
	} finally {
		for (const server of [near, far]) {
			server.closeAllConnections();
			server.close();
		}
	}
});

test('the gate and the forwarder listen on loopback and nowhere else', async () => {
	const log = () => {};
	const listeningGate = listenGate({ token: TOKEN, listenPort: 0, upstreamPort: 1, log });
	const { v4, v6 } = listenForwarder({ token: TOKEN, url: URL_OK, listenPort: 0, log });
	const address = (/** @type {import('node:http').Server} */ server) =>
		/** @type {import('node:net').AddressInfo | null} */ (server.address())?.address;
	try {
		await Promise.all([
			once(listeningGate, 'listening'),
			once(v4, 'listening'),
			// A machine without IPv6 loopback reports an error here instead.
			once(v6, 'listening').catch(() => {}),
		]);
		assert.equal(address(listeningGate), '127.0.0.1');
		assert.equal(address(v4), '127.0.0.1');
		if (v6.listening) assert.equal(address(v6), '::1');
	} finally {
		for (const server of [listeningGate, v4, v6]) server.close();
	}
});

// The tunnel's end is https. A certificate for "localhost" made for this test
// stands in for trycloudflare.com's.
test('over https the forwarder checks the certificate, then sends the same request', async () => {
	const dir = mkdtempSync(join(tmpdir(), 'store-link-tls-'));
	const trusted = getCACertificates('default');
	/** @type {import('node:http').IncomingMessage[]} */
	const got = [];
	/** @type {import('node:http').Server[]} */
	const servers = [];
	try {
		execFileSync(
			'openssl',
			['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1', '-subj', '/CN=localhost', '-addext', 'subjectAltName=DNS:localhost', '-keyout', join(dir, 'key.pem'), '-out', join(dir, 'cert.pem')],
			{ stdio: 'ignore' },
		);
		const cert = readFileSync(join(dir, 'cert.pem'), 'utf8');
		const far = createTlsServer({ key: readFileSync(join(dir, 'key.pem')), cert }, (req, res) => {
			got.push(req);
			res.end('over tls');
		});
		servers.push(far);
		const url = `https://localhost:${await listen(far)}`;
		const ask = async () => {
			const near = createForwarder({ token: TOKEN, url });
			servers.push(near);
			return fetch(`http://127.0.0.1:${await listen(near)}/auth/v1/health`);
		};

		const refused = await ask();
		assert.equal(refused.status, 502);
		assert.match(await refused.text(), /self-signed certificate/);
		assert.equal(got.length, 0, 'the token is not sent to a server that cannot prove its name');

		setDefaultCACertificates([...trusted, cert]);
		const answer = await ask();
		assert.equal(answer.status, 200);
		assert.equal(await answer.text(), 'over tls');
		assert.equal(got[0].headers[TOKEN_HEADER], TOKEN);
		assert.equal(got[0].headers.host, new URL(url).host);
		assert.equal(/** @type {import('node:tls').TLSSocket} */ (got[0].socket).servername, 'localhost');
	} finally {
		setDefaultCACertificates(trusted);
		for (const server of servers) {
			server.closeAllConnections();
			server.close();
		}
		rmSync(dir, { recursive: true, force: true });
	}
});
