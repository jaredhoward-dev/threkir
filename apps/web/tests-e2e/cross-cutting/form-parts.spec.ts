import type { Page } from '@playwright/test';

import { expect, test } from '../fixtures/test';
import { FORM_PARTS, FORM_SCHEMES, formBaselineName } from '../fixtures/form-parts';

/**
 * Image comparison for the shared form parts, in light and dark (issue #1686,
 * decisions § 3195). A `ListRow` switch was once drawn 2px wide with every
 * value and role correct; `form-switch.spec.ts` now measures that one case,
 * and this compares the drawn result of the parts every `.editor-form` shares,
 * so a change to their look fails here whatever property carried it.
 *
 * The `.editor-form` parts are plain markup written to app.css's own
 * conventions, so no feature's copy, seed row or flag can move a baseline.
 * The switch is `ListRow`'s scoped CSS, so its rows are cloned from the real
 * one in Explore's Filters sheet and given fixed text.
 *
 * Baselines are rendered by the CI runner and by nothing else: see
 * docs/testing/testing.md § Form part image baselines.
 */

const HELP =
	'Form part baseline missing or different. If the change is intended, download this ' +
	"shard's playwright-report artifact and run " +
	'`pnpm adopt:form-baselines <artifact dir>` from apps/web ' +
	'(docs/testing/testing.md § Form part image baselines).';

const FIXTURE = `
<div class="editor-form" data-form-part="text-field">
	<div class="field">
		<label>
			<span class="field-label">Title <span class="optional">optional</span></span>
			<input type="text" value="Tuesday tempo" />
		</label>
		<span class="field-hint">Shown at the top of the plan.</span>
	</div>
	<div class="field">
		<label>
			<span class="field-label">Meeting place</span>
			<input type="text" placeholder="Where the group meets" />
		</label>
	</div>
</div>
<div class="editor-form" data-form-part="select-field">
	<div class="field">
		<label>
			<span class="field-label">Day</span>
			<select>
				<option selected>Tuesday</option>
				<option>Saturday</option>
			</select>
		</label>
		<span class="field-hint">The run repeats on this day.</span>
	</div>
</div>
<div class="editor-form" data-form-part="textarea-field">
	<div class="field">
		<label>
			<span class="field-label">Notes</span>
			<textarea rows="3">Easy first mile, then four at tempo.</textarea>
		</label>
	</div>
</div>
<div class="editor-form" data-form-part="checkbox-card">
	<label class="toggle-row">
		<input type="checkbox" />
		<span><strong>Make public</strong><span class="hint">Anyone with the link can open it.</span></span>
	</label>
	<label class="toggle-row">
		<input type="checkbox" checked />
		<span><strong>Ask how it felt</strong><span class="hint">A short question at the end.</span></span>
	</label>
</div>
<div class="editor-form" data-form-part="radio-group">
	<fieldset>
		<legend>Repeats</legend>
		<label class="radio">
			<input type="radio" name="form-part-repeats" checked />
			<span>Every week</span>
		</label>
		<label class="radio">
			<input type="radio" name="form-part-repeats" />
			<span>Once</span>
		</label>
	</fieldset>
</div>
<div class="editor-form" data-form-part="switch-row"></div>
`;

async function mountParts(page: Page) {
	await page.goto('/explore?show=heat');
	await page.getByTestId('explore-filters-toggle').click();
	const source = page.getByTestId('explore-filter-clubs');
	await expect(source).toBeVisible();

	await page.evaluate((html) => {
		const stage = document.createElement('div');
		stage.dataset.formPartStage = '';
		stage.style.cssText =
			'position:fixed;inset-block-start:0;inset-inline-start:0;z-index:2147483647;' +
			'display:grid;grid-template-columns:repeat(3,360px);gap:16px;align-items:start;' +
			'padding:16px;background:var(--color-bg);color:var(--color-text);';
		stage.innerHTML = html;

		const row = document
			.querySelector('[data-testid="explore-filter-clubs"]')!
			.closest('.list-row')!;
		const slot = stage.querySelector('[data-form-part="switch-row"]')!;
		for (const on of [false, true]) {
			const clone = row.cloneNode(true) as HTMLElement;
			for (const el of [clone, ...clone.querySelectorAll('[id], [for], [data-testid]')]) {
				el.removeAttribute('id');
				el.removeAttribute('for');
				el.removeAttribute('data-testid');
			}
			clone.querySelector<HTMLInputElement>('input.lr-switch')!.checked = on;
			clone.querySelector('.lr-title')!.textContent = on ? 'Voice cues' : 'Show clubs';
			const subtitle = clone.querySelector('.lr-subtitle');
			if (subtitle) subtitle.textContent = 'Applies at once.';
			slot.append(clone);
		}
		document.body.append(stage);
	}, FIXTURE);

	// The Filters button the pointer is still over sits under the stage.
	await page.mouse.move(1270, 890);

	// A baseline drawn in the fallback face would be compared against the real
	// one on the next run, or worse, would match it.
	const faces = await page.evaluate(async () => {
		const loaded = await Promise.all(
			['400', '500', '600', '700'].map((weight) => document.fonts.load(`${weight} 16px Manrope`))
		);
		await document.fonts.ready;
		return loaded.map((set) => set.length > 0);
	});
	expect(faces, 'Manrope 400, 500, 600 and 700 are loaded before any part is drawn').toEqual([
		true,
		true,
		true,
		true
	]);
}

test.describe('shared form parts look the same as their baselines', () => {
	test.skip(
		!process.env.CI && !process.env.FORM_PARTS_LOCAL,
		'Form part baselines are rendered on the CI runner; a workstation draws text differently. ' +
			'Set FORM_PARTS_LOCAL=1 to compare anyway.'
	);
	test.use({ viewport: { width: 1280, height: 900 } });

	for (const scheme of FORM_SCHEMES) {
		test(`every part, ${scheme}`, async ({ page }) => {
			await page.emulateMedia({ colorScheme: scheme, reducedMotion: 'reduce' });
			await mountParts(page);

			const stageLight = await page.locator('[data-form-part-stage]').evaluate((el) => {
				const [r, g, b] = getComputedStyle(el).backgroundColor.match(/\d+/g)!.map(Number);
				return r + g + b > 382;
			});
			expect(stageLight, `the page is drawn in ${scheme}`).toBe(scheme === 'light');

			for (const part of FORM_PARTS) {
				const drawn = page.locator(`[data-form-part-stage] [data-form-part="${part}"]`);
				const box = await drawn.boundingBox();
				expect(box?.width, `${part} fills its 360px column`).toBe(360);
				expect(box?.height, `${part} has content`).toBeGreaterThan(40);
				await expect.soft(drawn, `${part}, ${scheme}. ${HELP}`).toHaveScreenshot(
					formBaselineName(part, scheme),
					{ animations: 'disabled', caret: 'hide', scale: 'css', maxDiffPixelRatio: 0.01 }
				);
			}
		});
	}
});
