import { expect, type Locator } from '@playwright/test';

const SPACE_MD = 16;

/// The control stack's one seat (issue #1631 rule 7) and what ends above the
/// system bar (rule 1), measured on the rendered page: `stack` is a
/// `<prefix>-controls` MapControlStack, `sheet` the MapSheet lying over the
/// same map's foot on a phone.
export async function expectStackSeat(stack: Locator, { sheet }: { sheet?: Locator } = {}) {
	await expect(stack).toBeVisible();
	const seat = () =>
		stack.evaluate((el) => {
			const host = (el as HTMLElement).offsetParent as HTMLElement;
			const frame = host.getBoundingClientRect();
			const box = el.getBoundingClientRect();
			const credit = host.querySelector<HTMLElement>('.maplibregl-ctrl-bottom-right .maplibregl-ctrl-attrib');
			const lit = credit && credit.offsetHeight > 0 ? credit.getBoundingClientRect() : null;
			return {
				fromEnd: frame.left + host.clientLeft + host.clientWidth - box.right,
				fromFoot: frame.top + host.clientTop + host.clientHeight - box.bottom,
				fromTop: box.top - (frame.top + host.clientTop),
				hostHeight: host.clientHeight,
				aboveCredit: lit ? lit.top - box.bottom : null,
				foot: box.bottom,
			};
		});

	const at = await seat();
	expect(Math.abs(at.fromEnd - SPACE_MD), 'the stack sits 1rem in from the end edge').toBeLessThanOrEqual(1);
	expect(at.fromTop, 'the stack is inside its map').toBeGreaterThanOrEqual(0);
	// The stack reads the credit's height as MapLibre fills it in.
	await expect
		.poll(async () => (await seat()).aboveCredit ?? 0, { message: 'the stack sits over the credit, not on it' })
		.toBeGreaterThanOrEqual(0);
	await expect
		.poll(async () => (await seat()).fromFoot, { message: 'the stack keeps at least 1rem above the map foot' })
		.toBeGreaterThanOrEqual(SPACE_MD - 1);

	if (!sheet) {
		expect(at.fromFoot, 'the stack takes the bottom seat, never mid-map').toBeLessThan(at.hostHeight / 2);
		return;
	}

	await expect(sheet).toBeVisible();
	const inset = () =>
		sheet.evaluate((el) => {
			const box = el.getBoundingClientRect();
			return {
				top: box.top,
				overScreen: box.bottom - window.innerHeight,
				padding: parseFloat(getComputedStyle(el).paddingBottom) || 0,
			};
		});
	await expect
		.poll(async () => (await inset()).top - (await seat()).foot, { message: 'the stack stands above the sheet' })
		.toBeGreaterThanOrEqual(SPACE_MD - 1);
	const foot = await inset();
	expect(foot.overScreen, 'the sheet ends inside the screen').toBeLessThanOrEqual(1);
	expect(foot.padding, "the sheet's last line keeps its inset above the system bar").toBeGreaterThanOrEqual(SPACE_MD);
}
