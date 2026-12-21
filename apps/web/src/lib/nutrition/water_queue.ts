/// Water taps not yet confirmed by the server (decisions § 3121). A tap stays
/// here until its own reply arrives, and its id lets the server count a resend
/// once. The rules are in fixtures/water_queue_cases.json, which the phone's
/// water_queue.dart reads too.

import { parseIsoDate } from './diary_day.ts';

export interface WaterTap {
	id: string;
	/// The diary day, `YYYY-MM-DD`.
	day: string;
	delta_ml: number;
	/// When it was tapped, as an ISO instant.
	at: string;
}

const MAX_DAY_ML = 20000;
const STALE_AFTER_MS = 60 * 24 * 60 * 60 * 1000;

function asTap(value: unknown): WaterTap | null {
	if (typeof value !== 'object' || value === null) return null;
	const { id, day, delta_ml, at } = value as Record<string, unknown>;
	if (typeof id !== 'string' || id === '') return null;
	if (typeof day !== 'string' || parseIsoDate(day) === null) return null;
	if (typeof delta_ml !== 'number' || !Number.isInteger(delta_ml) || delta_ml === 0) return null;
	if (typeof at !== 'string' || Number.isNaN(Date.parse(at))) return null;
	return { id, day, delta_ml, at };
}

export function parseWaterQueue(raw: string | null): WaterTap[] {
	if (raw === null) return [];
	let list: unknown;
	try {
		list = JSON.parse(raw);
	} catch {
		return [];
	}
	if (!Array.isArray(list)) return [];
	const seen = new Set<string>();
	const queue: WaterTap[] = [];
	for (const value of list) {
		const tap = asTap(value);
		if (tap === null || seen.has(tap.id)) continue;
		seen.add(tap.id);
		queue.push(tap);
	}
	return queue;
}

export function removeTap(queue: readonly WaterTap[], id: string): WaterTap[] {
	return queue.filter((t) => t.id !== id);
}

/// Drops taps 60 days old or more.
export function dropStaleTaps(queue: readonly WaterTap[], nowIso: string): WaterTap[] {
	const now = Date.parse(nowIso);
	return queue.filter((t) => now - Date.parse(t.at) < STALE_AFTER_MS);
}

/// `saved` with `day`'s waiting taps on top, each clamped as the server does.
export function shownWaterMl(saved: number | null, queue: readonly WaterTap[], day: string): number | null {
	if (saved === null) return null;
	return queue
		.filter((t) => t.day === day)
		.reduce((ml, t) => Math.min(MAX_DAY_ML, Math.max(0, ml + t.delta_ml)), saved);
}

/// Whether the server refused the tap for what it says, so that sending it
/// again can never work. Every other failure keeps the tap.
export function waterTapRefused(code: string | null | undefined): boolean {
	return code === '22023' || code === '22P02';
}
