/// The hand-off between a share Lambda's head and the app's own.
///
/// A share Lambda splices the entity's canonical, description, og:*, twitter:*
/// and JSON-LD into the SPA shell, for the crawlers and unfurlers that never
/// run the app. The app then boots from that shell without hydrating it and
/// renders the same tags from the page's `<svelte:head>`, so a reader used to
/// end up with two of each (decisions § 2710). The Lambda marks every tag the
/// app re-renders with this attribute (head_splice.ts), and the client removes
/// the marked tags as it starts (hooks.client.ts), leaving the page's head the
/// only one. The title and a `noindex` are not marked: the app sets
/// `document.title` on the existing element, and a `noindex` must hold from the
/// first byte. A not-found page's is rendered by nothing else; a posted group
/// run's share page renders its own as well, so the booted page carries the
/// same `noindex` twice, which says nothing different.
export const SERVER_HEAD_ATTR = 'data-server-head';

export function releaseServerHead(head: ParentNode): void {
	for (const el of head.querySelectorAll(`[${SERVER_HEAD_ATTR}]`)) el.remove();
}
