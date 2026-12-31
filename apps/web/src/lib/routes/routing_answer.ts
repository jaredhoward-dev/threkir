/// One routed segment of the route builder, read from the routing engine's
/// answer (decisions § 3639). A segment whose answer is missing, refused or
/// malformed is its own straight line, so one bad answer costs one segment
/// and never the rest of the drawn route.
import type { TrackPoint } from '../types.ts';
import { haversineM } from './routing_quality.ts';

export interface BuiltSegment {
	ok: boolean;
	from: TrackPoint;
	to: TrackPoint;
	polyline: [number, number][];
	distanceM: number;
}

export function straightSegment(from: TrackPoint, to: TrackPoint): BuiltSegment {
	return {
		ok: false,
		from,
		to,
		polyline: [
			[from.lng, from.lat],
			[to.lng, to.lat],
		],
		distanceM: haversineM(from, to),
	};
}

function isRecord(value: unknown): value is Record<string, unknown> {
	return typeof value === 'object' && value !== null;
}

function lngLat(value: unknown): [number, number] | null {
	if (!Array.isArray(value) || value.length < 2) return null;
	const lng: unknown = value[0];
	const lat: unknown = value[1];
	if (typeof lng !== 'number' || typeof lat !== 'number') return null;
	if (!Number.isFinite(lng) || !Number.isFinite(lat)) return null;
	if (Math.abs(lng) > 180 || Math.abs(lat) > 90) return null;
	return [lng, lat];
}

/// The snapped line and its length from an engine answer, or null when the
/// answer is anything but a usable route: not an object, a code other than
/// `Ok`, no route, a line of fewer than two points, or a point that is not a
/// longitude and latitude. A missing or impossible length is measured off
/// the line.
export function snappedLineFromAnswer(answer: unknown): { polyline: [number, number][]; distanceM: number } | null {
	if (!isRecord(answer) || answer.code !== 'Ok' || !Array.isArray(answer.routes)) return null;
	const route: unknown = answer.routes[0];
	if (!isRecord(route) || !isRecord(route.geometry)) return null;
	const raw: unknown = route.geometry.coordinates;
	if (!Array.isArray(raw) || raw.length < 2) return null;
	const polyline: [number, number][] = [];
	for (const point of raw) {
		const read = lngLat(point);
		if (!read) return null;
		polyline.push(read);
	}
	const distance = route.distance;
	if (typeof distance === 'number' && Number.isFinite(distance) && distance >= 0) {
		return { polyline, distanceM: distance };
	}
	let measured = 0;
	for (let i = 1; i < polyline.length; i++) {
		measured += haversineM(
			{ lat: polyline[i - 1][1], lng: polyline[i - 1][0] },
			{ lat: polyline[i][1], lng: polyline[i][0] },
		);
	}
	return { polyline, distanceM: measured };
}

export function segmentFromAnswer(from: TrackPoint, to: TrackPoint, answer: unknown): BuiltSegment {
	const line = snappedLineFromAnswer(answer);
	return line ? { ok: true, from, to, ...line } : straightSegment(from, to);
}

/// The segments joined end to end, without repeating the point two
/// neighbours share.
export function stitchSegments(segments: readonly Pick<BuiltSegment, 'polyline'>[]): [number, number][] {
	const all: [number, number][] = [];
	for (const s of segments) {
		for (let i = all.length > 0 ? 1 : 0; i < s.polyline.length; i++) all.push(s.polyline[i]);
	}
	return all;
}

export interface RoutingAsk {
	/// One request to the routing engine for this segment.
	ask: () => Promise<{ ok: boolean; json: () => Promise<unknown> }>;
	/// True once the route being built was replaced or cancelled.
	cancelled: () => boolean;
	retries?: number;
	wait?: (attempt: number) => Promise<void>;
}

const REFUSED = { code: 'Error' };

function backOff(attempt: number): Promise<void> {
	return new Promise((done) => setTimeout(done, 500 * (attempt + 1)));
}

/// One segment's answer, asked up to `retries` more times. It never rejects:
/// a refused request, a timeout, a network error and a body that is not JSON
/// are each tried again and then read as a refusal, which
/// `segmentFromAnswer` turns into that segment's straight line. The body is
/// awaited inside the try block for that reason; returned unawaited, its
/// rejection would leave this function and clear the whole route.
export async function fetchRoutingAnswer({ ask, cancelled, retries = 2, wait = backOff }: RoutingAsk): Promise<unknown> {
	for (let attempt = 0; attempt <= retries; attempt++) {
		if (cancelled()) return REFUSED;
		try {
			const res = await ask();
			if (cancelled()) return REFUSED;
			if (res.ok) return await res.json();
			if (attempt < retries) await wait(attempt);
		} catch {
			if (cancelled()) return REFUSED;
			if (attempt < retries) await wait(attempt);
		}
	}
	return REFUSED;
}
