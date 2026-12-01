// The one Claude client factory: which transport COACH_PROVIDER picks, the
// setting each transport refuses without, what an AWS request looks like on
// the wire, and that nothing else in the tree builds a client of its own.
//
// Invocation:
//   npx tsx --test src/lib/core/claude_client.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join, relative, resolve } from 'node:path';
import Anthropic from '@anthropic-ai/sdk';
import AnthropicAws from '@anthropic-ai/aws-sdk';

import {
	claudeAccessFromEnv,
	claudeAccessMissing,
	createClaudeClient,
	parseCoachProvider,
} from './claude_client';
import { stripComments } from './strip_comments';

test('parseCoachProvider: absent is anthropic, case and spaces fold, unknown is null', () => {
	assert.equal(parseCoachProvider(undefined), 'anthropic');
	assert.equal(parseCoachProvider(' Anthropic-AWS '), 'anthropic-aws');
	assert.equal(parseCoachProvider('openai'), 'openai');
	assert.equal(parseCoachProvider('bedrock'), null);
	assert.equal(parseCoachProvider(''), null);
});

test('claudeAccessFromEnv: anthropic-aws reads the workspace and region and never the key', () => {
	assert.deepEqual(
		claudeAccessFromEnv({
			COACH_PROVIDER: 'anthropic-aws',
			ANTHROPIC_API_KEY: 'sk-ant-unused',
			ANTHROPIC_AWS_WORKSPACE_ID: ' wrkspc_test ',
			AWS_REGION: 'us-east-1',
		}),
		{ provider: 'anthropic-aws', region: 'us-east-1', workspaceId: 'wrkspc_test' },
	);
	assert.deepEqual(claudeAccessFromEnv({ COACH_PROVIDER: 'anthropic-aws', AWS_REGION: '' }), {
		provider: 'anthropic-aws',
		region: undefined,
		workspaceId: undefined,
	});
});

test('claudeAccessFromEnv: anthropic, openai, absent and unknown all keep the API key', () => {
	for (const COACH_PROVIDER of ['anthropic', 'openai', undefined, 'not-a-provider']) {
		assert.deepEqual(
			claudeAccessFromEnv({ COACH_PROVIDER, ANTHROPIC_API_KEY: 'sk-ant-x', ANTHROPIC_AWS_WORKSPACE_ID: 'w' }),
			{ provider: 'anthropic', apiKey: 'sk-ant-x' },
			String(COACH_PROVIDER),
		);
	}
});

test('claudeAccessMissing names the one setting each transport lacks', () => {
	assert.equal(claudeAccessMissing({ provider: 'anthropic', apiKey: undefined }), 'ANTHROPIC_API_KEY');
	assert.equal(claudeAccessMissing({ provider: 'anthropic', apiKey: 'k' }), null);
	assert.equal(
		claudeAccessMissing({ provider: 'anthropic-aws', region: 'us-east-1', workspaceId: undefined }),
		'ANTHROPIC_AWS_WORKSPACE_ID',
	);
	assert.equal(
		claudeAccessMissing({ provider: 'anthropic-aws', region: undefined, workspaceId: 'w' }),
		'AWS_REGION',
	);
	assert.equal(claudeAccessMissing({ provider: 'anthropic-aws', region: 'us-east-1', workspaceId: 'w' }), null);
});

test('createClaudeClient builds the first-party client for anthropic and the AWS one for anthropic-aws', () => {
	const direct = createClaudeClient({ provider: 'anthropic', apiKey: 'sk-ant-test' });
	assert.ok(direct instanceof Anthropic);
	assert.ok(!(direct instanceof AnthropicAws));

	const aws = createClaudeClient({ provider: 'anthropic-aws', region: 'eu-west-1', workspaceId: 'wrkspc_test' });
	assert.ok(aws instanceof AnthropicAws);
	assert.equal((aws as AnthropicAws).awsRegion, 'eu-west-1');
	assert.equal((aws as AnthropicAws).workspaceId, 'wrkspc_test');
});

test('createClaudeClient refuses rather than building a client that cannot be served', () => {
	assert.throws(() => createClaudeClient({ provider: 'anthropic', apiKey: undefined }), /ANTHROPIC_API_KEY/);
	assert.throws(
		() => createClaudeClient({ provider: 'anthropic-aws', region: 'us-east-1', workspaceId: undefined }),
		/ANTHROPIC_AWS_WORKSPACE_ID/,
	);
});

test('an anthropic-aws request is SigV4-signed, names its workspace and sends the bare model id', async () => {
	// Fake static credentials stand in for the Lambda role's (the runtime puts
	// them in these same variables). A stray ANTHROPIC_AWS_API_KEY must not turn
	// the request into a bearer-key call.
	const saved = {
		AWS_ACCESS_KEY_ID: process.env.AWS_ACCESS_KEY_ID,
		AWS_SECRET_ACCESS_KEY: process.env.AWS_SECRET_ACCESS_KEY,
		AWS_SESSION_TOKEN: process.env.AWS_SESSION_TOKEN,
		AWS_PROFILE: process.env.AWS_PROFILE,
		ANTHROPIC_AWS_API_KEY: process.env.ANTHROPIC_AWS_API_KEY,
	};
	const realFetch = globalThis.fetch;
	process.env.AWS_ACCESS_KEY_ID = 'AKIDEXAMPLE';
	process.env.AWS_SECRET_ACCESS_KEY = 'wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY';
	process.env.AWS_SESSION_TOKEN = 'session-token-example';
	delete process.env.AWS_PROFILE;
	process.env.ANTHROPIC_AWS_API_KEY = 'must-not-be-sent';
	const seen: { url: string; headers: Headers; body: { model: string } }[] = [];
	globalThis.fetch = (async (input: RequestInfo | URL, init?: RequestInit) => {
		const req = new Request(input, init);
		seen.push({ url: req.url, headers: req.headers, body: await req.json() });
		return new Response(
			JSON.stringify({
				id: 'msg_test',
				type: 'message',
				role: 'assistant',
				model: 'claude-sonnet-5-5',
				content: [{ type: 'text', text: 'ok' }],
				stop_reason: 'end_turn',
				stop_sequence: null,
				usage: { input_tokens: 1, output_tokens: 1 },
			}),
			{ status: 200, headers: { 'content-type': 'application/json' } },
		);
	}) as typeof fetch;
	try {
		const client = createClaudeClient({
			provider: 'anthropic-aws',
			region: 'us-east-1',
			workspaceId: 'wrkspc_test',
		});
		const message = await client.messages.create({
			model: 'claude-sonnet-5-5',
			max_tokens: 16,
			messages: [{ role: 'user', content: 'hi' }],
		});
		assert.equal(message.content[0].type, 'text');
	} finally {
		globalThis.fetch = realFetch;
		for (const [k, v] of Object.entries(saved)) {
			if (v === undefined) delete process.env[k];
			else process.env[k] = v;
		}
	}
	assert.equal(seen.length, 1);
	const [req] = seen;
	assert.equal(new URL(req.url).origin, 'https://aws-external-anthropic.us-east-1.api.aws');
	assert.equal(new URL(req.url).pathname, '/v1/messages');
	assert.equal(req.headers.get('anthropic-workspace-id'), 'wrkspc_test');
	assert.match(req.headers.get('authorization') ?? '', /^AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE\//);
	assert.equal(req.headers.get('x-api-key'), null);
	assert.doesNotMatch(req.headers.get('authorization') ?? '', /must-not-be-sent/);
	assert.equal(req.body.model, 'claude-sonnet-5-5');
});

function sources(dir: string): string[] {
	const out: string[] = [];
	for (const name of readdirSync(dir)) {
		const path = join(dir, name);
		if (name === 'node_modules' || name === 'dist') continue;
		if (statSync(path).isDirectory()) out.push(...sources(path));
		else if (/\.(ts|svelte|mjs|js)$/.test(name) && !/\.test\.ts$/.test(name)) out.push(path);
	}
	return out;
}

test('no module outside claude_client.ts builds a Claude client of its own', () => {
	// Two ways to build a client is how an endpoint ends up on the key after
	// the rest have moved to the AWS transport.
	const web = resolve(import.meta.dirname, '..', '..', '..');
	const own = resolve(import.meta.dirname, 'claude_client.ts');
	const offenders: string[] = [];
	for (const file of [...sources(join(web, 'src')), ...sources(join(web, 'lambda'))]) {
		if (file === own) continue;
		const src = stripComments(readFileSync(file, 'utf8'));
		if (/new\s+Anthropic(Aws)?\s*\(/.test(src)) offenders.push(relative(web, file));
	}
	assert.deepEqual(offenders, []);
});
