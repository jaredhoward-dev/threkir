/// Which of its five states the "Download my data" screen is in (issue #1638,
/// decisions § 3083), from the latest export job and whether the last request
/// was refused before a job existed. Pure, so `tsx --test` can reach every
/// state without a server.
import { type CloudExportFormat, type CloudExportJob, isCloudExportJobActive } from './cloud_export_helpers.ts';

export type DownloadFailure = 'not_started' | 'too_large' | 'stalled' | 'not_made';

export type DownloadScreen =
	| { kind: 'idle' }
	| { kind: 'gettingReady' }
	| { kind: 'ready'; url: string; everything: boolean }
	| { kind: 'failed'; why: DownloadFailure }
	| { kind: 'expired' };

/// A refused request never hides a download that is building or ready: the
/// one already there is still the reader's to save.
export function downloadScreen(job: CloudExportJob | null, startRefused: boolean): DownloadScreen {
	const status = job?.status ?? 'none';
	if (isCloudExportJobActive(status)) return { kind: 'gettingReady' };
	if (status === 'ready' && job?.url) {
		return { kind: 'ready', url: job.url, everything: job.format === undefined || job.format === 'backup' };
	}
	if (startRefused) return { kind: 'failed', why: 'not_started' };
	if (status === 'none') return { kind: 'idle' };
	if (status === 'expired') return { kind: 'expired' };
	if (job?.error_code === 'too_large') return { kind: 'failed', why: 'too_large' };
	return { kind: 'failed', why: status === 'stalled' ? 'stalled' : 'not_made' };
}

/// Whether a refused request shows on the screen itself. When it does, the
/// failed state is the one announcement (its card is a live region); a toast
/// is only for the refusal the screen cannot show, beside a building or ready
/// download.
export function refusalShownOnScreen(job: CloudExportJob | null): boolean {
	return downloadScreen(job, true).kind === 'failed';
}

export type DownloadPrimary = 'download' | 'save' | 'retry';

/// The one filled button a state shows; every other button is outlined.
export function downloadPrimary(screen: DownloadScreen): DownloadPrimary {
	if (screen.kind === 'ready') return 'save';
	return screen.kind === 'failed' ? 'retry' : 'download';
}

/// What Try again and Make a new one ask for: the refused request, else the
/// last job's format, else Everything.
export function downloadAgainFormat(job: CloudExportJob | null, refused: CloudExportFormat | null): CloudExportFormat {
	return refused ?? job?.format ?? 'backup';
}
