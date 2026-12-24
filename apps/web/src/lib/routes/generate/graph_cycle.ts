/**
 * Client for the self-hosted graph_cycle map sidecar — the v3 graph-cycle loop
 * generator for "Generate a route by distance"
 * (docs/features/graph_cycle_loop_generation.md).
 *
 * The sidecar (apps/graph_cycle, a Go service) parses the same regional OSM PBF
 * the OSRM/GraphHopper stack uses into a foot graph and searches the REAL street
 * network for a clean loop near the target — tracing the neighbourhood loop that
 * geometry (round_trip, the retired polygon generator) can't find on irregular
 * grids. The handler tries it FIRST and only falls back to round_trip when it
 * returns no loop (loop-poor) or is unreachable.
 *
 * Same seam + privacy posture as graphhopper.ts: the HTTP call is isolated
 * behind an injectable `Fetcher`, the engine URL is a server-only env
 * (`GRAPH_CYCLE_URL`, never `PUBLIC_`) so the browser never calls the sidecar
 * directly and user start-coordinates stay on our infra, and the shared-secret
 * `X-Engine-Key` header is forwarded when configured (decisions §45 / §575).
 */

import { GENERATE_PREFERENCES, type Fetcher, type GeneratePreference, type LoopCandidate } from './graphhopper';
import { haversineMetres } from '../../geo/haversine';
import { thrownMessage } from '../../core/supabase_error';

/// Typed transport failure so the handler can distinguish "URL not set" from
/// "sidecar down". Either way the handler falls back to round_trip — graph-cycle
/// is a quality upgrade, not a hard dependency — but the distinction keeps the
/// fallback decision explicit rather than swallowing every error as a non-result.
export class GraphCycleError extends Error {
	constructor(
		readonly kind: 'unconfigured' | 'upstream',
		message: string,
		/// HTTP status when the sidecar ANSWERED and refused. Absent for a
		/// transport failure, where there is no answer to read — which is the
		/// distinction the caller needs: a refusal can be retried differently,
		/// an unreachable host cannot.
		readonly status?: number,
	) {
		super(message);
		this.name = 'GraphCycleError';
	}
}

export interface GraphCycleRequest {
	/// Raw `GRAPH_CYCLE_URL` (may be undefined/empty → unconfigured error).
	baseUrl: string | undefined;
	start: { lat: number; lng: number };
	/// The user's target loop length in metres. Unlike round_trip's
	/// `requestDistanceM`, this is the ACTUAL target — the sidecar samples its own
	/// spread of far-points internally and returns the loop closest to it.
	targetDistanceM: number;
	/// Optional road-design preference, sent verbatim on the request body. The
	/// sidecar weights its own search edges with it and reports back what it
	/// actually managed to apply; an unrecognised value there means no preference,
	/// never a refusal.
	preference?: GeneratePreference;
	/// Busier streets the runner allows a strict loop to run along. Sent only
	/// with `quiet_strict` and only when non-empty: the sidecar's decoder rejects
	/// a field it does not know, so one deployed before this field must not see it.
	allowedStreets?: string[];
	/// Shared secret sent as `X-Engine-Key`. The sidecar fails closed when its
	/// own key is set and the header is missing/wrong, so omit only in dev where
	/// the guard is permissive.
	apiKey?: string;
	timeoutMs?: number;
}

/// Richer result than a bare loop: the sidecar reports the largest CLEAN loop it
/// found even when no in-band loop near target exists (loop-poor), so a caller
/// can offer "the best loop near you is ~X km" instead of a generic shortfall.
/// `loop` is the in-band loop (null when loop-poor); `largestCleanM` is the
/// largest achievable clean-loop length (null when even that is absent — a
/// genuinely loop-poor start, or `loop` itself is already the largest).
/// `preferenceApplied` is what the sidecar says it actually honoured on the
/// served loop — null both when none was asked for and when one was asked for
/// but its own unweighted retry is what found the loop, so a caller can be honest
/// about an ask it couldn't meet.
/// `strictLoop` describes a served `quiet_strict` loop, field by field;
/// `strictFallbackReason` is the sidecar's word on why it could not serve one, and
/// `largestQuietLoop` the shorter loop it offers instead.
export interface GraphCycleResult {
	loop: LoopCandidate | null;
	largestCleanM: number | null;
	preferenceApplied: GeneratePreference | null;
	strictLoop: StrictLoopDetail;
	strictFallbackReason: SidecarStrictReason | null;
	quietNetwork: QuietNetworkDetail;
	largestQuietLoop: LargestQuietLoop | null;
	allowedStreets: AllowedStreetsDetail;
}

/// The most streets a runner may allow, and the longest a name may be once
/// trimmed. The sidecar holds the same bounds.
export const MAX_ALLOWED_STREETS = 3;
export const MAX_ALLOWED_STREET_CHARS = 80;

/// What became of the streets the runner allowed. Both absent when the sidecar
/// said nothing readable, which is not the same as "none used".
export interface AllowedStreetsDetail {
	/// Names the served loop travels along.
	allowedStreetsUsed?: string[];
	/// Names that matched no street within reach of the start.
	allowedStreetsNotFound?: string[];
}

/// Trim and bound a list of allowed street names. Pure. Null when it is not a
/// list of at most MAX_ALLOWED_STREETS names of 1 to MAX_ALLOWED_STREET_CHARS
/// characters each.
export function normalizeAllowedStreets(raw: unknown): string[] | null {
	if (!Array.isArray(raw) || raw.length > MAX_ALLOWED_STREETS) return null;
	const out: string[] = [];
	for (const v of raw) {
		if (typeof v !== 'string') return null;
		const name = v.trim();
		if (name.length < 1 || [...name].length > MAX_ALLOWED_STREET_CHARS) return null;
		out.push(name);
	}
	return out;
}

/// Parse the sidecar's report on the allowed streets. Pure. A list we can't
/// read is dropped whole, so the page says "not known" instead of a partial answer.
export function parseAllowedStreets(json: unknown): AllowedStreetsDetail {
	const j = json as { allowedStreetsUsed?: unknown; allowedStreetsNotFound?: unknown } | null;
	const out: AllowedStreetsDetail = {};
	const used = normalizeAllowedStreets(j?.allowedStreetsUsed);
	const notFound = normalizeAllowedStreets(j?.allowedStreetsNotFound);
	if (used) out.allowedStreetsUsed = used;
	if (notFound) out.allowedStreetsNotFound = notFound;
	return out;
}

/// What the map says helps a runner over a busy road. `none_mapped` is no data,
/// never evidence that there is no signal: say "none mapped", not "none".
export const CROSSING_CONTROLS = ['signal', 'stop', 'marked', 'none_mapped'] as const;
export type CrossingControl = (typeof CROSSING_CONTROLS)[number];

/// One busy-road crossing on a strict loop, in running order.
export interface RouteCrossing {
	/// GeoJSON `[lng, lat]`, like the loop's own coordinates.
	point: [number, number];
	roadName?: string;
	/// The OSM `highway=` value of the road crossed (`secondary`, `tertiary`, …).
	roadClass?: string;
	control: CrossingControl;
}

/// Each field is absent when the sidecar did not report it readably. An absent
/// `crossings` means "not known" and is not the same as an empty one.
export interface StrictLoopDetail {
	crossings?: RouteCrossing[];
	/// 0..1, the share of the loop's length run only once.
	runOnceShare?: number;
	turnArounds?: number;
	/// Set only on a loop lengthened with dead-end spurs. Null means it was, by an
	/// amount the sidecar did not report readably: absent would say it was not.
	padding?: RoutePadding | null;
}

/// What a padded loop runs out and back, over the whole loop.
export interface RoutePadding {
	/// Dead ends run to and back from; the same number as `turnArounds`.
	spurs: number;
	/// Metres of street run twice. They make up twice this of `distanceM`.
	runTwiceM: number;
}

/// How much quiet street and path a strict loop from the start can use, however
/// long the ask. Both absent when the sidecar did not report it readably.
export interface QuietNetworkDetail {
	quietNetworkM?: number;
	/// The measurement stopped early: the network is AT LEAST `quietNetworkM`.
	quietNetworkCapped?: true;
}

/// The longest loop found that keeps every strict rule, offered when none fits
/// the distance asked for. Always shorter than the ask, by `shortfallM`: show its
/// own `distanceM`, never the distance the runner typed.
export interface LargestQuietLoop extends LoopCandidate, StrictLoopDetail {
	shortfallM: number;
}

/// Why a `quiet_strict` ask was not served, as the sidecar reports it: no quiet
/// street at the start, no loop within the crossing cap, none near the length, or
/// no time to tell which of the last two it was.
export const SIDECAR_STRICT_REASONS = [
	'start_not_quiet',
	'crossing_cap',
	'distance',
	'undetermined',
] as const;
export type SidecarStrictReason = (typeof SIDECAR_STRICT_REASONS)[number];

const DEFAULT_TIMEOUT_MS = 8000;

/// Build the sidecar `/cycle` URL. The request is a POST with a JSON body (see
/// `fetchGraphCycle`); this only assembles the path.
export function buildGraphCycleUrl(baseUrl: string): string {
	return `${baseUrl.replace(/\/+$/, '')}/cycle`;
}

/// Parse a sidecar `/cycle` response into a candidate loop. Pure. Returns null
/// when the sidecar reports `found: false` (a genuinely loop-poor start) or the
/// payload is malformed — both cases the handler turns into a round_trip
/// fallback. The wire shape matches LoopCandidate (`coordinates` [lng,lat],
/// `distanceM`) plus a `found` flag and a separately-parsed `largestClean` (see
/// `parseLargestCleanM`).
export function parseGraphCycle(json: unknown): LoopCandidate | null {
	const j = json as
		| { found?: unknown; coordinates?: unknown; distanceM?: unknown }
		| null;
	if (!j || j.found !== true || !Array.isArray(j.coordinates)) return null;
	const coordinates: [number, number][] = [];
	for (const c of j.coordinates) {
		if (!Array.isArray(c) || c.length < 2) continue;
		const lng = Number(c[0]);
		const lat = Number(c[1]);
		if (!Number.isFinite(lng) || !Number.isFinite(lat)) continue;
		coordinates.push([lng, lat]);
	}
	if (coordinates.length < 2) return null;
	const distanceM =
		typeof j.distanceM === 'number' && Number.isFinite(j.distanceM) ? j.distanceM : 0;
	if (distanceM <= 0) return null;
	return { coordinates, distanceM };
}

/// Parse the preference the sidecar says it applied to the served loop. Pure.
/// Fail-closed: absent, null, or outside the shared vocabulary all read as "not
/// applied" — a surface must never tell the runner an ask was honoured on the
/// strength of a field it couldn't understand.
export function parsePreferenceApplied(json: unknown): GeneratePreference | null {
	const v = (json as { preferenceApplied?: unknown } | null)?.preferenceApplied;
	return typeof v === 'string' && (GENERATE_PREFERENCES as readonly string[]).includes(v)
		? (v as GeneratePreference)
		: null;
}

/// OSM caps a tag value at 255 characters, so a longer one did not come from it.
const MAX_ROAD_TEXT = 255;
/// Far above the sidecar's cap of 2 crossings a loop: past it, the list is wrong.
export const MAX_CROSSINGS = 50;

function roadText(v: unknown): string | undefined {
	return typeof v === 'string' && v.length > 0 && v.length <= MAX_ROAD_TEXT ? v : undefined;
}

function parseCrossing(json: unknown): RouteCrossing | null {
	const c = json as
		| { point?: unknown; roadName?: unknown; roadClass?: unknown; control?: unknown }
		| null;
	if (!c || !Array.isArray(c.point) || c.point.length < 2) return null;
	const [lng, lat] = c.point as unknown[];
	if (typeof lng !== 'number' || !(Math.abs(lng) <= 180)) return null;
	if (typeof lat !== 'number' || !(Math.abs(lat) <= 90)) return null;
	const out: RouteCrossing = {
		point: [lng, lat],
		// A control we can't read is one we don't know about.
		control: (CROSSING_CONTROLS as readonly unknown[]).includes(c.control)
			? (c.control as CrossingControl)
			: 'none_mapped',
	};
	const roadName = roadText(c.roadName);
	const roadClass = roadText(c.roadClass);
	if (roadName) out.roadName = roadName;
	if (roadClass) out.roadClass = roadClass;
	return out;
}

/// How far `runTwiceM` may miss what `runOnceShare` says it is, for rounding.
const RUN_TWICE_TOLERANCE_M = 1;

/// Parse the padding of a loop, which has to agree with the rest of its report.
function parsePadding(
	json: unknown,
	loop: { distanceM?: unknown; runOnceShare?: number; turnArounds?: number },
): RoutePadding | null {
	const { spurs, runTwiceM } = (json ?? {}) as { spurs?: unknown; runTwiceM?: unknown };
	if (typeof spurs !== 'number' || spurs < 1 || spurs !== loop.turnArounds) return null;
	if (typeof runTwiceM !== 'number' || !(runTwiceM > 0)) return null;
	if (typeof loop.distanceM !== 'number' || loop.runOnceShare === undefined) return null;
	const want = (loop.distanceM * (1 - loop.runOnceShare)) / 2;
	return Math.abs(runTwiceM - want) <= RUN_TWICE_TOLERANCE_M ? { spurs, runTwiceM } : null;
}

/// Parse what the sidecar says about a served strict loop. Pure. One unreadable
/// crossing drops the whole list: a list a crossing short would tell the runner
/// about fewer busy roads than they will meet. So does a list past MAX_CROSSINGS.
export function parseStrictLoop(json: unknown): StrictLoopDetail {
	const j = json as
		| { crossings?: unknown; runOnceShare?: unknown; turnArounds?: unknown; padding?: unknown; distanceM?: unknown }
		| null;
	const out: StrictLoopDetail = {};
	if (Array.isArray(j?.crossings) && j.crossings.length <= MAX_CROSSINGS) {
		const crossings = j.crossings.map(parseCrossing);
		if (crossings.every((c) => c !== null)) out.crossings = crossings;
	}
	const share = j?.runOnceShare;
	if (typeof share === 'number' && share >= 0 && share <= 1) out.runOnceShare = share;
	const turns = j?.turnArounds;
	if (typeof turns === 'number' && Number.isInteger(turns) && turns >= 0) out.turnArounds = turns;
	if (j?.padding !== undefined && j.padding !== null) {
		out.padding = parsePadding(j.padding, { ...out, distanceM: j.distanceM });
	}
	return out;
}

/// Parse the sidecar's reason for not serving a strict ask. Pure. Null for
/// absent or unknown.
export function parseStrictFallbackReason(json: unknown): SidecarStrictReason | null {
	const v = (json as { strictFallbackReason?: unknown } | null)?.strictFallbackReason;
	return (SIDECAR_STRICT_REASONS as readonly unknown[]).includes(v)
		? (v as SidecarStrictReason)
		: null;
}

/// Where the sidecar stops measuring (`quietNetworkCapM`), with a metre for
/// rounding: a longer figure did not come from that measurement.
const MAX_QUIET_NETWORK_M = 200_000 + 1;

/// Parse the length of the quiet network. Pure. A cap flag we can't read counts as
/// set, since "at least this much" is true either way.
export function parseQuietNetwork(json: unknown): QuietNetworkDetail {
	const j = json as { quietNetworkM?: unknown; quietNetworkCapped?: unknown } | null;
	const m = j?.quietNetworkM;
	if (typeof m !== 'number' || !(m >= 0 && m <= MAX_QUIET_NETWORK_M)) return {};
	const capped = j?.quietNetworkCapped ?? false;
	return capped === false ? { quietNetworkM: m } : { quietNetworkM: m, quietNetworkCapped: true };
}

/// How far the offered length and its shortfall may miss the ask, for rounding.
const SHORTFALL_TOLERANCE_M = 1;
/// How far apart the ends of an offered loop may be, for rounding.
const CLOSED_TOLERANCE_M = 5;

function isLngLat(c: unknown): c is [number, number] {
	return (
		Array.isArray(c) &&
		c.length >= 2 &&
		typeof c[0] === 'number' &&
		Math.abs(c[0]) <= 180 &&
		typeof c[1] === 'number' &&
		Math.abs(c[1]) <= 90
	);
}

/// Parse the shorter quiet loop. Pure. Null unless the whole line is readable, it
/// ends where it starts, and its length plus its shortfall is the distance asked for: a short loop that does
/// not say how short it is must not reach the runner.
export function parseLargestQuietLoop(json: unknown, targetDistanceM: number): LargestQuietLoop | null {
	const l = (json as { largestQuietLoop?: unknown } | null)?.largestQuietLoop as
		| { coordinates?: unknown; distanceM?: unknown; shortfallM?: unknown }
		| null
		| undefined;
	if (!l || !Array.isArray(l.coordinates) || l.coordinates.length < 4) return null;
	if (!l.coordinates.every(isLngLat)) return null;
	const [first, last] = [l.coordinates[0], l.coordinates[l.coordinates.length - 1]];
	if (haversineMetres(first[1], first[0], last[1], last[0]) > CLOSED_TOLERANCE_M) return null;
	const { distanceM, shortfallM } = l;
	if (typeof distanceM !== 'number' || !(distanceM > 0)) return null;
	if (typeof shortfallM !== 'number' || !(shortfallM > 0)) return null;
	if (!(Math.abs(distanceM + shortfallM - targetDistanceM) <= SHORTFALL_TOLERANCE_M)) return null;
	return {
		coordinates: l.coordinates.map(([lng, lat]): [number, number] => [lng, lat]),
		distanceM,
		shortfallM,
		...parseStrictLoop(l),
	};
}

/// Parse the sidecar's `largestClean` distance. Pure. The sidecar reports
/// `largestClean: { distanceM, ... } | null` in BOTH the found and loop-poor
/// cases — the largest genuinely clean loop near the start regardless of target.
/// Returns its length in metres, or null when absent/malformed. Used to power the
/// loop-poor "best loop near you is ~X km" choice.
export function parseLargestCleanM(json: unknown): number | null {
	const j = json as { largestClean?: { distanceM?: unknown } | null } | null;
	const d = j?.largestClean?.distanceM;
	return typeof d === 'number' && Number.isFinite(d) && d > 0 ? d : null;
}

/// Fetch the best loop near `targetDistanceM` from the sidecar plus the largest
/// achievable clean loop. `loop` is the in-band loop, or null when the sidecar
/// reports loop-poor; `largestCleanM` is the largest clean-loop length the search
/// found (present even when loop-poor) so the caller can offer it explicitly;
/// `preferenceApplied` is what the sidecar honoured, so the caller can tell the
/// runner when an ask went unmet rather than implying every ask lands.
/// Throws `GraphCycleError` on an unconfigured URL or any transport failure
/// (non-2xx, network, timeout, bad JSON) so the handler can fall back to
/// round_trip with the reason intact. Applies a request timeout via
/// `AbortController` so a hung sidecar can't stall the Lambda.
export async function fetchGraphCycle(
	req: GraphCycleRequest,
	fetcher: Fetcher = (u, i) => fetch(u, i),
): Promise<GraphCycleResult> {
	const base = (req.baseUrl ?? '').replace(/\/+$/, '');
	if (!base) {
		throw new GraphCycleError('unconfigured', 'GRAPH_CYCLE_URL is not set');
	}
	const url = buildGraphCycleUrl(base);
	const controller = new AbortController();
	const timer = setTimeout(() => controller.abort(), req.timeoutMs ?? DEFAULT_TIMEOUT_MS);
	let res: Response;
	try {
		const headers: Record<string, string> = { 'content-type': 'application/json' };
		if (req.apiKey) headers['X-Engine-Key'] = req.apiKey;
		const payload: Record<string, unknown> = {
			start: req.start,
			targetDistanceM: req.targetDistanceM,
		};
		if (req.preference) payload.preference = req.preference;
		if (req.preference === 'quiet_strict' && req.allowedStreets?.length) {
			payload.allowedStreets = req.allowedStreets;
		}
		res = await fetcher(url, {
			method: 'POST',
			headers,
			body: JSON.stringify(payload),
			signal: controller.signal,
		});
	} catch (e) {
		throw new GraphCycleError(
			'upstream',
			`graph_cycle request failed: ${thrownMessage(e)}`,
		);
	} finally {
		clearTimeout(timer);
	}
	if (!res.ok) {
		throw new GraphCycleError('upstream', `graph_cycle returned ${res.status}`, res.status);
	}
	let json: unknown;
	try {
		json = await res.json();
	} catch (e) {
		throw new GraphCycleError(
			'upstream',
			`graph_cycle returned non-JSON: ${thrownMessage(e)}`,
		);
	}
	return {
		loop: parseGraphCycle(json),
		largestCleanM: parseLargestCleanM(json),
		preferenceApplied: parsePreferenceApplied(json),
		strictLoop: parseStrictLoop(json),
		strictFallbackReason: parseStrictFallbackReason(json),
		quietNetwork: parseQuietNetwork(json),
		largestQuietLoop: parseLargestQuietLoop(json, req.targetDistanceM),
		allowedStreets: parseAllowedStreets(json),
	};
}
