<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';
	import ActionMenu from '#lib/components/ActionMenu.svelte';

	/// The dashboard's occasional jobs, adding a run after the fact and
	/// importing history, at the top of the page rather than on every visit's
	/// week lead (decisions § 2281). Two actions are labelled buttons, not a
	/// menu (issue #1561).
</script>

<ActionMenu
	testid="dash-actions"
	label={m('dash.actionsMenu')}
	items={[
		{
			id: 'add-run',
			label: m('dash.addARun'),
			icon: 'edit_note',
			href: '/runs/new',
			testid: 'dash-actions-add',
		},
		{
			id: 'import-runs',
			label: m('dash.importFromStravaGarmin'),
			icon: 'upload_file',
			href: '/settings/integrations',
			testid: 'dash-actions-import',
		},
	]}
/>
