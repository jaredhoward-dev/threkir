import type { ActionMenuItem } from '#lib/util/action_menu.ts';
import type { MessageKey } from '#lib/i18n/messages.ts';
import type { ClubRole } from '#lib/types.ts';
import { clubLogoMenuItems, type ClubLogoBusy } from './club_logo.ts';

/** What decides which actions the club page offers its reader. */
export interface ClubActionState {
	/** The reader's role in the club; null for someone who is not a member. */
	role: ClubRole | null;
	signedIn: boolean;
	/** The club has a public page a link can open. */
	canShare: boolean;
	isPublic: boolean;
	hasLogo: boolean;
	/** The reader runs another verified club, so may report as it. */
	canDispute: boolean;
	leaving: boolean;
	logoBusy: ClubLogoBusy;
}

export interface ClubActionHandlers {
	edit: () => void;
	pickLogo: () => void;
	removeLogo: () => void;
	share: () => void;
	report: () => void;
	dispute: () => void;
	leave: () => void;
}

/** Whether the reader creates the club's events: New event stays a button. */
export function canManageClubEvents(role: ClubRole | null): boolean {
	return role === 'owner' || role === 'admin' || role === 'event_organiser';
}

/**
 * The club page's one action menu (map page rule 5, DECISION_WEB_CLUB_MENU):
 * the phone's overflow order, Edit club then the logo, then Share club, and
 * last the rows that report or cannot be undone, ending with Leave. Join and
 * New event are what a reader does with the club and stay buttons.
 */
export function clubActionItems(
	s: ClubActionState,
	t: (key: MessageKey) => string,
	on: ClubActionHandlers,
): ActionMenuItem[] {
	const admin = s.role === 'owner' || s.role === 'admin';
	const items: ActionMenuItem[] = [];
	if (admin) {
		items.push(
			{ id: 'edit', label: t('clubHome.editClub'), icon: 'edit', onSelect: on.edit, testid: 'club-edit' },
			...clubLogoMenuItems(s.hasLogo, t, { pick: on.pickLogo, remove: on.removeLogo }, s.logoBusy),
		);
	}
	if (s.canShare) {
		items.push({ id: 'share', label: t('clubHome.shareClub'), icon: 'share', onSelect: on.share, testid: 'club-share' });
	}
	if (!admin && s.signedIn) {
		items.push({
			id: 'report',
			label: t('clubHome.reportClub'),
			icon: 'flag',
			onSelect: on.report,
			destructive: true,
			testid: 'club-report',
		});
		if (s.isPublic && s.canDispute) {
			items.push({
				id: 'dispute',
				label: t('organiserDispute.action'),
				icon: 'verified_user',
				onSelect: on.dispute,
				destructive: true,
				testid: 'organiser-dispute-open',
			});
		}
	}
	if (s.role != null && s.role !== 'owner') {
		items.push({
			id: 'leave',
			label: t(s.leaving ? 'clubHome.leaving' : 'clubHome.leave'),
			icon: 'logout',
			onSelect: on.leave,
			destructive: true,
			disabled: s.leaving,
			testid: 'club-leave',
		});
	}
	return items;
}
