// The places that may name another company (docs/architecture/conventions.md
// § Other companies' names). Everywhere else the text says "another app".
// The first entry that matches a key decides its reason. An entry that no
// longer names anyone fails `other_app_names_guard.test.ts`.

import type { AllowedFile, AllowedKey } from './other_app_names';

export const ALLOWED_KEYS: AllowedKey[] = [
	{ key: 'settingsIntegrations.stravaBulk*', reason: 'import' },
	{ key: 'settingsIntegrations.stravaResult*', reason: 'import' },
	{ key: 'settingsIntegrations.stravaZipImportFailed', reason: 'import' },
	{ key: 'settingsIntegrations.stravaTracksOwed', reason: 'repair' },
	{ key: 'settingsIntegrations.chooseStravaZip', reason: 'import' },
	{ key: 'settingsIntegrations.syncNoteBold', reason: 'import' },
	{ key: 'settingsIntegrations.strava*', reason: 'connect' },
	{ key: 'settingsIntegrations.garmin*', reason: 'import' },
	{ key: 'settingsIntegrations.chooseGarminExport', reason: 'import' },
	{ key: 'integrations.runsignup*', reason: 'connect' },
	{ key: 'importRefusal.stravaZip*', reason: 'import' },
	{ key: 'onboarding.importStravaDesc', reason: 'import' },
	{ key: 'onboarding.importGarminDesc', reason: 'import' },
	{ key: 'stravaClubs.*', reason: 'import' },
	{ key: 'dataDownload.stravaStep2', reason: 'send_files' },
	{ key: 'deleteAccount.s3ThirdParty', reason: 'legal' },
	{ key: 'deleteAccount.s5ServicesBody', reason: 'legal' },
	{ key: 'oauthConsent.cannotHealth', reason: 'legal' },
];

export const ALLOWED_FILES: AllowedFile[] = [
	{ file: 'src/routes/privacy/+page.svelte', reason: 'legal' },
	{ file: 'src/routes/health-data-notice/+page.svelte', reason: 'legal' },
	{ file: 'src/routes/cookie-notice/+page.svelte', reason: 'legal' },
	{ file: 'src/routes/settings/integrations/+page.svelte', reason: 'connect' },
	{ file: 'src/routes/onboarding/+page.svelte', reason: 'import' },
	{ file: 'src/routes/runs/+page.svelte', reason: 'filter_by_source' },
	{ file: 'src/lib/integrations/availability.ts', reason: 'connect' },
	{ file: 'src/lib/integrations/garmin-zip.ts', reason: 'import' },
	{ file: 'src/lib/help/guides/import-your-history.ts', reason: 'import' },
	{ file: 'src/lib/help/translations/*/import-your-history.ts', reason: 'import' },
	{ file: 'src/lib/help/guides/create-a-club.ts', reason: 'import' },
	{ file: 'src/lib/help/translations/*/create-a-club.ts', reason: 'import' },
	{ file: 'src/lib/help/guides/connect-claude.ts', reason: 'legal' },
	{ file: 'src/lib/help/translations/*/connect-claude.ts', reason: 'legal' },
];
