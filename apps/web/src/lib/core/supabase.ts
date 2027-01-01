import { createBrowserClient } from '@supabase/ssr';
import { PUBLIC_SUPABASE_ANON_KEY, PUBLIC_SUPABASE_URL } from '$app/env/public';
import type { AppDatabase } from './database';
import { readsAsVisitor } from './public_paths';
import { readSessionFrom, type SessionSource } from './session_read';
import { visitorFetch } from './visitor_fetch';

let runner: string | null = null;

/// Told by the auth store, which cannot be imported here: it imports this.
export function setRunner(userId: string | null): void {
	runner = userId;
}

export const supabase = createBrowserClient<AppDatabase>(PUBLIC_SUPABASE_URL, PUBLIC_SUPABASE_ANON_KEY, {
	global: {
		fetch: visitorFetch({
			anonKey: PUBLIC_SUPABASE_ANON_KEY,
			readSignIn: () => readSessionFrom(authSource()),
			openToVisitors: () => typeof window === 'undefined' || readsAsVisitor(window.location.pathname),
			runner: () => runner,
			// Looked up per request: Sentry and the e2e stubs replace the global.
			send: (input, init) => fetch(input, init),
		}),
	},
});

/// The declared return type is what lets `supabase` be named inside its own
/// initializer.
function authSource(): SessionSource {
	return supabase.auth;
}

// Dev-only test seam for the SSO e2e lane (tests-e2e/sso). The OAuth
// login path can only be driven against a mock OIDC provider, and the
// app UI has no Keycloak button (the mock provider stands in for Google,
// which GoTrue special-cases against real Google). Exposing the client
// lets the lane call signInWithOAuth({ provider: 'keycloak' }) against
// the real running app. `import.meta.env.DEV` is statically false in the
// adapter-static prod build, so the whole block — and the window
// reference — is tree-shaken out of anything shipped.
if (import.meta.env.DEV && typeof window !== 'undefined') {
	(window as unknown as { __supabase?: typeof supabase }).__supabase = supabase;
}
