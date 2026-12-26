<script lang="ts">
	import ConfirmDialog from './ConfirmDialog.svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { STRAVA_APPS_URL } from '#lib/integrations/strava_disconnect.ts';
	import { stravaGrantNotice } from '#lib/integrations/strava_grant_notice.svelte.ts';
</script>

<ConfirmDialog
	open={stravaGrantNotice.open}
	title={m('settingsIntegrations.stravaGrantTitle')}
	message={m('settingsIntegrations.stravaGrantBody')}
	confirmLabel={m('settingsIntegrations.stravaGrantOpen')}
	cancelLabel={m('modal.close')}
	onconfirm={() => {
		window.open(STRAVA_APPS_URL, '_blank', 'noopener');
		stravaGrantNotice.dismiss();
	}}
	oncancel={() => stravaGrantNotice.dismiss()}
	data-testid="strava-grant-dialog"
/>
