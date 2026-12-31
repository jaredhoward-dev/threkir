/// Where a failed request on the web "Download my data" screen is shown and
/// what its Try again repeats (decisions § 3638). Web-only: the screen's five
/// states stay in `download_screen.ts`, which is paired with the phone.
import type { CloudExportFormat, CloudExportJob } from './cloud_export_helpers.ts';
import { downloadAgainFormat, refusalShownOnScreen } from './download_screen.ts';

export type DownloadRequest =
	| { kind: 'list' }
	| { kind: 'server'; format: CloudExportFormat }
	| { kind: 'json' }
	| { kind: 'backup' };

export interface DownloadFailureNote {
	request: DownloadRequest;
	reason: string;
}

export type FailurePlace = 'card' | 'line' | 'otherFormats';

/// The two Other formats downloads made in the browser fail beside their own
/// buttons. A list or a server export fails in the card, unless a download
/// that is building or ready holds it; then on a line of its own under it.
export function failurePlace(job: CloudExportJob | null, failed: DownloadFailureNote): FailurePlace {
	if (failed.request.kind === 'json' || failed.request.kind === 'backup') return 'otherFormats';
	return refusalShownOnScreen(job) ? 'card' : 'line';
}

/// The reason the main card may show: never an Other formats failure.
export function cardRefusal(failed: DownloadFailureNote | null): string | null {
	if (failed === null) return null;
	return failed.request.kind === 'list' || failed.request.kind === 'server' ? failed.reason : null;
}

/// What a press on Try again asks for: the request that failed, else a new
/// server export in the last job's format. Nothing while any download is
/// running, so a second press cannot start a second one beside it.
export function retryRequest(
	failed: DownloadFailureNote | null,
	job: CloudExportJob | null,
	busy: boolean,
): DownloadRequest | null {
	if (busy) return null;
	return failed?.request ?? { kind: 'server', format: downloadAgainFormat(job, null) };
}

/// The main card's own Try again: it repeats only a failure the card is
/// showing. A JSON file or a full backup that failed under Other formats
/// while the card shows a failed job is not the card's to repeat, so the
/// press asks for a new server export.
export function cardRetryRequest(
	failed: DownloadFailureNote | null,
	job: CloudExportJob | null,
	busy: boolean,
): DownloadRequest | null {
	return retryRequest(cardRefusal(failed) !== null ? failed : null, job, busy);
}
