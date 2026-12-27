import { safeImageSrc } from '#lib/util/safe_image_src.ts';
import type { ActionMenuItem } from '#lib/util/action_menu.ts';
import type { MessageKey } from '#lib/i18n/messages.ts';

/**
 * The `<img src>` for a club logo, or '' to fall back to the initial.
 *
 * Any https URL passes, as for every DB-sourced image. Beyond that, a URL is
 * accepted only when it is this project's own public club-logo path, which is
 * what lets the http-served local stack show the logos it stores: the scheme
 * then comes from the configured Supabase origin, not from the row.
 */
export function clubLogoSrc(
	url: string | null | undefined,
	supabaseOrigin: string | null | undefined,
): string {
	const safe = safeImageSrc(url);
	if (safe || !url || !supabaseOrigin) return safe;
	const origin = supabaseOrigin.trim().replace(/\/+$/, '');
	if (!/^https?:\/\/[^/]+$/i.test(origin)) return '';
	const trimmed = url.trim();
	return trimmed.startsWith(`${origin}/storage/v1/object/public/avatars/clubs/`) ? trimmed : '';
}

/** What the club logo is doing, when it is doing anything. */
export type ClubLogoBusy = 'upload' | 'remove' | null;

/**
 * The club page menu's logo rows: Add logo, or Change logo once there is one,
 * and then Remove logo as well, set apart as the row that deletes. While an
 * upload or a removal runs both are unavailable and say which is running.
 */
export function clubLogoMenuItems(
	hasLogo: boolean,
	t: (key: MessageKey) => string,
	on: { pick: () => void; remove: () => void },
	busy: ClubLogoBusy = null,
): ActionMenuItem[] {
	const status = busy ? t(busy === 'upload' ? 'clubLogo.uploading' : 'clubLogo.removing') : undefined;
	const items: ActionMenuItem[] = [
		{
			id: 'logo',
			label: t(hasLogo ? 'clubLogo.change' : 'clubLogo.add'),
			description: status,
			icon: 'photo_camera',
			onSelect: on.pick,
			disabled: busy != null,
			testid: 'club-logo-change',
		},
	];
	if (hasLogo) {
		items.push({
			id: 'logo-remove',
			label: t('clubLogo.remove'),
			description: status ?? t('clubLogo.removeConfirmMessage'),
			icon: 'delete',
			onSelect: on.remove,
			destructive: true,
			disabled: busy != null,
			testid: 'club-logo-remove',
		});
	}
	return items;
}
