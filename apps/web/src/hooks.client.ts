import { dev } from "$app/env";
import { PUBLIC_SENTRY_DSN } from "$app/env/public";
import type { ClientInit, HandleClientError } from "@sveltejs/kit/hooks";
import { startErrorReporter } from "#lib/sentry/error_reporter.ts";
import { hasAcceptedConsent, onConsentWithdrawn } from "#lib/settings/consent.svelte.ts";
import { logClientError } from "#lib/core/client_error_log.ts";
import { releaseServerHead } from "#lib/share/server_head.ts";
import { releaseShareFallback } from "#lib/share/share_body_fallback.ts";

// The SDK is most of what this entry chunk used to weigh, so only a reader who
// has accepted error reporting downloads it. Errors thrown before it arrives
// are held and sent once it does (decisions § 3410).
const reporter =
	!dev && PUBLIC_SENTRY_DSN && hasAcceptedConsent()
		? startErrorReporter<Parameters<HandleClientError>[0]>({
				load: () => import("#lib/sentry/client_sdk.ts"),
				hasConsent: hasAcceptedConsent,
				target: window,
			})
		: null;
if (reporter) onConsentWithdrawn(reporter.discard);

// The gate is read on every error, not only when the reporter starts, so a
// reader who withdraws stops being reported without a reload.
export const handleError: HandleClientError = (input) => {
	logClientError(input);
	if (!hasAcceptedConsent()) return;
	reporter?.report(input);
};

// A share Lambda's head and body text are for readers that never run the app;
// the page's own `<svelte:head>` and render replace them from here on
// (decisions § 2710).
export const init: ClientInit = () => {
	releaseServerHead(document.head);
	releaseShareFallback(document);
};
