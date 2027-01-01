// Source-level guard on the realtime handlers whose trigger rate is set by
// ROW COUNT rather than by user activity.
//
// Postgres logical replication emits one change event per row, so a single
// statement that touches N rows reaches the browser as N separate handler
// calls. A handler that re-reads a whole collection per call therefore costs
// O(N) round trips and O(N^2) rows transferred for one server-side write —
// the organiser importing a mass-participation results sheet, or a runner
// clearing a few hundred unread notifications. Each of these handlers must
// coalesce a burst into one refetch (CoalescingRefetcher, live_refetch.ts),
// never fetch directly.

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const LIVE_EVENT = readFileSync(
	resolve('src/routes/live/event/[id]/[instance]/+page.svelte'),
	'utf-8',
);

const NOTIFICATION_STORE = readFileSync(
	resolve('src/lib/stores/notifications.svelte.ts'),
	'utf-8',
);

/** The single `.on('postgres_changes', ...)` block naming `table`. */
function handlerFor(source: string, table: string): string {
	const start = source.indexOf('function subscribe()');
	assert.notEqual(start, -1, 'the page must build its subscriptions in subscribe()');
	const end = source.indexOf('.subscribe(', start);
	assert.notEqual(end, -1, 'the page must open its channel in subscribe()');
	const blocks = source
		.slice(start, end)
		.split('.on(')
		.filter((b) => b.includes(`table: '${table}'`));
	assert.equal(blocks.length, 1, `expected exactly one subscription on ${table}`);
	return blocks[0];
}

test('live/event: the results subscription coalesces instead of refetching per row', () => {
	const handler = handlerFor(LIVE_EVENT, 'event_results');
	assert.match(
		handler,
		/resultsRefetcher\?\.trigger\(\)/,
		'the event_results handler must trigger the coalescing refetcher',
	);
	assert.doesNotMatch(
		handler,
		/await fetchEventResults\(/,
		'the event_results handler must not fetch the whole results set per changed row',
	);
	assert.doesNotMatch(
		handler,
		/await buildProfiles\(/,
		'the event_results handler must not rebuild every profile per changed row',
	);
});

// A message per ping per viewer: 1,200 a minute each at 200 runners, used only
// as a signal to read the board (decisions § 3526).
test('live/event: the board is polled, and no ping is subscribed to', () => {
	assert.doesNotMatch(LIVE_EVENT, /table: 'race_pings'/);
	assert.match(
		LIVE_EVENT,
		/if \(!listening \|\| !boardRuns\) return;\s*boardPace = new BoardPace\(Date\.now\(\)\);\s*return startRacePoll\(\{\s*baseMs: \(\) => boardPace\.baseMs\(Date\.now\(\)\),\s*capMs: LIVE_BOARD_POLL_MS,\s*freshAt: \(\) => boardReadAt,/,
	);
	assert.match(LIVE_EVENT, /boardPace\.saw\(v\.leaders, boardReadAt\);/);
});

// The mark moves only with an answer put on the board: a dropped answer that
// had moved it would leave its pings unasked for (decisions § 3544).
test('live/event: the board goes on from the last answer it showed', () => {
	const ticks = LIVE_EVENT.slice(LIVE_EVENT.indexOf('pingRefetcher = new'), LIVE_EVENT.indexOf('resultsRefetcher = new'));
	const [read, shown] = ticks.split('apply: (v) => {');
	assert.match(read, /mark: boardMark,\s*running: boardRuns,/);
	assert.doesNotMatch(read, /boardMark = /);
	assert.match(shown, /leaderPings = v\.leaders;\s*boardMark = v\.mark;/);
	assert.match(LIVE_EVENT, /leaderPings = board\.value;[\s\S]{0,120}boardMark = NO_BOARD_MARK;/);
});

// A scheduled or self-timed race goes live by the clock and writes no row, and
// a race that could not be read may be running.
test('live/event: the board is read at the running pace whenever pings can arrive', () => {
	const runs = LIVE_EVENT.slice(LIVE_EVENT.indexOf('let clockStart ='), LIVE_EVENT.indexOf('boardPace = new BoardPace(Date.now());\n\t\treturn'));
	assert.match(runs, /start_mode === 'scheduled'\s*\? race\.scheduled_start_at/);
	assert.match(runs, /start_mode === 'self_timed'\s*\? race\.window_opens_at/);
	assert.match(
		runs,
		/raceStatus === 'running' \|\|\s*\(raceFailed && !raceOver\) \|\|\s*\(!!clockStart && nowTick >= new Date\(clockStart\)\.getTime\(\)\)/,
	);
});

test('live/event: the last positions of a race are read when it ends', () => {
	assert.match(
		LIVE_EVENT,
		/const wasOver = raceOver;\s*race = row;[\s\S]{0,120}if \(!wasOver && raceOver\) void pingRefetcher\?\.runNow\(\);/,
	);
});

// With no ping to prove the channel alive, results are read behind it: at the
// finished race's pace while it says it is joined, sooner when it does not.
test('live/event: results do not rest on the channel alone', () => {
	const ask = LIVE_EVENT.slice(LIVE_EVENT.indexOf('async function askAll()'));
	assert.match(
		ask.slice(0, 900),
		/missed \|\| resultsFailed \|\| age\(resultsReadAt\) >= \(joined \? RACE_RESULTS_POLL_MS : LIVE_BOARD_POLL_MS\)/,
	);
});

test('live/event: names from the board and the results are kept together', () => {
	assert.equal(LIVE_EVENT.split('profiles = new Map([...profiles, ...v.profiles]);').length - 1, 2);
	assert.doesNotMatch(LIVE_EVENT, /profiles = v\.profiles/);
});

// Realtime splits a filter on commas only. With `&` the rest is read as part of
// the uuid, the cast fails and the channel delivers nothing (decisions § 3450).
test('no realtime filter joins two conditions with an ampersand', () => {
	for (const table of ['race_sessions', 'event_results']) {
		assert.match(handlerFor(LIVE_EVENT, table), /filter: `event_id=eq\.\$\{eventId\}`/);
	}
});

test('live/event: a poll stands behind the channel until the race is over', () => {
	assert.match(LIVE_EVENT, /if \(!listening \|\| raceOver\) return;\s*return startRacePoll\(\{/);
	assert.match(LIVE_EVENT, /\.subscribe\(\(status\) => \{\s*joined = status === 'SUBSCRIBED';\s*missedRows = true;/);
	assert.match(LIVE_EVENT, /if \(turn !== raceTurn\) return;\s*const wasOver = raceOver;\s*race = row;/);
});

// Times are filed after the finish, so a finished race is still read, more
// slowly and for a bounded time (decisions § 3459).
test('a finished race still reads its results, for a time, and says when it has stopped', () => {
	const eventPage = readFileSync(resolve('src/routes/clubs/[slug]/events/[id]/+page.svelte'), 'utf-8');
	assert.match(
		LIVE_EVENT,
		/if \(!listening \|\| raceStatus !== 'finished'\) return;\s*return startRacePoll\(\{\s*baseMs: RACE_RESULTS_POLL_MS,\s*capMs: RACE_RESULTS_POLL_CAP_MS,\s*lastMs: RACE_RESULTS_POLL_FOR_MS,\s*lastTries: RACE_RESULTS_LAST_TRIES,/,
	);
	const ask = LIVE_EVENT.slice(LIVE_EVENT.indexOf('async function askFinished()'));
	assert.match(ask.slice(0, 500), /readRace\(\),[\s\S]*resultsRefetcher\?\.runNow\(\)/);
	assert.match(LIVE_EVENT, /onEnd: \(\) => \(resultsPollEnded = true\)/);
	assert.match(LIVE_EVENT, /\{#if resultsPollEnded && !resultsFailed\}/);
	assert.match(eventPage, /raceStatusNow === 'running' \|\| raceStatusNow === 'finished'/);
	assert.match(eventPage, /lastMs: finished \? RACE_RESULTS_POLL_FOR_MS : undefined,/);
	assert.match(eventPage, /lastTries: RACE_RESULTS_LAST_TRIES,/);
	assert.match(eventPage, /if \(results === heldRows\) \{\s*results = rows;/);
	assert.match(eventPage, /onEnd: \(\) => \(resultsPollEnded = true\)/);
	assert.match(eventPage, /data-testid="event-results-stale"/);
});

// The poll's last read can be the one that failed; "stopped" alone hid that.
test('a last check that failed is said together with the end of the checks', () => {
	const eventPage = readFileSync(resolve('src/routes/clubs/[slug]/events/[id]/+page.svelte'), 'utf-8');
	for (const page of [LIVE_EVENT, eventPage]) {
		assert.match(
			page,
			/first: withoutFinalStop\(m\('clubEvent\.resultsLoadFailed'\)\),\s*second: m\('clubEvent\.resultsCheckEnded'\)/,
		);
	}
	assert.match(
		eventPage,
		/console\.warn\('event results poll failed', e\);\s*tellResultsUnread\(instance, turn\);/,
	);
	assert.match(LIVE_EVENT, /resultsPollEnded \? checkResultsAgain\(\) : resultsRefetcher\?\.runNow\(\)/);
});

// A poll with no turn let a reload that began before its ask land after it
// (decisions § 3610).
test('both polls on the event page take a turn among its other reads', () => {
	const eventPage = readFileSync(resolve('src/routes/clubs/[slug]/events/[id]/+page.svelte'), 'utf-8');
	assert.equal(eventPage.split('startRacePoll({').length - 1, 2);
	assert.equal(eventPage.split('...pollInTurn(reads, {').length - 1, 2);
	assert.match(eventPage, /if \(turn\.lands\(`results \$\{instance\}`\)\) \{\s*if \(turn\.clears\(`results \$\{instance\}`\)\) resultsStale = false;/);
	assert.match(eventPage, /if \(!turn\.lands\(`race \$\{instance\}`\)\) return;\s*if \(turn\.clears\(`race \$\{instance\}`\)\) raceStale = false;/);
});

// A failure told with no turn was raised over a newer read's rows, and Retry
// read a flag any read could have set (decisions § 3616).
test('every read behind realtime on the event page takes a turn, and so does what Retry tells', () => {
	const eventPage = readFileSync(resolve('src/routes/clubs/[slug]/events/[id]/+page.svelte'), 'utf-8');
	assert.equal(eventPage.split('new ChangeReads({\n\t\t...readsInTurn(reads, {').length - 1, 6);
	assert.doesNotMatch(eventPage, /reads\.begin\(\) \};/, 'a changed read takes the turn its ChangeReads began');
	assert.match(
		eventPage,
		/function tellResultsUnread\(instance: string, turn: ReadTurn\) \{\s*if \(turn\.fails\(`results \$\{instance\}`\)\) resultsStale = true;/,
	);
	assert.match(eventPage, /if \(turn\.fails\('unread'\)\) changeUnread = \{/);
	assert.match(eventPage, /if \(reads\.lands\('unread', turn\) && reads\.clears\('unread', turn\)\) changeUnread = null;/);
	assert.match(
		eventPage,
		/landRead\(reads\.at\(turn\), `results \$\{instance\}`, resultRows, \{[\s\S]*?failed: \(\) => \(resultsFailed = true\),\s*tell: o\.tellResults \? \(\) => \(resultsStale = true\) : undefined/,
	);
	const from = eventPage.indexOf('async function checkResultsAgain()');
	const retry = eventPage.slice(from, eventPage.indexOf('\n\t}', from));
	assert.match(retry, /await reloadInstance\(\{ tellResults: true \}\);/);
	assert.doesNotMatch(retry, /resultsFailed|resultsStale/);
	const writes = [...eventPage.slice(0, eventPage.indexOf('</script>')).matchAll(/resultsFailed = (?!\$state)/g)];
	assert.equal(writes.length, 5, 'each write of resultsFailed is one this test has read as landed');
});

// The effects clear nothing by restarting: a poll that begins again has read
// nothing (decisions § 3654).
test('a message over the race or the results goes only for another date, a Retry or an answer', () => {
	const eventPage = readFileSync(resolve('src/routes/clubs/[slug]/events/[id]/+page.svelte'), 'utf-8');
	const script = eventPage.slice(0, eventPage.indexOf('</script>'));
	const kept = [
		['raceStale', 'if (raceToldAbout.is(`${instance}`)) raceStale = false;'],
		['resultsStale', 'if (resultsToldAbout.is(`${instance} ${resultsChecks}`)) resultsStale = false;']
	];
	for (const [flag, line] of kept) {
		assert.equal(script.split(line).length - 1, 1, line);
		const bare = script.split('\n').filter((l) => l.trim() === `${flag} = false;`);
		assert.equal(bare.length, flag === 'raceStale' ? 1 : 0, `${flag} cleared with no condition`);
	}
	assert.match(script, /raceSession = session;\s*raceStale = false;/, 'a race action answers with the row itself');
});

test('a cancelled race on the event page is still read while it could be armed again', () => {
	const eventPage = readFileSync(resolve('src/routes/clubs/[slug]/events/[id]/+page.svelte'), 'utf-8');
	assert.match(eventPage, /!\(raceKnown && raceSession\?\.status === 'finished'\) &&\s*!\(raceCancelled && activeException\)/);
	assert.match(eventPage, /capMs: RACE_REARM_POLL_CAP_MS, forMs: rearmMs \}/);
	assert.match(eventPage, /lastMs: pace\.forMs,\s*onEnd: \(\) => racePaces\+\+,/);
});

test('live/event: a cancelled race is still read while it could be armed again', () => {
	assert.match(LIVE_EVENT, /raceStatus === 'cancelled' \? \(race\?\.scheduled_start_at \?\? race\?\.window_opens_at \?\? instance\) : null/);
	assert.match(LIVE_EVENT, /if \(!listening \|\| rearmMs === 0\) return;\s*return startRacePoll\(\{\s*baseMs: RACE_REARM_POLL_MS,\s*capMs: RACE_REARM_POLL_CAP_MS,\s*lastMs: rearmMs,/);
});

test('Arm is offered only where the server would take it', () => {
	const eventPage = readFileSync(resolve('src/routes/clubs/[slug]/events/[id]/+page.svelte'), 'utf-8');
	assert.match(eventPage, /\{#if raceSession\?\.status !== 'finished'\}\s*<label class="auto-approve">/);
	const panel = readFileSync(resolve('src/lib/components/RaceStartModePanel.svelte'), 'utf-8');
	assert.match(panel, /\{#if isDirector && canArmAgain\}/);
});

// A scheduled race starts by the clock and writes no row, so a board kept fresh
// by its own poll must not put off reading the race.
test('live/event: a board kept fresh by its poll does not put off the race', () => {
	assert.match(LIVE_EVENT, /freshAt: \(\) => \(missedRows \? 0 : boardRuns \? raceReadAt : Math\.min\(boardReadAt, raceReadAt\)\)/);
	assert.match(LIVE_EVENT, /raceFailed = false;\s*raceReadAt = Date\.now\(\);/);
});

// Two follow probes per hundred runners, every few seconds, for every signed-in
// spectator (decisions § 3482).
test('live/event: a board refresh asks only what the last one did not answer', () => {
	const build = LIVE_EVENT.slice(LIVE_EVENT.indexOf('async function buildProfiles('), LIVE_EVENT.indexOf('async function readNames('));
	assert.match(build, /await runnerNames\.revealed\(viewerId, runnerIds\)/);
	assert.doesNotMatch(build, /\.from\(/);
	assert.match(LIVE_EVENT, /if \(vfr\.error \|\| rfv\.error\) complete = false;/);
	const ticks = LIVE_EVENT.slice(LIVE_EVENT.indexOf('pingRefetcher = new'), LIVE_EVENT.indexOf('resultsRefetcher = new'));
	assert.match(ticks, /courseSplitFor\(lp\)/);
	assert.doesNotMatch(ticks, /readCourseByUser/);
});

test('the event page reads what a change touched, and nothing while hidden', () => {
	const eventPage = readFileSync(resolve('src/routes/clubs/[slug]/events/[id]/+page.svelte'), 'utf-8');
	const from = eventPage.indexOf('function subscribeRealtime()');
	const blocks = eventPage.slice(from, eventPage.indexOf('.subscribe((status)', from)).split('.on(');
	const handler = (named: string) => {
		const found = blocks.filter((b) => b.includes(named));
		assert.equal(found.length, 1, named);
		return found[0];
	};
	assert.match(handler("table: 'event_results'"), /\(\) => resultReads\.changed\(\)/);
	assert.match(handler("table: 'race_sessions'"), /\(\) => raceReads\.changed\(\)/);
	assert.match(handler("event: 'race-state-changed'"), /\(\) => raceReads\.changed\(\)/);
	assert.match(handler("event: 'result-claims-changed'"), /\(\) => claimReads\.changed\(\)/);
	assert.match(handler("table: 'event_attendees'"), /isOwnPlace\(change, myUserId\) \? ownAnswer\.changed\(change\) : peopleReads\.changed\(\)/);
	assert.match(handler("table: 'club_posts'"), /postMayBeOnPage\(change, event\.id, eventPosts\.map\(\(p\) => p\.id\)\)\) postReads\.changed\(\)/);
	assert.doesNotMatch(blocks.join(''), /reloadInstance|load\(/, 'a change must not read the whole page itself');
	// The parts read the whole page only through what tells them it is owed.
	assert.equal([...eventPage.matchAll(/new ChangeReads\(/g)].length, 6);
	assert.match(eventPage, /if \(subscribedBefore\) setTimeout\(\(\) => pageReads\.changed\(\)/);
	assert.match(eventPage, /event &&\s*isAthletic &&\s*!\(raceKnown/);
	assert.match(eventPage, /for \(const r of \[pageReads, peopleReads, postReads, raceReads, resultReads, claimReads, ownAnswer\]\) r\.dispose\(\);/);
});

// The rule itself is in own_answer.test.ts; these are what the page tells it.
test('the event page reads a change of the viewer\'s place unless its own read after the answer has it', () => {
	const eventPage = readFileSync(resolve('src/routes/clubs/[slug]/events/[id]/+page.svelte'), 'utf-8');
	assert.match(eventPage, /new OwnAnswer\(\{ read: \(\) => pageReads\.changed\(\), owed: \(\) => eventGone \|\| pageOwed\(\) \}\)/);
	const body = (name: string) => {
		const from = eventPage.indexOf(`async function ${name}(`);
		assert.notEqual(from, -1, name);
		return eventPage.slice(from, eventPage.indexOf('\n\t}\n', from));
	};
	for (const press of ['rsvp', 'joinWaitlist', 'confirmLeaveWaitlist', 'confirmGiveUpPlace']) {
		assert.match(
			body(press),
			/const answered = ownAnswer\.answering\(\);\s*try \{[\s\S]*await load\(\{ inPlace: true \}\);[\s\S]*\} finally \{[^}]*answered\(\);\s*\}$/,
			press
		);
	}
	assert.match(body('sendAnswer'), /\.then\(\(row\) =>\s*ownAnswer\.took\(\{ deleted: false, row \}, reads\.begin\(\)\)/);
	assert.match(body('clearAnswer'), /await clearRsvp\(eventId, instance\);\s*placeGivenUp\(eventId, instance\);/);
	assert.match(body('confirmGiveUpPlace'), /if \(outcome === 'left'\) placeGivenUp\(id, instance\);/);
	assert.match(body('reloadInstance'), /ownAnswer\.reading\(\);\s*try \{[\s\S]*\} finally \{\s*readingDone\(\);\s*\}$/);
	assert.match(
		body('readInstance'),
		/if \(details\.failure === null && money\.failure === null && place !== 'failed' && !photos\.error\) \{\s*ownAnswer\.drewWhole\(instance, turn\);\s*\}$/
	);
});

// `event_result_claims` is on no publication, so the page that writes a claim
// tells the others, and only one that shows claims reads for it.
test('the event page says a claim was made or decided, without saying whose', () => {
	const eventPage = readFileSync(resolve('src/routes/clubs/[slug]/events/[id]/+page.svelte'), 'utf-8');
	assert.match(eventPage, /await requestEventResultClaim\(resultId\);\s*broadcastClaimsChanged\(\);/);
	assert.match(eventPage, /await decideEventResultClaim\(claimId, approve\);\s*broadcastClaimsChanged\(\);/);
	assert.match(eventPage, /event: 'result-claims-changed', payload: \{\} \}/);
	const from = eventPage.indexOf('async function readChangedClaims(began: number)');
	assert.notEqual(from, -1);
	const read = eventPage.slice(from, eventPage.indexOf('\n\t}', from));
	assert.match(read, /if \(!claimant && !organiser\) return;[\s\S]*await changedOn\(began\)/);
	assert.match(read, /await throwIfGone\(id\)/);
	assert.match(read, /if \(!reads\.lands\(`claims \$\{instance\}`, turn\)\) return;\s*if \(mine\)/);
	assert.doesNotMatch(read, /fetchEventResults/);
});

test('live/event: both refetchers are disposed on destroy', () => {
	const at = LIVE_EVENT.indexOf('onDestroy(');
	assert.notEqual(at, -1, 'the page must tear its subscriptions down');
	const teardown = LIVE_EVENT.slice(at, at + 400);
	assert.match(teardown, /pingRefetcher\?\.dispose\(\)/);
	assert.match(teardown, /resultsRefetcher\?\.dispose\(\)/);
});

/** The single `.on('postgres_changes', ...)` block for `event` in the store. */
function storeHandlerFor(event: 'INSERT' | 'UPDATE' | 'DELETE'): string {
	const start = NOTIFICATION_STORE.indexOf('subscribe(userId: string)');
	assert.notEqual(start, -1, 'the store must build its subscription in subscribe()');
	const end = NOTIFICATION_STORE.indexOf('.subscribe();', start);
	const blocks = NOTIFICATION_STORE.slice(start, end)
		.split('.on(')
		.filter((b) => b.includes(`event: '${event}'`));
	assert.equal(blocks.length, 1, `expected exactly one ${event} subscription`);
	return blocks[0];
}

test('notifications: read and dismiss events coalesce into one count query', () => {
	// "Mark all read" updates every unread row in one statement, and dismiss
	// deletes a whole page — so these two handlers are called once per ROW
	// cleared. Each used to run its own exact-count query.
	for (const event of ['UPDATE', 'DELETE'] as const) {
		const handler = storeHandlerFor(event);
		assert.match(
			handler,
			/#refetcher\.trigger\(\)/,
			`the ${event} handler must trigger the coalescing refetcher`,
		);
		assert.doesNotMatch(
			handler,
			/this\.refresh\(\)/,
			`the ${event} handler must not run a count query per changed row`,
		);
	}
});

test('notifications: an arriving notification still bumps the badge locally', () => {
	// The INSERT handler is per-notification by nature, and costs nothing —
	// coalescing it would only delay the badge.
	const handler = storeHandlerFor('INSERT');
	assert.match(handler, /this\.unreadCount \+= 1/);
	assert.doesNotMatch(handler, /#refetcher/);
});

test('notifications: tearing the channel down cancels any scheduled refetch', () => {
	const at = NOTIFICATION_STORE.indexOf('unsubscribe() {');
	assert.notEqual(at, -1);
	assert.match(
		NOTIFICATION_STORE.slice(at, at + 300),
		/#refetcher\.dispose\(\)/,
		'unsubscribe must dispose the refetcher so a pending timer cannot outlive the channel',
	);
});
