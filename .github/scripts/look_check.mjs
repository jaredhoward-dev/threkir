// Asks a pull request that changes how a web or phone screen looks for a
// before and an after image in its body's `## Screenshots` section, or one
// line saying why there are none (see .github/pull_request_template.md).
//
// What counts as a look change is read from the files, not from the diff's
// line numbers: each changed screen file is reduced to the part that draws
// (`lookOfSvelte`, `lookOfCss`, `lookOfDart`) before and after the PR, and the
// two are compared. Wording, scripts, handlers, comments and formatting are
// not in the reduced form, so changing only those asks for nothing.
//
// Run by .github/workflows/look-check.yml, from the base branch. The PR's
// body, file names and file contents are untrusted: they are read through the
// API and parsed here as text, never run, and never printed unescaped.

import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

import { positiveId, stripHtmlComments } from './issue_progress.mjs';

/** Enough files to name in the message; the scan stops once it has them. */
const MAX_NAMED = 5;
const FETCH_BATCH = 8;
/** GitHub lists at most this many files for a pull request. */
export const MAX_LISTED_FILES = 3000;

/**
 * @typedef {{ filename: string, status: string, previous_filename?: string }} ChangedFile
 * @typedef {{ before: boolean, after: boolean, reason: string | null, sectionFound: boolean }} Screenshots
 */

// ---------------------------------------------------------------- the files

/**
 * The kind of screen file a path is, or null for one that draws nothing a
 * reader sees. `apps/mobile_ios` is left out because its Dart is the same
 * bytes as `apps/mobile_android`'s.
 *
 * @param {string} path
 * @returns {'svelte' | 'css' | 'dart' | null}
 */
export function screenFileKind(path) {
	if (/(^|\/)(generated|__tests__|test|tests|l10n)\//.test(path)) return null;
	if (/[._](test|spec|g|freezed)\.\w+$/.test(path)) return null;
	if (path.startsWith('apps/web/src/')) {
		if (path.endsWith('.svelte')) return 'svelte';
		if (path.endsWith('.css')) return 'css';
		return null;
	}
	if (/^(apps\/mobile_android|packages\/ui_kit)\/lib\/.+\.dart$/.test(path)) return 'dart';
	return null;
}

/** @param {string} s */
const squash = (s) => s.replace(/\s+/g, ' ').trim();

/**
 * The index just past the text that starts at `i` with a quote and ends at
 * the same quote.
 *
 * @param {string} s
 * @param {number} i
 */
function skipQuoted(s, i) {
	const quote = s[i];
	for (let j = i + 1; j < s.length; j++) {
		if (s[j] === '\\') j++;
		else if (s[j] === quote) return j + 1;
	}
	return s.length;
}

/**
 * The index just past the `}` that closes the `{` at `i`, reading over
 * JavaScript strings and comments.
 *
 * @param {string} s
 * @param {number} i
 */
function skipBraces(s, i) {
	let depth = 0;
	let j = i;
	while (j < s.length) {
		const c = s[j];
		if (c === '"' || c === "'" || c === '`') {
			j = skipQuoted(s, j);
			continue;
		}
		if (c === '/' && (s[j + 1] === '*' || s[j + 1] === '/')) {
			const end = s[j + 1] === '*' ? s.indexOf('*/', j + 2) : s.indexOf('\n', j + 2);
			if (end === -1) return s.length;
			j = s[j + 1] === '*' ? end + 2 : end;
			continue;
		}
		if (c === '{') depth++;
		if (c === '}' && --depth === 0) return j + 1;
		j++;
	}
	return s.length;
}

/** @param {string} css */
export function lookOfCss(css) {
	let out = '';
	let i = 0;
	for (;;) {
		const open = css.indexOf('/*', i);
		if (open === -1) break;
		out += css.slice(i, open);
		const close = css.indexOf('*/', open + 2);
		i = close === -1 ? css.length : close + 2;
	}
	out += css.slice(i);
	return squash(out).replace(/\s*([{}:;,>])\s*/g, '$1');
}

const VOID_TAGS = new Set(['area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input', 'link', 'meta', 'source', 'track', 'wbr']);
const HIDDEN_CLASS = /(^|\s)(sr-only|visually-hidden)(\s|$)/;
const STYLE_ATTR = /^(class|style|class:.+|style:.+)$/;
const SVG_ATTR =
	/^(d|viewBox|fill|stroke|stroke-.+|points|transform|opacity|x|y|x1|x2|y1|y2|cx|cy|r|rx|ry|width|height|font-size|text-anchor)$/;
const LITERAL_ATTR = /^(type|src|srcset|rows|cols|size|open|hidden)$/;
/** Component props that carry words, ids or links rather than a look. */
const WORDING_PROP = /^(on.*|aria.*|data-.*|bind:.*|id|name|key|href|for|title|alt|.*label|.*text|.*description|placeholder|.*testid)$/i;

/**
 * The attributes of one tag that decide how it is drawn.
 *
 * @param {string} tag
 * @param {string} attrs
 */
function drawnAttrs(tag, attrs) {
	const component = /[A-Z.]/.test(tag);
	/** @type {string[]} */
	const out = [];
	let i = 0;
	while (i < attrs.length) {
		if (/[\s/]/.test(attrs[i])) {
			i++;
			continue;
		}
		if (attrs[i] === '{') {
			i = skipBraces(attrs, i);
			continue;
		}
		const from = i;
		while (i < attrs.length && !/[\s=/]/.test(attrs[i])) i++;
		if (i === from) {
			i++;
			continue;
		}
		const name = attrs.slice(from, i);
		let value = '';
		if (attrs[i] === '=') {
			const start = ++i;
			if (attrs[i] === '{') i = skipBraces(attrs, i);
			else if (attrs[i] === '"' || attrs[i] === "'") {
				const quote = attrs[i++];
				while (i < attrs.length && attrs[i] !== quote) i = attrs[i] === '{' ? skipBraces(attrs, i) : i + 1;
				i++;
			} else {
				while (i < attrs.length && !/\s/.test(attrs[i])) i++;
			}
			value = squash(attrs.slice(start, i)).replace(/^(["'])(.*)\1$/, '$2');
		}
		const literal = !value.includes('{') || /^\{(true|false|-?[\d.]+|'[^']*'|"[^"]*")\}$/.test(value);
		if (/^class:/.test(name)) out.push(name);
		else if (STYLE_ATTR.test(name)) out.push(`${name}=${value}`);
		else if (component) {
			if (literal && !WORDING_PROP.test(name)) out.push(`${name}=${value}`);
		} else if (SVG_ATTR.test(name) || (LITERAL_ATTR.test(name) && literal)) out.push(`${name}=${value}`);
	}
	return out.sort().join(' ');
}

/**
 * A Svelte file as the elements, classes, styles and drawing props it puts on
 * the page, in order. Text is a single mark, so new text is a change and
 * reworded text is not; an icon's text names its glyph, so it is kept.
 *
 * @param {string} source
 */
export function lookOfSvelte(source) {
	const s = stripClosedHtmlComments(source);
	/** @type {string[]} */
	const out = [];
	let styles = '';
	let icon = false;
	const text = (/** @type {string} */ raw) => {
		if (icon && raw.trim()) out.push(`icon:${squash(raw)}`);
		else if (raw.trim() && out.at(-1) !== 'T') out.push('T');
	};
	let i = 0;
	while (i < s.length) {
		if (s[i] === '{') {
			const end = skipBraces(s, i);
			const expr = s.slice(i, end);
			if (!/^\{\s*([#:/]|@(const|debug|attach)\b)/.test(expr)) text(expr);
			i = end;
			continue;
		}
		const tag = s[i] === '<' ? /^<(\/?)([A-Za-z][\w:.-]*)/.exec(s.slice(i, i + 120)) : null;
		if (!tag) {
			const from = i++;
			while (i < s.length && s[i] !== '<' && s[i] !== '{') i++;
			text(s.slice(from, i));
			continue;
		}
		let end = i + tag[0].length;
		const attrsFrom = end;
		while (end < s.length && s[end] !== '>') {
			if (s[end] === '{') end = skipBraces(s, end);
			else if (s[end] === '"' || s[end] === "'") {
				const quote = s[end++];
				while (end < s.length && s[end] !== quote) end = s[end] === '{' ? skipBraces(s, end) : end + 1;
				end++;
			} else end++;
		}
		const attrs = s.slice(attrsFrom, end);
		const name = tag[2];
		i = end + 1;
		if (tag[1]) {
			icon = false;
			out.push(`/${name}`);
			continue;
		}
		const selfClosed = attrs.endsWith('/') || VOID_TAGS.has(name);
		if (name === 'script' || name === 'style') {
			const close = s.indexOf(`</${name}`, i);
			const inner = s.slice(i, close === -1 ? s.length : close);
			if (name === 'style') styles += lookOfCss(inner);
			i = close === -1 ? s.length : s.indexOf('>', close) + 1 || s.length;
			continue;
		}
		const drawn = drawnAttrs(name, attrs);
		const classes = /class=([^=]*)( \S+=|$)/.exec(drawn)?.[1] ?? '';
		if (name.startsWith('svelte:') && name !== 'svelte:element' && name !== 'svelte:component') {
			if (!selfClosed && name === 'svelte:head') i = afterElement(s, i, name);
			continue;
		}
		if (HIDDEN_CLASS.test(classes)) {
			if (!selfClosed) i = afterElement(s, i, name);
			continue;
		}
		icon = /\bmaterial-symbols\b/.test(classes) && !selfClosed;
		out.push(drawn ? `<${name} ${drawn}>` : `<${name}>`);
	}
	return [...out, styles].filter(Boolean).join('\n');
}

/**
 * Comments in a source file, dropped in one pass: unlike a PR body, an
 * unclosed one must not hide the rest of the file from the check.
 *
 * @param {string} s
 */
function stripClosedHtmlComments(s) {
	let out = '';
	let i = 0;
	for (;;) {
		const open = s.indexOf('<!--', i);
		const close = open === -1 ? -1 : s.indexOf('-->', open + 4);
		if (close === -1) return out + s.slice(i);
		out += s.slice(i, open);
		i = close + 3;
	}
}

/**
 * The index just past the end tag of an element whose content starts at `i`.
 *
 * @param {string} s
 * @param {number} i
 * @param {string} name
 */
function afterElement(s, i, name) {
	let depth = 1;
	const re = new RegExp(`<(/?)${name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}(?=[\\s/>])[^>]*>`, 'g');
	re.lastIndex = i;
	for (let m = re.exec(s); m; m = re.exec(s)) {
		if (m[1]) depth--;
		else if (!m[0].endsWith('/>')) depth++;
		if (depth === 0) return re.lastIndex;
	}
	return s.length;
}

/** Flutter classes that put something on the screen or place it there. */
const FLUTTER_DRAWS = new Set(
	`Align AnimatedContainer AnimatedCrossFade AnimatedOpacity AnimatedPadding AnimatedSize AnimatedSwitcher AppBar
	AspectRatio BackButton Badge Border BorderRadius BorderSide BottomAppBar BottomNavigationBar BottomSheet BoxConstraints
	BoxDecoration BoxShadow Card Center Checkbox CheckboxListTile Chip ChoiceChip CircleAvatar CircularProgressIndicator
	ClipOval ClipRRect CloseButton Column ConstrainedBox Container CupertinoButton CupertinoSwitch CustomPaint
	CustomScrollView DataTable DecoratedBox DefaultTextStyle Divider Drawer DropdownButton DropdownButtonFormField
	DropdownMenu EdgeInsets EdgeInsetsDirectional ElevatedButton Expanded ExpansionTile FilledButton FilterChip
	FittedBox Flexible FloatingActionButton FractionallySizedBox GridView Icon IconButton IconTheme IconThemeData Image Ink
	InputChip InputDecoration InputDecorationTheme IntrinsicHeight IntrinsicWidth LinearGradient LinearProgressIndicator
	ListTile ListView Material MaterialBanner MenuAnchor MenuItemButton NavigationBar NavigationRail Offset Opacity
	OutlinedButton OutlineInputBorder OverflowBar Padding PageView Placeholder PopupMenuButton PopupMenuDivider
	PopupMenuItem Positioned PositionedDirectional Radio RadioListTile RawChip RefreshIndicator RichText RotatedBox
	RoundedRectangleBorder Row SafeArea Scaffold SegmentedButton SelectableText SimpleDialog SingleChildScrollView
	SizedBox Slider SliverAppBar SliverList SliverPadding SliverToBoxAdapter SnackBar Spacer Stack StadiumBorder Switch
	SwitchListTile TabBar TabBarView Table Text TextButton TextField TextFormField TextSpan TextStyle Tooltip Transform
	VerticalDivider Visibility Wrap AlertDialog ThemeData ColorScheme Color`.split(/\s+/),
);
/** The app's own widgets, by the ending their names share. */
const WIDGET_NAME =
	/^_?[A-Z]\w*(Card|Tile|Button|Bar|Sheet|Dialog|Section|Panel|Chip|Pill|Banner|Header|Footer|Badge|Icon|Field|Label|Avatar|Chart|Sparkline|Ring|Skeleton|Spinner|Notice|Placeholder|Thumbnail|Widget)$|^_[A-Z]\w*(Row|List|View|Body|Grid|Line)$/;
const DRAWN_ARG =
	/^(alignment|backgroundColor|border|borderRadius|color|constraints|contentPadding|crossAxisAlignment|decoration|dense|elevation|fit|flex|fontSize|fontWeight|foregroundColor|height|isDense|letterSpacing|mainAxisAlignment|mainAxisSize|margin|maxLines|minHeight|minWidth|maxHeight|maxWidth|overflow|padding|radius|runSpacing|side|spacing|strokeWidth|style|textAlign|visualDensity|width|surfaceTintColor|size)$/;
const DRAWN_CONST = /(height|width|size|padding|gap|radius|inset|margin|spacing|elevation|opacity|stroke|color)\w*$/i;

/**
 * Dart source with comments removed and every string emptied, so wording and
 * punctuation inside strings cannot read as code.
 *
 * @param {string} s
 */
function dartCode(s) {
	let out = '';
	let i = 0;
	while (i < s.length) {
		if (s.startsWith('//', i)) {
			const end = s.indexOf('\n', i);
			i = end === -1 ? s.length : end;
		} else if (s.startsWith('/*', i)) {
			let depth = 1;
			i += 2;
			while (i < s.length && depth > 0) {
				if (s.startsWith('/*', i)) {
					depth++;
					i += 2;
				} else if (s.startsWith('*/', i)) {
					depth--;
					i += 2;
				} else i++;
			}
		} else if (s[i] === "'" || s[i] === '"') {
			i = skipDartString(s, i, s[i - 1] === 'r' && !/\w/.test(s[i - 2] ?? ''));
			out += "''";
		} else out += s[i++];
	}
	return out;
}

/**
 * @param {string} s
 * @param {number} i
 * @param {boolean} raw
 */
function skipDartString(s, i, raw) {
	const quote = s.startsWith(s[i].repeat(3), i) ? s[i].repeat(3) : s[i];
	let j = i + quote.length;
	while (j < s.length) {
		if (s.startsWith(quote, j)) return j + quote.length;
		if (!raw && s[j] === '\\') j += 2;
		else if (!raw && s.startsWith('${', j)) {
			let depth = 1;
			j += 2;
			while (j < s.length && depth > 0) {
				if (s[j] === '{') depth++;
				if (s[j] === '}') depth--;
				j = s[j] === "'" || s[j] === '"' ? skipDartString(s, j, s[j - 1] === 'r') : j + 1;
			}
		} else j++;
	}
	return s.length;
}

/**
 * The value of a named argument starting at `i`: up to the comma or bracket
 * that ends it.
 *
 * @param {string} s
 * @param {number} i
 */
function argValue(s, i) {
	let depth = 0;
	let j = i;
	for (; j < s.length; j++) {
		if ('([{'.includes(s[j])) depth++;
		else if (')]}'.includes(s[j]) && --depth < 0) break;
		else if (depth === 0 && (s[j] === ',' || s[j] === ';')) break;
	}
	return s.slice(i, j).replace(/\s+/g, '').replace(/,(?=[)\]}])/g, '');
}

/**
 * A Dart file as the widgets it builds and the arguments that size, place and
 * colour them. Each class member is its own line and the lines are sorted, so
 * moving a method is no change while reordering a method's children is.
 *
 * @param {string} source
 */
export function lookOfDart(source) {
	if (!/^\s*(import\s+['"]package:flutter\/(material|widgets|cupertino)\.dart|part of\b)/m.test(source)) return '';
	const s = dartCode(source);
	/** @type {string[]} */
	const members = [];
	/** @type {string[]} */
	let current = [];
	const flush = () => {
		if (current.length) members.push(current.join(' '));
		current = [];
	};
	let depth = 0;
	const re = /[()[\]{};]|\b(?:Icons|Symbols|CupertinoIcons)\.\w+|\bconst\s+(?:\w+\s+)?(\w+)\s*=\s*([^;(]+);|\b(_?[A-Za-z]\w*)(\.\w+)?\s*([(:])/g;
	for (let m = re.exec(s); m; m = re.exec(s)) {
		const token = m[0];
		if ('([{'.includes(token)) depth++;
		else if (')]}'.includes(token)) {
			depth--;
			if (token === '}' && depth <= 1) flush();
		} else if (token === ';') {
			if (depth <= 1) flush();
		} else if (m[1]) {
			if (DRAWN_CONST.test(m[1])) current.push(`${m[1]}=${m[2].replace(/\s+/g, '')}`);
			if (depth <= 1) flush();
		} else if (!m[3]) current.push(token);
		else if (m[5] === '(') {
			if (FLUTTER_DRAWS.has(m[3]) || WIDGET_NAME.test(m[3])) current.push(`${m[3]}${m[4] ?? ''}(`);
			depth++;
		} else if (!m[4] && DRAWN_ARG.test(m[3]) && /[(,{]\s*$/.test(s.slice(Math.max(0, m.index - 80), m.index))) {
			current.push(`${m[3]}:${argValue(s, re.lastIndex)}`);
		}
	}
	flush();
	return members.sort().join('\n');
}

/**
 * @param {'svelte' | 'css' | 'dart'} kind
 * @param {string} before
 * @param {string} after
 */
export function looksDifferent(kind, before, after) {
	const look = { svelte: lookOfSvelte, css: lookOfCss, dart: lookOfDart }[kind];
	return look(before) !== look(after);
}

/**
 * The changed files that change a look, up to `limit` of them.
 *
 * @param {ChangedFile[]} files
 * @param {(side: 'before' | 'after', path: string) => Promise<string>} read
 * @param {number} [limit]
 */
export async function filesChangingLook(files, read, limit = MAX_NAMED) {
	/** @type {string[]} */
	const found = [];
	const candidates = files.flatMap((f) => {
		const kind = screenFileKind(f.filename);
		return kind ? [{ ...f, kind }] : [];
	});
	for (let i = 0; i < candidates.length && found.length < limit; i += FETCH_BATCH) {
		const verdicts = await Promise.all(
			candidates.slice(i, i + FETCH_BATCH).map(async (f) => {
				const [before, after] = await Promise.all([
					f.status === 'added' ? '' : read('before', f.previous_filename ?? f.filename),
					f.status === 'removed' ? '' : read('after', f.filename),
				]);
				return looksDifferent(f.kind, before, after) ? f.filename : null;
			}),
		);
		for (const name of verdicts) if (name !== null) found.push(name);
	}
	return found.slice(0, limit);
}

// ----------------------------------------------------------------- the body

/** @param {string} body */
function stripCode(body) {
	/** @type {string | null} */
	let fence = null;
	/** @type {string[]} */
	const out = [];
	for (const line of body.split(/\r?\n/)) {
		const mark = /^ {0,3}(`{3,}|~{3,})/.exec(line)?.[1];
		if (fence === null && mark) fence = mark;
		else if (fence !== null) {
			if (mark?.startsWith(fence) && line.trim() === mark) fence = null;
		} else out.push(line.replace(/`[^`]*`/g, ''));
	}
	return out;
}

const IMAGE =
	/!\[[^\]]*\]\(\s*<?(https?:\/\/[^\s)>]+)|<img\b[^>]*?\bsrc\s*=\s*["']?(https?:\/\/[^\s"'>]+)|(https:\/\/(?:github\.com\/user-attachments\/assets\/|user-images\.githubusercontent\.com\/)[^\s"'<>()|]+)/gi;

/** @param {string} text */
export function imageUrls(text) {
	return [...text.matchAll(IMAGE)].map((m) => m[1] ?? m[2] ?? m[3]);
}

/** @param {string} line */
const cells = (line) => line.trim().replace(/^\||\|$/g, '').split('|');
/** @param {string} s */
const plain = (s) => s.replace(/^[\s>#*_+-]+/, '').replace(/[*_]/g, '').trim();

/** @param {string} text */
function realReason(text) {
	const reason = plain(text);
	if (/[<>]/.test(reason) || /^(todo|tbd|n\/?a|none|because)\b/i.test(reason)) return null;
	return reason.split(/\s+/).length >= 3 ? reason : null;
}

/**
 * What the body's `## Screenshots` section holds. A side is given by an image
 * under its `Before:` or `After:` label, in its column of a table, or with
 * the word in its alt text; `Before: new` and `After: removed` stand in for
 * the side a new or deleted screen cannot have.
 *
 * @param {string | null | undefined} body
 * @returns {Screenshots}
 */
export function parseScreenshots(body) {
	const lines = stripCode(stripHtmlComments(body ?? ''));
	const start = lines.findIndex((l) => /^##\s+Screenshots\s*$/i.test(l.trim()));
	/** @type {Record<'before' | 'after', string[]>} */
	const urls = { before: [], after: [] };
	const stated = { before: false, after: false };
	if (start === -1) return { before: false, after: false, reason: null, sectionFound: false };
	/** @type {string | null} */
	let reason = null;
	/** @type {'before' | 'after' | null} */
	let side = null;
	/** @type {Array<'before' | 'after' | null> | null} */
	let columns = null;
	for (const line of lines.slice(start + 1)) {
		if (/^#{1,2}\s/.test(line.trim())) break;
		const why = /^no screenshots because\b:?(.*)$/i.exec(plain(line));
		if (why) {
			reason ??= realReason(why[1]);
			continue;
		}
		if (line.includes('|') && !imageUrls(line).length) {
			const heads = cells(line).map((c) => sideOf(plain(c)));
			if (heads.includes('before') && heads.includes('after')) {
				columns = heads;
				continue;
			}
		}
		if (columns && line.includes('|')) {
			cells(line).forEach((cell, i) => {
				const at = columns?.[i];
				if (at) urls[at].push(...imageUrls(cell));
			});
			continue;
		}
		columns = null;
		const label = /^(before|after)\b[^:!<]*(:|$)(.*)$/i.exec(plain(line));
		if (label) {
			side = label[1].toLowerCase() === 'before' ? 'before' : 'after';
			if (side === 'before' && /^\s*new\b/i.test(label[3])) stated.before = true;
			if (side === 'after' && /^\s*removed\b/i.test(label[3])) stated.after = true;
		}
		for (const m of line.matchAll(IMAGE)) {
			const alt = /^!\[([^\]]*)\]/.exec(m[0])?.[1] ?? /\balt\s*=\s*["']([^"']*)/i.exec(line.slice(m.index).split('>')[0])?.[1] ?? '';
			const at = sideOf(alt) ?? side;
			if (at) urls[at].push(m[1] ?? m[2] ?? m[3]);
		}
	}
	const before = stated.before || urls.before.length > 0;
	const after = stated.after || urls.after.some((u) => !urls.before.includes(u));
	return { before, after, reason, sectionFound: true };
}

/**
 * @param {string} text
 * @returns {'before' | 'after' | null}
 */
function sideOf(text) {
	const words = /** @type {string[]} */ (text.toLowerCase().match(/\b(before|after)\b/g) ?? []);
	if (new Set(words).size !== 1) return null;
	return words[0] === 'before' ? 'before' : 'after';
}

// -------------------------------------------------------------- the verdict

/**
 * An untrusted name made safe to print: one line, no control characters, and
 * nothing the runner reads as a workflow command.
 *
 * @param {string} s
 */
export function printable(s) {
	return s
		.replace(/[^\x20-\x7e]/g, '?')
		.replace(/::|##\[/g, '?')
		.slice(0, 200);
}

/**
 * @param {string[]} files
 * @param {Screenshots} shots
 */
export function failureMessage(files, shots) {
	const missing = !shots.sectionFound
		? 'it has no "## Screenshots" section'
		: !shots.before && !shots.after
			? 'its "## Screenshots" section has no before image, no after image and no reason'
			: `its "## Screenshots" section has no ${shots.before ? 'after' : 'before'} image`;
	return [
		`This pull request changes how a page looks, and ${missing}.`,
		'',
		'Files that change a look:',
		...files.map((f) => `- ${printable(f)}`),
		'',
		'Edit the pull request description (not a comment) so it holds this, with an image dragged in after each label:',
		'',
		'## Screenshots',
		'',
		'Before:',
		'(image)',
		'',
		'After:',
		'(image)',
		'',
		'A new page has no before: write "Before: new page". A deleted one: "After: removed".',
		'If nothing looks different, replace both with one line of three words or more:',
		'',
		'No screenshots because: the markup moved to a component and draws the same',
		'',
		'Saving the description runs this check again. Nothing needs to be pushed.',
	].join('\n');
}

/**
 * @param {string} token
 * @param {string} repo
 */
function api(token, repo) {
	/**
	 * @param {string} path
	 * @param {string} accept
	 * @returns {Promise<Response>}
	 */
	const get = async (path, accept) => {
		for (let attempt = 1; ; attempt++) {
			const res = await fetch(`https://api.github.com/repos/${repo}${path}`, {
				headers: { Authorization: `Bearer ${token}`, Accept: accept, 'X-GitHub-Api-Version': '2022-11-28' },
			});
			if (res.ok) return res;
			if (res.status < 500 || attempt === 3) throw new Error(`GitHub answered HTTP ${res.status} for ${printable(path)}`);
			await new Promise((r) => setTimeout(r, attempt * 1000));
		}
	};
	return {
		/** @type {(path: string) => Promise<any>} */
		json: async (path) => (await get(path, 'application/vnd.github+json')).json(),
		text: async (/** @type {string} */ path) => (await get(path, 'application/vnd.github.raw+json')).text(),
	};
}

/** @param {unknown} v */
function commitSha(v) {
	if (typeof v !== 'string' || !/^[0-9a-f]{40}$/.test(v)) throw new Error('GitHub gave a commit id that is not one');
	return v;
}

/**
 * The pull request number as the workflow passes it in PR_NUMBER. It becomes
 * part of the request path, so only plain decimal digits are accepted.
 *
 * @param {unknown} raw
 */
export function pullNumber(raw) {
	if (typeof raw !== 'string' || !/^[1-9][0-9]{0,9}$/.test(raw)) throw new Error('PR_NUMBER must be a pull request number');
	return Number(raw);
}

/**
 * @param {number} pull
 * @returns {Promise<{ ok: boolean, message: string }>}
 */
export async function run(pull, { token = process.env.GITHUB_TOKEN ?? '', repo = process.env.GITHUB_REPOSITORY ?? '' } = {}) {
	if (!/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/.test(repo)) throw new Error('GITHUB_REPOSITORY must be owner/name');
	const number = positiveId(pull, 'the pull request number');
	const call = api(token, repo);
	// Read live: a re-run replays the event with the body as it was then.
	const pr = await call.json(`/pulls/${number}`);
	if (pr.draft) return { ok: true, message: 'Draft: screenshots are checked when it is marked ready.' };
	if (pr.user?.login === 'dependabot[bot]') return { ok: true, message: 'Dependabot pull request: not checked.' };

	const shots = parseScreenshots(pr.body);
	if (shots.before && shots.after) return { ok: true, message: 'The description has a before and an after.' };
	if (shots.reason) return { ok: true, message: `No screenshots because: ${printable(shots.reason)}` };

	const head = commitSha(pr.head?.sha);
	const comparison = await call.json(`/compare/${commitSha(pr.base?.sha)}...${head}?per_page=1`);
	const base = commitSha(comparison.merge_base_commit?.sha);
	/** @type {ChangedFile[]} */
	const files = [];
	for (let page = 1; files.length < MAX_LISTED_FILES; page++) {
		const batch = /** @type {ChangedFile[]} */ (await call.json(`/pulls/${number}/files?per_page=100&page=${page}`));
		files.push(...batch);
		if (batch.length < 100) break;
	}
	const found = await filesChangingLook(files, (side, path) =>
		call.text(`/contents/${path.split('/').map(encodeURIComponent).join('/')}?ref=${side === 'before' ? base : head}`),
	);
	if (found.length) return { ok: false, message: failureMessage(found, shots) };
	const unread = pr.changed_files - files.length;
	return {
		ok: true,
		message:
			unread > 0
				? `None of the ${files.length} files GitHub lists changes a look, but it leaves ${unread} out: check those by eye.`
				: 'No file in this pull request changes how a page looks.',
	};
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
	try {
		const { ok, message } = await run(pullNumber(process.env.PR_NUMBER));
		console.log(message);
		if (!ok) {
			console.log(`::error title=Screenshots needed::${message.replace(/%/g, '%25').replace(/\r/g, '%0D').replace(/\n/g, '%0A')}`);
			process.exitCode = 1;
		}
	} catch (e) {
		const why = printable(e instanceof Error ? e.message : String(e));
		console.log(`::error title=Screenshot check did not finish::${why}. This says nothing about the pull request: re-run the job.`);
		process.exitCode = 1;
	}
}
