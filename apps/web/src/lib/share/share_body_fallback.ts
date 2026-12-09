/// The visible text of a share page for readers that never run the app.
///
/// A share Lambda answers the SPA shell, whose body is only the SvelteKit boot
/// script, so a crawler or unfurler that runs no JavaScript saw a correct head
/// over an empty page. `spliceShareFallback` puts the page's title and
/// description into the body as plain markup, before the app's mount element,
/// and the client removes it as it starts (`releaseShareFallback`,
/// hooks.client.ts), so a browser never shows it next to the page the app
/// renders. Like the head it comes from, it is English for every reader
/// (seo.md § Language of a share head).
///
/// Every value is escaped here: titles and descriptions carry user content (a
/// run title, a club name), and this is a raw-HTML sink.

import { escapeHtml } from '../util/html_escape';

export const SHARE_FALLBACK_ID = 'share-fallback';

export interface ShareBodyFallback {
	title: string;
	description: string;
	/// Further paragraphs under the description, such as a course's route
	/// guide. Empty strings are dropped.
	paragraphs?: readonly string[];
}

const HEAD_CLOSE = /<\/head(?=[\s/>])[^>]*>/i;
const BODY_OPEN = /<body(?=[\s/>])[^>]*>/i;

/// The site suffix every share title carries is the tab's, not the page's
/// heading.
const SITE_SUFFIX = / — Threkir$/;

export function renderShareFallback(fallback: ShareBodyFallback): string {
	const e = escapeHtml;
	const paragraphs = [fallback.description, ...(fallback.paragraphs ?? [])].filter(
		(p) => p.trim() !== '',
	);
	return [
		`<main id="${SHARE_FALLBACK_ID}">`,
		`<h1>${e(fallback.title.replace(SITE_SUFFIX, ''))}</h1>`,
		...paragraphs.map((p) => `<p>${e(p)}</p>`),
		`</main>`,
	].join('\n');
}

/// Inserts the fallback straight after the `<body>` open tag, which puts it
/// before the app's mount element. Only a `<body>` that follows a `</head>`
/// counts: a document the head splice would refuse is not the shell, and is
/// returned unchanged like it.
export function spliceShareFallback(html: string, fallback: ShareBodyFallback): string {
	const head = html.match(HEAD_CLOSE);
	if (!head || head.index === undefined) return html;
	const afterHead = head.index + head[0].length;
	const body = html.slice(afterHead).match(BODY_OPEN);
	if (!body || body.index === undefined) return html;
	const at = afterHead + body.index + body[0].length;
	return html.slice(0, at) + '\n' + renderShareFallback(fallback) + '\n' + html.slice(at);
}

export function releaseShareFallback(doc: Pick<Document, 'getElementById'>): void {
	doc.getElementById(SHARE_FALLBACK_ID)?.remove();
}
