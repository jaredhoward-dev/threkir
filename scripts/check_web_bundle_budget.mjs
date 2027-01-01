#!/usr/bin/env node
// Guardrail: the web bundle's ceilings measure what one reader downloads, and
// a translation is not a dep.
//
// This job summed every emitted JS+CSS file into one number. That is the right
// arithmetic for a dependency — code-splitting a library must not lower the
// total, or the gate rewards moving weight around instead of removing it — and
// the wrong arithmetic for a message catalogue. The six non-default catalogues
// are `import()`ed one at a time by `i18n/store.svelte.ts`; a German reader
// fetches `de` and never the other five. Summing them charges every reader for
// bytes only one language's readers ever request, so the ceiling had to climb
// once per language: pt-PT (§ 755) moved the total 2376 -> 2462 and forced
// 2400 -> 2700 while the largest chunk stayed byte-identical, i.e. the gate
// fired on a change that moved no reader's payload at all. Each language after
// that buys the next rogue dep another ~88 KB of cover.
//
// So the emitted files are split into two populations with a budget each:
//
//   MAX_CODE_KB           everything a reader downloads regardless of language.
//   MAX_CORE_CATALOGUE_KB per locale core, NOT summed — with the area one
//   MAX_AREA_CATALOGUE_KB per area part, these are the numbers that must not
//                         move when a language is added (decisions § 1802 split
//                         the single per-locale MAX_CATALOGUE_KB into the two).
//   MAX_LARGEST_CHUNK_KB  the largest single CODE chunk, catalogues excluded:
//                         a catalogue is already its own lazy chunk and cannot
//                         be split further, so it is governed by its own
//                         ceiling and by nothing else.
//   MAX_ASSET_KB          per emitted file that is neither JS nor CSS — a font,
//                         an icon, a prerendered page, the manifest — and, like
//                         a catalogue, never summed.
//
// The asset ceiling closes a hole the other three could not see. The walk
// matched `*.js` and `*.css` only, so everything else the build emits was
// outside the metric entirely: measured, 33 files and 4058 KB gzipped, of which
// ONE file was 3866 KB — the unsubsetted `material-symbols-outlined.woff2`,
// declared `font-display: block` in the ROOT layout's stylesheet, so it was
// blocking weight for every reader and 1.8x the whole code ceiling. It shipped
// for one measurement under a named exemption rather than being absorbed,
// because a ceiling that would admit it silently admits the next one too, and
// the exemption is now gone: the font is subset to the icons the app names
// (decisions § 780) and clears the same 100 KB every other asset is held to.
// ASSET_EXEMPTIONS is deliberately left in place and EMPTY — the arithmetic it
// carries is worth keeping, and an empty list is the honest statement that
// nothing currently needs covering.
//
// Per file and never summed is the right arithmetic here for the catalogues'
// reason: a reader loads ONE prerendered page, ONE favicon. That also answers
// the question this population was added for — whether prerendered HTML needs a
// budget. It does, and this is it: 16 HTML files today (15 of them under
// `/learn`), 71 KB gzipped in total, largest 5 KB. A per-locale prerender of
// `/learn` would multiply the file count and move no ceiling, exactly as a
// seventh language moves no catalogue ceiling. (The filing that asked for this
// assumed the 8 guides already prerendered once per language; they do not —
// prose localization has not shipped, and the tree holds one language's HTML.)
//
// Since decisions § 1802 a catalogue is not one chunk per locale. The i18n Vite
// plugin (`apps/web/src/lib/i18n/vite_plugin.ts`) splits each locale into a
// CORE part (shell, shared components, common words) and one part per AREA
// (`areas.ts`: settings, clubs, plans, gym, ...), and a reader fetches their
// locale's core plus the areas of the routes they open. So the catalogue
// population is now 7 cores and ~180 area parts, and gets two per-part
// ceilings rather than one per locale: MAX_CORE_CATALOGUE_KB, which every
// reader pays once, and MAX_AREA_CATALOGUE_KB, which a reader pays per area
// they visit. Neither is summed, for the reason the per-locale one was not.
//
// The default locale's CORE is deliberately on the CODE side, and that is not
// an accounting convenience. `store.svelte.ts` imports it statically as the
// synchronous fallback dict (`dict[key] ?? FALLBACK_CORE[key] ?? key`), so
// rollup emits it inside the shared store chunk that every reader downloads
// before any locale is negotiated. It is a real unconditional cost, it belongs
// in the number that tracks unconditional cost, and it is why exactly one part
// — a core — is expected to be absent from the manifest below. Before the
// split this was the WHOLE English catalogue (~90 KB); it is the English core
// now (~21 KB), and the English areas are lazy parts like everyone else's.
//
// Classification comes from vite's client manifest, not from a filename
// pattern. Client chunks are content-hashed (`chunks/3HhVpFjz.js`) and carry no
// name at all, so a pattern could only guess; the manifest states which emitted
// file each `virtual:i18n-catalogue/<tag>/<part>` became. It also makes the
// guard fail on the interesting drift rather than silently absorb it: a part
// that stops being its own chunk disappears from the manifest, and the count
// check below names it instead of letting its bytes land in the code budget
// under a message about deps.
//
// Ceilings, and the measurements behind them (2026-08-28, gzip via node:zlib):
//   code 1934 KB across 403 files, largest code chunk 245 KB
//   catalogues 522 KB across 6 — de 88, es 85, fr 88, ja 91, pt-BR 85, pt-PT 85
//   total 2456 KB (the retired single ceiling was 2700)
// Re-measured 2026-09-18 (gzip via node:zlib, production build of apps/web):
//   code 2103 KB across 431 files, largest code chunk 274 KB
//   catalogues 597 KB across 6 — de 101, es 98, fr 101, ja 103, pt-BR 97, pt-PT 97
// Note for whoever reads this next: MAX_CODE_KB is unchanged at 2120 and the
// code population now measures 2103, so that ceiling carries 17 KB of cover
// rather than the 186 KB it was set with. It is not moved here because this
// change does not trip it and a ceiling raised pre-emptively protects nothing,
// but the next dep of any size will fire it, and the route-scoped-catalogue
// work below is what would give it room back (the English catalogue is inside
// this population, by design, and grew with the rest).
// Re-measured 2026-10-05 in CI (the batch PR that landed web modality
// visibility, the shared week-start helper and basemap-aware thumbnails):
//   code 2122 KB, largest code chunk 277 KB; the English catalogue moved
//   0.24 KB of that, so the growth is feature code, not a dependency.
// MAX_CODE_KB is 2308: 2122 plus the same 186 KB of cover the 1934 base was
// given. The cover is the invariant, not the percentage: ~9.6% of 2122 would
// be 204 KB, enough to wave through the 200 KB rogue dep the suite pins. The
// route-scoped-catalogue work remains what would give this population room.
// It was 2120: ~9.6% headroom over 1934, the same convention the four
// bumps this file replaces used (2026-06-10, 06-20, 07-11, 07-27), now applied
// to a base that no longer carries 522 KB no browser fetches together. Against
// the old rule that is 238 KB of cover for a rogue dep cut to 186 KB, and —
// the point — it stays 186 KB however many languages ship.
// MAX_CATALOGUE_KB is 115, re-measured 2026-09-18: ~10% over the largest
// catalogue (ja, 104 KB in CI / 103 locally). It moves when the KEY COUNT
// grows, which is payload growth for every reader, and never when the locale
// count grows, which is payload growth for none — and this is the first time
// the first clause has been exercised, so it is worth recording what moved it
// rather than only that it moved. Issue #905 workstream 5 put a one-line plain
// explanation under every control on fifteen more surfaces, which is +98 keys
// in every locale: de 96 -> 101, fr 95 -> 101, ja 98 -> 104, es/pt-BR/pt-PT
// 92 -> 97/98. The guard asked the right question in its failure message —
// key count, or something that is not translated text? — and the answer is
// measurably the former, 98 translated sentences.
//
// Raising it is the honest outcome for growth that is deliberate, and it is
// NOT the durable answer to what the measurement exposes: the catalogue is one
// chunk per locale, so sentences that only ever render on the club / event /
// race / challenge / fundraiser / gym / session editors are downloaded by
// every reader of that language, and the English copies ride the code bundle
// for every reader on earth. Route-scoped catalogues are the fix; they are
// blocked on `store.svelte.ts`'s synchronous `dict[key] ?? en[key] ?? key`
// contract, so they are a piece of work rather than a line, and they are filed
// in `followups.md` rather than smuggled into the PR that tripped this.
// That work is done (decisions § 1802), so the per-locale ceiling above is
// retired and its history kept for the reasoning. Re-measured 2026-10-08 on the
// production build of apps/web, before and after the split, gzip via node:zlib:
//   before  code 2130 KB (431 files), whole catalogues de 102, es 98, fr 101,
//           ja 105, pt-BR 98, pt-PT 98 — and the whole English one, 92 KB,
//           inside the code population
//   after   code 2065 KB (431 files): the English CORE is all that stays there
//           cores de 24, es 23, fr 24, ja 25, pt-BR 23, pt-PT 23
//           largest area ja/settings 12 KB; 188 parts, 875 KB in total
// So a German reader opening /gym went from 102 + 92 = 194 KB of catalogue to
// 24 + 3 + the 21 KB English core = 48 KB.
// MAX_CODE_KB was 2251: 2065 plus the same 186 KB of cover, which is the
// invariant this file has kept since 1934. Lowered, not left at 2308, because
// a ceiling that kept the 65 KB the split gave back would hand it to the next
// dep as unexamined cover.
// MAX_CORE_CATALOGUE_KB was 28 (~10% over ja, 25) and MAX_AREA_CATALOGUE_KB is 14
// (~10% over ja/settings, 12), the per-catalogue convention above. A core that
// grows is often a key that moved there because a second area started using it
// — the split does that on its own and correctly, and it is still payload for
// every reader, which is what this ceiling is for.
// Then the keys several areas shared left core too (decisions § 1812). The
// split groups them by the exact set of areas and unregistered segments that
// render them, and a set of 1 KB of English source or more becomes a part of
// its own: 21 such GROUPS, held to MAX_AREA_CATALOGUE_KB like an area, since a
// reader pays one per route that loads it. Re-measured 2026-10-08, same build
// and method:
//   before  cores de 24, es 23, fr 24, ja 25, pt-BR 23, pt-PT 23 (§ 1802)
//   after   code 2057 KB (431 files), the English core 8 KB inside it
//           cores de 10, es 9, fr 10, ja 10, pt-BR 9, pt-PT 9
//           largest area still ja/settings 12 KB; 335 parts, 990 KB in total
// A German reader's catalogue payload, averaged over all 109 routes, went from
// 28 KB to 16 (/gym 27 to 17, /history 24 to 14), at most 7 parts per route.
// MAX_CORE_CATALOGUE_KB is 11 (~10% over ja, 10). MAX_CODE_KB is 2243: 2057
// plus the same 186 KB of cover, lowered for the reason given above.
// MAX_CORE_CATALOGUE_KB is 13 since the #1186 round: ja's core measured 11213 ->
// 11542 bytes gzipped (10.95 -> 11.27 KB, reported as 12), every other core
// +310-330 bytes, from 26 keys that are genuinely core: the shared short
// workout-kind and HR/effort target labels (rendered on /plans/[id], /coaching
// and /dashboard, a cross-area set too small to be a group), the goal-event
// labels /plans and /dashboard share, the root layout's workout-reminder bell
// line, a rate-limit message and two race-photo strings /races and /share
// share. ~10% over ja's 12, the per-catalogue convention (decisions § 2109).
// Raised to 2259 for season planning (#1181), which measured 2238 -> 2254 KB
// (+16, 475 -> 481 files) on the production build: the new /plans/season
// route node (8.4), the season builder, season-request client and ultra
// generator chunks, /plans/new +0.6, and ~0.2 on the root layout + entry for
// the time-zone writer. No dependency and no duplicate; it is route-split
// feature code, so the ceiling moves by exactly what was measured and keeps
// the 5 KB of cover main had (decisions § 2072).
// Raised to 2288 for the #1186 testing round (PR #1188, 222 commits), which
// measured 2254 -> 2283 KB (481 -> 489 files) on the production build against
// origin/main 44ecc0f5e, same placeholder env as CI. Attributed by vite's client
// manifest, gzip per entry: the new /races/[id] node (3.0) and race-import
// dialog (2.4), the comeback ramp chunk (3.1), /plans/[id]/workouts/[wid] +1.8
// (heart-rate and effort targets), /settings/integrations +1.5 (the plan
// calendar feed), PlanEditor +1.5, /plans/[id] +1.2, plan_ramp +1.0, and the
// English parts of 177 new keys (~3); training/calendar code re-chunked rather
// than grew. No dependency changed and no module is duplicated. One import was
// a real cost and was fixed rather than paid for: core/data.ts reaching
// training.ts statically had pulled the whole plan generator into the data
// chunk most routes load (49.9 -> 55.8 KB); it is imported lazily now (50.7).
// The rest is route-split feature code, so the ceiling moves by what was
// measured and keeps the same 5 KB of cover (decisions § 2109).
// Raised to 2330 for round 2 wave 2 of the plan testing fixes (PR #1191),
// which measured 2280 -> 2322 KB (489 -> 502 files) on the production build
// against origin/main 851d4b3fe, same placeholder env as CI; CI read 2319 for
// a tree this build read as 2316, so the CI-equivalent figure is 2325.
// Attributed by vite's client manifest, gzip per entry: /plans/[id] +7.2 (the
// recap, break, repeat-week, race-date and volume-anchor surfaces), a chunk
// /dashboard and /plans/[id] share +4.9 (missed-workout prompt, plan-break
// card, adaptive-fitness flag), the plan-nudge/replan chunk 4.1 (code that
// sat inside /plans/[id] before), the avatar crop dialog 3.6, the timeline day
// list 2.7, /dashboard +2.5, the date-of-birth input 2.3, race_predictor 2.0,
// season_plan 1.7, the data chunk +1.1, RaceImportDialog +1.1, and under 1
// each across /races/[id], /settings/body, /runs, /races, /clubs/[slug] and
// /plans/new; /plans/[id]/workouts/[wid], /history and /plans/season
// shrank. That is ~35 KB exact; the rest is the per-file round-up on 13 more
// files. No dependency changed and no module is duplicated.
// Two imports were real costs and were fixed rather than paid for, both in
// the root layout's static graph, so every reader downloaded them:
// core/data.ts imported formatISO/parseISO from training.ts at the top again,
// the § 2109 regression a second time, and format/units.svelte.ts imported
// plan_nudges.ts for one rounding rule, which brought the replan, adaptive
// replan, adherence, volume-anchor, comeback and training-load modules along.
// Together they put ~31 KB raw of plan code in the shell; the shell (entry +
// root layout static closure) measured 207.3 KB gzipped on main, 220.4 on
// the branch and 210.6 after the fix, so every reader saves 9.8 KB. The
// summed total does not show it — splitting adds three chunks, +1.2 KB exact
// and ~6 KB after the round-up — which is the arithmetic this ceiling is
// meant to have. `src/lib/shell_import_graph_guard.test.ts` now walks the
// shell's static imports and fails naming the chain, so a third time is a
// unit failure rather than a budget total. The rest is route-split feature
// code, so the ceiling moves by what was measured and keeps the same 5 KB of
// cover (decisions § 2215).
// Raised to 2360 for the 2026-10-21 testing round (PR #1220, 80 commits),
// which CI measured at 2324 -> 2354 KB (503 -> 517 files) against origin/main
// a366e28ba, same placeholder env, same runner image. Attributed by source
// diff, not by the client manifest: the Coach moving into Messages as
// /messages/coach (627 lines, while /coach became a 34-line redirect), the
// new /messages layout and inbox store, CoachPlanEditCard and the season
// plan-edit modules it reaches (~720 lines, loaded only by the Coach chat),
// the admin reports surface, AiTag and OfficialBadge. The shell did not grow:
// the root layout's only import change is one removed (coach_flag), and
// core/data.ts gained type-only imports, the shape §§ 2109 and 2215 caught it
// regressing in. No dependency changed. The ceiling moves by what was
// measured and keeps the 6 KB of cover main had (decisions § 2232).
// Raised to 2372 for the 2026-10-26 dependency batch (PR #1250), which CI
// measured at 2354 -> 2366 KB (517 -> 518 files) against main's green run,
// same job. No source changed; the largest code chunk grew 281 -> 289 KB, and
// the only client-side bump of that size in the batch is maplibre-gl
// 6.14 -> 6.16 (zip.js and dompurify measured unchanged gzipped). Same 6 KB of
// cover (decisions § 2242).
// Raised to 2423 for the ad hoc rounds in PR #1271, measured locally at
// 2367 -> 2417 KB (519 -> 535 files) against origin/main 30bc62f71 with the
// CI build's placeholder env, and attributed merge by merge: the 3D course
// preview +16, the share-image editor +7, route art +2, the public plan page
// +5, challenge invite links +12, the flyover video export and story recap +8.
// All of it is route-level code: the largest code chunk is 288 KB on both
// sides, the root layout gained one path prefix and no import, and no web
// dependency changed (the video muxer is in-tree). Same 6 KB of cover
// (decisions § 2264).
// Raised to 2450 for the second #1271 round, measured locally at 2417 -> 2444
// KB (535 -> 544 files) with the same placeholder env and attributed merge by
// merge: the recap slideshow video +5, the head-to-head card +6, the streamer
// overlay +8, PR cards +2, share-link attribution and its Settings page +6.
// Route-level code again, no dependency added; the largest code chunk is
// still 288 KB. Same 6 KB of cover (decisions § 2265).
// Raised to 2465 for the ad hoc rounds in PR #1280, measured in CI at 2459 KB
// (547 files) on the branch's first ready-for-review run, against the 2444 the
// last ceiling was set from. Route-level code again: route delete impact, the
// course-climbs and route-describe panels, DM conversations, the share-image
// mark switch and distance-marker thinning. No web dependency changed and the
// largest code chunk is 289 KB, as on main. Same 6 KB of cover (decisions
// § 2335).
// Raised to 2472 for the PR #1296 rounds, measured in CI at 2466 KB (548
// files) on the branch's first ready-for-review run, against the 2459 the last
// ceiling was set from. Route-level code again: occasion share stickers, the
// route official distance, mark-as-unread and the localized plan advice. No
// web dependency changed and the largest code chunk is 289 KB, as on main.
// Same 6 KB of cover (decisions § 2349).
// Raised to 2480 for the PR #1314 round, measured in CI at 2474 KB (550
// files) and locally at 2467 -> 2471 KB (548 -> 550 files) against origin/main
// 0f1b8e316 with the CI build's placeholder env. Route-level code again: the
// club share and invite links (/clubs/[slug] node +0.6), the plan-week fold
// (/plans/[id] node +0.6), DM read receipts and the shared elevation
// formatter. The root layout node and the entry did not move, no web
// dependency changed and the largest code chunk is 288 KB on both sides. Same
// 6 KB of cover (decisions § 2372).
// Raised to 2585 for the 2026-11-08 issue round (PR #1315, with the
// official-badges and race-start-modes lanes merged in), measured in CI at
// 2579 KB (577 files) and locally at 2578 against the 2474 the last ceiling
// was set from. Route-level code again, by source diff: the event editor's
// start-mode fields and the race panel's scheduled countdown and self-timed
// attempt, park course pages and boards, club verification (the club card,
// /admin/club-verification and /club-verification/confirm), course alerts and
// the provenance badges, race-course claim, suggestions and the review queue,
// Drive this course, the adaptive Home hero, plan change requests, message
// requests and message edit. No web dependency changed, the largest code
// chunk is 289 KB as on main, and the shell's static graph is held by
// shell_import_graph_guard.test.ts, which passes. Same 6 KB of cover
// (decisions § 2410).
// Raised to 2684 for the ad hoc rounds in PR #1359, measured locally at
// 2582 -> 2678 KB (578 -> 607 files) against origin/main 45756afe5 with the
// CI build's placeholder env. By the client manifest, ~77 KB exact and the
// rest the per-file round-up on 29 more files: group conversations ~19
// (/messages/group/[id] 7.9, the messages layout and inbox 6.2, message edit
// 2.9, the people picker 1.6), park courses ~14 (course and park pages 5.4,
// /admin/park-alerts 2.8, the route guide 2.1, the course-report data 1.9,
// the map legend 1.3), the 3D course-preview mascot ~7, the help centre's
// localized guides 5.9, /admin/reports 3.7 and /admin/home-metrics 2.2, race
// re-time on /runs/[id] 3.7, the organiser dispute flow 3.4. No web
// dependency changed and the largest code chunk is 289 KB on both sides. The
// shell (entry + root layout static closure) grew 294.5 -> 306.6 KB, of which
// core/data.ts is 8.5 (1,400 lines of the rounds' own reads and writes) and
// the park_courses parser it imports 1.9, now its own chunk; no new module
// joined the shell's import graph, which shell_import_graph_guard.test.ts
// holds. Same 6 KB of cover (decisions § 2470).
// Raised to 2710 for the #1374 component-owned layout rounds (PR #1373),
// measured in CI at 2704 KB (626 files) and locally at 2680 -> 2703 KB (607 ->
// 626 files) against origin/main b1c58ff07 with the CI build's placeholder env.
// Less than half of it is bytes: summed exactly, the JS grew ~11 KB and the
// CSS shrank ~1 KB, and the other ~13 KB is the per-file round-up on 19 more
// files, because the rounds extracted shared components each now their own
// chunk and stylesheet: FilterBar 1.5, ParkCard 1.2, ListCard 1.0, PageHeader
// 0.8, RoutesViewNav 0.8, AppSearchField 0.7, CaptionEditForm 0.6,
// ProUpsellLink 0.3. The rest is route-level: the settings search (settings
// layout +1.7), the races page +0.8, the messages layout +0.7. DashboardView
// left the /dashboard node as its own 32 KB chunk because /dashboard/progress
// reuses it, which moves bytes and adds none. The entry grew 0.5 KB, no web
// dependency changed and the largest code chunk is 288 KB on both sides.
// Lazy-loading any of it would move bytes into yet another rounded-up file
// rather than remove them. Same 6 KB of cover.
// MAX_CORE_CATALOGUE_KB is 15 since the 2026-11-08 round: de, fr and ja cores read
// 14 KB (de 13,593 bytes gzipped) from 48 new core keys, after the areas were
// re-cut so that nothing a single area renders stays in core (`clubs` split
// into clubDetail and clubEvents and given /club-verification, `races` given
// /course-alerts, which took the largest area from 17 KB to 12). What is left
// is core by the plugin's own rule: the root layout's notification bell lines
// for the new kinds, the provenance badges every area draws, the rate-limit
// messages, and the club-verification error copy the club page and the admin
// review page share, a two-area set too small to be a group. ~10% over 14,
// the per-catalogue convention (decisions § 2109, § 2410).
// Raised to 2835 for the parks rounds folded into PR #1610, measured in CI at
// 2824 KB on main (run 48924749890) -> 2830 KB on the PR head (672 files on
// both sides), and locally, summed exactly, 2463.4 -> 2469.1 KB against
// origin/main a962843326 with the CI build's placeholder env. Attributed by
// vite's client manifest, gzip per entry: /collections +1.1 (the place search
// for Parks near you, decisions § 2940), /admin/home-metrics +0.9 (the signup
// cohorts, § 2935), /parks/[region]/[park] +0.45 (Show my location, § 2938),
// Retry on five more admin pages ~0.8 (club verification, signal quality,
// park alerts, reports, earnings), /runs/[id] +0.2 (the scored-course read,
// § 2933), and the English admin and collections parts ~0.5. No dependency
// changed and no module is duplicated; it is route-split feature code, so the
// ceiling moves by the 6 KB CI measured and keeps main's 5 KB of cover
// (decisions § 2950).
// MAX_CORE_CATALOGUE_KB is 17 since the same PR: CI read the ja core at 16 KB
// (main reads 15, at the old ceiling; locally 14.85 -> 14.96 KB exact). The
// keys that joined core are mapBrowse.locationRefused, locationUnsupported and
// locationFailed, the one locate flow's messages that Explore, the park page and
// the course page now share (§ 2938): three unregistered segments, a set too
// small to be a group, so core by the plugin's own rule. Registering /parks,
// /explore or /collections as areas moved nothing out of core (measured). ~10%
// over 16, the per-catalogue convention (decisions § 2109, § 2410, § 2950).
// MAX_LARGEST_CHUNK_KB stays 350, unchanged: 245 KB * the 33% headroom that
// number was always justified by is 326, so the existing figure still states
// the rule. What changed is the population it measures, not the ceiling.
// MAX_ASSET_KB is 100, the same per-file payload figure as a catalogue: ~35%
// over the largest asset (the subset font, 74 KB) and 20x over the largest
// prerendered page (5 KB). Assets re-measured after subsetting: 33 files and
// 266 KB gzipped in total (was 4058) — font 74 KB, icon-512 68, og-default 20,
// icon-192 11, apple-touch-icon 10, then the 16 HTML pages at 5 KB and below
// and everything else at 1.
//
// Run: `node scripts/check_web_bundle_budget.mjs` (after a production build of
//      apps/web — it reads build output, it does not produce any).
// CI:  the `build-web` job in .github/workflows/ci.yml, which is in the
//      `CI gate` aggregator's `needs:` list (decisions § 775).
// Unit tests: `node --test scripts/check_web_bundle_budget.test.mjs`

import { appendFileSync, existsSync, readFileSync, readdirSync } from 'node:fs';
import { dirname, join, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { gzipSync } from 'node:zlib';

const REPO_ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
export const WEB_DIR = join(REPO_ROOT, 'apps', 'web');
export const BUILD_DIR = join(WEB_DIR, 'build');
export const CLIENT_MANIFEST = join(
	WEB_DIR,
	'.svelte-kit',
	'output',
	'client',
	'.vite',
	'manifest.json',
);
export const LOCALES_DIR = join(WEB_DIR, 'src', 'lib', 'i18n', 'locales');

// Raised for the park course start and finish boxes (PR #1441) and the park
// course list preview with its back link (PR #1442), consolidated in one
// branch. Route-level code only, with no new dependency: the course map's box,
// tag, turnaround and key layers, the route-guide selector and course-notice
// picker on the park course and share pages, and the in-place course preview
// card and its map on the park page, plus the course map's jump-to controls
// (#1447) and the page headers' "Create challenge" on /social. Measured at
// 2718 KB locally on the combined branch (CI measures about 3 KB higher, as
// both PRs found). Same 6 KB of cover (decisions § 2470).
// Raised for the web minor/patch dependency bumps (PR #1475: maplibre-gl
// 6.18, zip.js 2.25, fit-file-parser 6.2.9), consolidated with three other
// dependency PRs. No source change: the same tree measured 2722 KB locally
// after the bump, 4 KB over the 2718 above, and CI measured 2728 on #1475
// alone, the same ~3 KB gap. 2722 + 3 + the same 6 KB of cover.
// Raised for map-first Routes Explore and park courses (PR #1478, decisions
// § 2611 and § 2612). Route-level code only, no new dependency: the shared
// explore shell, view menu, map card, list card and empty view, the parks
// map and the park page's course map, and the explore_viewport and park_map
// helpers. Every module both trees share compiled to the same bytes and the
// largest chunk stayed 290 KB; the PR's code is new UI, not a duplicate.
// Measured 2746 KB locally on the branch merged with #1480; #1480's own final
// run measured 2728 against 2722 locally, so CI reads about 6 KB higher, not
// the 3 the note above assumed. 2746 + 6 + the same 6 KB of cover.
// Raised for the park effort review (PR #1491): the admin segment-effort
// panel and effort link, and the park course standing helper. Route-level
// code only, no new dependency. CI measured 2759 KB on the branch merged
// with main, whose svelte bump (#1499) alone measured 2752, and the largest
// chunk stayed 291 KB. 2759 + the same 6 KB of cover.
// Raised for the web minor/patch dependency bumps (PR #1501). No source
// change: CI measured 2752 KB on its base (#1499) and 2766 after the bump,
// and a local build of the branch read the same 2766. Almost all of the 14 KB
// is maplibre-gl 6.18 -> 6.19: its worker grew 147 -> 157 KB gzipped and its
// main module 296 -> 298 (the largest chunk, 291 -> 293). Holding Sentry back
// to 11.12 measured 2765, so the rest is the small bumps (marked, Sentry,
// SvelteKit). 2766 + the same 6 KB of cover. With #1491's park effort
// review merged in as well, the combined branch (PR #1497) cleared 2772 in CI.
// Raised for the operator signal-quality page and the segment-effort appeal
// decisions (PR #1504, decisions § 2650 and § 2669): the /admin/signal-quality
// route and its load and threshold helpers, and the appeal block in the admin
// segment-effort panel. Route-level code only, no dependency change in any
// package.json, and the largest chunk stayed 293 KB. CI measured 2780 KB on
// the branch (run 46579494410). 2780 + the same 6 KB of cover (decisions
// § 2470, amended 2026-12-01).
// Raised for the park rounds 2026-12-01c and d (PR #1536, twenty lanes):
// the light course preview on the park lists, the locale list and date-range
// formatting (formatList, Intl.ListFormat and formatRange), the labelValue
// and sentencePair templates, the componentLifetime() mount check, and the
// parks and Races & courses UX and accessibility fixes, merged with main's
// Coach chat change (#1539). Route-level code only: no apps/web dependency
// changed (the root package.json moved only the glob and minimatch override
// pins, which are build tooling), and the largest chunk stayed 293 KB. CI
// measured 2788 KB across 650 files on the branch merged with main (run
// 46902054340), against 2783 across 646 on main itself (run 46876262430);
// the entry plus the root layout node grew 81.42 -> 81.67 KB, so the shell
// is not what grew. 2788 + the same 6 KB of cover.
// Raised for PR #1557 (issue #1556): the Courses filters on /races (the
// any_time_courses facets, the Filters sheet's course groups and their
// active chips) and the parks map's count bubbles, anchors and state pick.
// Route-level code only, no dependency changed. CI measured 2795 KB on the
// branch (run 47535701087) against 2793 across 651 files on main (run
// 47524832762). 2795 + the same 6 KB of cover (decisions § 2877).
// Raised for the shared action menu (PR #1562, issue #1561, decisions
// § 2880): ActionMenu.svelte and its pure helper, and the dashboard, History
// and plan Export menus moved onto it with a description per row. Route-level
// code only, no dependency change. CI measured 2795 KB across 652 files on the
// branch (job 145742279701) against 2793 on main, so this PR adds 2 KB.
// 2793 + 2 + the same 6 KB of cover = 2801, the value PR #1557 also
// lands on independently in its own entry, so the two merge to one number:
// with both on main the measure is about 2797, leaving 4 KB of cover.
// Raised for search-engine readiness (PR #1591, issue #1590, decisions
// § 2896): the /running/[slug] landing route and its three markdown drafts,
// a +page.ts each for the four legal pages so they prerender, the
// MobileApplication JSON-LD on the landing page and the share-fallback
// release in the client hook. Route-level code only, no dependency change,
// and the largest chunk stayed 296 KB. CI measured 2802 KB across 663 files
// on the branch (run 48234973393) against 2794 across 657 on its base (run
// 48225785947), so this PR adds 8 KB; main has since moved to 2796 (run
// 48249820056). 2796 + 8 + the same 6 KB of cover.
// Raised for park collections on the web (issue #1586 S4, decisions § 2901):
// the /collections list and /collections/[slug] checklist routes, the
// CollectionsStrip on Races & courses, ParkPartOf under a park's and a
// course's name, the tick on park cards and Explore pins, and the
// park_collections helper. Route-level code only, no dependency change, and
// the largest chunk stayed 296 KB. A local build measured 2815 KB across 670
// files on the branch against the 2804 its base's entry above records, so
// this slice adds about 11 KB. 2815 + the same 6 KB of cover.
// Raised for the course time line and the web start note (PR #1604, issue
// #1584, decisions § 2922 and § 2923): RunCourseTimeLine on run detail with
// its pending, never-started and could-not-check states and Retry, the
// scorer reporting whether its pass held, and RecordInAppNote with the store
// links under a course's start sentence. Route-level code only, no dependency
// change, and the largest chunk stayed 296 KB. CI measured 2823 KB across 672
// files on the branch (run 48801062601). 2823 + the same 6 KB of cover.
// Raised for the tool maps on the shared parts (PR #1613, issue #1558,
// decisions § 2960 to § 2972): the shared whole-view control
// (map_whole_view) on the park courses map, the live event hub, the course
// lines editor and the 3D course preview, the live tracker's cards in
// MapSheet, and searchOpening on Explore. Route-level code only, no dependency
// change; the largest chunk reads 297 KB against 296. CI measured 2838 KB
// across 675 files on the branch (run 49125408544) against 2832 across 672 on
// main (run 49022494582), so this PR adds 6 KB. 2838 + the same 6 KB of cover.
// Raised for Near you, the board prompt and event reports (PR #1616, issues
// #1596 and #1588, decisions § 2973 to § 2976): NearYouSection on the
// first-run dashboard and the empty feed, NearYouWeekRow on Today, the board
// prompt on run detail and the event report action. Route-level code only, no
// dependency change; the largest chunk stayed 297 KB. CI measured 2845 KB
// across 676 files on the branch (run 49145899235) against 2838 across 675 on
// main, so this PR adds 7 KB. 2845 + the same 6 KB of cover.
// Raised for posted group runs and the folded round (PR #1626, issues #1623,
// #1628, #1629, #1630, #1631 and PR #1617's round, decisions § 2978 to
// § 2993): the /group-runs/new form over MapPointPicker (the privacy zone
// picker's map, extracted), the /events/[id] run page, the Courses view's Load
// more, the park ticks read, the map control stack's round Whole course, the
// reader's-place accuracy ring and the step-back week line. Route-level code
// only, no dependency change; the largest chunk reads 299 KB against 297. CI
// measured 2855 KB on the branch (run 49424138609) against the 2845 the entry
// above records, so this PR adds about 10 KB. 2855 + the same 6 KB of cover.
// Raised for Explore under the Routes tab (PR #1643, issue #1642, decisions
// § 3026): the run surface's header and RoutesViewNav on /explore, the
// template's headed layout and the card rows. Route-level code only, no
// dependency change; the largest chunk reads 299 KB. CI measured 2862 KB
// across 688 files on the branch (run 50181730540), 1 KB over the ceiling;
// main's own figure was not read for this entry. 2862 + the same 6 KB of cover.
// Raised for the Claude connector PR (#1651, issues #1650 and #1652,
// decisions § 3052): the /oauth/consent page and the Connected apps card with
// their consent helpers, the follow-along runner's pacing, resume, check-in
// prompt and round headings on /sessions/[id], the session editor's rounds and
// rests, the discipline MET tables, and the privacy page's connector section.
// Route-level code only, no dependency change; the largest chunk stayed 297 KB
// locally. CI measured 2881 KB on the branch (run 50434950965) against 2863
// across 688 files on main (run 50245871577). Locally, against origin/main
// f6d9b6acde with the CI build's placeholder env, 2858 -> 2874 KB (688 -> 693
// files), 17.6 KB exact by the client manifest: /sessions/[id] +3.0, the
// /oauth/consent node 2.3, /privacy +1.7, the English oauth and sessions
// parts +2.3, the consent helpers 1.2, SessionPlanEditor +1.0 with its
// stylesheet, /settings/integrations +0.8, exercise_calories +0.6, the data
// chunk +0.6, health-data-notice +0.6. One import was a real cost and was
// fixed rather than paid for: the auth store reached session_resume_store.ts
// to clear the runner's record on sign-out, which put the resume parser and
// the pacing engine in the shell (267.1 -> 270.3 KB exact; 268.3 after the
// clear moved to social/session_resume_key.ts, and
// shell_import_graph_guard.test.ts now names the chain). The total does not
// show it, because the same bytes are now their own chunk (2874 -> 2875, one
// more file). 2881 + 1 + the same 6 KB of cover.
// Raised again 2888 -> 2899 on the same PR: CI measured 2893 KB across the
// merge ref (run 50444216612) once the branch carried the cookie card's
// reserved end-of-page height and main's later work (battery drain, #1649);
// the largest chunk stayed 299 KB, no dependency changed. 2893 + the same 6 KB
// of cover.
// Raised for park courses on events and posted group runs (PR #1641, issues
// #1627 and the round's lanes): EventParkCoursePicker in the event editor and
// the group run form, EventParkCourse on the event and run pages,
// ParkCourseGroupRuns on a course page, and their read helpers in data.ts.
// Route-level code only, no dependency change; the largest chunk reads 299 KB.
// CI measured 2905 KB across 697 files on the branch (run 50494559200)
// against 2893 across 694 on main (run 50491071946). Locally, against
// origin/main 6794163e54 with the CI build's placeholder env, 2888 -> 2899 KB,
// 11.0 KB exact by the client manifest: the three new components 9.4 with
// 1.7 of stylesheet, the data chunk +0.7, localized.svelte +0.5 and the
// English core in the store chunk +0.3, less EventMeetPoint's 1.6, which is
// no longer a chunk of its own. Each new component is already its own
// chunk, loaded only by the routes that show it, so there was no shell or
// shared-chunk import to move. 2905 + the same 6 KB of cover.
// Raised for the Strava archive import and export rework (PR #1639): the
// multilingual activity-type table (strava_activity_kind.ts), the export CSV
// reader that replaced strava-zip-header/-date, StravaImportResult, the
// restore card now on /settings/integrations, and the new
// /settings/account/data page with runs_csv and the backup writer changes.
// Route-level code only, no dependency change; the largest chunk reads 299 KB.
// Locally, against origin/main 6794163e54 with the CI build's placeholder env,
// 2893 KB across 694 files -> 2912 across 697 (CI read 2912 on run
// 50498558548), 17.5 KB exact by the client manifest: the integrations route
// +10.4, the shared chunks +7.8 (the archive reader, activity table and
// backup modules the integrations and data pages share), the data page 6.4
// with 0.5 of stylesheet, less the account page's 7.2 that moved there.
// Every chunk the code budget sums is a chunk a reader may download, so a
// lazy import would not lower it, and nothing new reached the shell.
// Stacked on #1641's 2911 after origin/main 95e9990b0e was merged in: a local
// build of the merged tree reads 2923 KB across 700 files, largest chunk
// 299 KB. 2923 + the same 6 KB of cover.
// Raised for the Claude connector fixes (PR #1674, issue #1672): the cards for
// plan changes and whole plans a connected app drafted (PlanAppChanges,
// PlanDraftsFromApps and their helpers), the water queue, the workout step
// form, goals on the account, the connect guide and the access list shared by
// the consent page and the Connected apps card. Route-level code only, no
// dependency change; the largest chunk reads 299 KB on both sides. Locally,
// with a placeholder env, origin/main a565140df3 -> this branch: 2926 KB
// across 700 files -> 2946 across 706; summed per file, chunks +30.0 (some of
// it catalogue parts, which this budget leaves out), route nodes +6.2,
// stylesheets +0.6, entry +0.1. 2946 + the same 6 KB of cover.
// Raised for the connected-app foundations (PR #1685, issue #1684): editing a
// saved gym routine, sessions that carry their own steps, and the policy text
// for what a connected app may do. Route-level code only, no dependency change;
// the largest chunk reads 301 KB. CI measured 2952 KB across 706 files on main
// (run 51137150919), with no cover left, and 2965 across 709 on the branch (run
// 51149765853). Per page, against the web@1.44.0 build: the routine editor
// +2.2, its edit page +1.6 (new), the Privacy Policy +2.2, the health-data
// notice +0.7, the data chunk +0.5, the session page +0.4, the routine page
// +0.2; the rest is spread over shared chunks. 2965 + the same 6 KB of cover.
// Raised for food-first Nutrition and the session player (PR #1698, issues
// #1694 and #1689). Route-level code only, no dependency change, nothing
// duplicated; the largest chunk reads 301 KB on both sides. CI measured 2965 KB
// across 709 files on main and 2982 across 710 on the branch (run 51194592092);
// a local build of each reads the same. By the client manifest, 18.0 KB exact:
// the session page and its player +5.7, /nutrition +3.7, the session plan form
// +2.2, the Log food panel +2.1, the step labels +0.3; the rest is spread over
// shared chunks. 2982 + the same 6 KB of cover.
// Raised for connected-app levels, Recently deleted and Waiting for you (PR
// #1700, issue #1684). Route-level code only, no dependency change; the
// largest chunk reads 299 KB on both sides. Local builds of each: 2976 KB
// across 709 files on main (7d2cc45ea2) and 3002 across 720 on the branch,
// which also carries that PR's session, routine and park work. Of the 26, 14
// came with levels, Recently deleted and the recap's error page. The rest is
// the Waiting for you page (6.0 KB exact, counted as 7), the choice of delete
// on four pages, and the notices for a gym or food read that failed.
// 3002 + the same 6 KB of cover.
// Then runs in Recently deleted, and the review fixes, in the same PR: 3009
// across 722 files, the largest chunk still 299 KB and no dependency change.
// The 7 were not split by feature. CI reads the same build as 3016 (run
// 51500127070): the local figures above come from a Mac, whose gzip packs it
// 7 KB tighter, so take the ceiling from CI. 3016 + 6.
// Raised for session repeats on the edit form, run edit requests from a
// connected app and the quiet streets option (PRs #1705 and #1706). Route-level
// code only, no dependency change; the largest chunk still reads 299 KB. Local
// builds of each: 3009 KB across 722 files before them and 3018 across 723
// after. With the same 7 KB between this Mac and CI, 3025 + 6. The growth was
// not split by feature.
// Raised for exercise demonstrations in the session player (PR #1716, issue
// #1692). No dependency change; the largest chunk reads 301 KB on both sides.
// CI measured 3026 KB across 723 files on main (run 51668840693) and 3034
// across 724 on the branch (run 51721605045). The one new file is the lazily
// loaded drawings; the 8 KB was not split between it and the figure, matcher
// and gate the player loads. 3034 + the same 6 KB of cover.
// Raised for seven more exercise demonstrations and the two redrawn ones
// (PR #1718, issue #1692). No dependency change and no new file; the largest
// chunk still reads 301 KB. A Linux build of the branch reads 3037 KB across
// 724 files against CI's 3034 before it; the 3 KB is the lazily loaded
// drawings and how-to text. 3037 + the same 6 KB of cover.
// Raised for the focus hand-off on about 100 self-removing buttons, the Strava
// disconnect and wait wording, the mileage gaps and the closure source link
// (PR #1725). No dependency change; the largest chunk reads 299 KB on both
// sides. Local builds of each on a Mac: 3032 KB on main (3374c48b66) and 3043
// on the branch, three small helper chunks more. No chunk grew by more than
// 0.6 KB. CI has not built the branch yet: with the 7 KB between a Mac and CI
// noted above, 3050 + the same 6 KB of cover.
// Lowered to 3013 when the Learn guides' source text left the client (PR
// #1725, decisions § 3395). `learn/guides.ts` imported all 63 guide files a
// second time as raw text to count words for "2 min read"; the count now runs
// in the build and the client gets one number per guide. Local builds of each
// on a Mac: 3052 KB across 727 files -> 2976 across the same 727, all of it one
// chunk, the one every /learn page loads (157 -> 81 KB). CI has not built it
// yet: 2976 + the 7 KB between a Mac and CI noted above + 30 KB of cover.
// The cover is wider than the usual 6 because this PR still has rounds of
// small fixes to land; the other 43 KB is not kept as room for the next dep.
// Raised for PR #1727, merged into PR #1725: photo links, failed-read notices,
// form labels and the import fixes. No dependency change; the largest chunk
// still reads 299 KB. Local builds on a Mac: 3007 KB before the merge, 3011
// after. 3011 + the 7 KB between a Mac and CI + the usual 6 KB of cover, which
// is still 19 KB under main's 3043.
// Raised for PR #1728: a message and a Retry where a failed read used to show
// nothing, focus kept on about 60 more buttons, and the layouts that load a page
// again when only its address changes. No dependency change; the largest chunk
// reads 301 KB. A Linux build of the branch reads 3026 KB across 752 files. Five
// of those KB are the five new layouts, about 240 bytes each, since every file is
// rounded up to 1 KB. The second half of the PR brought it
// to 3030, and a third 3034. Then failed-read notices on seven admin pages, the
// club lists, the gear page and race control, live results polling, and the
// lap check on restore: about 720 net lines in 47 files, five of them new. No
// dependency change and the largest chunk still reads 301 KB. A Linux build reads
// 3039 KB across 761 files. Thirty more lanes after that (the sign-in that
// cannot be refreshed, refund terms sent with Register, the live board's
// changes-only read, import and Strava repairs, gym save marks) bring it to 3079,
// again with no dependency change and the same 301 KB largest chunk. CI has not
// built it yet: 3079 + the usual 6 KB of cover.
// Raised for PR #1760 on top of PR #1761: a session stopped for now and picked up
// again, the web session voice, failed reads that say so on the live, share,
// profile and Coach pages, map buttons laid out in the visible map, import counts
// and a Coach answer that is not charged twice. Route-level code only, no
// dependency added (the glob and minimatch pins moved, both build-time); the
// largest chunk reads 266 KB on both sides. CI measured 3058 KB before #1761 and
// 3066 after it. A Mac build reads 3081 KB across 778 files for this PR alone
// and 3090 merged. 3090 + the 7 KB between a Mac and CI noted above + the usual
// 6 KB of cover.
// Measured again for PR #1767, a new unit and not a raise: the files' bytes are
// now added before rounding. Rounding each of 784 files up to a whole KB first
// added about 430 KB nobody downloads, so the old 3103 and every figure above
// are in the old unit. A Linux build reads 2676 KB. 2676 + the same 13 KB of
// cover the last entry had.
export const MAX_CODE_KB = 2689;
// MAX_CORE_CATALOGUE_KB is 19 since five PRs were folded into #1720: CI read
// the ja core at 18 KB (17,451 bytes gzipped; main reads 17,219, which rounds
// to the old ceiling of 17 with no cover left). Fourteen keys joined core, each
// by the plugin's own rule that a key a second area renders is core's: eight
// nutrient and meal labels the Waiting for you page now shows for a food
// request beside /nutrition, `runDetail.distance` and `runPhotos.heading` for
// a run request, three `landing.source*` lines the landing page shares with
// the import pages, and the Strava outage line the connect error module shares
// with /settings/integrations. Each set is two areas and too small to be a
// group. ~10% over 17 KB measured, the per-catalogue convention (decisions
// § 2109, § 2410, § 2950, § 3310).
// MAX_CORE_CATALOGUE_KB is 20 since `notificationBell.planAdjustmentReverted`
// (decisions § 3661): the bell renders on every signed-in page, so its sentence
// is core's, and it took the ja core from just under 19 KB to 19,460 bytes, 4
// over. The coach load warnings of the same round are not in core: the plan and
// conversation pages share them as a group.
export const MAX_CORE_CATALOGUE_KB = 20;
export const MAX_AREA_CATALOGUE_KB = 14;
export const MAX_LARGEST_CHUNK_KB = 350;
export const MAX_ASSET_KB = 100;

/// Assets already over MAX_ASSET_KB, named one at a time with the ceiling each
/// is allowed and why. Vite content-hashes emitted assets, so the pattern skips
/// the hash segment — a font version bump keeps the same exemption, a font that
/// GROWS past `maxKb` does not.
///
/// An exemption that matches no emitted file fails the guard, and so does one
/// whose file now fits under MAX_ASSET_KB: a list of exemptions that has
/// stopped describing the build is cover for nothing.
/**
 * @typedef {{ pattern: RegExp, maxKb: number, why: string }} AssetExemption
 * @type {readonly AssetExemption[]}
 */
export const ASSET_EXEMPTIONS = [];

/// The manifest keys a catalogue part by the virtual id the i18n plugin serves
/// it under: `virtual:i18n-catalogue/<tag>/<part>`. `pt-BR` carries a hyphen
/// and no part a slash, so each is everything between two slashes.
export const CATALOGUE_SOURCE = /^virtual:i18n-catalogue\/([^/]+)\/([^/]+)$/;

/// The part every locale has and every reader downloads.
export const CORE_PART = 'core';

/**
 * @typedef {{ file?: string }} ManifestEntry
 * @typedef {{ path: string, kb: number, bytes?: number }} EmittedFile
 * @typedef {{ budget: string, message: string }} BudgetError
 */

/// The first `"key":value` property of an emitted catalogue part, exactly as
/// the minifier wrote it. Keys are dotted, so always quoted; a value may come
/// out in any of the three JS quote styles.
export const SENTINEL_PROPERTY =
	/"(?:[^"\\\n]|\\.)+":(?:"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|`(?:[^`\\]|\\.)*`)/;

/** @param {string} text */
export function catalogueSentinel(text) {
	return SENTINEL_PROPERTY.exec(text)?.[0] ?? null;
}

/// `<tag>/<part>` -> emitted file, both as the manifest spells them.
/**
 * @param {Record<string, ManifestEntry>} manifest
 * @returns {Map<string, string>}
 */
export function catalogueChunks(manifest) {
	/** @type {Map<string, string>} */
	const out = new Map();
	for (const [source, entry] of Object.entries(manifest)) {
		const m = CATALOGUE_SOURCE.exec(source);
		if (!m || !entry?.file) continue;
		out.set(`${m[1]}/${m[2]}`, entry.file);
	}
	return out;
}

/// Code only a reader who opted in may download. `source` is the module's
/// manifest key; `marker` is a string its code keeps through the minifier.
export const CONSENT_ONLY_MODULE = {
	source: 'src/lib/sentry/client_sdk.ts',
	marker: 'sentry.javascript',
};

/// The Sentry SDK must sit behind its own `import()`: a static import, or the
/// bundler folding it into a shared chunk, sends ~56 KB to every reader before
/// they consent, with every size ceiling still green because the sum does not
/// move (decisions § 3410). Follows the static imports of every other entry
/// and reports each chunk on the way that carries the marker.
/**
 * @param {Record<string, ManifestEntry & { imports?: string[], isEntry?: boolean, isDynamicEntry?: boolean }>} manifest
 * @param {(file: string) => string} read
 * @param {{ source: string, marker: string }} [module]
 * @returns {string[]}
 */
export function consentLeaks(manifest, read, module = CONSENT_ONLY_MODULE) {
	/** @param {string[]} roots */
	const carriers = (roots) => {
		/** @type {Set<string>} */
		const seen = new Set();
		const queue = [...roots];
		for (let key = queue.pop(); key !== undefined; key = queue.pop()) {
			if (seen.has(key) || !manifest[key]) continue;
			seen.add(key);
			queue.push(...(manifest[key].imports ?? []));
		}
		return [...new Set([...seen].map((key) => manifest[key].file))]
			.filter((file) => file?.endsWith('.js') && read(file).includes(module.marker))
			.sort();
	};
	if (!manifest[module.source]?.isDynamicEntry) {
		return [
			`${module.source} is not a dynamically imported chunk in the client manifest, so the ` +
				`error-reporting SDK is either downloaded before consent or never. Import it with ` +
				`import() from apps/web/src/hooks.client.ts only (decisions § 3410).`,
		];
	}
	if (carriers([module.source]).length === 0) {
		return [
			`no chunk of ${module.source} carries ${JSON.stringify(module.marker)}, so this check can no ` +
				`longer see the SDK. Set CONSENT_ONLY_MODULE.marker in scripts/check_web_bundle_budget.mjs ` +
				`to a string the SDK still ships.`,
		];
	}
	const others = Object.keys(manifest).filter(
		(key) => key !== module.source && (manifest[key].isEntry || manifest[key].isDynamicEntry),
	);
	return carriers(others).map(
		(file) =>
			`${file} carries the error-reporting SDK and is downloaded without consent. Only ` +
			`${module.source} may import it, and only through import() (decisions § 3410).`,
	);
}

/** @param {string} dir */
export function localeTags(dir) {
	return readdirSync(dir)
		.filter((f) => f.endsWith('.ts') && !f.endsWith('.test.ts'))
		.map((f) => f.slice(0, -3))
		.sort();
}

/// True for a file the CODE budget measures. Everything else the build emits —
/// fonts, images, prerendered HTML, the manifest — is an asset.
/** @param {string} path */
export function isCodeFile(path) {
	return path.endsWith('.js') || path.endsWith('.css');
}

/// EVERY emitted file, path relative to the build root and posix-spelled so it
/// compares against a manifest entry directly. The walk used to skip anything
/// that was not JS or CSS, which is how a 3866 KB font sat outside all three
/// ceilings; classification is checkBudgets' job, not the walk's.
/**
 * @param {string} root
 * @returns {EmittedFile[]}
 */
export function collectEmitted(root) {
	/** @type {EmittedFile[]} */
	const out = [];
	/** @param {string} dir */
	const walk = (dir) => {
		// Types come off the directory entry rather than a separate stat: a
		// stat-then-read pair is a check the read cannot rely on, and the build
		// output this walks is written by a concurrent vite process.
		const entries = readdirSync(dir, { withFileTypes: true });
		entries.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
		for (const entry of entries) {
			const abs = join(dir, entry.name);
			if (entry.isDirectory()) {
				walk(abs);
				continue;
			}
			const bytes = gzipSync(readFileSync(abs)).length;
			out.push({
				path: abs.slice(root.length + 1).split(sep).join('/'),
				kb: Math.ceil(bytes / 1024),
				bytes,
			});
		}
	};
	walk(root);
	return out;
}

/**
 * @param {{
 *   files: readonly EmittedFile[],
 *   catalogues: ReadonlyMap<string, string>,
 *   locales: readonly string[],
 *   maxCodeKb?: number,
 *   maxCoreCatalogueKb?: number,
 *   maxAreaCatalogueKb?: number,
 *   maxLargestChunkKb?: number,
 *   maxAssetKb?: number,
 *   assetExemptions?: readonly AssetExemption[],
 *   sentinels?: ReadonlyMap<string, string>,
 *   codeContains?: (path: string, needle: string) => boolean,
 * }} input
 */
export function checkBudgets({
	files,
	catalogues,
	locales,
	maxCodeKb = MAX_CODE_KB,
	maxCoreCatalogueKb = MAX_CORE_CATALOGUE_KB,
	maxAreaCatalogueKb = MAX_AREA_CATALOGUE_KB,
	maxLargestChunkKb = MAX_LARGEST_CHUNK_KB,
	maxAssetKb = MAX_ASSET_KB,
	assetExemptions = ASSET_EXEMPTIONS,
	sentinels = new Map(),
	codeContains = () => false,
}) {
	/** @type {BudgetError[]} */
	const errors = [];
	const byPath = new Map(files.map((f) => [f.path, f]));

	// Every ceiling below is an upper bound, so an empty walk satisfies all four
	// and the guard reports a passing build it never measured. That is the
	// § 775 shape pointed at this guard's own input: `collectEmitted` reading a
	// build directory vite wrote nothing into, or wrote somewhere else, is
	// indistinguishable from a bundle under budget. The classification errors
	// above only catch it while a catalogue is lazy, which is a property of the
	// i18n store rather than of this walk.
	if (files.length === 0) {
		errors.push({
			budget: 'classification',
			message:
				`the build directory holds no emitted files at all, so every ceiling below ` +
				`is satisfied by having measured nothing. Run a production build of apps/web ` +
				`first (\`npm run build --workspace=apps/web\`), and if one did run, this ` +
				`guard is walking the wrong directory.`,
		});
	}

	/** @type {{ locale: string, part: string, path: string, kb: number }[]} */
	const catalogueFiles = [];
	for (const [id, path] of [...catalogues].sort()) {
		const [locale, part] = id.split('/');
		const emitted = byPath.get(path);
		if (!emitted) {
			errors.push({
				budget: 'classification',
				message:
					`the client manifest maps catalogue ${id} to ${path}, which the build ` +
					`does not contain. The budget cannot tell code from translation, so no ` +
					`ceiling below means anything.`,
			});
			continue;
		}
		catalogueFiles.push({ locale, part, path, kb: emitted.kb });
	}

	// Every locale ships the same parts, so the grid is locales x (every part
	// any locale was seen with, plus core). Exactly one cell may be missing from
	// the manifest — the default locale's core, bundled into the store chunk —
	// and anything else missing is a part that has merged into a shared chunk.
	const parts = [...new Set([CORE_PART, ...[...catalogues.keys()].map((id) => id.split('/')[1])])].sort();
	/** @type {string[]} */
	const staticParts = [];
	for (const locale of locales) {
		for (const part of parts) if (!catalogues.has(`${locale}/${part}`)) staticParts.push(`${locale}/${part}`);
	}
	if (staticParts.length !== 1 || !staticParts[0].endsWith(`/${CORE_PART}`)) {
		errors.push({
			budget: 'classification',
			message:
				`expected exactly one statically-bundled catalogue part, a core (the ` +
				`synchronous fallback every reader downloads); found ${staticParts.length}` +
				`${staticParts.length ? ` — ${staticParts.join(', ')}` : ''}. The code ` +
				`ceiling is sized for one core inside it, so anything else here silently ` +
				`spends a budget meant for deps.`,
		});
	}

	const cataloguePaths = new Set(catalogueFiles.map((c) => c.path));
	const code = files.filter((f) => isCodeFile(f.path) && !cataloguePaths.has(f.path));
	const assets = files.filter((f) => !isCodeFile(f.path));
	if (files.length > 0 && code.length === 0) {
		errors.push({
			budget: 'classification',
			message:
				`the build emitted ${files.length} file(s) and not one of them is JS or CSS, ` +
				`so the code ceiling and the largest-chunk ceiling both measure an empty set. ` +
				`A SvelteKit build always emits both; this is a walk pointed at the wrong ` +
				`directory or a build that stopped before its client bundle.`,
		});
	}
	// Bytes are added first and rounded once. Rounding each file up to a whole KB
	// first charged about half a KB per file for nothing, and a change that took
	// 2.2 KB out of the build read as 2 KB more.
	const codeKb = Math.ceil(code.reduce((sum, f) => sum + (f.bytes ?? f.kb * 1024), 0) / 1024);
	const catalogueKb = catalogueFiles.reduce((sum, c) => sum + c.kb, 0);
	const largest = code.reduce(
		(best, f) => (f.kb > best.kb ? f : best),
		/** @type {EmittedFile} */ ({ path: '', kb: 0 }),
	);

	if (codeKb > maxCodeKb) {
		errors.push({
			budget: 'code',
			message:
				`code is ${codeKb} KB gzipped, over the ${maxCodeKb} KB ceiling by ` +
				`${codeKb - maxCodeKb} KB. This is every byte a reader downloads whatever ` +
				`language they read in, so a new locale cannot have caused it — look for a ` +
				`new dependency or a duplicated one. Largest code chunk: ${largest.path} ` +
				`(${largest.kb} KB). Trim it, or raise MAX_CODE_KB in ` +
				`scripts/check_web_bundle_budget.mjs with the measurement that justifies it.`,
		});
	}

	for (const c of catalogueFiles) {
		const isCore = c.part === CORE_PART;
		const ceiling = isCore ? maxCoreCatalogueKb : maxAreaCatalogueKb;
		if (c.kb <= ceiling) continue;
		errors.push({
			budget: 'catalogue',
			message:
				`the ${c.locale} ${isCore ? 'core catalogue' : `'${c.part}' area catalogue`} ` +
				`is ${c.kb} KB gzipped, over the ${ceiling} KB per-${isCore ? 'core' : 'area'} ` +
				`ceiling by ${c.kb - ceiling} KB (${c.path}). This ceiling is per part and ` +
				`never summed, so adding a language cannot trip it — either the key count ` +
				`grew for every locale, or this part carries something that is not ` +
				`translated text` +
				(isCore
					? `, or keys moved into core: a key reused on a route outside its ` +
						`area, or rendered by the root layout, is moved there by the split ` +
						`(apps/web/src/lib/i18n/areas.ts), which is correct and is still ` +
						`payload for every reader.`
					: `. A large area is a candidate to split along its sub-routes in areas.ts; ` +
						`a large derived group (a name with \`~\` or a leading \`_\`) is keys ` +
						`several routes share, placed by area_scan.ts.`),
		});
	}

	// A WHOLE catalogue in code is invisible to every check above: the parts
	// are all still lazy and in the manifest, and ~90 KB fits inside the code
	// ceiling's cover. It happened during the split itself — `englishBadge`
	// imports `locales/en.ts` for the share Lambda, and one client page calling
	// it put every English sentence back into a shared chunk. So each lazy part
	// contributes one of its own `"key":"value"` properties, verbatim as the
	// minifier wrote it, and no code chunk may contain one.
	/** @type {Map<string, string[]>} */
	const leaks = new Map();
	for (const [id, needle] of [...sentinels].sort()) {
		for (const f of code) {
			if (!codeContains(f.path, needle)) continue;
			const ids = leaks.get(f.path) ?? [];
			ids.push(id);
			leaks.set(f.path, ids);
		}
	}
	for (const [path, ids] of [...leaks].sort()) {
		errors.push({
			budget: 'catalogue-leak',
			message:
				`${path} carries the strings of ${ids.length} catalogue part(s) — ` +
				`${ids.slice(0, 6).join(', ')}${ids.length > 6 ? ', ...' : ''} — so text every ` +
				`reader was meant to fetch lazily, or not at all, is inside the code bundle. ` +
				`(A translation identical to English matches too, so the locale named may be ` +
				`the wrong one; the leak is not.) Usually app code importing ` +
				`apps/web/src/lib/i18n/locales/<tag>.ts or i18n/catalogues.ts where the ` +
				`client can reach it; resolve the string through m() instead (decisions § 1802).`,
		});
	}

	if (largest.kb > maxLargestChunkKb) {
		errors.push({
			budget: 'largest-chunk',
			message:
				`the largest single code chunk is ${largest.kb} KB gzipped, over the ` +
				`${maxLargestChunkKb} KB ceiling by ${largest.kb - maxLargestChunkKb} KB ` +
				`(${largest.path}). Split it behind a dynamic import, or raise ` +
				`MAX_LARGEST_CHUNK_KB in scripts/check_web_bundle_budget.mjs.`,
		});
	}

	/** @type {Set<AssetExemption>} */
	const usedExemptions = new Set();
	for (const asset of assets) {
		const exemption = assetExemptions.find((e) => e.pattern.test(asset.path));
		if (!exemption) {
			if (asset.kb <= maxAssetKb) continue;
			errors.push({
				budget: 'asset',
				message:
					`${asset.path} is ${asset.kb} KB gzipped, over the ${maxAssetKb} KB ` +
					`per-asset ceiling by ${asset.kb - maxAssetKb} KB. This ceiling is per ` +
					`emitted file and never summed, so adding a page or an icon cannot trip ` +
					`it — one file got big. Shrink it (subset the font, re-encode the image, ` +
					`stop inlining data into the prerendered page), or name it in ` +
					`ASSET_EXEMPTIONS in scripts/check_web_bundle_budget.mjs with the ` +
					`measurement and the reason.`,
			});
			continue;
		}
		usedExemptions.add(exemption);
		if (asset.kb <= maxAssetKb) {
			errors.push({
				budget: 'asset-exemption',
				message:
					`${asset.path} is ${asset.kb} KB gzipped, which is under the ${maxAssetKb} KB ` +
					`ceiling every other asset is held to — it no longer needs the exemption ` +
					`carrying it. Delete that entry from ASSET_EXEMPTIONS in ` +
					`scripts/check_web_bundle_budget.mjs.`,
			});
			continue;
		}
		if (asset.kb > exemption.maxKb) {
			errors.push({
				budget: 'asset-exemption',
				message:
					`${asset.path} is ${asset.kb} KB gzipped, over its own ${exemption.maxKb} KB ` +
					`exemption ceiling by ${asset.kb - exemption.maxKb} KB. It is exempt from the ` +
					`${maxAssetKb} KB asset ceiling because ${exemption.why} — exempt from growing, ` +
					`it is not.`,
			});
		}
	}
	for (const exemption of assetExemptions) {
		if (usedExemptions.has(exemption)) continue;
		errors.push({
			budget: 'asset-exemption',
			message:
				`ASSET_EXEMPTIONS carries an entry for ${exemption.pattern} and the build emits ` +
				`no such file. An exemption that matches nothing is cover for nothing — the ` +
				`asset was removed or renamed. Delete the entry or correct its pattern.`,
		});
	}

	const largestAsset = assets.reduce(
		(best, f) => (f.kb > best.kb ? f : best),
		/** @type {EmittedFile} */ ({ path: '', kb: 0 }),
	);

	return {
		errors,
		summary: {
			codeKb,
			catalogueKb,
			catalogueFiles,
			largest,
			largestAsset,
			assetKb: assets.reduce((sum, f) => sum + f.kb, 0),
			assetFileCount: assets.length,
			fileCount: files.length,
			codeFileCount: code.length,
			largestCore: largestOf(catalogueFiles.filter((c) => c.part === CORE_PART)),
			largestArea: largestOf(catalogueFiles.filter((c) => c.part !== CORE_PART)),
			maxCodeKb,
			maxCoreCatalogueKb,
			maxAreaCatalogueKb,
			maxLargestChunkKb,
			maxAssetKb,
		},
	};
}

/**
 * @param {readonly { locale: string, part: string, path: string, kb: number }[]} parts
 */
function largestOf(parts) {
	return parts.reduce((best, c) => (c.kb > best.kb ? c : best), {
		locale: '—',
		part: '—',
		path: '',
		kb: 0,
	});
}

/** @param {ReturnType<typeof checkBudgets>['summary']} s */
export function renderSummary(s) {
	const cores = s.catalogueFiles.filter((c) => c.part === CORE_PART);
	return [
		'## Web bundle budget',
		'',
		'| Budget | Measured | Ceiling |',
		'|---|---|---|',
		`| Code (every reader, any language) | ${s.codeKb} KB across ${s.codeFileCount} files | ${s.maxCodeKb} KB |`,
		`| Largest single code chunk | ${s.largest.kb} KB | ${s.maxLargestChunkKb} KB |`,
		`| Largest core catalogue (${s.largestCore.locale}) | ${s.largestCore.kb} KB | ${s.maxCoreCatalogueKb} KB, per core |`,
		`| Largest area catalogue (${s.largestArea.locale}/${s.largestArea.part}) | ${s.largestArea.kb} KB | ${s.maxAreaCatalogueKb} KB, per area |`,
		`| Largest single asset (font / image / prerendered page) | ${s.largestAsset.kb} KB | ${s.maxAssetKb} KB, per asset |`,
		'',
		`Catalogues are ungated in total (${s.catalogueKb} KB across ${s.catalogueFiles.length} parts; a reader fetches one core and the areas they open). Cores: ` +
			cores.map((c) => `${c.locale} ${c.kb} KB`).join(', ') + '.',
		'',
		`Assets are ungated in total too (${s.assetKb} KB across ${s.assetFileCount}, a reader loads one page and one icon).`,
		'',
		`Largest code chunk: \`${s.largest.path}\``,
		`Largest asset: \`${s.largestAsset.path}\``,
	].join('\n');
}

function main() {
	for (const [what, path] of [
		['build output', BUILD_DIR],
		['vite client manifest', CLIENT_MANIFEST],
	]) {
		if (existsSync(path)) continue;
		console.error(
			`::error::No ${what} at ${path}. Run a production build of apps/web first ` +
				`(\`npm run build --workspace=apps/web\`).`,
		);
		process.exit(1);
	}

	const files = collectEmitted(BUILD_DIR);
	const manifest = JSON.parse(readFileSync(CLIENT_MANIFEST, 'utf8'));
	const catalogues = catalogueChunks(manifest);
	const locales = localeTags(LOCALES_DIR);
	/** @type {Map<string, string>} */
	const sentinels = new Map();
	for (const [id, path] of catalogues) {
		const abs = join(BUILD_DIR, path);
		if (!existsSync(abs)) continue;
		const needle = catalogueSentinel(readFileSync(abs, 'utf8'));
		if (needle) sentinels.set(id, needle);
	}
	/** @type {Map<string, string>} */
	const texts = new Map();
	/** @param {string} path @param {string} needle */
	const codeContains = (path, needle) => {
		let text = texts.get(path);
		if (text === undefined) texts.set(path, (text = readFileSync(join(BUILD_DIR, path), 'utf8')));
		return text.includes(needle);
	};
	const { errors, summary } = checkBudgets({ files, catalogues, locales, sentinels, codeContains });
	for (const message of consentLeaks(manifest, (file) => readFileSync(join(BUILD_DIR, file), 'utf8'))) {
		errors.push({ budget: 'consent', message });
	}

	console.log(
		`Code (every reader, any language): ${summary.codeKb} KB across ` +
			`${summary.codeFileCount} files (ceiling ${summary.maxCodeKb} KB)`,
	);
	console.log(
		`Largest code chunk:                ${summary.largest.kb} KB — ` +
			`${summary.largest.path} (ceiling ${summary.maxLargestChunkKb} KB)`,
	);
	for (const c of summary.catalogueFiles) {
		if (c.part !== CORE_PART) continue;
		console.log(
			`Core catalogue ${c.locale.padEnd(19)} ${c.kb} KB (ceiling ` +
				`${summary.maxCoreCatalogueKb} KB, per core — never summed)`,
		);
	}
	const area = summary.largestArea;
	console.log(
		`Largest area catalogue:            ${area.kb} KB — ${area.locale}/${area.part} ` +
			`(ceiling ${summary.maxAreaCatalogueKb} KB, per area — never summed; ` +
			`${summary.catalogueFiles.length} parts, ${summary.catalogueKb} KB in total)`,
	);
	console.log(
		`Largest asset:                     ${summary.largestAsset.kb} KB — ` +
			`${summary.largestAsset.path} (ceiling ${summary.maxAssetKb} KB per asset, ` +
			`never summed; ${summary.assetFileCount} assets, ${summary.assetKb} KB in total)`,
	);
	if (process.env.GITHUB_STEP_SUMMARY) {
		appendFileSync(process.env.GITHUB_STEP_SUMMARY, `${renderSummary(summary)}\n`);
	}

	if (errors.length) {
		for (const e of errors) console.error(`::error::[${e.budget}] ${e.message}`);
		process.exit(1);
	}
	console.log(
		`Web bundle budget passed: code ${summary.codeKb}/${summary.maxCodeKb} KB, ` +
			`largest code chunk ${summary.largest.kb}/${summary.maxLargestChunkKb} KB, ` +
			`${summary.catalogueFiles.length} catalogue parts each under their ceiling ` +
			`(core ${summary.maxCoreCatalogueKb} KB, area ${summary.maxAreaCatalogueKb} KB), ` +
			`${summary.assetFileCount} assets each under ${summary.maxAssetKb} KB or a named exemption.`,
	);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) main();
