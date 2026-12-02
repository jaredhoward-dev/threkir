// Run: node --test scripts/gen_types.test.mjs   (from apps/backend)

import assert from 'node:assert/strict';
import test from 'node:test';

import { stripCliNoise } from './gen_types.mjs';

test('stripCliNoise drops the connection line and error records, keeps the types', () => {
	assert.equal(
		stripCliNoise('Connecting to db 5432\nexport type Json = string\n{"_tag":"Error","x":1}\n'),
		'export type Json = string\n',
	);
});
