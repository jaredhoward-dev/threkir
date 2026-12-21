import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

/// The Claude connector drafts whole plans with this generator (decisions
/// § 3115). Edge Functions cannot import from apps/web, so it holds a byte
/// copy; a change here must be copied there in the same commit.
test('the connector\'s plan generator is a byte copy of training.ts', () => {
	const web = readFileSync(new URL('./training.ts', import.meta.url), 'utf8');
	const copy = readFileSync(
		new URL('../../../../backend/supabase/functions/mcp/plan_generator.ts', import.meta.url),
		'utf8'
	);
	assert.equal(
		copy,
		web,
		'copy apps/web/src/lib/training/training.ts over apps/backend/supabase/functions/mcp/plan_generator.ts'
	);
});
