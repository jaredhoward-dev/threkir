import type { HappeningNearRow } from '#lib/core/data.ts';
import { fmtCompactDistance, formatDistance } from '#lib/format/units.svelte.ts';
import type { MessageKey } from '#lib/i18n/messages.ts';
import { currentLocale, m } from '#lib/i18n/store.svelte.ts';
import { nearYouMetaParts, nearYouStartZone, type NearYouKind, type NearYouMetaPart } from './near_you.ts';

export const NEAR_YOU_KIND_ICON: Record<NearYouKind, string> = {
	event: 'event',
	club: 'groups',
	race: 'flag',
	park_course: 'park',
	route: 'route',
};

const KIND_LABEL: Record<NearYouKind, MessageKey> = {
	event: 'nearYou.kindEvent',
	club: 'nearYou.kindClub',
	race: 'nearYou.kindRace',
	park_course: 'nearYou.kindParkCourse',
	route: 'nearYou.kindRoute',
};

function partText(part: NearYouMetaPart): string {
	const locale = currentLocale();
	switch (part.type) {
		case 'kind':
			return m(KIND_LABEL[part.kind]);
		case 'club_name':
			return part.name;
		case 'hosted_by':
			return m('groupRun.hostedBy', { name: part.name });
		case 'runs_course':
			return m('eventCourse.page.runs', { course: part.name });
		case 'starts':
			return new Intl.DateTimeFormat(locale, {
				weekday: 'short',
				hour: 'numeric',
				minute: '2-digit',
				timeZone: nearYouStartZone(part.timeZone),
			}).format(new Date(part.at));
		case 'members':
			return m('socialClubs.memberCount', { n: part.count });
		case 'race_date':
			return new Intl.DateTimeFormat(locale, {
				day: 'numeric',
				month: 'short',
				year: 'numeric',
				timeZone: 'UTC',
			}).format(new Date(`${part.date}T00:00:00Z`));
		case 'length':
			return formatDistance(part.metres);
		case 'any_time':
			return m('nearYou.anyTime');
		case 'away':
			return m('discover.distanceAway', { distance: fmtCompactDistance(part.metres) });
	}
}

/// A Near you row's translated meta line, shared by the full section and
/// the This week near you row. Empty when a part cannot be formatted.
export function nearYouMetaLine(row: HappeningNearRow): string {
	try {
		return nearYouMetaParts(row).map(partText).join(' · ');
	} catch (e) {
		console.warn('[near-you] meta line failed', e);
		return '';
	}
}
