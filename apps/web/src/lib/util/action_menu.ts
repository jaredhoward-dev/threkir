/// One action an `ActionMenu` offers: a labelled button while it fits beside
/// the page's controls, a menu row with an icon tile and a description once
/// it does not (issue #1561).
export interface ActionMenuItem {
	id: string;
	label: string;
	/// A Material Symbols ligature.
	icon: string;
	/// One line under the label in the menu, saying what the action does.
	description?: string;
	href?: string;
	/// `href` leaves the app (a park's own site): opened in a new tab.
	external?: boolean;
	onSelect?: () => void;
	/// Destroys something the reader cannot restore, or reports someone. Never
	/// a visible button; last in the menu, set apart.
	destructive?: boolean;
	/// Shown and reachable by keyboard, announced as unavailable, and not
	/// selectable: an action that cannot run right now (an upload in flight).
	/// `description` then says why.
	disabled?: boolean;
	testid?: string;
}

/// Whether `items` read better as labelled buttons than behind a menu: one or
/// two of them, none destructive. Web only: on mobile every occasional
/// action is behind the menu (decisions § 2959).
export function fitsAsButtons(items: readonly ActionMenuItem[]): boolean {
	return items.length > 0 && items.length <= 2 && items.every((i) => !i.destructive);
}

/// `items` in the order a menu shows them: the rest in the order given, then
/// the destructive ones.
export function menuOrder(items: readonly ActionMenuItem[]): ActionMenuItem[] {
	return [...items.filter((i) => !i.destructive), ...items.filter((i) => i.destructive)];
}

/// Runs `item`'s action and answers whether it ran. A disabled item does
/// nothing, so its menu stays open on it and nothing moves the focus.
export function selectItem(item: ActionMenuItem): boolean {
	if (item.disabled) return false;
	item.onSelect?.();
	return true;
}
