// A failed read is not an empty answer (decisions § 3416). Invocation:
//   npx tsx --test src/lib/core/failed_reads.test.ts
//
// data.ts pulls in the Svelte stores and the Supabase client, so it cannot be
// imported under tsx; the readers and the pages that draw them are pinned by
// shape. The rendered states are in tests-e2e/cross-cutting/failed-reads.spec.ts.

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { globSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { stripComments } from './strip_comments.ts';

const SRC = resolve(import.meta.dirname, '../..');
const read = (path: string) => stripComments(readFileSync(resolve(SRC, path), 'utf-8'));
const source = read('lib/core/data.ts');

function body(name: string): string {
	const start = source.lastIndexOf(`export async function ${name}(`);
	assert.ok(start >= 0, `Could not locate ${name} — rename?`);
	const next = source.indexOf('\nexport ', start + 1);
	return source.slice(start, next === -1 ? undefined : next);
}

const THROWING = [
	'fetchEventById',
	'fetchEventPricing',
	'fetchMyOrder',
	'fetchMyReturnedPayment',
	'fetchOccurrenceRefunds',
	'fetchPayoutAccount',
	'fetchEventAttendees',
	'fetchEventResults',
	'fetchMyEventResultClaims',
	'fetchPendingEventResultClaims',
	'fetchUpcomingEvents',
	'fetchPastEvents',
	'fetchClubPosts',
	'fetchPostReplies',
	'fetchClubMembers',
	'fetchIntegrations',
	'searchPeople',
	'fetchAthleteRuns',
	'fetchLatestWeightKg',
	'fetchMyCoaches',
	'fetchPendingCoachInvites',
	'fetchPersonalRecords',
	'fetchFitnessSnapshots',
	'fetchNextRsvpedEvent',
	'fetchMyGear',
	'fetchRunGear',
	'fetchGearWearLogs',
	'fetchSuggestedPeople',
	'fetchNearbyRunners',
	'fetchMyDiscoverableArea',
	'fetchGlobalEffortsForRun',
	'fetchRaceResultForRun',
	'fetchRecentRunsForPicker',
	'fetchRaceListingPhotos',
	'fetchRaceSession',
	'fetchRecentRacePings',
	'fetchLatestRacePings',
	'fetchRaceBoardChanges',
	'fetchPlanOwnerId',
	'fetchEventMeetPoint',
	'isBlockedByViewer',
	'amIAdmin',
	'fetchClubSlugById',
	'fetchMyEventCourse',
	'fetchRunAllTimeStats',
	'fetchPopularRouteTags',
	'fetchClubInviteToken',
	'fetchSessionPlans',
];

for (const name of THROWING) {
	test(`${name} throws a failed read and still answers an empty one`, () => {
		const fn = body(name);
		assert.match(fn, /if \((?:error|!walk\.complete)\) throw dbError\(/);
		assert.doesNotMatch(fn, /if \(error \|\|/, 'a failure must not share the empty answer');
	});
}

const EVENT_PAGE = 'routes/clubs/[slug]/events/[id]/+page.svelte';

test('a paid event offers no free RSVP until the price of the date on screen has been read', () => {
	const page = read(EVENT_PAGE);
	// A date can carry its own price, so one date's answer is not another's.
	assert.match(page, /let pricingKnown = \$derived\(pricingFor !== null && pricingFor === activeInstance\);/);
	assert.match(page, /if \(price && lands\('money'\)\) \{(?:(?!\n\t\t\}).|\n(?!\t\t\}))*?\n\t\t\tpricing = price\.value;\s*pricingFor = instance;/);
	assert.match(page, /\{:else if !isPast && pricing && pricingKnown\}/);
	assert.match(page, /\{:else if !isPast && auth\.user && pricingKnown\}/);
});

test('the price is read beside the route and the summary, not after them', () => {
	const page = read(EVENT_PAGE);
	const batch = page.slice(page.indexOf('const [roster, routeRead'), page.indexOf('if (detailsFor !== instance)'));
	assert.match(batch, /money\.read\(fetchEventPricing\(/);
	assert.match(batch, /money\.read\(fetchEventRsvpSummary\(/);
	assert.match(batch, /details\.read\(ev\.route_id \? fetchRouteById\(/);
});

test('registration is offered only on an RSVP answer read for the date on screen', () => {
	const page = read(EVENT_PAGE);
	assert.match(page, /if \(!summaryKnown\) return 'unknown';/);
	assert.match(page, /return summaryKnown \? rsvpSummary\.viewerStatus : null;/);
	assert.doesNotMatch(page, /event\.viewer_rsvp/, 'the event row answers null for a failed RSVP read');
	assert.match(source, /viewer_rsvp_known: rsvpRes\.error == null/);
});

test('an answer for a date the reader has left is dropped after every read', () => {
	const page = read(EVENT_PAGE);
	const start = page.indexOf('async function readInstance(');
	assert.ok(start > 0);
	const fn = page.slice(start, page.indexOf('\n\t}\n', start));
	assert.match(fn, /const moved = \(\) => lifetime\.aborted \|\| activeInstance !== instance;/);
	// Going back to the date still shown is a write, not a read of the one on screen.
	assert.equal([...fn.matchAll(/activeInstance(?! = )/g)].length, 1, 'read the date passed in, not the one on screen');
	const waits = [...fn.matchAll(/^\t+(?:const .*= |there = )?\(?await /gm)].length;
	assert.equal([...fn.matchAll(/if \(moved\(\)\) return;/g)].length, waits);
});

test('money sent back or owed is told as unread, and only under its own date', () => {
	const page = read(EVENT_PAGE);
	assert.match(page, /details\.read\(fetchMyReturnedPayment\(ev\.id, instance\)\)/);
	assert.match(page, /details\.read\(\s*fetchOccurrenceRefunds\(/);
	assert.match(page, /else if \(pricingFor !== instance\) returnedPayment = null;/);
	assert.match(page, /\{#if returnedPayment && pricingKnown && !refundFailed\}/);
	assert.match(page, /let refundFailed = \$derived\(pricingKnown && /);
});

test('a saved RSVP keeps its page when the re-read fails', () => {
	assert.match(read(EVENT_PAGE), /if \(inPlace && event && activeInstance\) \{\s*await reloadInstance\(\);\s*detailsError \?\?= copy;/);
	const run = read('routes/events/[id]/GroupRunView.svelte');
	assert.match(run, /event = \{ \.\.\.answered, viewer_rsvp_known: false \};/);
	assert.match(run, /\{#if unread\.answer\}/);
});

test('a failed public results read is not "no such event"', () => {
	const page = read('routes/share/event/[id]/results/+page.svelte');
	assert.match(page, /catch \(e\) \{\s*loadError = errorCopy\(e, m, '[^']*'\);/, 'a fallback would say the title twice');
});

test('the paid-order poll outlives a failed read, since the money may be taken', () => {
	assert.match(read(EVENT_PAGE), /const order = await fetchMyOrder\([^)]*\)\.catch\(\(\) => null\);/);
});

test('a post that was saved is not reported as failed when the re-read fails', () => {
	const page = read('routes/clubs/[slug]/+page.svelte');
	assert.match(page, /await createClubPost\(\{ club_id: club\.id, body: draftPost \}\);\s*draftPost = '';\s*await readFeed\(club\.id\);/);
	assert.match(page, /async function readFeed[\s\S]*?catch \(e\) \{\s*feedError =/);
});

// One try over both told a posted reply as failed, and it was sent again
// (decisions § 3654).
test('a reply that was posted is not reported as failed when the re-read fails', () => {
	const page = read('routes/clubs/[slug]/+page.svelte');
	const send = fnOf(page, 'sendReply');
	const refused = send.search(/await createClubPost\([^;]*\);\s*\} catch \(e\) \{[^}]*clubHome\.replyFailed[\s\S]*?return;/);
	const cleared = send.indexOf("[postId]: '' }");
	assert.ok(refused > 0 && refused < cleared, 'only the write is in the try that says "not posted"');
	assert.ok(cleared < send.indexOf('await readReplies(postId)'));
	assert.doesNotMatch(send, /fetchPostReplies/);
	assert.match(fnOf(page, 'readReplies'), /catch \(e\) \{\s*if \(!turn\.fails\(postId\)\) return;\s*repliesUnread = \{[^;]*clubHome\.repliesLoadFailed/);
	assert.match(page, /\{#if repliesUnread\[post\.id\]\}[\s\S]{0,500}readReplies\(post\.id\)/);
});

test('a slow read of a thread does not take back a reply posted after it, or open a thread closed since', () => {
	const page = read('routes/clubs/[slug]/+page.svelte');
	const reads = fnOf(page, 'readReplies');
	assert.match(reads, /const turn = replyReads\.at\(replyReads\.begin\(\)\);\s*try \{\s*const replies = await fetchPostReplies\(postId\);\s*if \(!turn\.lands\(postId\)\) return;\s*expandedThreads = /);
	assert.match(reads, /if \(turn\.clears\(postId\)\) repliesUnread = /);
	const toggle = fnOf(page, 'toggleReplies');
	assert.match(toggle, /if \(expandedThreads\[postId\]\) \{[^}]*replyReads\.lands\(postId, replyReads\.begin\(\)\);/);
	assert.match(toggle, /await fetchPostReplies\(postId\);\s*if \(turn\.lands\(postId\)\) expandedThreads = /);
});

test('connect cards wait for a read that answered', () => {
	const page = read('routes/settings/integrations/+page.svelte');
	assert.match(page, /\{#if accountsKnown && visibleConnect\.length > 0\}/);
	assert.match(page, /\{#if accountsKnown && offersConnection/);
});

test('a new event says to set up payouts only once the payout account has been read (decisions § 3456)', () => {
	const form = read('lib/components/EventEditor.svelte');
	const at = ['{#if payoutFailed}', '{:else if !payoutRead}', '{:else if !chargesEnabled}'].map((b) => form.indexOf(b));
	assert.ok(at[0] > 0 && at[0] < at[1] && at[1] < at[2], String(at));
	assert.match(form, /await fetchPayoutAccount\(\);\s*payoutFailed = false;\s*payoutRead = true;/);
});

test('the club page and the payouts page draw their failures', () => {
	const club = read('routes/clubs/[slug]/+page.svelte');
	for (const name of ['feedError', 'eventsError', 'membersError']) {
		assert.match(club, new RegExp(`\\{#if ${name} !== null\\}[\\s\\S]{0,400}\\b${name}\\b`), name);
	}
	assert.match(read('routes/settings/payouts/+page.svelte'), /\{(?:#if|:else if) accountFailed\}/);
	assert.match(read('routes/settings/integrations/+page.svelte'), /m\('settingsIntegrations\.stravaFirstImportReach'\)/);
});

// The owner's own pages (decisions § 3436).

/// Source order is branch order: the failure is asked about before the empty state.
function before(page: string, failure: string, empty: string): void {
	const at = page.indexOf(failure);
	assert.ok(at > 0, `no ${failure}`);
	assert.ok(page.indexOf(empty, at) > at, `${failure} must come before ${empty}`);
	assert.equal(page.indexOf(empty), page.indexOf(empty, at), `${empty} is drawn before ${failure} is asked about`);
}

test('a failed weight read never asks for a weight already given', () => {
	const nutrition = read('routes/nutrition/+page.svelte');
	assert.match(nutrition, /const bodyError = weight\.error \?\? profileRes\.error;/);
	assert.match(nutrition, /weightKg = bodyUnknown \? null : weight\.kg;/);
	before(nutrition, '{#if bodyUnknown}', 'data-testid="no-targets"');
	// The water goal scales with the weight, so it is not drawn either.
	assert.match(nutrition, /\{#if !bodyUnknown\}\{' '\}\/ \{litres\(waterTargetMl\)\}\{\/if\}/);
	assert.match(nutrition, /\{#if !bodyUnknown && waterBudget\.reached\}[\s\S]*?\{:else if !bodyUnknown\}/);

	assert.match(read('routes/nutrition/targets/+page.svelte'), /if \(profileRes\.error\) throw dbError\(profileRes\.error\);/);
	before(read('routes/nutrition/fuel/+page.svelte'), '{#if weightFailed || unread}', "m('fuelPlan.weightUnavailable')");
	assert.match(
		read('routes/dashboard/DashboardView.svelte'),
		/\{#if weightFailed \|\| cardFailed\.profile\}\s*\{@render readFailed\(m\('nutrition\.bodyLoadFailed'\), retryBody,/,
	);
});

test('the body page keeps its form back when the weight could not be read', () => {
	// createPrefsPage turns a throw into its error state with Retry.
	assert.match(read('routes/settings/body/+page.svelte'), /\n\t\tconst latestWeightKg = await fetchLatestWeightKg\(\);/);
});

test('the roadbook applies the saved fuel rates before the weight read that can throw', () => {
	const page = read('routes/routes/[id]/roadbook/+page.svelte');
	assert.ok(page.indexOf('fluidPrefMl = effective') < page.indexOf('fetchLatestWeightKg()'));
});

test('/coaching says which list failed, and a made invite is not reported as failed', () => {
	const page = read('routes/coaching/+page.svelte');
	before(page, '{#if coachesFailed}', "m('coaching.noCoaches')");
	assert.match(page, /\{#if pendingFailed\}\s*\{@render sectionFailed\(m\('coaching\.invitesLoadFailed'\), loadPending/);
	assert.match(page, /await copyLink\(token\);\s*await loadPending\(\);/);
	assert.equal(page.split('fetchPendingCoachInvites()').length - 1, 1);
});

test('Home says when its records, trend or next event could not be read', () => {
	const page = read('routes/dashboard/DashboardView.svelte');
	before(page, '{#if cardFailed.records}', "m('dash.prEmptyNoRuns')");
	before(page, '{#if cardFailed.event}', '{:else if upcomingEvent}');
	before(page, '{#if cardFailed.trend}', '{:else if trendPath}');
});

test('gear that could not be read is not "No shoes yet"', () => {
	const page = read('routes/settings/gear/+page.svelte');
	before(page, '{:else if gearFailed}', '{:else if visible.length === 0}');
	assert.match(page, /\{#if gearFailed\}[\s\S]{0,120}\{:else if gear\.length === 0\}/);
	assert.match(page, /\{:else if shownWearLogs\.length === 0 && !wearLogFailed\}/);
	// A saved change whose re-read fails is a stale list, not a failed save.
	assert.equal(page.split('fetchMyGear()').length - 1, 1, 'every read goes through reloadGear');
});

test('a race page whose recent runs could not be read says the AI description lacks them', () => {
	const page = read('routes/races/[id]/+page.svelte');
	assert.match(page, /if \(race\?\.id === id && effortRead !== 'known'\) effortRead = 'failed';/);
	assert.match(page, /recentEffort = prediction\?\.anchor \?\? null;\s*effortRead = 'known';/);
	before(page, "m('races.tailorWithAi')", `{#if effortRead === 'failed' && aiHref}`);
	assert.match(
		page,
		/\{#if effortRead === 'failed' && aiHref\}[\s\S]{0,120}role="alert"[\s\S]{0,120}m\('races\.tailorRunsFailed'\)[\s\S]{0,200}loadRecentEffort\(race\.id\)/,
	);
});

test('the AI action waits for the recent runs, and a read that hangs ends as a failure', () => {
	const page = read('routes/races/[id]/+page.svelte');
	assert.match(page, /\|\| !planHref \|\| effortRead === 'reading'\) return null;/);
	assert.match(fnOf(page, 'loadRecentEffort'), /await readWithin\(\s*fetchRuns\(/);
});

test('a course suggestion is not offered before the one already waiting was read', () => {
	const tools = read('lib/components/RaceCourseTools.svelte');
	const own = fnOf(tools, 'loadOwnSuggestion');
	assert.match(own, /await readWithin\(fetchMyRaceCourseSuggestion\(listingId\)\)/);
	assert.match(own, /catch \(e\) \{[^}]*if \(seq === ownSeq\) ownRead = 'failed';/);
	assert.match(fnOf(tools, 'openSuggest'), /^[^\n]*\n\s*if \(ownUnread\) return;/);
	assert.match(fnOf(tools, 'submitSuggest'), /\|\| ownUnread\) return;/);
	assert.match(tools, /const ownUnread = \$derived\(ownRead !== 'known'\);/);
	assert.match(tools, /onclick=\{openSuggest\}\s*aria-disabled=\{ownUnread\}/);
	assert.match(
		tools,
		/\{#if access\.canSuggest && ownRead === 'failed'\}[\s\S]{0,120}role="alert"[\s\S]{0,120}m\('raceCourse\.ownSuggestionLoadFailed'\)/,
	);
});

test('a review queue that could not be read says so to someone who can review', () => {
	const tools = read('lib/components/RaceCourseTools.svelte');
	const queue = fnOf(tools, 'loadSuggestions');
	assert.match(queue, /await readWithin\(fetchRaceCourseSuggestionsForReview\(listingId\)\)/);
	assert.match(queue, /catch \(e\) \{[^}]*if \(seq === queueSeq\) queueFailed = true;/);
	assert.match(
		tools,
		/\{#if \(access\.canClaim \|\| access\.canManage\) && queueFailed\}[\s\S]{0,120}role="alert"[\s\S]{0,120}m\('raceCourse\.queueLoadFailed'\)/,
	);
});

test('a run whose gear could not be read has no editor, since saving replaces the set', () => {
	const chips = read('lib/components/RunGearChips.svelte');
	before(chips, '{:else if failed}', 'onclick={openEditor}');
	assert.match(chips, /await fetchRunGear\(runId\)\.catch\(\(\) => myGear\.filter\(/);
});

test("the Coach's plan edit is not graded on runs that could not be read", () => {
	assert.match(read('lib/components/CoachPlanEditCard.svelte'), /fetchRuns\(\{ limit: 50, throwOnError: true \}\)/);
});

test('people search and suggestions show no one when the block list cannot be read', () => {
	const start = source.indexOf('async function keepVisiblePeople(');
	assert.ok(start >= 0, 'Could not locate keepVisiblePeople — rename?');
	const filter = source.slice(start, source.indexOf('\n}\n', start));
	assert.match(filter, /supabase\.rpc\('visible_people', \{/);
	assert.doesNotMatch(filter, /user_blocks\)/, 'the table shows only the viewer\'s own blocks');
	assert.match(filter, /if \(error\) throw dbError\(error\);/);
	assert.doesNotMatch(filter, /if \(error\) return/);

	const hydrateStart = source.indexOf('async function hydratePeopleSuggestions(');
	const hydrate = source.slice(hydrateStart, source.indexOf('\n}\n', hydrateStart));
	before(hydrate, 'await keepVisiblePeople(ids)', ".from('user_profiles')");
	for (const name of ['searchPeople', 'fetchSuggestedPeople']) {
		assert.match(body(name), /hydratePeopleSuggestions\(/, name);
		assert.doesNotMatch(body(name), /hydratePeopleSuggestions\([^)]*\)\.catch/, name);
	}

	const people = read('lib/components/SocialPeople.svelte');
	before(people, '{:else if searchError !== null}', '{:else if results.length === 0}');
	assert.match(people, /catch \(e\) \{\s*if \(gen === searchGen\) \{\s*results = \[\];\s*searchError = /);
});

test('people lists and the run race card say a read failed', () => {
	const people = read('lib/components/SocialPeople.svelte');
	before(people, '{:else if suggestionsFailed}', '{:else if suggestions.length === 0}');
	before(people, '{:else if nearbyFailed}', '{:else if nearby.length === 0}');
	for (const name of ['myMemberRows, error', 'coMemberErr', 'rsvpErr', 'coAttendeeErr', 'followErr']) {
		assert.ok(body('fetchSuggestedPeople').includes(name), name);
	}
	// A run whose result was not read may already have one, so no match is offered.
	const race = read('lib/components/RunRaceResult.svelte');
	assert.match(race, /if \(!hasResult && !resultFailed && isOwner\)/);
	before(race, '{:else if isOwner && resultFailed}', '{:else if isOwner && candidate}');
});

// The smaller reads (decisions § 3441).

const LIVE = 'routes/live/event/[id]/[instance]/+page.svelte';

function fnOf(page: string, name: string): string {
	const start = page.indexOf(`async function ${name}(`);
	assert.ok(start > 0, `no ${name}`);
	return page.slice(start, page.indexOf('\n\t}\n', start));
}

test('a failed poll of the live board keeps the last positions and says they are old', () => {
	const page = read(LIVE);
	const refetch = page.slice(page.indexOf('pingRefetcher = new CoalescingRefetcher('), page.indexOf('resultsRefetcher = new'));
	const onError = refetch.slice(refetch.indexOf('onError:'));
	assert.match(onError, /pingsFailed = true;/);
	assert.doesNotMatch(onError, /leaderPings|recentPings/);
	assert.match(refetch.slice(refetch.indexOf('apply:'), refetch.indexOf('onError:')), /pingsFailed = false;/);
	assert.match(page, /pingsFailed && pings\.length > 0 \? m\('checkpoint\.refreshFailed'\)/);
	// A failed first read is not "no live data yet".
	assert.match(page, /\{#if !pingsFailed\}\s*<div class="empty-inline">/);
	assert.match(fnOf(page, 'load'), /if \(board\) leaderPings = board\.value;/);
});

test('one failed read on the live race page leaves the others up, and Retry reads in place', () => {
	const page = read(LIVE);
	assert.match(fnOf(page, 'load'), /if \(!held && pingsFailed && resultsFailed && eventFailed && raceFailed\) throw reads\.failure;/);
	assert.match(page, /\{#if race \|\| !raceFailed\}\s*<div class="status-row">/, 'an unread race is not "Pre-race"');
	const retry = fnOf(page, 'retryFailed');
	assert.match(retry, /pingRefetcher\?\.runNow\(\)/);
	assert.doesNotMatch(retry, /loading/, 'a reload would take the map down');
	assert.equal(page.split('handsFocus(load,').length - 1, 1, 'only the whole-page error reloads the page');
});

test('a race that could not be asked for is not "not open yet"', () => {
	assert.match(body('ensureRaceSession'), /return await raceSessionAsks\.ask\(eventId, instanceStart\);/);
	assert.match(
		body('fetchRaceSession'),
		/if \(data\) return data as RaceSessionRow;\s*if \(await raceSessionAsks\.askIfOwed\(eventId, instanceStart\)\) \{\s*return fetchRaceSession\(eventId, instanceStart\);\s*\}\s*return null;/
	);
});

test('no race control is drawn for a date whose race was not read', () => {
	const page = read(EVENT_PAGE);
	assert.match(page, /let raceKnown = \$derived\(raceFor !== null && raceFor === activeInstance\);/);
	before(page, '{#if !raceKnown}', 'data-testid="race-arm"');
	assert.match(page, /isRaceDirector: isRaceDirector && raceKnown,/);
	assert.match(page, /details\.read\(fetchRaceSession\(ev\.id, instance\)\)/);
	// The poll keeps the race it holds; a time sent asks whether it is a race.
	assert.match(page, /if \(raceSession !== held\) \{\s*raceReads\.changed\(\);\s*return;\s*\}\s*raceSession = fresh;\s*raceFor = instance;/);
	assert.match(page, /if \(failures >= RACE_ROW_TELL_AFTER && turn\.fails\(`race \$\{instance\}`\)\) raceStale = true;/);
	assert.match(page, /const session = raceKnown \? raceSession : await fetchRaceSession\(event\.id, instance\);/);
});

test('the results poll takes its message back for another date or a Retry, not on a restart', () => {
	const page = read(EVENT_PAGE);
	assert.match(
		page,
		/if \(resultsToldAbout\.is\(`\$\{instance\} \$\{resultsChecks\}`\)\) resultsStale = false;\s*resultsPollEnded = false;/,
	);
	assert.doesNotMatch(page, /resultsStale = resultsPollEnded = false/);
});

test('a race is not armed on courses that were never read, and its answer stays with its date', () => {
	const page = read('routes/clubs/[slug]/events/[id]/+page.svelte');
	const arm = fnOf(page, 'handleArm');
	const reread = arm.search(/if \(!coursesKnown\) \{\s*courses = await fetchEventCourses\(event\.id\);/);
	assert.ok(reread > 0 && reread < arm.indexOf('preflightFor('), 'read before the preflight, inside the try that reports a failure');
	assert.match(fnOf(page, 'setRace'), /if \(activeInstance !== instance\) return;\s*raceSession = session;/);
	assert.doesNotMatch(page, /raceSession = await (?:arm|start|end)Race\(/);
});

test('the run picker, the meeting point and the race photos say a read failed', () => {
	const page = read(EVENT_PAGE);
	before(page, '{#if runOptionsError !== null}', "m('clubEvent.noRecentRuns')");
	assert.match(page, /details\.read\(fetchEventMeetPoint\(ev\.id\)\)/);
	const run = read('routes/events/[id]/GroupRunView.svelte');
	assert.match(run, /\{#if meetFailed\}/);
	assert.match(run, /\.\.\.\(isHost && !meetFailed\s*\? \[\s*\{\s*id: 'edit',[^}]*onSelect: \(\) => \(showEdit = true\),\s*disabled: gone,/, 'an edit would carry no pin');
	for (const path of ['routes/races/[id]/+page.svelte', 'routes/share/race/[id]/+page.svelte']) {
		assert.match(read(path), /\{#if photosError !== null \|\| photos\.length > 0\}/, path);
	}
});

test('a failed plan owner read keeps the answer held, and only a line depends on it', () => {
	const page = read('routes/plans/[id]/workouts/[wid]/+page.svelte');
	assert.match(page, /fetchPlanOwnerId\(planId\)\.catch\(\(e\) => \{[^}]*return ownerId;/);
	assert.equal([...page.matchAll(/\bownerId\b/g)].length, 4, 'a new use must say what a failed read does to it');
});

test('the roadbook says the weight could not be read before asking for one', () => {
	const page = read('routes/routes/[id]/roadbook/+page.svelte');
	before(page, '{#if weightFailed}', "m('fuelPlan.weightUnavailable')");
	assert.match(page, /if \(profileRes\.error\) throw dbError\(profileRes\.error\);/);
	assert.match(page, /handsFocus\(loadFuelPrefs,/);
});

test('Settings names no detail level until the runs were counted', () => {
	assert.match(read('routes/settings/display/+page.svelte'), /runCount === null \? null : disclosureLevel\(/);
});

test('the Coach opens no conversation until the plans that name it are read (§ 3442)', () => {
	const page = read('routes/messages/coach/+page.svelte');
	assert.match(page, /plansFailed = !!read\.error;\s*if \(read\.error \|\| !read\.plans\) return;/);
	assert.doesNotMatch(page, /fetchActivePlanOverview/, 'it answers "no plan" for a failed read');
	const failed = page.indexOf('{:else if plansFailed}');
	assert.ok(failed > 0 && failed < page.indexOf('<CoachChat'), 'the chat is not drawn beside the failure');
});

// The last silent readers whose page then said something untrue (decisions § 3451).

test('no reader hands a failed list of plans, routes, notifications or activities back as an empty one', () => {
	for (const name of ['fetchMyPlans', 'fetchRoutes', 'fetchNotifications', 'fetchActivities']) {
		assert.doesNotMatch(source, new RegExp(`export async function ${name}\\(`), name);
	}
});

test('a coach whose plans could not be read is not told they have none', () => {
	const page = read('routes/coaching/athletes/[id]/+page.svelte');
	const readPlans = fnOf(page, 'loadMyPlans');
	assert.match(readPlans, /plansFailed = read\.error !== null;\s*if \(!read\.error\) myPlans = read\.plans;/);
	before(page, '{#if plansFailed}', '{:else if myPlans.length > 0}');
	before(page, '{#if plansFailed}', "m('coachingAthlete.assignNoPlans')");
	assert.match(page, /handsFocus\(loadMyPlans,/, 'Retry reads the plans alone, not the athlete again');
});

test('a race offers no plan until the runner\'s own plans were read', () => {
	const page = read('routes/races/[id]/+page.svelte');
	const readPlans = fnOf(page, 'loadPlans');
	const failed = readPlans.indexOf("plansRead = 'failed'");
	assert.ok(failed > 0 && failed < readPlans.indexOf('ownPlans ='));
	assert.match(readPlans, /if \(race\?\.id !== id\) return;/, 'an answer for a race the reader left is dropped');
	assert.match(page, /const planHref = \$derived\(plansRead === 'known' \? buildHref : null\);/);
	assert.match(page, /\{#if plansRead === 'failed' && buildHref\}/, 'a race no plan fits has nothing to retry');
	assert.doesNotMatch(page, /href=\{buildHref\}/);
});

test('a saved meal or recipe whose food could not be read is not logged as empty', () => {
	for (const [name, parent, items] of [
		['fetchMealTemplateDetail', 'tErr', 'iErr'],
		['fetchRecipeDetail', 'rErr', 'iErr'],
	] as const) {
		const fn = body(name);
		assert.match(fn, new RegExp(`if \\(${parent}\\) throw dbError\\(${parent}\\);`), name);
		assert.match(fn, new RegExp(`if \\(${items}\\) throw dbError\\(${items}\\);`), name);
	}
});

test('a workout or segment that could not be read is not "not found"', () => {
	const workout = body('fetchGymWorkoutWithSets');
	assert.match(workout, /if \(wErr\) throw dbError\(wErr\);/);
	const segment = body('fetchGlobalSegment');
	assert.match(segment, /if \(error\) throw dbError\(error\);/);
	// An id that is not a uuid is refused by Postgres: that one is not found.
	for (const fn of [workout, segment]) assert.match(fn, /if \(!isEntityId\(id\)\) return null;/);
});

test('History keeps its feed when the re-read after a log fails', () => {
	const reload = fnOf(read('routes/history/+page.svelte'), 'reloadActivities');
	assert.match(reload, /if \(gen === fetchGen && !read\.error\) \{\s*activityFeed = read\.activities;/);
});

test('the bell, the run form and the club route picker say a read failed', () => {
	const bell = read('lib/components/NotificationBell.svelte');
	before(bell, '{:else if listError !== null}', "m('notificationBell.empty')");
	assert.match(fnOf(bell, 'refreshList'), /items = read\.notifications;\s*listError = read\.error \? /);

	const form = read('lib/components/RunEditor.svelte');
	before(form, '{#if routesFailed}', "m('runEditor.noSavedRoutes')");
	assert.match(form, /handsFocus\(loadRoutes,/);

	const transfer = fnOf(read('routes/clubs/[slug]/+page.svelte'), 'openTransferModal');
	const refused = transfer.search(/if \(read\.error\) \{[^}]*return;/);
	assert.ok(refused > 0 && refused < transfer.indexOf('showTransferModal = true'));
});

// What a failed read used to hide without a word (decisions § 3461).

const CLUBS_READ = 'lib/components/MyClubsRead.svelte';

test('no reader hands a failed list of clubs, gym routines, saved meals or recipes back as an empty one', () => {
	for (const name of ['fetchMyClubs', 'fetchGymRoutines', 'fetchMealTemplates', 'fetchRecipes']) {
		assert.doesNotMatch(source, new RegExp(`export async function ${name}\\(`), name);
	}
});

test('clubs that could not be read stay unknown, and the page says so with Retry', () => {
	const part = read(CLUBS_READ);
	const fn = fnOf(part, 'read');
	assert.match(fn, /if \(answer\.error\) throw dbError\(answer\.error\);\s*clubs = answer\.clubs;/);
	assert.equal(fn.split('clubs = ').length - 1, 1, 'a failure must not write a list');
	assert.match(fn, /catch \(e\) \{[^}]*failed = true;/);
	assert.match(part, /\{#if wanted && failed\}\s*<div[^>]*role="alert"[\s\S]*?handsFocus\(read,/);
});

test('every page that shows something only to a club admin reads the clubs through the shared part', () => {
	for (const path of [
		'lib/components/ChallengeEditor.svelte',
		'routes/challenges/[id]/+page.svelte',
		'routes/clubs/[slug]/+page.svelte',
		'routes/gym/routines/[id]/+page.svelte',
		'routes/gym/routines/library/[id]/+page.svelte',
		'routes/plans/[id]/+page.svelte',
		'routes/plans/library/[id]/+page.svelte',
		'routes/races/[id]/+page.svelte',
		'routes/routes/[id]/+page.svelte',
		'routes/sessions/[id]/+page.svelte',
	]) {
		const page = read(path);
		assert.equal(page.split('<MyClubsRead').length - 1, 1, `${path}: one read, one message`);
		assert.match(page, /let myClubs = \$state<ClubWithMeta\[\] \| null>\(null\);/, path);
	}
	// These take the answer from their page, so none can fail in silence again.
	for (const name of ['CourseAlerts', 'RaceCourseTools', 'OrganiserDisputeAction']) {
		assert.match(read(`lib/components/${name}.svelte`), /\n\t\torganiserClubs: OrganiserClubCandidate\[\];/, name);
	}
});

test('a challenge is not created as open to anyone before the clubs were read or said to be unread', () => {
	const form = read('lib/components/ChallengeEditor.svelte');
	assert.match(form, /const clubsPending = \$derived\(asksForClub && myClubs === null && !clubsFailed\);/);
	assert.match(fnOf(form, 'submit'), /if \(!title\.trim\(\) \|\| busy \|\| clubsPending \|\| collectionsPending\) return;/);
	before(form, '{#if myClubs !== null}', "m('challenges.clubNone')");
	assert.match(form, /message=\{m\('challenges\.clubsUnread'\)\}/);
	// An edit neither shows the club nor writes it.
	const update = form.slice(form.indexOf('await updateChallenge('), form.indexOf('dirty.rebaseline()'));
	assert.doesNotMatch(update, /club_id/);
});

test('a park challenge is not created on any park before the collections were read or said to be unread', () => {
	const form = read('lib/components/ChallengeEditor.svelte');
	assert.match(form, /parkMetric && !existing && collections === null && !collectionsFailed/);
	const load = fnOf(form, 'loadCollections');
	assert.match(load, /await readWithin\(fetchParkCollections\(\)\)/);
	assert.equal(load.split('collections = ').length - 1, 1, 'a failure must not write a list');
	assert.match(load, /catch \(e\) \{[^}]*collectionsFailed = true;/);
	assert.match(
		form,
		/\{:else if parkMetric && collectionsFailed\}[\s\S]{0,120}role="alert"[\s\S]{0,200}!existing\s*\? m\('challenges\.collectionsUnread'\)\s*: existing\.park_collection_id\s*\? m\('challenges\.collectionsUnreadKept'\)/,
	);
	const update = form.slice(form.indexOf('await updateChallenge('), form.indexOf('dirty.rebaseline()'));
	assert.doesNotMatch(update, /park_collection_id/);
});

test('a plan edit is not offered as a plain Apply while its coach is unknown', () => {
	const reader = body('fetchPlanReviewCoach');
	assert.match(reader, /if \(!userId\) throw /);
	assert.match(reader, /if \(error\) throw dbError\(error\);/);
	assert.match(reader, /if \(linkError\) throw dbError\(linkError\);/);
	for (const [name, id] of [
		['PlanAiAdjust', 'ai-adjust'],
		['CoachPlanEditCard', 'coach-plan-edit'],
	]) {
		const card = read(`lib/components/${name}.svelte`);
		assert.match(fnOf(card, 'loadReviewer'), /catch \(e\) \{[^}]*\}\);\s*reviewer = null;\s*coachRead = 'failed';/, name);
		const press = card.slice(card.indexOf('function onApplyClick('));
		assert.match(press.slice(0, press.indexOf('\n\t}\n')), /\|\| coachRead === 'reading'\) return;/, name);
		assert.match(card, /reviewer \|\| coachRead === 'failed' \? m\('planChange\.applyAnyway'\)/, name);
		before(card, `data-testid="${id}-coach-unread"`, `data-testid="${id}-apply"`);
		assert.equal(card.split('fetchPlanReviewCoach(').length - 1, 1, name);
	}
});

test('an unfinished session whose routine could not be read is told, not dropped', () => {
	const page = read('routes/gym/+page.svelte');
	assert.match(page, /await findResumable\(workouts, fetchGymRoutineDetail\);/);
	assert.match(fnOf(page, 'loadResumable'), /catch \(e\) \{[^}]*resumable = null;\s*resumeUnread = true;/);
	assert.match(page, /\{#if resumeUnread\}[\s\S]*?handsFocus\(loadResumable,/);
});

test('the records link stays for a lifter whose weighted sets could not be counted', () => {
	assert.match(body('fetchGymHasWeightedSets'), /if \(error\) throw dbError\(error\);/);
	assert.match(read('routes/gym/+page.svelte'), /hasWeightedRecords = weighted \?\? w\.workouts\.length > 0;/);
});


// The six whose failure was a definite, wrong answer (decisions § 3460).

test('every admin page is drawn by AdminGate, which draws it on a yes alone', () => {
	const gate = read('lib/components/AdminGate.svelte');
	assert.equal(gate.split('{@render children()}').length - 1, 1);
	assert.match(gate, /\{#if access === 'admin'\}\s*\{@render children\(\)\}\s*\{:else if/);
	assert.match(gate, /catch \(e\) \{[^}]*access = 'failed';\s*return;/);
	assert.match(gate, /if \(admin\) await onadmin\(\);\s*access = admin \? 'admin' : 'refused';/);
	assert.match(gate, /\{:else if access === 'failed'\}[\s\S]*?handsFocus\(check,/);

	const pages = globSync('routes/admin/**/+page.svelte', { cwd: SRC });
	assert.ok(pages.length >= 7, String(pages));
	for (const path of pages) {
		const page = read(path);
		assert.doesNotMatch(page, /\bamIAdmin\b|\bonMount\b/, `${path}: its reads start from the gate`);
		const markup = page.slice(page.lastIndexOf('</script>'), page.indexOf('<style'));
		const body = markup.slice(markup.indexOf('<div class="page"'));
		assert.match(body, /^<div class="page"[^>]*>\s*<AdminGate\s[\s\S]*<\/AdminGate>\s*<\/div>/, path);
	}
});

test('a feed whose kudos could not be read claims neither 0 nor "not given"', () => {
	const fn = body('fetchEngagementSummaries');
	const filled = fn.indexOf('for (const id of runIds) out.set(');
	for (const name of ['counts', 'viewerKudos']) {
		const at = fn.indexOf(`if (${name}.error) throw dbError(${name}.error);`);
		assert.ok(at > 0 && at < filled, name);
	}
	const feed = read('lib/components/SocialFeed.svelte');
	assert.doesNotMatch(feed, /viewer_has_kudos: false,\s*comment_count: 0/);
	assert.match(feed, /<span>\{eng \? eng\.kudos_count : '—'\}<\/span>/);
	assert.match(feed, /<span>\{eng \? eng\.comment_count : '—'\}<\/span>/);
	assert.match(feed, /\{#if engagementUnread\}[\s\S]{0,300}handsFocus\(readEngagement,/);
	assert.match(fnOf(feed, 'readEngagement'), /if \(runIds\(entries\)\.every\(\(id\) => engagement\.has\(id\)\)\) engagementFailed = false;/);

	const press = fnOf(feed, 'toggleKudos');
	const kept = press.indexOf('if (!shown && current.viewer_has_kudos)');
	assert.ok(kept > 0 && kept < press.indexOf('rescindKudos('), 'kudos already given is kept when the card had not been read');
});

test('a feed that could not count follows does not say it follows nobody', () => {
	const feed = read('lib/components/SocialFeed.svelte');
	assert.match(fnOf(feed, 'refreshFollowingCount'), /if \(error\) throw dbError\(error\);\s*followingCount = count \?\? 0;/);
	assert.match(feed, /\{#if followingCount === 0\}\s*<div class="feed-empty">/);
	before(feed, '{:else if followingCount === null}', "m('socialFeed.noActivityTitle')");
});

test('an unread block is neither "blocked" nor "not blocked"', () => {
	const profile = read('routes/u/[id]/+page.svelte');
	assert.match(profile, /let viewerHasBlocked = \$state<boolean \| null>\(null\);/);
	assert.match(profile, /aria-pressed=\{viewerHasBlocked \?\? undefined\}/);
	assert.match(profile, /\{#if blockCheckFailed\}[\s\S]{0,300}handsFocus\(loadBlockState,/);

	const thread = read('routes/messages/[[id]]/+page.svelte');
	assert.match(thread, /let blockedByMe = \$state<boolean \| null>\(null\);/);
	assert.match(thread, /label: blockedByMe \? tr\('messages\.unblock'\) : tr\('messages\.block'\),/);
	assert.match(thread, /\{#if blockCheckFailed && activePartnerId && !deleted\}[\s\S]{0,400}loadBlockState\(activePartnerId\)/);
});

test('a club opened by id whose slug could not be read is an error, not "not found"', () => {
	const page = read('routes/clubs/[slug]/+page.svelte');
	assert.match(page, /await fetchClubSlugById\(target\) : null;\s*\} catch \(e\) \{[^}]*?loadError = /);
});

test('an unread course pick is said, and never another date\'s', () => {
	const page = read(EVENT_PAGE);
	assert.match(page, /details\.read\(fetchMyEventCourse\(ev\.id, instance\)\)/);
	assert.match(page, /else if \(courseChoiceFor !== instance\) \{\s*courseChoice = '';/);
	assert.match(page, /courseChoiceFailed \? m\('clubEvent\.courseChoiceLoadFailed'\) : m\('clubEvent\.pickCourse'\)/);
});

test('a club\'s routines that could not be read are not "no routines", and nothing is detached', () => {
	assert.doesNotMatch(source, /export async function fetchClubGymRoutineTemplates\(/);
	const form = read('lib/components/EventEditor.svelte');
	before(form, '{#if gymRoutinesFailed}', "m('eventEditor.gymRoutineEmptyHint')");
	assert.match(form, /handsFocus\(loadGymRoutines,/);

	const open = fnOf(read(EVENT_PAGE), 'openRoutineAttach');
	const refused = open.search(/if \(read\.error\) \{[^}]*return;/);
	assert.ok(refused > 0 && refused < open.indexOf('showRoutineAttach = true'));
});

test('the race course dialogs give up on a routes read that hangs, and drop one a later opening replaced', () => {
	const tools = read('lib/components/RaceCourseTools.svelte');
	const link = fnOf(tools, 'loadLinkRoutes');
	assert.match(link, /await readWithin\(fetchClubRoutesWithError\(clubId\)\)/);
	assert.match(link, /if \(read\.error\) throw dbError\(read\.error\);/);
	assert.match(link, /catch \(e\) \{[^}]*if \(seq === linkSeq\) linkRoutesFailed = true;\s*return;/);
	assert.ok(link.indexOf('if (seq !== linkSeq) return;') < link.indexOf('linkRoutes = routes'));
	assert.ok(link.includes('if (seq !== linkSeq) return;'));
	const suggest = fnOf(tools, 'loadSuggestRoutes');
	assert.match(suggest, /await readWithin\(fetchMyPublicRoutes\(\)\)/);
	assert.match(suggest, /catch \(e\) \{[^}]*if \(seq === suggestSeq\) suggestRoutesFailed = true;\s*return;/);
	assert.ok(suggest.includes('if (seq !== suggestSeq) return;'));
	assert.ok(suggest.indexOf('if (seq !== suggestSeq) return;') < suggest.indexOf('suggestRoutes = routes'));
});

test('after a link, run detail reads whether the run was scored before the times it offers Add to board on', () => {
	const chips = read('lib/components/RunParkCourseChips.svelte');
	before(chips, 'await readWithin(fetchRunParkCoursesScored(forRunId))', 'const timesRead = await load();');
	assert.match(chips, /\{#if linkCheck === 'settled' && \(!refused \|\| courseClaimCanRetry\(refused\)\)\}/);
	assert.match(chips, /if \(claiming !== null \|\| linkCheck !== 'settled'\) return;/);
	const page = read('routes/runs/[id]/+page.svelte');
	assert.match(fnOf(page, 'linkRoute'), /await linkRunToRoute\([\s\S]*courseLinked = \{ runId: run\.id \};/);
});

// Reads whose failure costs a name, a picture or a sort order, never an answer
// (decisions § 3534). Keyed by function and the variable holding the read.
const ERROR_NOT_READ: Record<string, string> = {
	'fetchPublicRunAttribution: profile': 'an unnamed owner; the right to see the run came from the read above',
	'clubLacksPoint: data': 'a no, so the save goes ahead without a map lookup',
	'fetchNextRsvpedEvent: exceptionRows': 'the card only opens the event page, which reads again',
	'fetchPublicPlanLibrary: profiles': 'plans without an author name',
	'fetchPublicGymRoutineLibrary: profiles': 'routines without an author name',
	'fetchFollowingFeed: profiles': 'runs by "Runner"',
	'fetchFollowingLifts: profiles': 'lifts by "Runner"',
	'fetchRunCommentsWithError: profiles': 'comments by "Runner"',
	'enrichPosts: profilesRes': 'posts by "Runner"',
	'fetchProfilesByIds: p': 'members listed without a name',
	'fetchEventPhotos: profiles': 'photos by "Runner"',
	'addRunPhoto: posData': 'the photo sorts first, where the phone puts every photo; it is not lost',
	'addRunPhoto: signed': 'the photo is saved; its picture is signed again on the next read',
	'addRoutePhoto: posData': 'as addRunPhoto',
	'addRoutePhoto: signed': 'as addRunPhoto',
	'addClubPhoto: posData': 'as addRunPhoto',
	'addClubPhoto: signed': 'as addRunPhoto',
	'fetchDmThreads: profiles': 'conversations with "Runner"',
	'searchDms: profiles': 'hits from "Runner"',
	'searchDms: groups': 'hits in "Group"',
	'fetchGroupInvites: profiles': 'an invite from "Runner"',
	'fetchGroupProfiles: data': 'members and senders without a name',
	'fetchNotificationsWithError: profiles': 'a notice from "Someone"',
	'fetchNotificationsWithError: runs': 'a notice without the distance',
	'fetchNotificationsWithError: publicRuns': 'a notice without the distance',
	'fetchNotificationsWithError: comments': 'a notice without the excerpt',
	'fetchNotificationsWithError: events': 'a notice without the event name',
	'fetchNotificationsWithError: clubs': 'a notice without the club name',
	'fetchNotificationsWithError: parkCourses': 'a notice without the course name',
	'fetchLatestRacePings: page': 'handed to walkKeyset, which reads the error',
};

/// Every read in [code] whose `data` or `count` is taken and whose `error` is not.
function errorsNotRead(code: string): string[] {
	const found: string[] = [];
	for (const fn of code.split(/\n(?=(?:export )?(?:async )?function )/)) {
		const name = /^(?:export )?(?:async )?function (\w+)/.exec(fn)?.[1];
		if (!name) continue;
		for (const [, fields] of fn.matchAll(/(?:(?:const|let) |\()\{([^{}]*)\}(?= = await|\) =>)/g)) {
			const taken = /\b(?:data|count)\b(?:\s*:\s*(\w+))?/.exec(fields);
			if (taken && !/\berror\b/.test(fields)) found.push(`${name}: ${taken[1] ?? taken[0]}`);
		}
		for (const read of new Set([...fn.matchAll(/\b(\w+)\??\.(?:data|count)\b/g)].map((x) => x[1]))) {
			if (!new RegExp(`\\b${read}\\??\\.error\\b`).test(fn)) found.push(`${name}: ${read}`);
		}
	}
	return found;
}

test('the scan sees each way of dropping an error, and none that reads it', () => {
	const drops = (line: string) => errorsNotRead(`\nexport async function f() {\n${line}\n}`);
	assert.deepEqual(drops("const { data } = await supabase.from('a').select();"), ['f: data']);
	assert.deepEqual(drops("const { data: rows } = await supabase\n.from('a');"), ['f: rows']);
	assert.deepEqual(drops("const { count } = await supabase.from('a').select();"), ['f: count']);
	assert.deepEqual(drops('const [res] = await Promise.all([q]); use(res.data ?? []);'), ['f: res']);
	assert.deepEqual(drops('q.then(({ data }) => use(data));'), ['f: data']);
	assert.deepEqual(drops('const { data, error } = await q; const { data: b, error: bErr } = await r;'), []);
	assert.deepEqual(drops('const res = await q; if (res.error) throw res.error; use(res.data);'), []);
});

test('a read in data.ts that drops its error is listed with what that costs', () => {
	assert.deepEqual(
		errorsNotRead(source).sort(),
		Object.keys(ERROR_NOT_READ).sort(),
		'read the error (throw it, or hand it back), or list the read here with why a failure misleads nobody',
	);
});

test('a second read that failed is not an answer of none', () => {
	assert.match(source, /attendee_count: countRes\.error \? null : /);
	assert.match(source, /reply_count: repliesRes\.error \? null : /);
	assert.match(source, /const failed = profilesRes\.error \?\? countsRes\.error \?\? followsRes\.error;\s*if \(failed\) throw/);
	assert.match(body('fetchEffortsForRunWithError'), /if \(segmentsError\) return \{ efforts: \[\], error: dbError\(segmentsError\) \};/);
	assert.match(body('fetchPendingEventResultClaims'), /if \(profilesError\) throw dbError\(profilesError\);/);
	assert.match(body('fetchSessionPlans'), /if \(membershipsError\) throw dbError\(membershipsError\);/);
});

test('a club page says when it could not read which dates were called off, on both tabs that name a next date', () => {
	assert.match(source, /cancellations_known: exceptionsError == null/);
	const page = read('routes/clubs/[slug]/+page.svelte');
	assert.match(page, /const cancellationsUnread = \$derived\(eventsError === null && upcoming\.some\(\(e\) => !e\.cancellations_known\)\);/);
	assert.match(
		page,
		/\{#snippet cancellationsNote\(\)\}\s*\{#if cancellationsUnread\}[\s\S]{0,200}tr\('clubHome\.cancellationsUnread'\)[\s\S]{0,300}readEvents\(club!\.id\)[\s\S]{0,200}tr\('clubHome\.retry'\)/,
	);
	before(page, "{#if tab === 'feed'}\n\t\t\t{@render cancellationsNote()}", '<div class="next-event-card">');
	before(page, "{:else if tab === 'events'}", "{@render cancellationsNote()}\n\t\t\t{#if upcoming.length > 0}\n\t\t\t\t<SectionHeader label={tr('clubHome.upcoming')}");
});

test('a club page says what it could not read about its events, replies and invite link', () => {
	const page = read('routes/clubs/[slug]/+page.svelte');
	assert.equal(page.split('.attendee_count !== null}').length - 1, 3, 'each count is drawn only when known');
	assert.match(page, /\{:else if goingUnread\}[\s\S]{0,300}readEvents\(club!\.id\)/);
	before(page, '{#if replyCount === undefined}', "{tr('clubHome.reply')}\n\t\t\t\t\t\t\t\t\t\t{:else if");
	// "Generate" over an unread link would replace the one already handed out.
	before(page, '{:else if club.invite_token === undefined}', "tr('clubHome.generateInviteLink')");
});

test('Progress says the age grades are missing because the profile was not read', () => {
	const page = read('routes/dashboard/DashboardView.svelte');
	assert.match(page, /cardFailed\.profile &&\s*viewerProfile === null &&\s*visiblePrs\.some\(/);
	assert.match(page, /\{#if ageGradesUnread\}\s*\{@render readFailed\(m\('dash\.ageGradesLoadFailed'\), retryBody,/);
});

test('the new-event form does not say "no session plans" when they could not be read', () => {
	const form = read('lib/components/EventEditor.svelte');
	before(form, '{#if sessionPlansFailed}', "m('session.event.planEmptyHint')");
	assert.match(form, /handsFocus\(loadSessionPlans,/);
});

// Each of these once borrowed another list's failure line.
for (const [path, line, borrowed] of [
	['routes/plans/library/[id]/+page.svelte', 'planLibrary.planLoadError', 'planLibrary.loadError'],
	['routes/collections/[slug]/+page.svelte', 'collections.detailLoadFailed', 'collections.loadFailed'],
	['lib/components/NotificationsList.svelte', 'notificationsList.loadFailed', 'profile.loadError'],
	['lib/components/RunPhotos.svelte', 'runPhotos.loadFailed', 'runs.loadFailed'],
	['lib/components/RoutePhotos.svelte', 'runPhotos.loadFailed', 'routesPage.loadError'],
	['lib/components/ClubPhotos.svelte', 'runPhotos.loadFailed', 'socialClubs.loadErrorText'],
	['lib/components/SegmentsPanel.svelte', 'segments.loadFailed', 'routesPage.loadError'],
	['lib/components/SegmentsPanel.svelte', 'segments.leaderboardFailed', 'routesPage.loadError'],
	['lib/components/RunSegmentEfforts.svelte', 'segments.loadFailed', 'runs.loadFailed'],
	['lib/components/RouteConditions.svelte', 'routeConditions.loadFailed', 'routesPage.loadError'],
	['lib/components/RunSocial.svelte', 'socialFeed.engagementLoadFailed', 'runs.loadFailed'],
	['lib/components/CheckpointManager.svelte', 'checkpoint.listLoadFailed', 'checkpoint.loadFailed'],
	['routes/plans/[id]/+page.svelte', 'planLibrary.planLoadError', 'plansPage.loadError'],
	['routes/coaching/athletes/[id]/+page.svelte', 'coachingAthlete.loadError', 'coaching.loadError'],
	['routes/gym/[id]/+page.svelte', 'workoutDetail.loadFailedTitle', 'gym.loadError'],
	['routes/gym/routines/[id]/+page.svelte', 'gym.routine.detailLoadError', 'gym.routine.loadError'],
	['routes/gym/routines/[id]/edit/+page.svelte', 'gym.routine.detailLoadError', 'gym.routine.loadError'],
	['routes/gym/session/[routineId]/+page.svelte', 'gym.routine.detailLoadError', 'gym.routine.loadError'],
	['routes/gym/routines/library/[id]/+page.svelte', 'gym.routine.detailLoadError', 'gymLibrary.loadError'],
	['routes/sessions/[id]/+page.svelte', 'session.detailLoadError', 'session.loadError'],
	['routes/share/event/[id]/results/+page.svelte', 'clubEvent.resultsLoadFailed', 'clubEvent.loadError'],
]) {
	test(`${path} names what it could not read with ${line}`, () => {
		const text = read(path);
		assert.ok(text.includes(`'${line}'`), line);
		assert.ok(!text.includes(`'${borrowed}'`), borrowed);
	});
}

test('a session plan that could not be put on a class does not say a session was not saved', () => {
	const save = fnOf(read(EVENT_PAGE), 'saveAttach');
	assert.match(save, /'session\.event\.planFailed'/);
	assert.doesNotMatch(save, /'session\.saveFailed'/);
});

test('a rejection that failed is not told as a failed approval', () => {
	const page = read(EVENT_PAGE);
	for (const name of ['handleApprove', 'handleApproveById']) {
		assert.match(fnOf(page, name), /approve \? 'clubEvent\.approvalFailed' : 'clubEvent\.rejectFailed'/, name);
	}
});

// Styles are scoped, so a page that names the class and no rule has no padding.
test('every page that draws a .page gives it its padding', () => {
	const pages = globSync('routes/**/+page.svelte', { cwd: SRC }).filter((p) => read(p).includes('<div class="page">'));
	assert.ok(pages.length > 30, String(pages.length));
	assert.deepEqual(pages.filter((p) => !/\.page\s*[,{]/.test(read(p))), []);
});
