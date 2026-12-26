// Holds the errors a consenting reader's page throws while the Sentry SDK is
// still downloading, and hands them over once. Rune- and SDK-free so both
// consent paths can be tested with a fake SDK: the e2e build has no DSN, so
// nothing there reaches this code (decisions § 3410).

/// What `sentry/client_sdk.ts` exports.
export interface ErrorReportingSdk<Input> {
	start(): void;
	report(input: Input): void;
}

export interface ErrorReporterDeps<Input> {
	load(): Promise<ErrorReportingSdk<Input>>;
	hasConsent(): boolean;
	target: EventTarget;
}

export interface ErrorReporter<Input> {
	report(input: Input): void;
	/// Forgets every held error. Called when the reader withdraws consent.
	discard(): void;
}

/// The first errors say what broke; what follows is usually fallout.
export const MAX_HELD_ERRORS = 20;

const GLOBAL_EVENTS = ['error', 'unhandledrejection'] as const;

/// Call only for a reader who has consented: it starts the download at once.
/// The download is tried once per page load. If it fails, the held errors are
/// dropped and the page carries on unreported.
export function startErrorReporter<Input>(deps: ErrorReporterDeps<Input>): ErrorReporter<Input> {
	// The SDK sets this as it starts. A stack is cut when its error is made, so
	// without it a held error would arrive with 10 frames instead of 50.
	(Error as { stackTraceLimit?: number }).stackTraceLimit = 50;

	let held: (() => void)[] = [];
	let loading = true;
	let sdk: ErrorReportingSdk<Input> | null = null;

	const hold = (send: () => void) => {
		if (loading && held.length < MAX_HELD_ERRORS && deps.hasConsent()) held.push(send);
	};
	// The SDK listens for these two events itself once started, so a held one
	// is dispatched again rather than rebuilt: its own handler decides how an
	// uncaught error is grouped, filtered and scrubbed.
	const holdEvent = (event: Event) => hold(() => deps.target.dispatchEvent(event));
	for (const type of GLOBAL_EVENTS) deps.target.addEventListener(type, holdEvent);

	const settle = (loaded: ErrorReportingSdk<Input> | null) => {
		loading = false;
		for (const type of GLOBAL_EVENTS) deps.target.removeEventListener(type, holdEvent);
		const queue = held;
		held = [];
		if (!loaded || !deps.hasConsent()) return;
		loaded.start();
		sdk = loaded;
		for (const send of queue) {
			try {
				send();
			} catch {
				// One error the SDK cannot take must not lose the rest.
			}
		}
	};

	const failed = (cause: unknown) => {
		if (loading) settle(null);
		console.warn('[threkir] error reporting did not start', cause);
	};
	try {
		deps.load().then(settle).catch(failed);
	} catch (cause) {
		failed(cause);
	}

	return {
		report(input) {
			if (sdk) sdk.report(input);
			else hold(() => sdk?.report(input));
		},
		discard() {
			held = [];
		},
	};
}
