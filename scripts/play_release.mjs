#!/usr/bin/env node
// Takes a `mobile_android@<version>` bundle from the Play Internal track to
// production as a staged rollout, and walks that rollout up a fixed ramp, the
// way an iOS release goes to App Store review and then a 7-day phased release
// (decisions § 2040, § 2478). A `watch_wear@<version>` bundle takes the same
// path on the Wear OS tracks of the same app, the phone's listing (decisions
// § 2529, § 2659).
//
// Commands:
//
//   notes <release-body.md> <out.txt>
//       At the start of the release job, before the build. Reads the
//       owner-written `## What's New` section out of the GitHub Release body
//       (the same section the iOS release reads) and writes it to <out.txt>.
//       Missing, empty, or over Play's 500 characters fails here; it is never
//       truncated and generated notes are never a fallback.
//
//   uploaded --version-code N
//       Before the Internal upload. Writes `uploaded=true|false` to
//       $GITHUB_OUTPUT, so a re-run, or a promotion of a build Play already
//       holds, skips an upload Play would refuse as a duplicate version code.
//
//   promote --version-code N --notes <file> [--form-factor <prefix>] [--when-busy fail|leave]
//       Puts version code N on the production track (a form factor's own,
//       `wear:production`, with --form-factor), with the notes as its en-US
//       release notes, and commits the edit, which sends it for review. An
//       update starts as a staged rollout at the ramp's first step; a track's
//       first production release goes out `completed`, because Play offers
//       staged rollouts for updates only. The track already carrying N is a
//       no-op. A different release still rolling out, or other changes in
//       review, fail closed; with `--when-busy leave` (both release jobs pass
//       it) they end the command with a notice instead, and `promote-pending`
//       sends the build later.
//
//   upload --form-factor <prefix> --version-code N --bundle <file.aab> [--notes <file>] [--release-name <tag>]
//       From release-watch-wear.yml. Uploads a form factor's bundle (Wear OS:
//       `wear`) to that form factor's internal testing track of the same app,
//       found by name in the edit's track list, and commits. The notes and
//       the release's tag ride on the internal release, where
//       `promote-pending` reads them back. Play
//       holding the version code already skips the upload; the track already
//       carrying it is a no-op. A form factor's bundle shares the app's
//       version codes, so the caller gives it a range the phone's can never
//       reach.
//
//   promote-pending [--form-factor <prefix>]
//       Daily, from play-rollout.yml. When the internal track (the form
//       factor's, with --form-factor) holds a newer build than the matching
//       production track carries (the release job found Play busy and left it
//       there), promotes it with the notes stored on the internal release, as
//       `promote --when-busy leave`. Only a release the release job named with
//       its tag is promoted.
//
//   advance [--form-factor <prefix>]
//       Daily, from play-rollout.yml. Moves an in-progress production rollout
//       (the form factor's, with --form-factor) to the next ramp step, or to
//       `completed` past the last. Does nothing while the release is in
//       review or awaiting manual publishing, while other changes are in
//       review, or when the rollout is halted: a halt in Play Console is the
//       brake and is never resumed from here.
//
// While Google has an open rejection for the app, Play takes no change for
// review from the API. `upload` and `promote` then save the edit unsent and
// end with a warning: the owner sends it from Play Console → Publishing
// overview. `advance` leaves the rollout where it is (decisions § 2885).
//
// Every command takes `--package <name>` (default com.threkir.app).
//
// Reads PLAY_SERVICE_ACCOUNT_JSON, the service-account key file's contents.
// Nothing secret is printed: not the key, not the signed assertion, not the
// access token. Google's error bodies carry a status and a message about the
// request, so those, and only those, are printed.
import { createPrivateKey, sign } from 'node:crypto';
import { appendFileSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import { extractWhatsNew } from './asc_submit.mjs';

export const API = 'https://androidpublisher.googleapis.com/androidpublisher/v3';
/** Media uploads go to the same API under `/upload` (edits.bundles.upload). */
export const UPLOAD_API = 'https://androidpublisher.googleapis.com/upload/androidpublisher/v3';
export const TOKEN_URI = 'https://oauth2.googleapis.com/token';
export const SCOPE = 'https://www.googleapis.com/auth/androidpublisher';
export const PACKAGE_NAME = 'com.threkir.app';
export const TRACK = 'production';
export const NOTES_LANGUAGE = 'en-US';

/** The phone's internal testing track, which release-android.yml uploads to. */
export const PHONE_INTERNAL_TRACK = 'internal';

/**
 * A form factor's internal testing track is `<prefix>:<name>`. Google's track
 * reference names the internal track `qa` ("wear:qa"), while the phone's has
 * always been uploaded to as `internal` and a form-factor upload is reported
 * working as `automotive:internal`, so both are looked for, documented name
 * first, in the track list Play itself returns.
 */
export const INTERNAL_TRACK_NAMES = ['qa', 'internal'];

/** Play's limit on a release note, per language, in characters. */
export const NOTES_MAX = 500;

/** Google refuses an assertion whose `exp` is more than an hour after `iat`. */
export const TOKEN_LIFETIME_S = 60 * 60;

/**
 * The staged-rollout ramp, one step per daily `advance`, mirroring the user
 * percentages of Apple's 7-day phased release. The last step is `completed`.
 */
export const RAMP = [0.01, 0.02, 0.05, 0.1, 0.2, 0.5, 1];

/** The lifecycle state of a release users can get, staged or halted (applications.tracks.releases). */
export const PUBLISHED = 'RELEASE_LIFECYCLE_STATE_PUBLISHED';

const VERSION_CODE_PATTERN = /^[1-9][0-9]*$/;
const PACKAGE_PATTERN = /^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$/;
const FORM_FACTOR_PATTERN = /^[a-z][a-z_]*$/;
/**
 * A GitHub Release tag (`mobile_android@1.2.3`, `watch_wear@1.2.3`), which
 * each release job writes as the name of the internal release it uploads. promote-pending promotes only
 * a release named so: one that came through that job's production approval,
 * never a build put on the internal track by hand.
 */
export const RELEASE_TAG_PATTERN = /^[a-z][a-z_]*@[0-9][0-9A-Za-z.+-]*$/;
const EPSILON = 1e-9;

// --- Release notes ------------------------------------------------------------

/**
 * @param {string | null | undefined} body
 * @returns {string}
 */
export function extractPlayNotes(body) {
	return extractWhatsNew(body, { max: NOTES_MAX, audience: 'Google Play users', limitOwner: "Google Play's" });
}

// --- Credentials --------------------------------------------------------------

/**
 * The service account's email and private key, out of the key file's JSON.
 * Every error names what is wrong with the file and none echoes its content.
 *
 * @param {string | undefined} raw
 * @returns {{ clientEmail: string, key: import('node:crypto').KeyObject }}
 */
export function readServiceAccount(raw) {
	if (!(raw ?? '').trim()) {
		throw new Error('PLAY_SERVICE_ACCOUNT_JSON is unset. It is the Google Play service account key file, as downloaded.');
	}
	let parsed;
	try {
		parsed = JSON.parse(/** @type {string} */ (raw));
	} catch {
		throw new Error('PLAY_SERVICE_ACCOUNT_JSON is not JSON. It should be the service account key file, as downloaded.');
	}
	if (parsed?.type !== 'service_account') {
		throw new Error('PLAY_SERVICE_ACCOUNT_JSON is not a service account key file (its "type" is not "service_account").');
	}
	if (typeof parsed.client_email !== 'string' || !parsed.client_email.includes('@')) {
		throw new Error('PLAY_SERVICE_ACCOUNT_JSON has no client_email.');
	}
	let key;
	try {
		key = createPrivateKey(String(parsed.private_key ?? ''));
	} catch {
		throw new Error('PLAY_SERVICE_ACCOUNT_JSON has no readable private_key.');
	}
	if (key.asymmetricKeyType !== 'rsa') {
		throw new Error('PLAY_SERVICE_ACCOUNT_JSON private_key is not an RSA key, which every service account key is.');
	}
	return { clientEmail: parsed.client_email, key };
}

/** @param {string | Buffer} value */
function base64url(value) {
	return Buffer.from(value).toString('base64url');
}

/**
 * The RS256 JWT a service account exchanges for an access token.
 *
 * @param {{ clientEmail: string, key: import('node:crypto').KeyObject, nowS: number }} input
 */
export function buildAssertion({ clientEmail, key, nowS }) {
	const header = { alg: 'RS256', typ: 'JWT' };
	const claims = { iss: clientEmail, scope: SCOPE, aud: TOKEN_URI, iat: nowS, exp: nowS + TOKEN_LIFETIME_S };
	const signingInput = `${base64url(JSON.stringify(header))}.${base64url(JSON.stringify(claims))}`;
	return `${signingInput}.${base64url(sign('sha256', Buffer.from(signingInput), key))}`;
}

// --- API client -----------------------------------------------------------------

/**
 * @typedef {(url: string, init: { method: string, headers: Record<string, string>, body?: string | Uint8Array }) =>
 *   Promise<{ ok: boolean, status: number, text: () => Promise<string> }>} Fetcher
 */

/**
 * Google's error message, or the error code of an OAuth error, never the body
 * whole: a body that is not Google's format is described by its length.
 *
 * @param {string} text
 */
export function describeError(text) {
	try {
		const parsed = JSON.parse(text);
		const message = parsed?.error?.message ?? parsed?.error_description;
		const code = typeof parsed?.error === 'string' ? parsed.error : parsed?.error?.status;
		const parts = [code, message].filter((part) => typeof part === 'string' && part);
		if (parts.length) return parts.join(': ');
	} catch {
		// fall through to the length-only description
	}
	return `a ${text.length}-character body that is not Google's error format`;
}

/** An error from the Play API that carries its HTTP status. */
export class PlayError extends Error {
	/** @param {string} message @param {number} status @param {string} detail */
	constructor(message, status, detail) {
		super(message);
		this.status = status;
		this.detail = detail;
	}
}

/**
 * A policy declaration Play names in a refusal. Play answers a missing App
 * content declaration with the same 403 PERMISSION_DENIED it uses for a
 * service account without access, so the status alone cannot tell them apart;
 * the message can. watch_wear@1.1.0 was refused with "You must let us know
 * whether your app uses any Foreground Service permissions" and the old
 * service-account hint sent the operator to the wrong screen.
 */
export const DECLARATION_REFUSAL = /foreground service|data safety|health connect|background location|sensitive permission|permissions declaration|app content|let us know whether your app/i;

/**
 * The operator's next step for a refused Play call, or '' when there is none
 * to add.
 * @param {number} status
 * @param {string} detail
 */
export function refusalHint(status, detail) {
	if (status !== 401 && status !== 403) return '';
	if (DECLARATION_REFUSAL.test(detail)) {
		return (
			' This is a policy declaration, not the service account: complete it in Play Console → Policy and programs → App content, then re-run.' +
			' Play only offers a declaration for a permission (a new foreground service type, for one) once a bundle carrying it has been uploaded,' +
			' so first upload the signed AAB attached to the GitHub Release by hand (Play Console → Test and release → the track → Create release),' +
			' save the declaration, then re-run. docs/compliance/store_declarations.md.'
		);
	}
	return ' A 401 or 403 is the service account: it needs "Release to production, exclude devices, and use Play App Signing" on this app in Play Console → Users and permissions.';
}

/**
 * @param {{ fetcher: Fetcher, assertion: () => string, base?: string, uploadBase?: string, tokenUri?: string }} input
 */
export function makeApi({ fetcher, assertion, base = API, uploadBase = UPLOAD_API, tokenUri = TOKEN_URI }) {
	/** @type {string | null} */
	let token = null;

	async function accessToken() {
		if (token) return token;
		const res = await fetcher(tokenUri, {
			method: 'POST',
			headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
			body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: assertion() }).toString(),
		});
		const text = await res.text();
		if (!res.ok) {
			throw new PlayError(
				`Google's token endpoint refused the service account with HTTP ${res.status}: ${describeError(text)}. The key in PLAY_SERVICE_ACCOUNT_JSON is revoked, or not this account's.`,
				res.status,
				describeError(text),
			);
		}
		const parsed = JSON.parse(text);
		if (typeof parsed?.access_token !== 'string') throw new Error("Google's token endpoint answered without an access token.");
		token = parsed.access_token;
		return token;
	}

	/**
	 * @param {string} method
	 * @param {string} path
	 * @param {unknown} [body] JSON, or the raw bytes of a media upload
	 * @param {string} [root]
	 * @returns {Promise<any>}
	 */
	async function call(method, path, body, root = base) {
		const media = body instanceof Uint8Array;
		const res = await fetcher(`${root}${path}`, {
			method,
			headers: {
				Authorization: `Bearer ${await accessToken()}`,
				...(body === undefined ? {} : { 'Content-Type': media ? 'application/octet-stream' : 'application/json' }),
			},
			...(body === undefined ? {} : { body: media ? body : JSON.stringify(body) }),
		});
		const text = await res.text();
		if (!res.ok) {
			const detail = describeError(text);
			const hint = refusalHint(res.status, detail);
			throw new PlayError(`Google Play answered ${method} ${path.split('?')[0]} with HTTP ${res.status}: ${detail}.${hint}`, res.status, detail);
		}
		return text.trim() === '' ? null : JSON.parse(text);
	}

	return {
		/** @param {string} path */
		get: (path) => call('GET', path),
		/** @param {string} path @param {unknown} [body] */
		post: (path, body) => call('POST', path, body),
		/** @param {string} path @param {unknown} body */
		put: (path, body) => call('PUT', path, body),
		/** @param {string} path */
		delete: (path) => call('DELETE', path),
		/** @param {string} path @param {Uint8Array} bytes */
		upload: (path, bytes) => call('POST', path, bytes, uploadBase),
	};
}

/** @typedef {ReturnType<typeof makeApi>} Api */

/**
 * @typedef {{ name?: string, versionCodes?: string[], status?: string, userFraction?: number,
 *   releaseNotes?: Array<{ language: string, text: string }>, [key: string]: unknown }} Release
 */

// --- Edits ----------------------------------------------------------------------

/**
 * One edit, opened on the first call and deleted unless committed. Play keeps
 * one open edit per user per app, and a new one invalidates the last, so an
 * abandoned edit is harmless; deleting it is tidiness, and a failure to is
 * not a failure of the command.
 *
 * @param {Api} api
 * @param {string} packageName
 */
async function openEdit(api, packageName) {
	const app = `/applications/${packageName}`;
	const edit = await api.post(`${app}/edits`, {});
	if (typeof edit?.id !== 'string' || !edit.id) throw new Error('Google Play opened an edit without an id.');
	const at = `${app}/edits/${edit.id}`;
	let committed = false;
	return {
		at,
		/** @returns {Promise<Release[]>} */
		async releases(track = TRACK) {
			const read = await api.get(`${at}/tracks/${track}`);
			return Array.isArray(read?.releases) ? read.releases : [];
		},
		/** @param {Release[]} releases */
		async putReleases(releases, track = TRACK) {
			await api.put(`${at}/tracks/${track}`, { track, releases });
		},
		/** @returns {Promise<string[]>} */
		async trackNames() {
			const list = await api.get(`${at}/tracks`);
			return (Array.isArray(list?.tracks) ? list.tracks : []).map((/** @type {{ track?: unknown }} */ t) => String(t.track));
		},
		/** @param {Uint8Array} bytes @returns {Promise<string>} the version code Play read out of the bundle */
		async uploadBundle(bytes) {
			const bundle = await api.upload(`${at}/bundles?uploadType=media`, bytes);
			return String(bundle?.versionCode);
		},
		/** @returns {Promise<string[]>} */
		async bundleVersionCodes() {
			const list = await api.get(`${at}/bundles`);
			return (Array.isArray(list?.bundles) ? list.bundles : []).map((/** @type {{ versionCode?: unknown }} */ b) => String(b.versionCode));
		},
		/**
		 * @param {{ saveUnsent?: boolean }} [options]
		 * @returns {Promise<boolean>} whether Play took the edit for review; false when it is saved unsent
		 */
		async commit({ saveUnsent = true } = {}) {
			// ERROR_IF_IN_REVIEW rather than the default, which cancels whatever
			// is in review (a listing change, the previous release) and
			// resubmits it with this edit, restarting that review.
			try {
				await api.post(`${at}:commit?changesInReviewBehavior=ERROR_IF_IN_REVIEW`);
			} catch (err) {
				if (!saveUnsent || !isRejectionRefusal(err)) throw err;
				// Sent alone: Google's reference does not say the two parameters
				// combine, and Play refuses this one whenever it would have sent
				// the edit for review itself, so it is never the first request.
				await api.post(`${at}:commit?changesNotSentForReview=true`);
				committed = true;
				return false;
			}
			committed = true;
			return true;
		},
		async discard() {
			if (committed) return;
			try {
				await api.delete(at);
			} catch {
				// see above: an open edit expires or is replaced on its own
			}
		},
	};
}

/** @param {unknown} err */
export function isInReviewRefusal(err) {
	return err instanceof PlayError && err.status === 400 && /changes in review/i.test(err.detail);
}

/**
 * Play's answer to a commit while Google has an open rejection for the app:
 * nothing is sent for review from the API until the owner sends the pending
 * changes from Play Console. watch_wear@1.5.0's upload met it first.
 *
 * @param {unknown} err
 */
export function isRejectionRefusal(err) {
	return err instanceof PlayError && err.status === 400 && /changesNotSentForReview to true/i.test(err.detail);
}

const UNSENT =
	'Google Play has an open rejection for this app and takes no change for review from the API while it is open. The owner sends this one, with everything else waiting there, from Play Console → Publishing overview → Send changes for review; re-running this job adds nothing.';

/** @param {Release} release @param {string} versionCode */
const holds = (release, versionCode) => (release.versionCodes ?? []).map(String).includes(versionCode);

/** @param {Release} release */
const percent = (release) => asPercent(release.userFraction ?? 1);

/** @param {number} fraction */
const asPercent = (fraction) => `${Math.round(fraction * 1000) / 10}%`;

/**
 * The ramp step after `fraction`, or null when the next step is the whole
 * audience. A fraction set by hand between steps moves to the next step above it.
 *
 * @param {number | undefined} fraction
 * @returns {number | null}
 */
export function nextFraction(fraction) {
	const current = fraction ?? 0;
	const next = RAMP.find((step) => step > current + EPSILON);
	return next === undefined || next >= 1 - EPSILON ? null : next;
}

/**
 * The production track a release goes to: the phone's, or a form factor's own
 * (`wear:production`), which Play reviews and rolls out on its own.
 *
 * @param {string | undefined} formFactor
 */
export function productionTrack(formFactor) {
	if (formFactor === undefined) return TRACK;
	if (!FORM_FACTOR_PATTERN.test(formFactor)) throw new Error(`"${formFactor}" is not a form factor track prefix (wear, tv, automotive, ...).`);
	return `${formFactor}:${TRACK}`;
}

/** @param {string} track @param {string} packageName @param {string[]} names */
function requireTrack(track, packageName, names) {
	if (!names.includes(track)) {
		throw new Error(
			`${packageName} has no ${track} track (Play lists ${names.join(', ') || 'no tracks'}). Add the form factor in Play Console → Test and release → Advanced settings → Form factors, then re-run this job.`,
		);
	}
}

/** @typedef {{ level: 'info' | 'notice' | 'warning', message: string }} Outcome */

// --- Commands -------------------------------------------------------------------

/**
 * @param {{ api: Api, packageName?: string, versionCode: string }} input
 * @returns {Promise<boolean>}
 */
export async function isUploaded({ api, packageName = PACKAGE_NAME, versionCode }) {
	const edit = await openEdit(api, packageName);
	try {
		return (await edit.bundleVersionCodes()).includes(versionCode);
	} finally {
		await edit.discard();
	}
}

/**
 * @param {{ api: Api, packageName?: string, versionCode: string, notes: string, formFactor?: string,
 *   whenBusy?: 'fail' | 'leave', log?: (line: string) => void }} input
 * @returns {Promise<Outcome>}
 */
export async function promote({ api, packageName = PACKAGE_NAME, versionCode, notes, formFactor, whenBusy = 'fail', log = () => {} }) {
	if (!VERSION_CODE_PATTERN.test(versionCode)) throw new Error(`"${versionCode}" is not a version code.`);
	if (whenBusy !== 'fail' && whenBusy !== 'leave') throw new Error(`--when-busy is "fail" or "leave", not "${whenBusy}".`);
	const track = productionTrack(formFactor);
	const text = extractPlayNotes(`## What's New\n${notes}`);
	/**
	 * Play is busy with something this command must not cancel. `fail` is for
	 * an operator re-running or dispatching by hand; the release jobs pass
	 * `leave`, which keeps the build on its internal track for promote-pending.
	 *
	 * @param {string} why @param {string} retry
	 * @returns {Outcome}
	 */
	const busy = (why, retry) => {
		if (whenBusy === 'fail') throw new Error(`${why} ${retry}`);
		return { level: 'notice', message: `${why} Version code ${versionCode} stays on the internal track; play-rollout.yml sends it to ${track} once that clears.` };
	};
	const edit = await openEdit(api, packageName);
	try {
		if (formFactor !== undefined) requireTrack(track, packageName, await edit.trackNames());
		const releases = await edit.releases(track);
		const mine = releases.find((r) => holds(r, versionCode) && r.status !== 'draft');
		if (mine?.status === 'halted') {
			return {
				level: 'notice',
				message: `Version code ${versionCode} is on ${track} and halted. A halt is only lifted in Play Console; nothing was changed.`,
			};
		}
		if (mine) {
			return { level: 'info', message: `Version code ${versionCode} is already on ${track} (${mine.status}, ${percent(mine)}); nothing to do.` };
		}
		const rolling = releases.find((r) => r.status === 'inProgress');
		if (rolling) {
			return busy(
				`${track === TRACK ? 'Production' : track} is still rolling out version code ${(rolling.versionCodes ?? []).join(', ')} at ${percent(rolling)}.`,
				'Complete or halt it in Play Console, then re-run this job.',
			);
		}
		if (!(await edit.bundleVersionCodes()).includes(versionCode)) {
			throw new Error(`Google Play holds no bundle with version code ${versionCode}. Upload it (the release job's Internal upload does) before promoting it.`);
		}
		const first = !releases.some((r) => r.status === 'completed' || r.status === 'halted');
		/** @type {Release} */
		const release = first
			? { versionCodes: [versionCode], status: 'completed', releaseNotes: [{ language: NOTES_LANGUAGE, text }] }
			: { versionCodes: [versionCode], status: 'inProgress', userFraction: RAMP[0], releaseNotes: [{ language: NOTES_LANGUAGE, text }] };
		log(`Putting version code ${versionCode} on ${track} as ${first ? 'a full release (the first, which Play cannot stage)' : `a staged rollout at ${percent(release)}`}.`);
		await edit.putReleases([release], track);
		let sent;
		try {
			sent = await edit.commit();
		} catch (err) {
			if (isInReviewRefusal(err)) {
				return busy(
					'Google Play has other changes in review, and committing now would cancel that review.',
					'Wait for it to finish (or cancel it in Play Console → Publishing overview), then re-run this job.',
				);
			}
			throw err;
		}
		if (!sent) {
			return {
				level: 'warning',
				message: `Version code ${versionCode} is saved on ${track} as ${first ? 'a full release' : `a staged rollout at ${percent(release)}`} but NOT sent for review. ${UNSENT}`,
			};
		}
		const where = track === TRACK ? "the app's first production release" : `the first release on ${track}`;
		return first
			? {
					level: 'notice',
					message: `Version code ${versionCode} is sent for review as ${where}. Play cannot stage a first release, so on approval it reaches every user in the chosen countries at once.`,
				}
			: {
					level: 'info',
					message: `Version code ${versionCode} is sent for review as a staged rollout at ${percent(release)}; play-rollout.yml walks it up ${RAMP.map(asPercent).join(', ')} once a day after approval.`,
				};
	} finally {
		await edit.discard();
	}
}

/**
 * The newest build on the internal track (the phone's, or a form factor's),
 * when the matching production track does not carry it or anything newer yet,
 * promoted with the notes the upload stored on the internal release.
 *
 * @param {{ api: Api, packageName?: string, formFactor?: string, log?: (line: string) => void }} input
 * @returns {Promise<Outcome>}
 */
export async function promotePending({ api, packageName = PACKAGE_NAME, formFactor, log = () => {} }) {
	const track = productionTrack(formFactor);
	const where = formFactor === undefined ? 'the internal track' : `the ${formFactor} internal track`;
	const edit = await openEdit(api, packageName);
	/** @type {{ versionCode: string, notes: string, tag: string } | null} */
	let pending = null;
	try {
		const names = await edit.trackNames();
		if (formFactor !== undefined) requireTrack(track, packageName, names);
		const candidates = formFactor === undefined ? [PHONE_INTERNAL_TRACK] : INTERNAL_TRACK_NAMES.map((name) => `${formFactor}:${name}`);
		const internal = candidates.find((name) => names.includes(name));
		if (!internal) return { level: 'info', message: `${packageName} has no ${formFactor === undefined ? '' : `${formFactor} `}internal testing track; nothing to promote.` };
		const newest = (await edit.releases(internal))
			.filter((r) => r.status === 'completed')
			.flatMap((r) => (r.versionCodes ?? []).map((code) => ({ code: String(code), release: r })))
			.sort((a, b) => Number(b.code) - Number(a.code))[0];
		if (!newest) return { level: 'info', message: `Nothing is on ${internal}; nothing to promote.` };
		const name = String(newest.release.name ?? '');
		const onProduction = (await edit.releases(track)).filter((r) => r.status !== 'draft').flatMap((r) => (r.versionCodes ?? []).map(Number));
		if (onProduction.some((code) => code >= Number(newest.code))) {
			return { level: 'info', message: `${track} already carries version code ${newest.code} or newer; nothing to promote.` };
		}
		if (!RELEASE_TAG_PATTERN.test(name)) {
			return {
				level: 'notice',
				message: `Version code ${newest.code} on ${internal} is not named with a release tag (it reads "${name}"), so it did not come through the release job's approval and is not promoted from here. Promote it in Play Console, or publish a release for it.`,
			};
		}
		const note = (newest.release.releaseNotes ?? []).find((n) => n.language === NOTES_LANGUAGE)?.text;
		if (!note) {
			throw new Error(
				`Version code ${newest.code} (${name}) on ${internal} carries no ${NOTES_LANGUAGE} release notes, so it cannot be promoted from here. Re-run its release job (it stores the What's New there), or promote it in Play Console.`,
			);
		}
		pending = { versionCode: newest.code, notes: note, tag: name };
	} finally {
		await edit.discard();
	}
	log(`Version code ${pending.versionCode} (${pending.tag}) is on ${where} and not yet on ${track}.`);
	return promote({ api, packageName, versionCode: pending.versionCode, notes: pending.notes, formFactor, whenBusy: 'leave', log });
}

/**
 * @param {{ api: Api, packageName?: string, formFactor: string, versionCode: string, bundle: Uint8Array, notes?: string,
 *   releaseName?: string, log?: (line: string) => void }} input
 * @returns {Promise<Outcome>}
 */
export async function uploadToFormFactor({ api, packageName = PACKAGE_NAME, formFactor, versionCode, bundle, notes, releaseName, log = () => {} }) {
	if (releaseName !== undefined && !RELEASE_TAG_PATTERN.test(releaseName)) throw new Error(`"${releaseName}" is not a release tag (watch_wear@1.2.3).`);
	if (!VERSION_CODE_PATTERN.test(versionCode)) throw new Error(`"${versionCode}" is not a version code.`);
	const releaseNotes = notes === undefined ? undefined : [{ language: NOTES_LANGUAGE, text: extractPlayNotes(`## What's New\n${notes}`) }];
	if (!FORM_FACTOR_PATTERN.test(formFactor)) throw new Error(`"${formFactor}" is not a form factor track prefix (wear, tv, automotive, ...).`);
	const candidates = INTERNAL_TRACK_NAMES.map((name) => `${formFactor}:${name}`);
	const edit = await openEdit(api, packageName);
	try {
		const names = await edit.trackNames();
		const track = candidates.find((name) => names.includes(name));
		if (!track) {
			throw new Error(
				`${packageName} has no ${formFactor} internal testing track (looked for ${candidates.join(' and ')}; Play lists ${names.join(', ') || 'no tracks'}). Add the form factor in Play Console → Test and release → Advanced settings → Form factors, then re-run this job.`,
			);
		}
		const held = (await edit.bundleVersionCodes()).includes(versionCode);
		const carried = (await edit.releases(track)).find((r) => holds(r, versionCode) && r.status === 'completed');
		const complete =
			carried &&
			(releaseNotes === undefined || carried.releaseNotes?.some((n) => n.language === NOTES_LANGUAGE)) &&
			(releaseName === undefined || carried.name === releaseName);
		if (held && complete) {
			return { level: 'info', message: `Version code ${versionCode} is already on ${track}; nothing to do.` };
		}
		if (held) {
			log(`Google Play already holds version code ${versionCode}; the upload is skipped.`);
		} else {
			log(`Uploading the ${(bundle.length / 1e6).toFixed(1)} MB bundle for version code ${versionCode}.`);
			const read = await edit.uploadBundle(bundle);
			if (read !== versionCode) {
				throw new Error(`Google Play read version code ${read} out of the bundle, not ${versionCode}. The build and the workflow disagree on the version code; nothing was committed.`);
			}
		}
		log(`Putting version code ${versionCode} on ${track}.`);
		await edit.putReleases(
			[{ versionCodes: [versionCode], status: 'completed', ...(releaseName ? { name: releaseName } : {}), ...(releaseNotes ? { releaseNotes } : {}) }],
			track,
		);
		let sent;
		try {
			sent = await edit.commit();
		} catch (err) {
			if (isInReviewRefusal(err)) {
				throw new Error(
					`Google Play has other changes in review for ${packageName} (the phone app's release, or a listing change), and committing now would cancel that review. Wait for it to finish, then re-run this job.`,
				);
			}
			throw err;
		}
		if (!sent) {
			return { level: 'warning', message: `Version code ${versionCode} is saved on ${track} of ${packageName} but NOT sent for review. ${UNSENT}` };
		}
		return { level: 'info', message: `Version code ${versionCode} is on ${track} of ${packageName}.` };
	} finally {
		await edit.discard();
	}
}

/**
 * @param {{ api: Api, packageName?: string, formFactor?: string, log?: (line: string) => void }} input
 * @returns {Promise<Outcome>}
 */
export async function advance({ api, packageName = PACKAGE_NAME, formFactor, log = () => {} }) {
	const track = productionTrack(formFactor);
	const edit = await openEdit(api, packageName);
	try {
		if (formFactor !== undefined && !(await edit.trackNames()).includes(track)) {
			return { level: 'info', message: `${packageName} has no ${track} track; nothing to do.` };
		}
		const releases = await edit.releases(track);
		const rolling = releases.find((r) => r.status === 'inProgress');
		if (!rolling) {
			const halted = releases.find((r) => r.status === 'halted');
			if (halted) {
				return {
					level: 'notice',
					message: `The ${track} rollout of version code ${(halted.versionCodes ?? []).join(', ')} is halted. It stays halted until it is resumed in Play Console; nothing was changed.`,
				};
			}
			return { level: 'info', message: `Nothing is rolling out on ${track}; nothing to do.` };
		}
		const codes = (rolling.versionCodes ?? []).map(String);
		const summaries = await api.get(`/applications/${packageName}/tracks/${track}/releases`);
		const summary = (Array.isArray(summaries?.releases) ? summaries.releases : []).find((/** @type {{ activeArtifacts?: Array<{ versionCode?: unknown }> }} */ s) =>
			(s.activeArtifacts ?? []).some((a) => codes.includes(String(a.versionCode))),
		);
		const state = summary?.releaseLifecycleState ?? 'unknown';
		if (state !== PUBLISHED) {
			return {
				level: 'notice',
				message: `Version code ${codes.join(', ')} is not published yet (${state}): in review, or approved and waiting to be published. The rollout is advanced only once users can get it.`,
			};
		}
		const next = nextFraction(rolling.userFraction);
		/** @type {Release} */
		const moved = { ...rolling };
		if (next === null) {
			moved.status = 'completed';
			delete moved.userFraction;
		} else {
			moved.userFraction = next;
		}
		// The track is written back as read, with this release moved. A
		// completed rollout replaces the release it was superseding.
		const others = releases.filter((r) => r !== rolling && !(next === null && r.status === 'completed'));
		log(`Moving version code ${codes.join(', ')} from ${percent(rolling)} to ${next === null ? '100% (completed)' : percent(moved)}.`);
		await edit.putReleases([...others, moved], track);
		try {
			// A step saved unsent takes effect only when the owner sends it, and
			// the next day's run would stack another on it, so the one click
			// that clears a rejection would widen the rollout by every step
			// saved since, at once.
			await edit.commit({ saveUnsent: false });
		} catch (err) {
			if (isInReviewRefusal(err)) {
				return {
					level: 'notice',
					message: `Google Play has changes in review, so version code ${codes.join(', ')} stays at ${percent(rolling)} today rather than cancel that review.`,
				};
			}
			if (isRejectionRefusal(err)) {
				return {
					level: 'warning',
					message: `Google Play has an open rejection for this app and takes no change for review from the API while it is open, so version code ${codes.join(', ')} stays at ${percent(rolling)} and nothing was saved. The rollout moves again once the owner has cleared the rejection: Play Console → Publishing overview.`,
				};
			}
			throw err;
		}
		return {
			level: 'info',
			message: next === null ? `Version code ${codes.join(', ')} is rolled out to every user.` : `Version code ${codes.join(', ')} is now rolling out to ${percent(moved)}.`,
		};
	} finally {
		await edit.discard();
	}
}

// --- CLI ------------------------------------------------------------------------

/**
 * @param {string[]} args
 * @returns {Record<string, string>}
 */
export function parseFlags(args) {
	/** @type {Record<string, string>} */
	const flags = {};
	for (let i = 0; i < args.length; i += 2) {
		const name = args[i];
		const value = args[i + 1];
		if (!name?.startsWith('--') || value === undefined || value.startsWith('--')) throw new Error(`Expected "--flag value" pairs, got "${args.join(' ')}".`);
		flags[name.slice(2)] = value;
	}
	return flags;
}

/** @param {Record<string, string | undefined>} env */
function apiFromEnv(env) {
	const account = readServiceAccount(env.PLAY_SERVICE_ACCOUNT_JSON);
	return makeApi({
		fetcher: (url, init) => fetch(url, init),
		assertion: () => buildAssertion({ ...account, nowS: Math.floor(Date.now() / 1000) }),
	});
}

/** @param {Record<string, string>} flags */
function packageOf(flags) {
	const name = flags.package ?? PACKAGE_NAME;
	if (!PACKAGE_PATTERN.test(name)) throw new Error(`"${name}" is not an Android package name.`);
	return name;
}

/** @param {Record<string, string>} flags @returns {'fail' | 'leave'} */
function whenBusyOf(flags) {
	const value = flags['when-busy'] ?? 'fail';
	if (value !== 'fail' && value !== 'leave') throw new Error(`--when-busy is "fail" or "leave", not "${value}".`);
	return value;
}

/** @param {Record<string, string>} flags */
function versionCodeOf(flags) {
	const code = (flags['version-code'] ?? '').trim();
	if (!VERSION_CODE_PATTERN.test(code)) throw new Error('--version-code must be a positive integer.');
	return code;
}

const USAGE =
	'Usage: node scripts/play_release.mjs notes <body> <out> | uploaded --version-code N | promote --version-code N --notes <file> [--form-factor <prefix>] [--when-busy fail|leave] | upload --form-factor <prefix> --version-code N --bundle <file> [--notes <file>] [--release-name <tag>] | promote-pending [--form-factor <prefix>] | advance [--form-factor <prefix>]  [--package <name>]';

/** @param {string[]} argv @param {Record<string, string | undefined>} env */
export async function main(argv, env, { apiFor = apiFromEnv, print = (/** @type {string} */ line) => console.log(line) } = {}) {
	const [command, ...args] = argv;
	if (command === 'notes') {
		const [bodyFile, outFile] = args;
		if (!bodyFile || !outFile) throw new Error(USAGE);
		const note = extractPlayNotes(readFileSync(bodyFile, 'utf8'));
		writeFileSync(outFile, note);
		print(`Release notes: ${[...note].length} of ${NOTES_MAX} characters, as the ${NOTES_LANGUAGE} notes on Google Play.`);
		return;
	}
	const flags = parseFlags(args);
	/** @param {Outcome} outcome */
	const report = ({ level, message }) => print(level === 'info' ? message : `::${level}::${message}`);
	if (command === 'uploaded') {
		const versionCode = versionCodeOf(flags);
		const uploaded = await isUploaded({ api: apiFor(env), packageName: packageOf(flags), versionCode });
		print(uploaded ? `Version code ${versionCode} is already on Google Play; the upload is skipped.` : `Version code ${versionCode} is not on Google Play yet.`);
		if (env.GITHUB_OUTPUT) appendFileSync(env.GITHUB_OUTPUT, `uploaded=${uploaded}\n`);
		return;
	}
	if (command === 'promote') {
		if (!flags.notes) throw new Error(USAGE);
		const formFactor = flags['form-factor'];
		if (formFactor !== undefined) productionTrack(formFactor);
		const options = { packageName: packageOf(flags), versionCode: versionCodeOf(flags), formFactor, whenBusy: whenBusyOf(flags) };
		report(await promote({ api: apiFor(env), ...options, notes: readFileSync(flags.notes, 'utf8'), log: print }));
		return;
	}
	if (command === 'promote-pending') {
		const formFactor = flags['form-factor'];
		if (formFactor !== undefined) productionTrack(formFactor);
		report(await promotePending({ api: apiFor(env), packageName: packageOf(flags), formFactor, log: print }));
		return;
	}
	if (command === 'upload') {
		if (!flags['form-factor'] || !flags.bundle) throw new Error(USAGE);
		const packageName = packageOf(flags);
		const versionCode = versionCodeOf(flags);
		const bundle = readFileSync(flags.bundle);
		const notes = flags.notes === undefined ? undefined : readFileSync(flags.notes, 'utf8');
		const releaseName = flags['release-name'];
		report(await uploadToFormFactor({ api: apiFor(env), packageName, formFactor: flags['form-factor'], versionCode, bundle, notes, releaseName, log: print }));
		return;
	}
	if (command === 'advance') {
		const formFactor = flags['form-factor'];
		if (formFactor !== undefined) productionTrack(formFactor);
		report(await advance({ api: apiFor(env), packageName: packageOf(flags), formFactor, log: print }));
		return;
	}
	throw new Error(USAGE);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
	try {
		await main(process.argv.slice(2), process.env);
	} catch (err) {
		console.log(`::error::${err instanceof Error ? err.message : 'The Google Play release failed for a reason it did not name.'}`);
		process.exit(1);
	}
}
