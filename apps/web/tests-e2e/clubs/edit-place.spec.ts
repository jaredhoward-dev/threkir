import type { Page } from '@playwright/test';
import { expect, test } from '../fixtures/test';

import { countLookups, geocoderFindsNothing, geocoderIsDown } from '../fixtures/geocoder';
import { getAdminClient } from '../fixtures/local-supabase';
import { USER_A } from '../fixtures/users';
import { readRow } from '../fixtures/db-read';

/**
 * Editing a club keeps `clubs.location_point` true to the place name beside it
 * (decisions § 3445).
 */

const plantedClubIds: string[] = [];

async function plantClub(point: string | null): Promise<{ id: string; slug: string }> {
	const slug = `e2e-place-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
	const { data, error } = await getAdminClient()
		.from('clubs')
		.insert({
			owner_id: USER_A.id,
			name: slug,
			slug,
			location_label: 'Richmond, VA',
			location_point: point,
			is_public: true,
			join_policy: 'open',
		})
		.select('id')
		.single();
	if (error || !data) throw new Error(`seed club insert failed: ${error?.message}`);
	plantedClubIds.push(data.id as string);
	return { id: data.id as string, slug };
}

const readPlace = (id: string) =>
	readRow(
		'clubs by id',
		getAdminClient()
			.from('clubs')
			.select('description, location_label, location_point')
			.eq('id', id)
			.single(),
	);

async function openEditor(page: Page, slug: string) {
	await page.goto(`/clubs/${slug}`);
	await page.getByTestId('club-actions-trigger').click();
	await page.getByRole('menuitem', { name: 'Edit club' }).click();
	const dialog = page.getByRole('dialog');
	await expect(dialog.getByRole('textbox', { name: /^Location/ })).toHaveValue('Richmond, VA');
	return dialog;
}

const RICHMOND = 'SRID=4326;POINT(-77.4360 37.5407)';

test.describe('editing a club and its map point', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test.afterEach(async () => {
		if (plantedClubIds.length === 0) return;
		await getAdminClient().from('clubs').delete().in('id', plantedClubIds);
		plantedClubIds.length = 0;
	});

	test('an edit that leaves the place alone keeps the point and looks nothing up', async ({ page }) => {
		const { id, slug } = await plantClub(RICHMOND);
		const before = await readPlace(id);
		await geocoderFindsNothing(page);
		const tried = countLookups(page);
		const dialog = await openEditor(page, slug);
		await dialog.getByRole('textbox', { name: /^Description/ }).fill('Tuesday loops');
		await dialog.getByRole('button', { name: 'Save changes' }).click();
		await expect(dialog).toHaveCount(0);
		expect(await readPlace(id)).toEqual({ ...before, description: 'Tuesday loops' });
		expect(tried()).toBe(0);
	});

	test('a place that finds no match takes the old point with it', async ({ page }) => {
		const { id, slug } = await plantClub(RICHMOND);
		await geocoderFindsNothing(page);
		const dialog = await openEditor(page, slug);
		await dialog.getByRole('textbox', { name: /^Location/ }).fill('The old mill');
		await dialog.getByRole('button', { name: 'Save changes' }).click();
		await expect(dialog).toHaveCount(0);
		const row = await readPlace(id);
		expect(row.location_label).toBe('The old mill');
		expect(row.location_point).toBeNull();
	});

	test('an outage on a changed place asks before it saves', async ({ page }) => {
		const { id, slug } = await plantClub(RICHMOND);
		await geocoderIsDown(page);
		const dialog = await openEditor(page, slug);
		await dialog.getByRole('textbox', { name: /^Location/ }).fill('Leeds, UK');
		await dialog.getByRole('button', { name: 'Save changes' }).click();
		await expect(dialog.getByTestId('club-place-outage')).toContainText('You can save the club anyway');
		expect((await readPlace(id)).location_label).toBe('Richmond, VA');
		await dialog.getByRole('button', { name: 'Save anyway' }).click();
		await expect(dialog).toHaveCount(0);
		const row = await readPlace(id);
		expect(row.location_label).toBe('Leeds, UK');
		expect(row.location_point).toBeNull();
	});

	test('a club with no point is looked up when it is saved again', async ({ page }) => {
		const { slug } = await plantClub(null);
		await geocoderIsDown(page);
		const tried = countLookups(page);
		const dialog = await openEditor(page, slug);
		await dialog.getByRole('button', { name: 'Save changes' }).click();
		await expect(dialog).toHaveCount(0);
		expect(tried()).toBe(1);
	});
});
