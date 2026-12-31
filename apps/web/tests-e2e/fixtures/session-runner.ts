import type { Locator } from '@playwright/test';

import { expect } from './test';

/**
 * Presses the follow-along runner's Done until the step moves on. The runner
 * ignores a Done within 0.7 s of a step becoming current (session_pacing), so
 * a click straight after a step appears is dropped by design; a retried click
 * that lands after the step already moved would hit the same guard, and the
 * moved check runs before every click so it never reaches the next step.
 */
export async function pressDone(runner: Locator): Promise<void> {
	await pressUntilMoved(runner, 'session-done');
}

/**
 * Presses Skip until the step moves on: a Skip within 0.3 s of the last tap is
 * ignored as the second half of a double tap (decisions § 3447).
 */
export async function pressSkip(runner: Locator): Promise<void> {
	await pressUntilMoved(runner, 'session-skip');
}

async function pressUntilMoved(
	runner: Locator,
	button: 'session-done' | 'session-skip'
): Promise<void> {
	const band = runner.getByTestId('session-execution-band');
	const before = await band.getAttribute('data-step');
	const moved = async (): Promise<boolean> => {
		if (!(await band.isVisible())) return true;
		return (await band.getAttribute('data-step', { timeout: 500 }).catch(() => null)) !== before;
	};
	await expect(async () => {
		if (await moved()) return;
		await band.getByTestId(button).click({ timeout: 1_000 });
		await expect.poll(moved, { timeout: 400 }).toBe(true);
	}).toPass({ timeout: 10_000 });
}

/**
 * Starts the current timed step if it is waiting, lets its clock begin, then
 * presses Done, so the step is logged `completed` rather than `skipped` (a
 * Done on a timed step whose clock never ran logs a skip).
 */
export async function doneOnceRunning(runner: Locator): Promise<void> {
	const startStep = runner.getByTestId('session-start-step');
	// A Start within 0.7 s of the tap that led here is ignored too.
	await expect(async () => {
		if (await startStep.isVisible()) await startStep.click({ timeout: 1_000 });
		await expect(startStep).toBeHidden({ timeout: 300 });
	}).toPass({ timeout: 10_000 });
	await expect(runner.getByTestId('session-remaining')).toBeVisible({ timeout: 10_000 });
	await pressDone(runner);
}

/** Saves a session from the summary its last step opens, and leaves the player. */
export async function saveSession(runner: Locator): Promise<void> {
	await runner.getByTestId('session-summary-save').click({ timeout: 15_000 });
	await expect(runner).toBeHidden({ timeout: 10_000 });
}

/** The summary's button that does what is left of a movement. */
export function catchUpButton(runner: Locator, movement: string): Locator {
	return runner
		.getByTestId('session-summary-movement')
		.filter({ hasText: movement })
		.getByTestId('session-catch-up');
}

/** Picks an action from the player's overflow menu. */
export async function pickRunnerAction(
	runner: Locator,
	action: 'session-restart' | 'session-back' | 'session-end'
): Promise<void> {
	await runner.getByTestId('session-menu-trigger').click();
	await runner.getByTestId(action).click();
}
