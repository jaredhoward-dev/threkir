import { expect, type Locator } from '@playwright/test';

/**
 * Waits until the region has no read out, the dropped ones included.
 *
 * A late-answer spec holds a read with `page.route`, lets a later read show,
 * releases the held one, and then asserts the page did not change. A fixed
 * sleep before that assertion passes on a slow runner whether or not the page
 * drops the late answer, because the answer has not been handled yet. A region
 * whose reads can land out of order carries `data-reads-out`, the count of its
 * reads still in flight, which falls to 0 only once the held answer has been
 * through the page's code; call this after the release, while the held read is
 * still counted, so it cannot pass early.
 */
export async function readsSettled(region: Locator): Promise<void> {
	await expect(region).toHaveAttribute('data-reads-out', '0');
}
