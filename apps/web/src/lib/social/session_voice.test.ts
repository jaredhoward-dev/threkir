import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import { interpolate } from '../i18n/interpolate';
import { en } from '../i18n/locales/en';
import { messages as de } from '../i18n/locales/de';
import { messages as es } from '../i18n/locales/es';
import { messages as fr } from '../i18n/locales/fr';
import { messages as ja } from '../i18n/locales/ja';
import { messages as ptBR } from '../i18n/locales/pt-BR';
import { messages as ptPT } from '../i18n/locales/pt-PT';
import {
	DEFAULT_PACING,
	pacingRemainingS,
	startPacing,
	tapPacing,
	tickPacing,
	type PacingTap
} from './session_pacing';
import { sessionVoice, type VoiceMemory } from './session_voice';
import { voiceWords } from './session_voice_words';
import {
	expandSessionSteps,
	type SessionPlanBlockInput,
	type SessionPlanItemInput
} from './session_steps';

interface Case {
	name: string;
	wait: boolean;
	ending?: 'complete' | 'summary';
	blocks: SessionPlanBlockInput[];
	items: SessionPlanItemInput[];
	play: (number | PacingTap | { jump: number } | { afresh: true })[];
	lines: Record<string, string[]>;
}

const { cases } = JSON.parse(
	readFileSync(
		fileURLToPath(new URL('../../../../../fixtures/session_voice_cases.json', import.meta.url)),
		'utf8'
	)
) as { cases: Case[] };

const CATALOGUES: Record<string, Record<string, string>> = {
	en, de, es, fr, ja, 'pt-BR': ptBR, 'pt-PT': ptPT
};

/// The lines a player says over the case, ticking every quarter second as
/// both players do, with a repeated look at an unchanged state in between.
function play(c: Case, locale: string): string[] {
	const { steps } = expandSessionSteps({ blocks: c.blocks, items: c.items });
	const config = { ...DEFAULT_PACING, waitBetweenSteps: c.wait };
	const said: string[] = [];
	let now = 1_000_000;
	let state = startPacing(steps, now, config);
	let memory: VoiceMemory | null = null;
	const look = () => {
		const heard = sessionVoice(
			memory, steps, state, pacingRemainingS(state, steps, now, config), c.ending
		);
		memory = heard.memory;
		for (const line of heard.lines) {
			said.push(
				'count' in line
					? String(line.count)
					: voiceWords((key, params) => interpolate(CATALOGUES[locale][key], params, locale), line.parts)
			);
		}
	};
	look();
	const tick = (ms: number) => {
		now += ms;
		state = tickPacing(state, steps, now, config);
		look();
	};
	for (const move of c.play) {
		if (typeof move === 'string') {
			state = tapPacing(state, steps, move, now, config);
			look();
		} else if (typeof move === 'object' && 'afresh' in move) {
			memory = null;
		} else if (typeof move === 'object') {
			tick(move.jump * 1000);
		} else {
			for (let i = 0; i < move * 4; i++) tick(250);
		}
		look();
	}
	return said;
}

for (const c of cases) {
	for (const [locale, lines] of Object.entries(c.lines)) {
		test(`session voice, ${locale}: ${c.name}`, () => {
			assert.deepEqual(play(c, locale), lines);
		});
	}
}

test('one case is worded in every language the app has', () => {
	assert.ok(
		cases.some((c) => Object.keys(c.lines).sort().join() === Object.keys(CATALOGUES).sort().join())
	);
});
