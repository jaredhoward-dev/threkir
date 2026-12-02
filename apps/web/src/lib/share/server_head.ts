/// The hand-off between a share Lambda's head and the app's own.
///
/// A share Lambda splices the entity's canonical, description, og:*, twitter:*
/// and JSON-LD into the SPA shell, for the crawlers and unfurlers that never
/// run the app. The app then boots from that shell without hydrating it and
/// renders the same tags from the page's `<svelte:head>`, so a reader used to
/// end up with two of each (decisions § 2710). The Lambda marks every tag the
/// app re-renders with this attribute (head_splice.ts), and the client removes
/// the marked tags as it starts (hooks.client.ts), leaving the page's head the
/// only one. The title and a not-found page's `noindex` are not marked: the app
/// sets `document.title` on the existing element, and nothing re-renders the
/// `noindex`.
export const SERVER_HEAD_ATTR = 'data-server-head';

export function releaseServerHead(head: ParentNode): void {
	for (const el of head.querySelectorAll(`[${SERVER_HEAD_ATTR}]`)) el.remove();
}
