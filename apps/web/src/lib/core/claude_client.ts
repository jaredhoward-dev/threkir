// The one place a Claude client is built. Every AI endpoint (the Coach turn
// and the seven non-streaming assistants) reaches the model through
// `createClaudeClient`, so `COACH_PROVIDER` picks the transport for all of
// them at once (decisions § 2688).
//
// `anthropic` signs with an API key. `anthropic-aws` is Claude Platform on
// AWS: the same Messages API and bare model IDs, operated by Anthropic,
// reached at the AWS gateway and signed with SigV4 by the caller's own IAM
// role, so there is no key to store or read.

import Anthropic from '@anthropic-ai/sdk';
import AnthropicAws from '@anthropic-ai/aws-sdk';

export const COACH_PROVIDERS = ['anthropic', 'anthropic-aws', 'openai'] as const;
export type CoachProvider = (typeof COACH_PROVIDERS)[number];

export type ClaudeAccess =
	| { provider: 'anthropic'; apiKey: string | undefined }
	| { provider: 'anthropic-aws'; region: string | undefined; workspaceId: string | undefined };

export interface ClaudeEnv {
	COACH_PROVIDER?: string;
	ANTHROPIC_API_KEY?: string;
	ANTHROPIC_AWS_WORKSPACE_ID?: string;
	AWS_REGION?: string;
}

/** An absent value reads as `anthropic`; an unknown one is `null`, refused by the caller. */
export function parseCoachProvider(raw: string | undefined): CoachProvider | null {
	const value = (raw ?? 'anthropic').trim().toLowerCase();
	return (COACH_PROVIDERS as readonly string[]).includes(value) ? (value as CoachProvider) : null;
}

// `openai` (and an unknown value) leaves the assistants on the API key, as
// they were before the switch reached them: the OpenAI-compatible path is a
// local-dev stand-in for the streaming Coach turn only.
export function claudeAccessFromEnv(env: ClaudeEnv): ClaudeAccess {
	if (parseCoachProvider(env.COACH_PROVIDER) === 'anthropic-aws') {
		return {
			provider: 'anthropic-aws',
			region: env.AWS_REGION?.trim() || undefined,
			workspaceId: env.ANTHROPIC_AWS_WORKSPACE_ID?.trim() || undefined,
		};
	}
	return { provider: 'anthropic', apiKey: env.ANTHROPIC_API_KEY || undefined };
}

/**
 * The name of the setting this access lacks, or null when a client can be
 * built. Callers check it before spending any quota, and log the name.
 */
export function claudeAccessMissing(access: ClaudeAccess): string | null {
	if (access.provider === 'anthropic') return access.apiKey ? null : 'ANTHROPIC_API_KEY';
	if (!access.workspaceId) return 'ANTHROPIC_AWS_WORKSPACE_ID';
	if (!access.region) return 'AWS_REGION';
	return null;
}

export function createClaudeClient(access: ClaudeAccess): Anthropic {
	if (access.provider === 'anthropic') {
		if (!access.apiKey) throw new Error('Claude client is not configured: ANTHROPIC_API_KEY is unset');
		return new Anthropic({ apiKey: access.apiKey });
	}
	const missing = claudeAccessMissing(access);
	if (missing) throw new Error(`Claude client is not configured: ${missing} is unset`);
	// `apiKey: null` keeps the SDK from picking up an ANTHROPIC_AWS_API_KEY
	// from the environment, so the request is always SigV4-signed by the role.
	return new AnthropicAws({
		awsRegion: access.region,
		workspaceId: access.workspaceId,
		apiKey: null,
	});
}
