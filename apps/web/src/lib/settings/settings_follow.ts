import { ChangeReads } from '../runs/change_reads';
import { showChangedSettings } from './change_requests_api';
import { settingsPing } from './settings_ping';

/// Keeps this tab's units, map style and undo window in step with a change
/// the same runner made in another tab (decisions § 3559). The tab reads its
/// own account's settings; the ping says nothing about whose changed. A hidden
/// tab reads on its way back. Returns the teardown.
export function followSettingsChanges(): () => void {
	const reads = new ChangeReads({
		read: () => showChangedSettings({ savedCopy: true }),
		onFail: (e) => console.warn('settings from another tab not read', e),
	});
	const stop = settingsPing.watch(() => reads.changed());
	return () => {
		stop();
		reads.dispose();
	};
}
