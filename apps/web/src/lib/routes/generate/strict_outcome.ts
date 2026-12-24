/**
 * What the route page tells a runner who asked for "quiet streets"
 * (`quiet_strict`), read from the generate endpoint's answer. Pure, and shared
 * by nothing on the server: the handler builds the body, this reads it back
 * with the same parsers so the page cannot claim more than the body says.
 */

import {
	parseAllowedStreets,
	parseLargestQuietLoop,
	parseQuietNetwork,
	parseStrictFallbackReason,
	parseStrictLoop,
	type LargestQuietLoop,
	type QuietNetworkDetail,
	type RouteCrossing,
	type SidecarStrictReason,
} from './graph_cycle';

export type StrictOutcomeReason = SidecarStrictReason | 'unavailable';

export type StrictOutcome =
	| {
			served: true;
			/// Absent means the list is not known, which is not "no crossings".
			crossings?: RouteCrossing[];
			/// The loop was lengthened with dead-end out-and-backs.
			padded: boolean;
			allowedStreetsUsed?: string[];
			allowedStreetsNotFound?: string[];
			/// The runner named streets and the answer says nothing about them.
			allowedStreetsUnreported: boolean;
	  }
	| ({
			served: false;
			reason: StrictOutcomeReason;
			/// A shorter loop that keeps every strict rule, ready to draw as it is.
			shorterQuietLoop?: LargestQuietLoop;
			allowedStreetsNotFound?: string[];
	  } & QuietNetworkDetail);

/// The outcome when the endpoint gave no readable answer at all: the strict
/// search never ran, so whatever route is on the map made no promise.
export const STRICT_UNAVAILABLE: StrictOutcome = { served: false, reason: 'unavailable' };

/// Read a 200 or 422 body. Served only when the body itself names
/// `quiet_strict` as applied; anything else is an unserved ask.
export function parseStrictOutcome(
	json: unknown,
	ask: { targetDistanceM: number; allowedStreets?: readonly string[] },
): StrictOutcome {
	const allowed = parseAllowedStreets(json);
	const applied = (json as { preferenceApplied?: unknown } | null)?.preferenceApplied;
	if (applied === 'quiet_strict') {
		const loop = parseStrictLoop(json);
		const out: StrictOutcome = {
			served: true,
			padded: loop.padding !== undefined,
			allowedStreetsUnreported:
				(ask.allowedStreets?.length ?? 0) > 0 &&
				allowed.allowedStreetsUsed === undefined &&
				allowed.allowedStreetsNotFound === undefined,
		};
		if (loop.crossings) out.crossings = loop.crossings;
		if (allowed.allowedStreetsUsed?.length) out.allowedStreetsUsed = allowed.allowedStreetsUsed;
		if (allowed.allowedStreetsNotFound?.length) {
			out.allowedStreetsNotFound = allowed.allowedStreetsNotFound;
		}
		return out;
	}
	const out: StrictOutcome = {
		served: false,
		reason: parseStrictFallbackReason(json) ?? 'unavailable',
		...parseQuietNetwork(json),
	};
	const shorter = parseLargestQuietLoop(json, ask.targetDistanceM);
	if (shorter) out.shorterQuietLoop = shorter;
	if (allowed.allowedStreetsNotFound?.length) {
		out.allowedStreetsNotFound = allowed.allowedStreetsNotFound;
	}
	return out;
}

/// The outcome once the runner takes the shorter loop an unserved ask offered:
/// that loop is a strict one, with its own crossings. Which allowed streets it
/// travels is not reported for it, so only the names not found carry over.
export function outcomeOfShorterLoop(unserved: StrictOutcome): StrictOutcome | null {
	if (unserved.served || !unserved.shorterQuietLoop) return null;
	const loop = unserved.shorterQuietLoop;
	const out: StrictOutcome = {
		served: true,
		padded: loop.padding !== undefined,
		allowedStreetsUnreported: false,
	};
	if (loop.crossings) out.crossings = loop.crossings;
	if (unserved.allowedStreetsNotFound) out.allowedStreetsNotFound = unserved.allowedStreetsNotFound;
	return out;
}
