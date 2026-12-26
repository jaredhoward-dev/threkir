<script lang="ts">
	import ConfirmDialog from './ConfirmDialog.svelte';
	import { clearStravaRevokeUnconfirmed } from '#lib/core/data.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { STRAVA_APPS_URL } from '#lib/integrations/strava_disconnect.ts';
	import { stravaGrantNotice } from '#lib/integrations/strava_grant_notice.svelte.ts';

	function close() {
		void clearStravaRevokeUnconfirmed();
		stravaGrantNotice.dismiss();
	}
</script>

<ConfirmDialog
	open={stravaGrantNotice.open}
	title={m('settingsIntegrations.stravaGrantTitle')}
	message={m('settingsIntegrations.stravaGrantBody')}
	confirmLabel={m('settingsIntegrations.stravaGrantOpen')}
	cancelLabel={m('modal.close')}
	onconfirm={() => {
		window.open(STRAVA_APPS_URL, '_blank', 'noopener');
		close();
	}}
	oncancel={close}
	data-testid="strava-grant-dialog"
/>
