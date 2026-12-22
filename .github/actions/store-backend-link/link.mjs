#!/usr/bin/env node
// The link between the iOS store capture (a macOS job) and its Supabase stack
// (a Linux job), decisions § 3151. Two hosted jobs cannot reach each other, so
// the Linux job publishes the stack through a Cloudflare quick tunnel and the
// macOS job reaches it from there. This file is everything on either side of
// that tunnel that is ours:
//
//   keygen   macOS: an RSA key pair; the public half goes to the Linux job as
//            an artifact.
//   seal     Linux: the tunnel's URL and the stack's anon key in the clear,
//            and the link token encrypted to that public key.
//   gate     Linux: what the tunnel actually publishes. It forwards a request
//            to the stack only when it carries the token, and answers 403
//            otherwise, so the public hostname by itself reaches nothing.
//   forward  macOS: listens on loopback where the app expects the stack and
//            sends each request through the tunnel with the token. The app
//            still sees http://localhost:24321, which is what its dev
//            auto-login insists on (dev_auto_login.dart).
//
// The token never leaves either runner in the clear: a public repository's
// logs and artifacts are readable by anyone, and the local stack's service
// role key is the CLI's well-known one, so the URL alone must grant nothing.
// WebSocket upgrades are not forwarded; Realtime only refreshes screens that
// load over REST first (decisions § 3089).

import {
	constants,
	createHash,
	generateKeyPairSync,
	privateDecrypt,
	publicEncrypt,
	timingSafeEqual,
} from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { Agent as HttpAgent, createServer, request as httpRequest } from 'node:http';
import { Agent as HttpsAgent, request as httpsRequest } from 'node:https';
import { pathToFileURL } from 'node:url';

export const TOKEN_HEADER = 'x-store-link-token';
const TOKEN_SHAPE = /^[0-9a-f]{64}$/;
const TUNNEL_SHAPE = /^https:\/\/[a-z0-9-]+\.trycloudflare\.com$/;
const UPSTREAM_TIMEOUT_MS = 120_000;
const OAEP = { padding: constants.RSA_PKCS1_OAEP_PADDING, oaepHash: 'sha256' };

// Hop-by-hop headers, and the ones Cloudflare's edge adds: the stack must see
// the request a local client would have sent, not a proxied one, or GoTrue and
// Storage start building URLs from x-forwarded-host.
const DROPPED = /^(connection|keep-alive|proxy-connection|transfer-encoding|upgrade|host|cdn-loop|x-forwarded-.*|x-real-ip|cf-.*)$/;

/** @returns {{ publicKey: string, privateKey: string }} */
export function generateKeys() {
	return generateKeyPairSync('rsa', {
		modulusLength: 3072,
		publicKeyEncoding: { type: 'spki', format: 'pem' },
		privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
	});
}

/**
 * @param {{ publicKey: string, url: string, anonKey: string, token: string }} input
 * @returns {{ url: string, anon_key: string, sealed_token: string }}
 */
export function seal({ publicKey, url, anonKey, token }) {
	if (!TUNNEL_SHAPE.test(url)) throw new Error(`not a quick tunnel URL: ${url}`);
	if (!TOKEN_SHAPE.test(token)) throw new Error('the link token is not 64 hex characters');
	if (!anonKey) throw new Error('the anon key is empty');
	const sealed = publicEncrypt({ key: publicKey, ...OAEP }, Buffer.from(token, 'utf8'));
	return { url, anon_key: anonKey, sealed_token: sealed.toString('base64') };
}

/**
 * @param {{ privateKey: string, endpoint: unknown }} input
 * @returns {{ url: string, anonKey: string, token: string }}
 */
export function open({ privateKey, endpoint }) {
	if (typeof endpoint !== 'object' || endpoint === null) throw new Error('the endpoint file is not an object');
	const { url, anon_key: anonKey, sealed_token: sealed } = /** @type {Record<string, unknown>} */ (endpoint);
	if (typeof url !== 'string' || !TUNNEL_SHAPE.test(url)) throw new Error('the endpoint names no quick tunnel URL');
	if (typeof anonKey !== 'string' || !anonKey) throw new Error('the endpoint names no anon key');
	if (typeof sealed !== 'string') throw new Error('the endpoint carries no sealed token');
	const token = privateDecrypt({ key: privateKey, ...OAEP }, Buffer.from(sealed, 'base64')).toString('utf8');
	if (!TOKEN_SHAPE.test(token)) throw new Error('the sealed token did not open to 64 hex characters');
	return { url, anonKey, token };
}

/**
 * @param {string | string[] | undefined} offered
 * @param {string} token
 */
export function tokenMatches(offered, token) {
	if (typeof offered !== 'string') return false;
	const digest = (/** @type {string} */ value) => createHash('sha256').update(value).digest();
	return timingSafeEqual(digest(offered), digest(token));
}

/**
 * @param {import('node:http').IncomingHttpHeaders} headers
 * @returns {import('node:http').OutgoingHttpHeaders}
 */
function forwardable(headers) {
	/** @type {import('node:http').OutgoingHttpHeaders} */
	const kept = {};
	for (const [name, value] of Object.entries(headers)) {
		if (value !== undefined && !DROPPED.test(name) && name !== TOKEN_HEADER) kept[name] = value;
	}
	return kept;
}

/**
 * One reverse proxy for both ends. `admit` turns a request's headers into the
 * upstream's, or returns null to refuse the request.
 *
 * @param {{
 *   target: URL,
 *   admit: (headers: import('node:http').IncomingHttpHeaders) => import('node:http').OutgoingHttpHeaders | null,
 *   log?: (line: string) => void,
 * }} options
 * @returns {import('node:http').Server}
 */
export function createProxy({ target, admit, log = () => {} }) {
	const secure = target.protocol === 'https:';
	const send = secure ? httpsRequest : httpRequest;
	const agent = secure ? new HttpsAgent({ keepAlive: true }) : new HttpAgent({ keepAlive: true });
	const server = createServer((req, res) => {
		const headers = admit(req.headers);
		if (headers === null) {
			req.resume();
			res.writeHead(403, { 'content-type': 'text/plain' });
			res.end('forbidden\n');
			log(`403 ${req.method} ${req.url}`);
			return;
		}
		const started = Date.now();
		const upstream = send(
			{
				protocol: target.protocol,
				hostname: target.hostname,
				port: target.port || (secure ? 443 : 80),
				method: req.method,
				path: req.url,
				headers: { ...headers, host: target.host },
				agent,
				timeout: UPSTREAM_TIMEOUT_MS,
			},
			(answer) => {
				const status = answer.statusCode ?? 502;
				res.writeHead(status, forwardable(answer.headers));
				answer.pipe(res);
				answer.on('end', () => log(`${status} ${req.method} ${req.url} ${Date.now() - started} ms`));
			},
		);
		const fail = (/** @type {number} */ status, /** @type {string} */ why) => {
			log(`${status} ${req.method} ${req.url} ${why}`);
			if (res.headersSent) {
				res.destroy();
				return;
			}
			res.writeHead(status, { 'content-type': 'text/plain' });
			res.end(`${why}\n`);
		};
		upstream.on('timeout', () => upstream.destroy(new Error(`no answer from ${target.host} in ${UPSTREAM_TIMEOUT_MS} ms`)));
		upstream.on('error', (error) => fail(502, `upstream failed: ${error.message}`));
		res.on('close', () => {
			if (!res.writableEnded) upstream.destroy();
		});
		req.pipe(upstream);
	});
	server.on('close', () => agent.destroy());
	return server;
}

/**
 * @param {{ token: string, upstreamPort: number, log?: (line: string) => void }} options
 */
export function createGate({ token, upstreamPort, log }) {
	return createProxy({
		target: new URL(`http://127.0.0.1:${upstreamPort}`),
		admit: (headers) => (tokenMatches(headers[TOKEN_HEADER], token) ? forwardable(headers) : null),
		log,
	});
}

/**
 * @param {{ token: string, url: string, log?: (line: string) => void }} options
 */
export function createForwarder({ token, url, log }) {
	return createProxy({
		target: new URL(url),
		admit: (headers) => ({ ...forwardable(headers), [TOKEN_HEADER]: token }),
		log,
	});
}

/** @param {string} text */
function port(text) {
	const value = Number(text);
	if (!Number.isInteger(value) || value < 1 || value > 65535) throw new Error(`not a port: ${text}`);
	return value;
}

/** @param {string} path */
const read = (path) => readFileSync(path, 'utf8');
const stamp = (/** @type {string} */ line) => console.log(`[${new Date().toISOString()}] ${line}`);

/** @param {string[]} argv */
function main(argv) {
	const [command, ...args] = argv;
	if (command === 'keygen' && args.length === 2) {
		const { publicKey, privateKey } = generateKeys();
		writeFileSync(args[0], privateKey, { mode: 0o600 });
		writeFileSync(args[1], publicKey);
		return;
	}
	if (command === 'seal' && args.length === 5) {
		const [publicKeyPath, tokenPath, url, anonKey, outPath] = args;
		const endpoint = seal({ publicKey: read(publicKeyPath), token: read(tokenPath).trim(), url, anonKey });
		writeFileSync(outPath, `${JSON.stringify(endpoint, null, 2)}\n`);
		return;
	}
	if (command === 'gate' && args.length === 3) {
		const [tokenPath, listenPort, upstreamPort] = args;
		const token = read(tokenPath).trim();
		if (!TOKEN_SHAPE.test(token)) throw new Error('the link token is not 64 hex characters');
		createGate({ token, upstreamPort: port(upstreamPort), log: stamp }).listen(port(listenPort), '127.0.0.1', () =>
			stamp(`gate on 127.0.0.1:${listenPort} for 127.0.0.1:${upstreamPort}`),
		);
		return;
	}
	if (command === 'forward' && args.length === 3) {
		const [privateKeyPath, endpointPath, listenPort] = args;
		const { url, token } = open({ privateKey: read(privateKeyPath), endpoint: JSON.parse(read(endpointPath)) });
		createForwarder({ token, url, log: stamp }).listen(port(listenPort), '127.0.0.1', () =>
			stamp(`forwarding 127.0.0.1:${listenPort} to ${url}`),
		);
		// The app is given "localhost", which the simulator may resolve to ::1
		// first. A host without IPv6 loopback still has the listener above.
		createForwarder({ token, url, log: stamp })
			.on('error', (error) => stamp(`no listener on [::1]:${listenPort}: ${error.message}`))
			.listen(port(listenPort), '::1', () => stamp(`forwarding [::1]:${listenPort} to ${url}`));
		return;
	}
	console.error(
		'usage: link.mjs keygen <private.pem> <public.pem>\n' +
			'       link.mjs seal <public.pem> <token-file> <tunnel-url> <anon-key> <endpoint.json>\n' +
			'       link.mjs gate <token-file> <listen-port> <stack-port>\n' +
			'       link.mjs forward <private.pem> <endpoint.json> <listen-port>',
	);
	process.exitCode = 2;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
	main(process.argv.slice(2));
}
