// The sentences for a plan change's lines (`plan_app_change.ts`), shared by the
// connected-app cards and a request to the coach that changes a race, and for the
// load warnings that coach reads.
import { activeFormatLocale } from '#lib/format/time.ts';
import { fmtKm } from '#lib/format/units.svelte.ts';
import { m } from '#lib/i18n/store.svelte.ts';
import type { PlanAppChangeLine, PlanAppChangeLines, PlanAppGoalChange, PlanAppWorkoutState } from './plan_app_change.ts';
import type { PlanChangeWarning } from './plan_change.ts';
import { fmtHms, parseISO } from './training.ts';
import { workoutKindLabel } from './workout_labels.ts';

export function planDayLabel(iso: string): string {
	return parseISO(iso).toLocaleDateString(activeFormatLocale(), {
		weekday: 'short',
		day: 'numeric',
		month: 'short',
	});
}

/// A race's time is its goal, so it is said beside the distance; any other
/// workout has one size.
function describe(s: PlanAppWorkoutState): string {
	const parts: (string | null)[] = [planDayLabel(s.scheduledDate), workoutKindLabel(s.kind)];
	const distance = s.distanceM === null ? null : fmtKm(s.distanceM);
	if (s.kind === 'race') {
		parts.push(
			s.raceName,
			distance,
			s.durationS === null ? null : m('planAppChange.raceGoal', { time: fmtHms(s.durationS) }),
			s.racePriority === null ? null : m('planAppChange.racePriority', { priority: s.racePriority }),
		);
	} else {
		parts.push(distance ?? (s.durationS === null ? null : m('planChange.minutes', { n: Math.round(s.durationS / 60) })));
	}
	return parts.filter((p) => p !== null).join(' · ');
}

function goalText(g: PlanAppGoalChange): string {
	const time = (s: number | null) => (s === null ? m('planAppChange.goalNone') : fmtHms(s));
	return m('planAppChange.lineGoal', { from: time(g.beforeS), to: time(g.afterS) });
}

function lineText(l: PlanAppChangeLine): string {
	switch (l.kind) {
		case 'added':
			return m('planAppChange.lineAdded', { line: describe(l.after) });
		case 'skipped':
			return m('planAppChange.lineSkipped', { line: describe(l.after) });
		case 'unskipped':
			return m('planAppChange.lineUnskipped', { line: describe(l.after) });
		case 'moved':
			return m('planAppChange.lineMoved', { from: describe(l.before), to: planDayLabel(l.after.scheduledDate) });
		case 'changed':
			return m('planAppChange.lineChanged', { from: describe(l.before), to: describe(l.after) });
	}
}

/// Every sentence of a change, the goal time first.
export function planAppChangeLineTexts(lines: PlanAppChangeLines): string[] {
	const { goal } = lines;
	return [
		...(goal ? [goalText(goal)] : []),
		...(goal?.pacesFollow ? [m('planAppChange.lineGoalPaces')] : []),
		...lines.lines.map(lineText),
	];
}

export function planChangeWarningText(w: PlanChangeWarning): string {
	switch (w.kind) {
		case 'week_high':
			return m('planChange.warnWeekHigh', { date: planDayLabel(w.date) });
		case 'week_elevated':
			return m('planChange.warnWeekElevated', { date: planDayLabel(w.date) });
		case 'race_week':
			return m('planChange.warnRaceWeek', { date: planDayLabel(w.date) });
		case 'near_race':
			return m('planChange.warnNearRace', { date: planDayLabel(w.date) });
		case 'hard_days':
			return m('planDetail.aiAdjustWarnStacked', { first: planDayLabel(w.first), second: planDayLabel(w.second) });
		case 'history_short':
			return m('planChange.warnHistoryShort');
		case 'other':
			return m('planChange.warnOther');
	}
}
