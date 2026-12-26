// The browser half of Sentry, and the only client module that may import the
// SDK. Reach it with `import()` after the reader has consented, never
// statically: a static import puts the whole SDK in the entry chunk every
// reader downloads (decisions § 3410; client_sdk_guard.test.ts and
// scripts/check_web_bundle_budget.mjs both fail on one).

import * as Sentry from '@sentry/sveltekit';
import type { HandleClientError } from '@sveltejs/kit/hooks';
import { PUBLIC_APP_RELEASE, PUBLIC_SENTRY_DSN } from '$app/env/public';
import { hasAcceptedConsent } from '../settings/consent.svelte.ts';
import { SENTRY_DATA_COLLECTION } from './data_collection.ts';
import {
	redactBreadcrumb,
	redactEventSignedUrls,
	redactStreamedSpan,
	type SentryEventWithSpans,
} from './redact.ts';

export function start(): void {
	const release = PUBLIC_APP_RELEASE || 'dev';
	Sentry.init({
		dsn: PUBLIC_SENTRY_DSN,
		release,
		environment: release !== 'dev' ? 'production' : 'development',
		dataCollection: SENTRY_DATA_COLLECTION,
		tracesSampleRate: 0.1,
		replaysSessionSampleRate: 0,
		replaysOnErrorSampleRate: 0,
		beforeBreadcrumb: (breadcrumb) => redactBreadcrumb(breadcrumb),
		// The SDK's own window listeners outlive a withdrawal, so consent is read
		// again for every error it is about to send.
		beforeSend: (event) =>
			hasAcceptedConsent()
				? (redactEventSignedUrls(event as SentryEventWithSpans) as typeof event)
				: null,
		beforeSendSpan: (span) => redactStreamedSpan(span),
	});
	// `beforeSend` sees errors only. The client asks `enabled` before it sends
	// anything, a trace or a session too, so a withdrawal stops all of it.
	const options = Sentry.getClient()?.getOptions();
	if (options) Object.defineProperty(options, 'enabled', { get: hasAcceptedConsent });
}

// @sentry/sveltekit's exported type lists the server-side RequestEvent shape,
// which is wider than the client NavigationEvent SvelteKit passes here. The
// runtime is identical; only the static types differ.
export const report = Sentry.handleErrorWithSentry() as unknown as HandleClientError;
