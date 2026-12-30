// Run: node --test .github/scripts/look_check.test.mjs

import assert from 'node:assert/strict';
import fs from 'node:fs';
import test from 'node:test';

import {
	failureMessage,
	filesChangingLook,
	imageUrls,
	looksDifferent,
	parseScreenshots,
	printable,
	pullNumber,
	run,
	screenFileKind,
} from './look_check.mjs';

const ATTACHMENT = 'https://github.com/user-attachments/assets/0b2f3c1e-1111-4222-8333-944445555666';
const OTHER = 'https://github.com/user-attachments/assets/7c9d8e2a-aaaa-4bbb-8ccc-9ddddeeeefff';
const section = (/** @type {string} */ s) => `## Summary\n\nWords.\n\n## Screenshots\n\n${s}\n\n## Platforms touched\n\n- [x] Web\n`;

const SVELTE = `<script lang="ts">
	import Card from '$lib/components/Card.svelte';
	let { open = false } = $props();
	const wide = $derived(open && 1 < 2);
</script>

<svelte:head><title>Plans</title></svelte:head>

<!-- the list -->
{#if open}
	<section class="card" class:wide aria-label={m.plans()}>
		<h2>{m.plans_title()}</h2>
		<button class="btn" onclick={() => { open = false; }}>
			<span class="material-symbols">close</span>
		</button>
		<Card variant="flat" title="Plans" {open} />
	</section>
{/if}

<style>
	/* the card */
	.card { padding: var(--space-md); }
</style>
`;
/** @param {string} from @param {string} to */
const svelte = (from, to) => {
	assert.ok(SVELTE.includes(from), from);
	return looksDifferent('svelte', SVELTE, SVELTE.replace(from, to));
};

test('a Svelte change to script, wording, handlers, comments or formatting is not a look change', () => {
	assert.equal(svelte('open && 1 < 2', 'open && 3 > 2 && "</style>" !== ""'), false);
	assert.equal(svelte('m.plans_title()', 'm.plans_heading()'), false);
	assert.equal(svelte('{m.plans_title()}', 'Your plans'), false);
	assert.equal(svelte('open = false; }}', 'open = false; track("x > y"); }}'), false);
	assert.equal(svelte('<!-- the list -->', '<!-- <div class="old"> -->'), false);
	assert.equal(svelte('/* the card */', ''), false);
	assert.equal(svelte('aria-label={m.plans()}', 'aria-label={m.all_plans()} id="plans" data-testid="p"'), false);
	assert.equal(svelte('<section class="card" class:wide', '<section\n\t\tclass="card"\n\t\tclass:wide'), false);
	assert.equal(svelte('<title>Plans</title>', '<title>Plans</title><meta name="robots" content="noindex" />'), false);
	assert.equal(svelte('{#if open}', '{#if open && wide}'), false);
	assert.equal(svelte('title="Plans"', 'title="All plans"'), false);
	assert.equal(svelte('<h2>', '<p class="sr-only">{m.hint()} <b>x</b></p><h2>'), false);
});

test('a Svelte change to elements, classes, styles, icons or drawing props is a look change', () => {
	assert.equal(svelte('var(--space-md)', 'var(--space-lg)'), true);
	assert.equal(svelte('class="btn"', 'class="btn btn-primary"'), true);
	assert.equal(svelte('class:wide ', ''), true);
	assert.equal(svelte('<h2>{m.plans_title()}</h2>', '<h2>{m.plans_title()}</h2><p>{m.plans_help()}</p>'), true);
	assert.equal(svelte('>close<', '>delete<'), true);
	assert.equal(svelte('variant="flat"', 'variant="raised"'), true);
	assert.equal(svelte('<section class="card"', '<section style="margin: 0" class="card"'), true);
});

test('CSS counts by its rules, not its comments or spacing', () => {
	assert.equal(looksDifferent('css', '.a { color: red; }', '/* b */\n.a {\n\tcolor: red;\n}\n'), false);
	assert.equal(looksDifferent('css', '.a { color: red; }', '.a { color: blue; }'), true);
});

const DART = `import 'package:flutter/material.dart';

class PlanCard extends StatelessWidget {
  const PlanCard({super.key, required this.plan});
  final Plan plan;

  Future<void> _save() async {
    await api.save(plan, retries: 2);
  }

  @override
  Widget build(BuildContext context) {
    // Two lines of text.
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Text(l10n.planTitle, style: Theme.of(context).textTheme.titleMedium),
          if (plan.active) const Icon(Icons.check),
          TextButton(onPressed: _save, child: Text('Save \${plan.name ?? "it's (new)"}')),
        ],
      ),
    );
  }
}
`;
/** @param {string} from @param {string} to */
const dart = (from, to) => {
	assert.ok(DART.includes(from), from);
	return looksDifferent('dart', DART, DART.replace(from, to));
};

test('a Dart change to logic, wording, comments, formatting or method order is not a look change', () => {
	assert.equal(dart('retries: 2', 'retries: 3, note: "Padding(padding: 4)"'), false);
	assert.equal(dart('l10n.planTitle', 'l10n.planHeading'), false);
	assert.equal(dart('// Two lines of text.', '/* Card( /* nested */ color: Colors.red */'), false);
	assert.equal(dart('onPressed: _save', 'onPressed: plan.locked ? null : _save'), false);
	assert.equal(dart('if (plan.active)', 'if (plan.active && plan.synced)'), false);
	assert.equal(dart('const EdgeInsets.all(16),', 'const EdgeInsets.all(\n        16,\n      ),'), false);
	const save = DART.slice(DART.indexOf('  Future<void> _save'), DART.indexOf('  @override'));
	const moved = DART.replace(save, '').replace(/\}\n$/, `\n${save}}\n`);
	assert.notEqual(moved, DART);
	assert.equal(looksDifferent('dart', DART, moved), false);
});

test('a Dart change to widgets, their order, sizes, colours or icons is a look change', () => {
	assert.equal(dart('all(16)', 'all(12)'), true);
	assert.equal(dart('titleMedium', 'titleLarge'), true);
	assert.equal(dart('Icons.check', 'Icons.done_all'), true);
	assert.equal(dart('child: Column(', 'child: Row('), true);
	assert.equal(dart('          if (plan.active)', '          PlanStatusChip(plan: plan),\n          if (plan.active)'), true);
	const icon = '          if (plan.active) const Icon(Icons.check),\n';
	assert.equal(dart(icon, '') && looksDifferent('dart', DART, DART.replace(icon, '').replace('        children: [\n', `        children: [\n${icon}`)), true);
});

test('a Dart file that draws nothing is never a look change', () => {
	const model = "class Box { const Box({this.width = 1}); final int width; }\nfinal b = Box(width: 3);\n";
	assert.equal(looksDifferent('dart', model, model.replace('3', '9')), false);
});

test('screenFileKind takes web and phone screens and leaves tests, translations, generated files and the twin', () => {
	assert.equal(screenFileKind('apps/web/src/routes/plans/+page.svelte'), 'svelte');
	assert.equal(screenFileKind('apps/web/src/app.css'), 'css');
	assert.equal(screenFileKind('apps/mobile_android/lib/screens/run_screen.dart'), 'dart');
	assert.equal(screenFileKind('packages/ui_kit/lib/src/card.dart'), 'dart');
	for (const path of [
		'apps/web/src/lib/i18n/locales/de.ts',
		'apps/web/src/lib/Card.test.ts',
		'apps/web/tests-e2e/plans.spec.ts',
		'apps/web/src/lib/generated/icons.css',
		'apps/mobile_android/lib/l10n/app_localizations_de.dart',
		'apps/mobile_android/lib/l10n/app_de.arb',
		'apps/mobile_android/test/run_screen_test.dart',
		'apps/mobile_ios/lib/screens/run_screen.dart',
		'apps/backend/supabase/functions/x/index.ts',
		'docs/product/parity.md',
	])
		assert.equal(screenFileKind(path), null, path);
});

test('filesChangingLook compares a renamed file with its old path, and an added or removed one with nothing', async () => {
	/** @type {string[]} */
	const reads = [];
	const read = async (/** @type {string} */ side, /** @type {string} */ path) => {
		reads.push(`${side} ${path}`);
		return '<p>x</p>';
	};
	const found = await filesChangingLook(
		[
			{ filename: 'apps/web/src/lib/New.svelte', previous_filename: 'apps/web/src/lib/Old.svelte', status: 'renamed' },
			{ filename: 'apps/web/src/lib/Added.svelte', status: 'added' },
			{ filename: 'apps/web/src/lib/Gone.svelte', status: 'removed' },
			{ filename: 'apps/web/src/lib/x.ts', status: 'modified' },
		],
		read,
	);
	assert.deepEqual(found, ['apps/web/src/lib/Added.svelte', 'apps/web/src/lib/Gone.svelte']);
	assert.deepEqual(reads.sort(), [
		'after apps/web/src/lib/Added.svelte',
		'after apps/web/src/lib/New.svelte',
		'before apps/web/src/lib/Gone.svelte',
		'before apps/web/src/lib/Old.svelte',
	]);
});

test('imageUrls reads markdown, HTML and bare attachment links, and only web addresses', () => {
	assert.deepEqual(imageUrls(`![a](${ATTACHMENT})`), [ATTACHMENT]);
	assert.deepEqual(imageUrls(`<img width="390" alt="a" src="${ATTACHMENT}" />`), [ATTACHMENT]);
	assert.deepEqual(imageUrls(ATTACHMENT), [ATTACHMENT]);
	assert.deepEqual(imageUrls('![a]() ![b](./x.png) <img src=""> https://example.com/page'), []);
});

test('parseScreenshots takes a before and an after in each way people write them', () => {
	for (const s of [
		`Before:\n\n![image](${ATTACHMENT})\n\nAfter:\n\n![image](${OTHER})`,
		`**Before:** ${ATTACHMENT}\n**After:** ${OTHER}`,
		`### Before\n<img width="390" src="${ATTACHMENT}">\n### After\n<img width="390" src='${OTHER}'>`,
		`| Before | After |\n|---|---|\n| ![](${ATTACHMENT}) | <img src="${OTHER}"> |`,
		`| Page | Before | After |\n|---|---|---|\n| Plans | ${ATTACHMENT} | ${OTHER} |`,
		`![before, phone](${ATTACHMENT}) ![after, phone](${OTHER})`,
		`Before: new page\n\nAfter:\n![image](${OTHER})`,
		`Before:\n![image](${ATTACHMENT})\nAfter: removed`,
	]) {
		const got = parseScreenshots(section(s).replaceAll('\n', '\r\n'));
		assert.deepEqual([got.before, got.after], [true, true], s);
	}
});

test('parseScreenshots does not take one image, the same image twice, or images it cannot place', () => {
	const only = parseScreenshots(section(`Before:\n\nAfter:\n![image](${OTHER})`));
	assert.deepEqual([only.before, only.after], [false, true]);
	const first = parseScreenshots(section(`| Before | After |\n|---|---|\n| ${ATTACHMENT} | |`));
	assert.deepEqual([first.before, first.after], [true, false]);
	assert.equal(parseScreenshots(section(`Before: ${ATTACHMENT}\nAfter: ${ATTACHMENT}`)).after, false);
	const loose = parseScreenshots(section(`![image](${ATTACHMENT})\n![image](${OTHER})`));
	assert.deepEqual([loose.before, loose.after], [false, false]);
	const elsewhere = parseScreenshots(`${section('')}\nBefore: ${ATTACHMENT}\nAfter: ${OTHER}`);
	assert.deepEqual([elsewhere.before, elsewhere.after], [false, false]);
	const code = parseScreenshots(section(`\`\`\`\nBefore: ${ATTACHMENT}\nAfter: ${OTHER}\n\`\`\``));
	assert.deepEqual([code.before, code.after], [false, false]);
});

test('parseScreenshots takes a reason in words and refuses an empty or placeholder one', () => {
	const reason = (/** @type {string} */ s) => parseScreenshots(section(s)).reason;
	assert.equal(reason('No screenshots because: only the loading order changed'), 'only the loading order changed');
	assert.equal(reason('- **No screenshots because:** only the loading order changed'), 'only the loading order changed');
	for (const s of ['No screenshots because:', 'No screenshots because: n/a', 'No screenshots because: TODO write this later', 'No screenshots because: <reason in one line>', 'No screenshots because: refactor'])
		assert.equal(reason(s), null, s);
});

test('the pull request template left as it is counts as nothing', () => {
	const template = fs.readFileSync(new URL('../pull_request_template.md', import.meta.url), 'utf8');
	assert.deepEqual(parseScreenshots(template), { before: false, after: false, reason: null, sectionFound: true });
	assert.equal(parseScreenshots('## Summary').sectionFound, false);
	assert.equal(parseScreenshots(null).sectionFound, false);
});

test('the example in the failure message passes once its images are in', () => {
	const text = failureMessage(['apps/web/src/a.svelte'], parseScreenshots(''));
	const filled = parseScreenshots(text.replace('(image)', `![](${ATTACHMENT})`).replace('(image)', `![](${OTHER})`));
	assert.deepEqual([filled.before, filled.after], [true, true]);
	assert.match(text, /it has no "## Screenshots" section/);
	assert.match(failureMessage([], parseScreenshots(section(`Before: ${ATTACHMENT}`))), /has no after image/);
});

test('printable cannot carry a workflow command or a new line', () => {
	assert.doesNotMatch(printable('a\n::set-output name=x::y\u001b[31m##[error]z'), /\n|::|##\[|\u001b/);
});

/**
 * Stub the REST calls run() makes for one pull request.
 *
 * @param {{ pr?: Record<string, unknown>, files?: Array<Record<string, unknown>>, contents?: Record<string, string>, fail?: number }} state
 */
function stubGitHub(state) {
	/** @type {string[]} */
	const calls = [];
	const original = globalThis.fetch;
	const [base, head, merge] = ['a', 'b', 'c'].map((c) => c.repeat(40));
	globalThis.fetch = /** @type {typeof fetch} */ (
		async (/** @type {any} */ url, /** @type {any} */ init) => {
			const path = String(url).replace('https://api.github.com/repos/o/r', '');
			calls.push(path);
			assert.doesNotMatch(init.headers.Accept, /diff|patch/, 'GitHub refuses the diff of a PR over 300 files');
			if (state.fail) return new Response('no', { status: state.fail });
			if (/^\/pulls\/\d+$/.test(path))
				return Response.json({ draft: false, user: { login: 'dev' }, body: '', base: { sha: base }, head: { sha: head }, changed_files: state.files?.length ?? 0, ...state.pr });
			if (path.startsWith('/compare/')) return Response.json({ merge_base_commit: { sha: merge } });
			const page = /\/files\?per_page=100&page=(\d+)$/.exec(path);
			if (page) return Response.json((state.files ?? []).slice((Number(page[1]) - 1) * 100, Number(page[1]) * 100));
			const file = /^\/contents\/(.+)\?ref=(\w+)$/.exec(path);
			const key = file && `${file[2] === merge ? 'before' : 'after'} ${decodeURIComponent(file[1])}`;
			const text = key ? state.contents?.[key] : undefined;
			return text === undefined ? new Response('missing', { status: 404 }) : new Response(text);
		}
	);
	return { calls, restore: () => (globalThis.fetch = original) };
}

const EVENT = 7;
const AUTH = { token: 't', repo: 'o/r' };

test('run reads a PR of over 300 files page by page, with no patches, and finds the one look change', async () => {
	const files = Array.from({ length: 342 }, (_, i) => ({ filename: `docs/${i}.md`, status: 'modified' }));
	files.push({ filename: 'apps/web/src/routes/a [b]/+page.svelte', status: 'modified' });
	const path = 'apps/web/src/routes/a [b]/+page.svelte';
	const gh = stubGitHub({ files, contents: { [`before ${path}`]: '<p>a</p>', [`after ${path}`]: '<p class="big">a</p>' } });
	try {
		const { ok, message } = await run(EVENT, AUTH);
		assert.equal(ok, false);
		assert.match(message, /- apps\/web\/src\/routes\/a \[b\]\/\+page\.svelte/);
		assert.equal(gh.calls.filter((c) => c.includes('/files?')).length, 4);
	} finally {
		gh.restore();
	}
});

test('run says so when a PR has more files than GitHub lists', async () => {
	const files = Array.from({ length: 3000 }, (_, i) => ({ filename: `docs/${i}.md`, status: 'modified' }));
	const gh = stubGitHub({ files, pr: { changed_files: 3100 } });
	try {
		const { ok, message } = await run(EVENT, AUTH);
		assert.equal(ok, true);
		assert.match(message, /leaves 100 out/);
	} finally {
		gh.restore();
	}
});

test('run passes drafts, Dependabot, a full section and a reason without reading the files', async () => {
	for (const pr of [
		{ draft: true },
		{ user: { login: 'dependabot[bot]' } },
		{ body: section(`Before: ${ATTACHMENT}\nAfter: ${OTHER}`) },
		{ body: section('No screenshots because: nothing drawn has changed') },
	]) {
		const gh = stubGitHub({ pr });
		try {
			assert.equal((await run(EVENT, AUTH)).ok, true);
			assert.deepEqual(gh.calls, ['/pulls/7']);
		} finally {
			gh.restore();
		}
	}
});

test('run throws on a GitHub refusal instead of asking for screenshots', async () => {
	const gh = stubGitHub({ fail: 403 });
	try {
		await assert.rejects(run(EVENT, AUTH), /HTTP 403/);
	} finally {
		gh.restore();
	}
});

test('pullNumber takes only a plain pull request number', () => {
	assert.equal(pullNumber('7'), 7);
	assert.equal(pullNumber('1754'), 1754);
	for (const hostile of [undefined, '', '0', '07', '-1', '1.5', '1e3', ' 7', '7\n', '7/../../../user', '7?state=all', '7#x', '%37', '99999999999', 7]) {
		assert.throws(() => pullNumber(hostile), /PR_NUMBER must be a pull request number/, JSON.stringify(hostile));
	}
});

test('run refuses a number that is not a positive whole one before any request', async () => {
	const gh = stubGitHub({});
	try {
		for (const hostile of [0, -1, 1.5, Number.NaN, /** @type {any} */ ('7/../../../user')]) {
			await assert.rejects(run(hostile, AUTH), /must be a positive whole number/);
		}
		assert.deepEqual(gh.calls, []);
	} finally {
		gh.restore();
	}
});

test('the script reads no file: the request is built from the environment and GitHub answers only', () => {
	const source = fs.readFileSync(new URL('./look_check.mjs', import.meta.url), 'utf8');
	assert.doesNotMatch(source, /readFile|GITHUB_EVENT_PATH|createReadStream/);
	const workflow = fs.readFileSync(new URL('../workflows/look-check.yml', import.meta.url), 'utf8');
	assert.match(workflow, /^ {10}PR_NUMBER: \$\{\{ github\.event\.pull_request\.number \}\}$/m);
});
