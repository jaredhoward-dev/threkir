/// A control that removes itself hands focus on (WCAG 2.4.3, decisions
/// § 3342). A Retry beside a failure, a "Clear search" or "Clear filters"
/// inside the empty state it ends: the press unmounts the button, and
/// without `handsFocus` (util/focus_handoff.ts) focus falls to the page
/// body. This reads every `<button>` under src/ that names a retry or clear
/// message and fails one whose handler does not go through
/// `handsFocus`.
///
/// `UNMIGRATED` counts, per file, the buttons that predate the rule and have
/// not been looked at. It is not an exemption list: a count may only go
/// down, and a file that reaches zero must leave the map. A button that
/// truly stays on the page after its press (a field's own clear button,
/// which refocuses the field) goes in `STAYS` with the reason.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { dirname, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const SRC = resolve(dirname(fileURLToPath(import.meta.url)), '..');

const SELF_REMOVING_LABEL = /\bm\(\s*'[\w.]*\.(?:retry|tryAgain|clear(?:Search|Filters|CourseFilters|All)?)'/i;

export function unhandedButtons(source: string): string[] {
	const out: string[] = [];
	for (const [button] of source.matchAll(/<button\b[\s\S]*?<\/button>/g)) {
		if (!SELF_REMOVING_LABEL.test(button)) continue;
		if (!/\bonclick=/.test(button)) continue;
		if (/\bonclick=\{handsFocus\(/.test(button)) continue;
		out.push(button.replace(/\s+/g, ' ').slice(0, 140));
	}
	return out;
}

const STAYS: Record<string, string> = {
	'lib/components/AppSearchField.svelte': 'its clear button puts focus back in the field itself',
};

const UNMIGRATED: Record<string, number> = {
	'lib/components/ChallengeInviteLink.svelte': 1,
	'lib/components/ChallengesPanel.svelte': 1,
	'lib/components/ClubPhotos.svelte': 1,
	'lib/components/ClubVerificationCard.svelte': 1,
	'lib/components/ConnectedAppsCard.svelte': 2,
	'lib/components/CourseAlerts.svelte': 1,
	'lib/components/DateRangePicker.svelte': 1,
	'lib/components/EventParkCoursePicker.svelte': 1,
	'lib/components/FundraiserSection.svelte': 1,
	'lib/components/HeadToHeadPanel.svelte': 1,
	'lib/components/MapBrowsePage.svelte': 1,
	'lib/components/NearYouSection.svelte': 1,
	'lib/components/NotificationsList.svelte': 1,
	'lib/components/PeriodSummary.svelte': 1,
	'lib/components/PlanAppChanges.svelte': 1,
	'lib/components/PlanCalendarFeedCard.svelte': 1,
	'lib/components/PlanChangeRequests.svelte': 1,
	'lib/components/PlanDraftsFromApps.svelte': 1,
	'lib/components/PlanRecapCard.svelte': 1,
	'lib/components/RouteConditions.svelte': 1,
	'lib/components/RouteMarkerEditor.svelte': 1,
	'lib/components/RoutePhotos.svelte': 1,
	'lib/components/RunPhotos.svelte': 1,
	'lib/components/RunRaceRetime.svelte': 1,
	'lib/components/RunSegmentEfforts.svelte': 1,
	'lib/components/RunShareImageDialog.svelte': 1,
	'lib/components/RunShareView.svelte': 1,
	'lib/components/SeasonPlanner.svelte': 1,
	'lib/components/SocialClubs.svelte': 4,
	'lib/components/SocialDiscover.svelte': 1,
	'lib/components/SocialFeed.svelte': 2,
	'lib/components/StravaClubsSection.svelte': 1,
	'lib/components/StreamerOverlayCard.svelte': 1,
	'lib/components/settings/PrefsPage.svelte': 1,
	'routes/challenges/+page.svelte': 2,
	'routes/challenges/[id]/+page.svelte': 1,
	'routes/challenges/join/[token]/+page.svelte': 1,
	'routes/clubs/[slug]/events/[id]/+page.svelte': 3,
	'routes/coaching/+page.svelte': 2,
	'routes/coaching/athletes/[id]/+page.svelte': 1,
	'routes/collections/+page.svelte': 3,
	'routes/collections/[slug]/+page.svelte': 1,
	'routes/dashboard/DashboardView.svelte': 1,
	'routes/disputes/+page.svelte': 1,
	'routes/events/[id]/+page.svelte': 1,
	'routes/events/[id]/GroupRunView.svelte': 1,
	'routes/follow-requests/+page.svelte': 1,
	'routes/fundraisers/[id]/+page.svelte': 3,
	'routes/history/+page.svelte': 1,
	'routes/live/event/[id]/[instance]/+page.svelte': 1,
	'routes/messages/+layout.svelte': 1,
	'routes/nutrition/+page.svelte': 2,
	'routes/nutrition/[date]/[slot]/+page.svelte': 1,
	'routes/nutrition/plans/[id]/+page.svelte': 1,
	'routes/nutrition/targets/+page.svelte': 2,
	'routes/oauth/consent/+page.svelte': 1,
	'routes/plans/+page.svelte': 1,
	'routes/plans/[id]/+page.svelte': 1,
	'routes/plans/library/+page.svelte': 1,
	'routes/plans/library/[id]/+page.svelte': 1,
	'routes/routes/+page.svelte': 3,
	'routes/routes/[id]/+page.svelte': 2,
	'routes/routes/[id]/roadbook/+page.svelte': 1,
	'routes/routes/new/+page.svelte': 1,
	'routes/runs/+page.svelte': 4,
	'routes/runs/[id]/+page.svelte': 1,
	'routes/segments/+page.svelte': 2,
	'routes/segments/[id]/+page.svelte': 2,
	'routes/settings/account/+page.svelte': 1,
	'routes/settings/account/data/+page.svelte': 1,
	'routes/settings/account/deleted/+page.svelte': 1,
	'routes/settings/account/waiting/+page.svelte': 1,
	'routes/settings/devices/+page.svelte': 1,
	'routes/settings/safety/+page.svelte': 1,
	'routes/settings/shares/+page.svelte': 1,
	'routes/share/route/[id]/+page.svelte': 1,
	'routes/u/[id]/+page.svelte': 4,
};

function svelteFiles(dir: string, out: string[] = []): string[] {
	for (const entry of readdirSync(dir, { withFileTypes: true })) {
		const full = resolve(dir, entry.name);
		if (entry.isDirectory()) svelteFiles(full, out);
		else if (entry.name.endsWith('.svelte')) out.push(full);
	}
	return out;
}

test('unhandedButtons: a retry or clear button without handsFocus is found', () => {
	assert.equal(unhandedButtons(`<button type="button" onclick={load}>{m('parks.retry')}</button>`).length, 1);
	assert.equal(
		unhandedButtons(`<button onclick={() => void loadCourses()} data-testid="x">\n\t{m('filterBar.clearSearch')}\n</button>`).length,
		1,
	);
	assert.equal(unhandedButtons(`<button onclick={clearFilters}>{m('races.clearFilters')}</button>`).length, 1);
});

test('unhandedButtons: handsFocus, another label, or no handler passes', () => {
	assert.deepEqual(unhandedButtons(`<button onclick={handsFocus(load, '#h')}>{m('parks.retry')}</button>`), []);
	assert.deepEqual(unhandedButtons(`<button onclick={() => (open = true)}>{m('races.submitRace')}</button>`), []);
	assert.deepEqual(unhandedButtons(`<button type="submit">{m('common.retry')}</button>`), []);
});

test('a retry or clear button hands focus on when its press removes it', () => {
	const found: Record<string, string[]> = {};
	for (const file of svelteFiles(SRC)) {
		const rel = relative(SRC, file);
		if (rel in STAYS) continue;
		const hits = unhandedButtons(readFileSync(file, 'utf8'));
		if (hits.length > 0) found[rel] = hits;
	}
	const problems: string[] = [];
	for (const [file, hits] of Object.entries(found)) {
		const allowed = UNMIGRATED[file] ?? 0;
		if (hits.length > allowed) {
			problems.push(
				`${file}: ${hits.length} retry/clear button(s) without handsFocus (allowed ${allowed}). ` +
					`Wrap the handler: onclick={handsFocus(action, target)}.\n    ${hits.join('\n    ')}`,
			);
		} else if (hits.length < allowed) {
			problems.push(`${file}: UNMIGRATED says ${allowed}, found ${hits.length}. Lower the count.`);
		}
	}
	for (const file of Object.keys(UNMIGRATED)) {
		if (!(file in found)) problems.push(`${file}: no unhanded button left. Remove it from UNMIGRATED.`);
	}
	for (const file of Object.keys(STAYS)) {
		assert.ok(STAYS[file].length > 0, `${file}: STAYS needs a reason`);
	}
	assert.deepEqual(problems, []);
});
