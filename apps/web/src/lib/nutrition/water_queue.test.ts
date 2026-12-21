import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
	dropStaleTaps,
	parseWaterQueue,
	removeTap,
	shownWaterMl,
	waterTapRefused,
	type WaterTap,
} from './water_queue.ts';

const cases: {
	parse: { name: string; raw: string | null; queue: WaterTap[] }[];
	remove: { name: string; queue: WaterTap[]; id: string; left: WaterTap[] }[];
	stale: { name: string; now: string; queue: WaterTap[]; left: WaterTap[] }[];
	shown: { name: string; saved: number | null; day: string; queue: WaterTap[]; ml: number | null }[];
	refused: { code: string | null; refused: boolean }[];
} = JSON.parse(
	readFileSync(new URL('../../../../../fixtures/water_queue_cases.json', import.meta.url), 'utf8'),
);

for (const c of cases.parse) {
	test(`parse: ${c.name}`, () => assert.deepEqual(parseWaterQueue(c.raw), c.queue));
}
for (const c of cases.remove) {
	test(`remove: ${c.name}`, () => assert.deepEqual(removeTap(c.queue, c.id), c.left));
}
for (const c of cases.stale) {
	test(`stale: ${c.name}`, () => assert.deepEqual(dropStaleTaps(c.queue, c.now), c.left));
}
for (const c of cases.shown) {
	test(`shown: ${c.name}`, () => assert.equal(shownWaterMl(c.saved, c.queue, c.day), c.ml));
}
for (const c of cases.refused) {
	test(`refused: ${c.code}`, () => assert.equal(waterTapRefused(c.code), c.refused));
}
