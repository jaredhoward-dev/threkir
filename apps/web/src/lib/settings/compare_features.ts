/**
 * What a free account includes and what Pro adds, for the /compare page
 * (the list the Terms point to). Kept in a pure module (no DOM, no async)
 * so unit tests can pin every row against the paywall.
 *
 * Source of truth: docs/features/paywall.md § Pro gates and perks. A row
 * in the Pro section names the perk it describes there, and a figure a
 * server enforces is read from the constant the server reads.
 */

import { TIER_LIMITS } from '../coach/types';

export type FeatureSupport = 'yes' | 'no' | 'partial';

/** A support level, or the per-tier allowance when the row is a number. */
export type CompareCell = FeatureSupport | number;

/** The deploy flag a perk needs before the page may list it. */
export type CompareFlag = 'coach' | 'routeGen' | 'platePhoto';

/** The perks of docs/features/paywall.md § Pro gates and perks. */
export type ProPerk =
	| 'ai_coach'
	| 'priority_processing'
	| 'route_describe'
	| 'route_request'
	| 'route_generate'
	| 'plate_photo'
	| 'map_match_priority'
	| 'export_rate';

export interface CompareRow {
	name: string;
	free: CompareCell;
	pro: CompareCell;
	/** Optional clarification line that renders under the row name. */
	note?: string;
	/** Set on every row where the two tiers differ. */
	perk?: ProPerk;
	requires?: CompareFlag;
}

export interface CompareSection {
	title: string;
	rows: CompareRow[];
}

/** `export-data` and `export-runs` share `check_rate_limit_tiered`: 2 an hour free, 8 Pro. */
export const EXPORTS_PER_HOUR = { free: 2, pro: 8 } as const;

export const COMPARE_SECTIONS: CompareSection[] = [
	{
		title: 'What Pro adds',
		rows: [
			{
				name: 'AI Coach messages per day',
				free: TIER_LIMITS.free.dailyLimit,
				pro: TIER_LIMITS.pro.dailyLimit,
				perk: 'ai_coach',
				requires: 'coach',
			},
			{
				name: 'Runs the AI Coach reads for each answer',
				free: TIER_LIMITS.free.maxRunsLimit,
				pro: TIER_LIMITS.pro.maxRunsLimit,
				note: 'Pro answers can also run longer.',
				perk: 'priority_processing',
				requires: 'coach',
			},
			{
				name: 'AI-written route descriptions',
				free: 'partial',
				pro: 'yes',
				note: 'A free account gets a description built from the stats of the route.',
				perk: 'route_describe',
				requires: 'coach',
			},
			{
				name: 'Describe the route you want in plain words',
				free: 'no',
				pro: 'yes',
				perk: 'route_request',
				requires: 'coach',
			},
			{
				name: 'Route loops traced on the real street network',
				free: 'partial',
				pro: 'yes',
				note: 'A free account generates loops with the built-in generator.',
				perk: 'route_generate',
				requires: 'routeGen',
			},
			{
				name: 'Log meals from a photo',
				free: 'no',
				pro: 'yes',
				perk: 'plate_photo',
				requires: 'platePhoto',
			},
			{
				name: 'Priority map-matching',
				free: 'no',
				pro: 'yes',
				note: 'Every track is matched to the map. Pro tracks go first.',
				perk: 'map_match_priority',
			},
			{
				name: 'Cloud exports per hour',
				free: EXPORTS_PER_HOUR.free,
				pro: EXPORTS_PER_HOUR.pro,
				perk: 'export_rate',
			},
		],
	},
	{
		title: 'Recording + privacy',
		rows: [
			{
				name: 'GPS run recording',
				free: 'yes',
				pro: 'yes',
				note: 'The clock runs until you pause it; moving time is worked out from the track afterwards.',
			},
			{
				name: 'Privacy zones (hide start / end of public tracks)',
				free: 'yes',
				pro: 'yes',
				note: 'Your chosen zones are cut out on our servers, so the hidden part of the track is never sent to anyone.',
			},
			{ name: 'Live spectator tracking', free: 'yes', pro: 'yes' },
		],
	},
	{
		title: 'Analysis',
		rows: [
			{ name: 'Heart-rate zones with time-in-zone breakdown', free: 'yes', pro: 'yes' },
			{
				name: 'Pace heatmap on the run map',
				free: 'yes',
				pro: 'yes',
				note: 'The line on the map is coloured by how fast you were running at each point.',
			},
			{
				name: 'Best-effort detection (1k / 5k / 10k / HM / FM in a single run)',
				free: 'yes',
				pro: 'yes',
			},
			{ name: 'Interactive elevation + pace chart', free: 'yes', pro: 'yes' },
			{ name: 'Personal-best route comparison', free: 'yes', pro: 'yes' },
			{ name: 'Year-in-running recap', free: 'yes', pro: 'yes' },
		],
	},
	{
		title: 'Segments + leaderboards',
		rows: [
			{ name: 'Segment leaderboards', free: 'yes', pro: 'yes' },
			{ name: 'Gender + age-band tiered leaderboards', free: 'yes', pro: 'yes' },
			{
				name: 'KOM/QOM (King / Queen of the Mountain) crowns on rank-1',
				free: 'yes',
				pro: 'yes',
			},
		],
	},
	{
		title: 'Training',
		rows: [
			{ name: 'Training plans', free: 'yes', pro: 'yes' },
			{ name: 'Structured-workout execution (interval runner)', free: 'yes', pro: 'yes' },
			{ name: 'Adherence feedback (planned vs actual)', free: 'yes', pro: 'yes' },
			{ name: 'Fitness / Fatigue / Form (Training-load curves)', free: 'yes', pro: 'yes' },
			{ name: 'Readiness-to-run score', free: 'yes', pro: 'yes' },
		],
	},
	{
		title: 'Discovery + social',
		rows: [
			{ name: 'Public route library + search', free: 'yes', pro: 'yes' },
			{ name: 'Popular-route heatmap', free: 'yes', pro: 'yes' },
			{ name: 'Activity feed (people you follow)', free: 'yes', pro: 'yes' },
			{ name: 'Kudos + threaded comments', free: 'yes', pro: 'yes' },
			{ name: 'Clubs (browse + create + events + threaded posts)', free: 'yes', pro: 'yes' },
		],
	},
	{
		title: 'Integration + data ownership',
		rows: [
			{ name: 'Sync and import from other apps', free: 'yes', pro: 'yes' },
			{ name: 'Import from the health app on your phone', free: 'yes', pro: 'yes' },
			{
				name: 'Bulk export of everything (runs / routes / photos / plans)',
				free: 'yes',
				pro: 'yes',
			},
			{ name: 'Account deletion + data purge', free: 'yes', pro: 'yes' },
		],
	},
];

/** The prices `/settings/upgrade` sells Pro at; the unit test holds the two together. */
export const COMPARE_HEADLINE = {
	proMonthlyUsd: 9.99,
	proAnnualUsd: 79.99,
} as const;

/** Sections with the rows a deploy cannot deliver taken out, and emptied sections dropped. */
export function visibleSections(flags: Record<CompareFlag, boolean>): CompareSection[] {
	return COMPARE_SECTIONS.map((section) => ({
		title: section.title,
		rows: section.rows.filter((row) => row.requires == null || flags[row.requires]),
	})).filter((section) => section.rows.length > 0);
}
