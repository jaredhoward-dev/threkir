import { test } from 'node:test';
import { strict as assert } from 'node:assert';

import { en } from '#lib/i18n/locales/en.ts';
import type { ReportTargetKind } from '#lib/types.ts';
import {
	REPORT_TARGETS,
	adminHideKind,
	adminHideRefusalKey,
	reportTargetHref,
	reportTargetLabelKey,
	resolvableByQueue,
} from './report_target.ts';
import { DbError } from '#lib/core/supabase_error.ts';

const PAGE = 'p-1';

// One row per `reports.target_kind` value: the label a moderator reads and
// the page the queue link opens, given the `page_id` fetch_pending_reports
// resolved (the item itself, or the run / club / route carrying it).
const EXPECTED: Record<ReportTargetKind, { label: string; href: string | null }> = {
	user: { label: 'User', href: `/u/${PAGE}` },
	club: { label: 'Club', href: `/clubs/${PAGE}` },
	route: { label: 'Route', href: `/routes/${PAGE}` },
	run: { label: 'Run', href: `/runs/${PAGE}` },
	comment: { label: 'Comment', href: `/runs/${PAGE}` },
	club_post: { label: 'Club post', href: `/clubs/${PAGE}` },
	route_review: { label: 'Route review', href: `/routes/${PAGE}` },
	direct_message: { label: 'Direct message', href: null },
	training_plan: { label: 'Training plan', href: `/plans/library/${PAGE}` },
	gym_routine: { label: 'Gym routine', href: `/gym/routines/library/${PAGE}` },
	challenge: { label: 'Challenge', href: `/challenges/${PAGE}` },
	race_listing: { label: 'Race listing', href: `/races/${PAGE}` },
	// Linked from the detail's course panel, which knows the slugs.
	park_course: { label: 'Park course', href: null },
	// The evidence is the snapshot on each report; the group is its members'.
	group_invite: { label: 'Group invitation', href: null },
	event: { label: 'Event', href: `/events/${PAGE}` },
	// A flagged board time opens its exclude / restore panel here.
	segment_effort: { label: 'Board time', href: `/admin/reports?effort=${PAGE}` },
};

// EXPECTED is a Record over the union, which check_constraint_unions.mjs
// holds to the CHECK, so a kind added there fails to compile here too.
test('the spec table covers exactly the kinds this test expects', () => {
	assert.deepEqual(Object.keys(REPORT_TARGETS).sort(), Object.keys(EXPECTED).sort());
});

for (const [kind, want] of Object.entries(EXPECTED) as [ReportTargetKind, (typeof EXPECTED)[ReportTargetKind]][]) {
	test(`${kind}: label and link`, () => {
		const key = reportTargetLabelKey(kind);
		assert.ok(key);
		assert.equal(en[key], want.label);
		assert.equal(reportTargetHref(kind, PAGE), want.href);
	});
}

test('distinct kinds get distinct labels', () => {
	const labels = Object.keys(REPORT_TARGETS).map((k) => reportTargetLabelKey(k as ReportTargetKind));
	assert.equal(new Set(labels).size, labels.length);
});

test('no page id means no link, for every kind', () => {
	for (const kind of Object.keys(REPORT_TARGETS) as ReportTargetKind[]) {
		assert.equal(reportTargetHref(kind, null), null, kind);
	}
});

test('a kind this build does not know gets no label key and no link', () => {
	const unknown = 'future_kind' as ReportTargetKind;
	assert.equal(reportTargetLabelKey(unknown), null);
	assert.equal(reportTargetHref(unknown, PAGE), null);
});

test('resolvableByQueue: a dispute and an appeal are closed by their own actions, not the generic resolve', () => {
	assert.equal(resolvableByQueue('questionable_data'), true);
	assert.equal(resolvableByQueue('spam'), true);
	assert.equal(resolvableByQueue('organiser_dispute'), false);
	assert.equal(resolvableByQueue('appeal'), false);
});

test('adminHideKind: only the kinds admin_hide_target takes offer Hide', () => {
	assert.equal(adminHideKind('event'), 'event');
	assert.equal(adminHideKind('club'), 'club');
	assert.equal(adminHideKind('route'), 'route');
	assert.equal(adminHideKind('user'), 'user');
	for (const kind of ['run', 'comment', 'club_post', 'direct_message', 'park_course', 'segment_effort'] as ReportTargetKind[]) {
		assert.equal(adminHideKind(kind), null, kind);
	}
});

test('adminHideRefusalKey: a club event names the way to hide it; anything else is left to errorCopy', () => {
	assert.equal(
		adminHideRefusalKey(new DbError('admin_hide_target: a club event is hidden through its club', '22023')),
		'admin.reports.hideClubEvent',
	);
	assert.equal(adminHideRefusalKey(new DbError('admin_hide_target: not authorized', '42501')), null);
	assert.equal(adminHideRefusalKey(null), null);
});
