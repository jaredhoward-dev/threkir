// AWS Lambda Function URL handler for the shared entity-SSR surface.
//
// One Lambda owning the nine public /share/* entity paths and the challenge
// card's /og/challenge PNG, all routed here by CloudFront (see the
// share-entity behaviours in infra/modules/web-stack/main.tf):
//   - /share/event/<id>        public club event   → SportsEvent/Event JSON-LD
//   - /share/profile/<id>      public runner       → ProfilePage JSON-LD
//   - /share/club/<slug>       public club         → SportsOrganization JSON-LD
//   - /share/race/<id>         race-calendar entry → SportsEvent JSON-LD
//   - /share/session/<id>      public session plan → WebPage + breadcrumb
//   - /share/workout/<id>      public gym workout  → WebPage + breadcrumb
//   - /share/plan/<id>         public-library plan → WebPage + breadcrumb
//   - /share/challenge/<id>    public challenge    → Event JSON-LD
//   - /share/course/<region>/<park>/<course>
//                              park course         → SportsActivityLocation JSON-LD
//   - /og/challenge/<id>.png   that challenge's og:image card
//
// Each renders at request time so an entity created/edited after the last
// build still unfurls with the right per-entity <head> before a crawler or
// chat-app link-unfurler (which do not run the SPA's JS) can see it. Every
// surface but the challenge uses the branded card (or, for profiles/clubs,
// the avatar URL) as its og:image; the challenge card is rasterised here
// with the same @resvg addon share-badge ships (decisions § 2261).
//
// Fail-open posture: a private / missing entity yields the SPA shell at 404
// with a noindex robots tag (a clean crawler signal), never a 5xx -- the same
// designed, localized not-found card a reader reaches by any other route. An
// entity that could not be read is a 503 nothing keeps (decisions § 3672).

import type { LambdaFunctionURLEvent, LambdaFunctionURLResult } from 'aws-lambda';

import { lookupSharedEvent } from '../../../src/lib/share/share_event_lookup';
import { lookupSharedProfile } from '../../../src/lib/share/share_profile_lookup';
import { lookupSharedClub } from '../../../src/lib/share/share_club_lookup';
import { lookupSharedRace } from '../../../src/lib/share/share_race_lookup';
import { lookupSharedSession } from '../../../src/lib/share/share_session_lookup';
import { lookupSharedWorkout } from '../../../src/lib/share/share_workout_lookup';
import { lookupSharedPlan } from '../../../src/lib/share/share_plan_lookup';
import { lookupSharedChallenge } from '../../../src/lib/share/share_challenge_lookup';
import { lookupSharedCourse } from '../../../src/lib/share/share_course_lookup';
import { renderChallengeOgPng } from '../../../src/lib/share/og_challenge_png';
import {
	buildShareEventHead,
	renderShareEventHeadTags,
} from '../../../src/lib/share/share_event_meta';
import {
	buildShareProfileHead,
	renderShareProfileHeadTags,
} from '../../../src/lib/share/share_profile_meta';
import {
	buildShareClubHead,
	renderShareClubHeadTags,
} from '../../../src/lib/share/share_club_meta';
import {
	buildShareRaceHead,
	renderShareRaceHeadTags,
} from '../../../src/lib/share/share_race_meta';
import {
	buildShareSessionHead,
	renderShareSessionHeadTags,
} from '../../../src/lib/share/share_session_meta';
import {
	buildShareWorkoutHead,
	renderShareWorkoutHeadTags,
} from '../../../src/lib/share/share_workout_meta';
import { buildSharePlanHead, renderSharePlanHeadTags } from '../../../src/lib/share/share_plan_meta';
import {
	buildShareChallengeHead,
	renderShareChallengeHeadTags,
} from '../../../src/lib/share/share_challenge_meta';
import {
	buildCourseLongDescription,
	buildCoursePartOfText,
	buildShareCourseHead,
	renderShareCourseHeadTags,
} from '../../../src/lib/share/share_course_meta';
import { injectEntityHead } from '../../../src/lib/share/entity_spa_shell';
import type { ShareBodyFallback } from '../../../src/lib/share/share_body_fallback';
import { siteOrigin } from '../../../src/lib/core/site_url';
import { shareMethodRefusal } from '../../../src/lib/share/share_method_gate';
import {
	SHARE_CACHE_CONTROL,
	SHARE_NO_STORE,
	shareImageResponse,
	shareNotFoundResponse,
	sharePageResponse,
} from '../../../src/lib/share/share_response';
import type { SharedLookupState } from '../../../src/lib/share/share_lookup_result';
import { reportException } from '../../../src/lib/core/lambda_sentry';

declare const __SPA_SHELL_HTML__: string;

const NOT_FOUND_TITLE = 'Not found — Threkir';

interface Config {
	supabaseUrl: string;
	supabaseAnonKey: string;
	siteUrl: string;
}

interface EntityPage {
	tags: string;
	body: ShareBodyFallback;
}

/// The head tags and the body's no-JS text, both from the one head object, so
/// the body says exactly what the description says.
function entityPage<H extends { title: string; description: string }>(
	render: (head: H) => string,
	head: H,
	body: ShareBodyFallback = { title: head.title, description: head.description },
): EntityPage {
	return { tags: render(head), body };
}

interface EntityRoute {
	re: RegExp;
	answer: (key: string, config: Config) => Promise<LambdaFunctionURLResult>;
}

/// `page` returns null for an entity that is private or missing. It never sees
/// a lookup that could not be read; `sharePageResponse` answers that.
function entityRoute<L extends SharedLookupState>(
	re: RegExp,
	lookup: (key: string, config: Config) => Promise<L>,
	page: (key: string, lookup: L, config: Config) => EntityPage | null,
): EntityRoute {
	return {
		re,
		answer: async (key, config) =>
			sharePageResponse(__SPA_SHELL_HTML__, await lookup(key, config), NOT_FOUND_TITLE, (found) => {
				const entity = page(key, found, config);
				return entity && injectEntityHead(__SPA_SHELL_HTML__, entity.tags, entity.body);
			}),
	};
}

const ROUTES: EntityRoute[] = [
	entityRoute(/^\/share\/event\/([^/]+)\/?$/, lookupSharedEvent, (id, { event }, { siteUrl }) =>
		event && entityPage(renderShareEventHeadTags, buildShareEventHead({ id, event, siteUrl })),
	),
	entityRoute(/^\/share\/profile\/([^/]+)\/?$/, lookupSharedProfile, (id, { profile }, { siteUrl }) =>
		profile && entityPage(renderShareProfileHeadTags, buildShareProfileHead({ id, profile, siteUrl })),
	),
	entityRoute(/^\/share\/club\/([^/]+)\/?$/, lookupSharedClub, (slug, { club }, { siteUrl }) =>
		club && entityPage(renderShareClubHeadTags, buildShareClubHead({ slug, club, siteUrl })),
	),
	entityRoute(/^\/share\/race\/([^/]+)\/?$/, lookupSharedRace, (id, { race }, { siteUrl }) =>
		race && entityPage(renderShareRaceHeadTags, buildShareRaceHead({ id, race, siteUrl })),
	),
	entityRoute(
		/^\/share\/session\/([^/]+)\/?$/,
		(id, c) => lookupSharedSession(id, c),
		(id, { session, displayName }, { siteUrl }) =>
			session &&
			entityPage(renderShareSessionHeadTags, buildShareSessionHead({ id, session, displayName, siteUrl })),
	),
	entityRoute(
		/^\/share\/workout\/([^/]+)\/?$/,
		(id, c) => lookupSharedWorkout(id, c),
		(id, { workout, displayName }, { siteUrl }) =>
			workout &&
			entityPage(renderShareWorkoutHeadTags, buildShareWorkoutHead({ id, workout, displayName, siteUrl })),
	),
	entityRoute(
		/^\/share\/plan\/([^/]+)\/?$/,
		(id, c) => lookupSharedPlan(id, c),
		(id, { plan }, { siteUrl }) =>
			plan && entityPage(renderSharePlanHeadTags, buildSharePlanHead({ id, plan, siteUrl })),
	),
	entityRoute(
		/^\/share\/challenge\/([^/]+)\/?$/,
		(id, c) => lookupSharedChallenge(id, c),
		(id, { challenge }, { siteUrl }) =>
			challenge &&
			entityPage(renderShareChallengeHeadTags, buildShareChallengeHead({ id, challenge, siteUrl })),
	),
	// Three slugs, the in-app /parks/[region]/[park]/[course] path's own.
	// Everything after the prefix is one key; the lookup splits and
	// validates it, so a mangled path is the branded not-found rather
	// than the JSON 404.
	entityRoute(/^\/share\/course\/(.+?)\/?$/, lookupSharedCourse, (key, { course }, { siteUrl }) => {
		if (!course) return null;
		const head = buildShareCourseHead({ key, course, siteUrl });
		return entityPage(renderShareCourseHeadTags, head, {
			title: head.title,
			description: buildCourseLongDescription(course),
			paragraphs: [buildCoursePartOfText(course)],
		});
	}),
];

const CHALLENGE_PNG_RE = /^\/og\/challenge\/([^/]+)\.png$/;

export const handler = async (
	event: LambdaFunctionURLEvent,
): Promise<LambdaFunctionURLResult> => {
	try {
		const refused = shareMethodRefusal(event.requestContext?.http?.method);
		if (refused) return refused;

		const config: Config = {
			supabaseUrl: process.env.PUBLIC_SUPABASE_URL ?? '',
			supabaseAnonKey: process.env.PUBLIC_SUPABASE_ANON_KEY ?? '',
			// `siteOrigin`, not `?? DEFAULT_SITE_URL`: `??` fires only on
			// null/undefined, so a `PUBLIC_SITE_URL=""` in the function's env
			// survives as the empty string and every og:url / og:image below
			// comes out root-relative (decisions § 895).
			siteUrl: siteOrigin(process.env.PUBLIC_SITE_URL),
		};
		const path = event.rawPath || '/';
		const pngMatch = path.match(CHALLENGE_PNG_RE);
		if (pngMatch) {
			// A missing config or an unknown id renders the generic card at 200:
			// an unfurl image must never 404.
			const key = decodeKey(pngMatch[1]) ?? '';
			const image = await renderChallengeOgPng(
				key,
				config.supabaseUrl && config.supabaseAnonKey ? config : null,
			);
			return shareImageResponse(image);
		}
		for (const route of ROUTES) {
			const match = path.match(route.re);
			if (!match) continue;
			// `%zz` is not a valid escape, so decodeURIComponent THROWS on it.
			// Unguarded that reached the outer catch and answered 503 — a server
			// error and a retry signal to crawlers for what is simply a
			// malformed link. It is an entity we cannot find, like any other.
			const key = decodeKey(match[1]);
			// A missing Supabase config, a malformed key, or a private/missing
			// entity all resolve to the branded 404.
			return key !== null && config.supabaseUrl && config.supabaseAnonKey
				? await route.answer(key, config)
				: shareNotFoundResponse(__SPA_SHELL_HTML__, NOT_FOUND_TITLE);
		}
		return json(404, { error: 'not found' }, SHARE_CACHE_CONTROL);
	} catch (err) {
		console.error('[share-entity lambda] unhandled_error', {
			path: event.rawPath,
			message: err instanceof Error ? err.message : String(err),
			stack: err instanceof Error ? err.stack : undefined,
		});
		await reportException('share-entity', err, { path: event.rawPath });
		return json(503, { error: 'temporarily unavailable' }, SHARE_NO_STORE);
	}
};

/// The path segment as a decoded entity key, or null when the segment carries
/// a malformed percent-escape.
export function decodeKey(segment: string): string | null {
	try {
		return decodeURIComponent(segment);
	} catch {
		return null;
	}
}

function json(
	statusCode: number,
	body: unknown,
	cacheControl: string,
): LambdaFunctionURLResult {
	return {
		statusCode,
		headers: { 'content-type': 'application/json', 'cache-control': cacheControl },
		body: JSON.stringify(body),
	};
}
