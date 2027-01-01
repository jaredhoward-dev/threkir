import type { AudienceLevel } from './run_visibility.ts';

/** What each audience means, in one line. Kept out of `run_visibility.ts`, whose importers would all load the strings. */
export const AUDIENCE_HINT = {
	private: 'audience.levelPrivateHint',
	followers: 'audience.levelFollowersHint',
	specific: 'audience.levelSpecificHint',
	public: 'audience.levelPublicHint',
} as const satisfies Record<AudienceLevel, string>;
