// The one writer for the catalogue's bulky build outputs: course GeoJSON
// (build.mjs) and snapshot.json (fetch_snapshot.mjs). Indented one space like
// `JSON.stringify(v, null, 1)`, except that a leaf (an array of scalars, or an
// object whose every value is a number or null) is written on its own single
// line. A position, a node's `{lat, lon, ele}` and a way's node list are leaves,
// so a moved point is one changed line in review instead of five, and the
// numbers are written exactly as JSON.stringify writes them: no precision is
// added or lost (decisions § 2738).

/** @param {unknown} v */
const isScalar = (v) => v === null || typeof v !== 'object';

/** @param {unknown} v */
const dropped = (v) => v === undefined || typeof v === 'function' || typeof v === 'symbol';

/**
 * @param {unknown} value
 * @param {number} depth
 * @returns {string}
 */
function write(value, depth) {
	const v = /** @type {any} */ (value)?.toJSON instanceof Function ? /** @type {any} */ (value).toJSON() : value;
	if (dropped(v)) return 'null';
	if (isScalar(v)) return JSON.stringify(v);
	const pad = ' '.repeat(depth + 1);
	const close = ' '.repeat(depth);
	if (Array.isArray(v)) {
		if (v.length === 0) return '[]';
		if (v.every((x) => isScalar(x) || dropped(x))) return JSON.stringify(v);
		return `[\n${v.map((x) => pad + write(x, depth + 1)).join(',\n')}\n${close}]`;
	}
	const obj = /** @type {Record<string, unknown>} */ (v);
	const keys = Object.keys(obj).filter((k) => !dropped(obj[k]));
	if (keys.length === 0) return '{}';
	if (keys.every((k) => obj[k] === null || typeof obj[k] === 'number')) return JSON.stringify(obj);
	return `{\n${keys.map((k) => `${pad}${JSON.stringify(k)}: ${write(obj[k], depth + 1)}`).join(',\n')}\n${close}}`;
}

/**
 * The file text for `value`: the compact layout above plus a trailing newline.
 * Deterministic: the same value always gives the same bytes, and
 * `JSON.parse(compactJson(v))` deep-equals `JSON.parse(JSON.stringify(v))`.
 *
 * @param {unknown} value
 * @returns {string}
 */
export function compactJson(value) {
	return `${write(value, 0)}\n`;
}
