#!/usr/bin/env node
// Where a course's drawn line looks wrong, from the line surveys pulled into
// the catalogue (issue #1588, Slice 2). Reads every
// `catalogue/<region>/<park>/line_survey.json`, with the park's built manifest
// and course GeoJSON for the map links, and prints the flagged stretches; the
// rules are in lib/survey_report.mjs. Connects to nothing.
//
// Run: node scripts/parks/survey_report.mjs [--region us-va] [--park <slug>]

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { courseLine } from './lib/catalogue_payload.mjs';
import { readIfExists } from './lib/read_if_exists.mjs';
import { parseLineSurvey, surveyReportText } from './lib/survey_report.mjs';

const CATALOGUE = path.join(path.dirname(fileURLToPath(import.meta.url)), 'catalogue');

/**
 * @param {string[]} argv
 * @returns {{ region: string | null, park: string | null }}
 */
function parseArgs(argv) {
	/** @type {{ region: string | null, park: string | null }} */
	const opts = { region: null, park: null };
	for (let i = 0; i < argv.length; i++) {
		const a = argv[i];
		const value = argv[i + 1];
		if ((a === '--region' || a === '--park') && value !== undefined && !value.startsWith('--')) {
			opts[a === '--region' ? 'region' : 'park'] = value;
			i++;
			continue;
		}
		console.error('usage: node scripts/parks/survey_report.mjs [--region <region>] [--park <slug>]');
		process.exit(2);
	}
	return opts;
}

/** @param {string} dir */
function subdirs(dir) {
	return fs
		.readdirSync(dir, { withFileTypes: true })
		.filter((e) => e.isDirectory())
		.map((e) => e.name)
		.sort();
}

/**
 * Each manifest course's geometry by slug, read from its GeoJSON.
 *
 * @param {string} parkDir
 * @returns {Map<string, import('./lib/course_geometry.mjs').LatLng[]>}
 */
function manifestLines(parkDir) {
	/** @type {Map<string, import('./lib/course_geometry.mjs').LatLng[]>} */
	const lines = new Map();
	const manifestText = readIfExists(path.join(parkDir, 'manifest.json'));
	if (manifestText === null) return lines;
	/** @type {{ courses?: { slug: string, geojson: string }[], race_courses?: { slug: string, geojson: string }[] }} */
	const manifest = JSON.parse(manifestText);
	for (const entry of [...(manifest.courses ?? []), ...(manifest.race_courses ?? [])]) {
		const geojson = readIfExists(path.join(parkDir, entry.geojson));
		if (geojson !== null) lines.set(entry.slug, courseLine(JSON.parse(geojson), entry.slug));
	}
	return lines;
}

function main() {
	const opts = parseArgs(process.argv.slice(2));
	/** @type {{ park: string, survey: import('./lib/survey_report.mjs').LineSurvey, lines: Map<string, import('./lib/course_geometry.mjs').LatLng[]> }[]} */
	const parks = [];
	for (const region of subdirs(CATALOGUE)) {
		if (opts.region !== null && region !== opts.region) continue;
		for (const park of subdirs(path.join(CATALOGUE, region))) {
			if (opts.park !== null && park !== opts.park) continue;
			const parkDir = path.join(CATALOGUE, region, park);
			const file = path.join(parkDir, 'line_survey.json');
			const text = readIfExists(file);
			if (text === null) continue;
			parks.push({ park: `${region}/${park}`, survey: parseLineSurvey(text, path.relative(process.cwd(), file)), lines: manifestLines(parkDir) });
		}
	}
	console.log(surveyReportText(parks));
}

main();
