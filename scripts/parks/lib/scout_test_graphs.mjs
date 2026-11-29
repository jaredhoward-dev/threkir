// Synthetic OSM networks for the scout's unit tests, laid out near the
// equator so a degree is the same length both ways.

import { haversineM } from './course_geometry.mjs';

/** Metres per degree at the equator, by the same haversine the scout uses. */
export const M_PER_DEG = haversineM({ lat: 0, lng: 0 }, { lat: 0, lng: 1 });

/**
 * A builder for ways and nodes placed in metres east (x) and north (y).
 */
export function graph() {
	/** @type {Record<string, { lat: number, lon: number }>} */
	const nodes = {};
	/** @type {Array<{ id: number, nodes: number[], tags: Record<string, string> }>} */
	const ways = [];
	let nextWay = 1;
	return {
		nodes,
		ways,
		/** @param {number} id @param {number} x @param {number} y */
		node(id, x, y) {
			nodes[String(id)] = { lat: y / M_PER_DEG, lon: x / M_PER_DEG };
			return id;
		},
		/** @param {number[]} ids @param {Record<string, string>} [tags] */
		way(ids, tags = { highway: 'path' }) {
			const id = nextWay++;
			ways.push({ id, nodes: ids, tags });
			return id;
		},
		/**
		 * A square ring of `sideM`, its south-west corner at (x, y), with a
		 * node every `stepM`, as one closed way. Returns its node ids in order.
		 *
		 * @param {number} firstId @param {number} x @param {number} y @param {number} sideM @param {number} [stepM] @param {Record<string, string>} [tags]
		 */
		ring(firstId, x, y, sideM, stepM = 250, tags = { highway: 'path' }) {
			const per = Math.round(sideM / stepM);
			/** @type {number[]} */
			const ids = [];
			const corners = [
				[0, 0, 1, 0],
				[sideM, 0, 0, 1],
				[sideM, sideM, -1, 0],
				[0, sideM, 0, -1],
			];
			let id = firstId;
			for (const [cx, cy, dx, dy] of corners) {
				for (let k = 0; k < per; k++) {
					this.node(id, x + cx + dx * k * stepM, y + cy + dy * k * stepM);
					ids.push(id++);
				}
			}
			this.way([...ids, ids[0]], tags);
			return ids;
		},
	};
}
