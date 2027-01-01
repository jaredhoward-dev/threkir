import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { SUPPORTED_LOCALES, type Locale } from './locale';
import { CATALOGUE_LOADERS } from './catalogues';

// A control a person reads on one platform and is told about on the other must
// carry the same words on both, in every locale: the phone's switch read
// "Mostrar-me a corredores por perto" while web's help text told the same
// person to turn on "Mostrar-me em Corredores por perto". Each pair is a web
// key and the ARB key that names the same thing.

const HERE = dirname(fileURLToPath(import.meta.url));
const L10N = resolve(HERE, '../../../../mobile_android/lib/l10n');

const PAIRS: [web: string, arb: string][] = [
	['socialNearby.heading', 'peopleNearbyHeader'],
	['prefs.discoverableNearby', 'prefsDiscoverableNearby'],
	// Health-data consent: the statement a runner agrees to and the withdrawal
	// they confirm read the same on both (decisions § 2514).
	['onboarding.healthConsent', 'setupHealthConsent'],
	['prefs.withdrawConsentMessage', 'bodyMetricsWithdrawBody'],
	['nutrition.targets.metricsHint', 'nutritionTargetsMetricsHint'],
	['nutrition.targets.emptyBody', 'nutritionTargetsEmptyBody'],
	// The estimate mark, water and saved meals read the same in the Nutrition
	// tab on both (decisions § 3251).
	['nutrition.estimate', 'nutritionEstimate'],
	['nutrition.estimateHint', 'nutritionEstimateHint'],
	['nutrition.water', 'nutritionWater'],
	['nutrition.waterAdd', 'nutritionWaterAdd'],
	['nutrition.waterRemove', 'nutritionWaterRemove'],
	['nutrition.waterGoalReached', 'nutritionWaterGoalReached'],
	['nutrition.addUsual', 'nutritionAddUsual'],
	['nutrition.saveAsMeal', 'nutritionMealSaveAsMeal'],
	['nutrition.saveAsMealTitle', 'nutritionSaveAsMealTitle'],
	['nutrition.saveTemplate', 'nutritionSaveTemplate'],
	['nutrition.templateSaved', 'nutritionTemplateSaved'],
	// A meal kept to log again is a saved meal on both, never a template, and
	// the add-food button and failed-water toast match (decisions § 3374).
	['nutrition.templateName', 'nutritionTemplateName'],
	['nutrition.templateSaveFailed', 'nutritionTemplateSaveFailed'],
	['nutrition.deleteTemplateTitle', 'nutritionDeleteTemplateTitle'],
	['nutrition.deleteTemplateMessage', 'nutritionDeleteTemplateMessage'],
	['nutrition.deleteTemplateFailed', 'nutritionTemplateDeleteFailed'],
	['waiting.kindSavedMeal', 'waitingKindSavedMeal'],
	['nutrition.waterSaveFailed', 'nutritionWaterSaveFailed'],
	['nutrition.logFood', 'nutritionLogFood'],
	['nutrition.saveAsRecipe', 'nutritionMealSaveAsRecipe'],
	['nutrition.saveAsRecipeTitle', 'nutritionSaveAsRecipeTitle'],
	['nutrition.saveRecipe', 'nutritionSaveRecipe'],
	['nutrition.recipeSaved', 'nutritionRecipeSaved'],
	['nutrition.deleteFailed', 'nutritionDeleteFailed'],
	// The pt reader-gender and ja rank fixes landed on the phone a round before
	// web caught up (#1374 round 4, decisions § 2553).
	['dash.readinessReason_fresh', 'readinessReasonFresh'],
	['prefs.activity_sedentary', 'activitySedentary'],
	['prefs.activity_light', 'activityLight'],
	['prefs.activity_moderate', 'activityModerate'],
	['prefs.activity_active', 'activityVeryActive'],
	['prefs.activity_very_active', 'activityExtraActive'],
	['messages.mutedToast', 'messagesMutedToast'],
	['guidedRuns.tempo25.cue5', 'guidedTempo25Cue5'],
	['safety.contactOfIntro', 'safetyContactOfIntro'],
	['safety.contactOfWithdrawConfirm', 'safetyContactOfWithdrawConfirm'],
	['runDetail.parkCourseRank', 'runDetailParkCourseRank'],
	['runDetail.parkCourseMonthRank', 'runDetailParkCourseMonthRank'],
	['runDetail.parkCourseRanks', 'runDetailParkCourseRanks'],
	['runShare.courseMonthRank', 'shareCardCourseMonthRank'],
	['runShare.courseRanks', 'shareCardCourseRanks'],
	// What a connected app asks to change reads the same under Waiting for you
	// on both: did-not-finish was Yes/No here and On/Off on the phone.
	['compare.cellYes', 'waitingYes'],
	['compare.cellNo', 'waitingNo'],
	['waiting.noChange', 'waitingNoChange'],
	// One word per language for a board, a closed course and unlinking Strava
	// (decisions § 3363).
	['courseClaim.add', 'courseClaimAdd'],
	['runDetail.parkCourseStanding', 'runDetailParkCourseStanding'],
	['eventCourse.picker.closedNow', 'eventCoursePickerClosedNow'],
	['settingsIntegrations.disconnect', 'integrationsDisconnect'],
	['settingsIntegrations.stravaErrReconnect', 'integrationsStravaErrReconnect'],
	['stravaClubs.reconnect', 'stravaClubsReconnect'],
	['stravaClubs.reconnectText', 'stravaClubsReconnectText'],
	// A time its runner has not added yet, an age-group place, and an app whose
	// access was removed (decisions § 3374).
	['courseClaim.notOnBoard', 'courseClaimNotOnBoard'],
	['courseClaim.privateNote', 'courseClaimPrivateNote'],
	['races.ageGroup', 'racesAgeGroup'],
	['races.ageGroupPlace', 'racesAgeGroupPlace'],
	['waiting.asksEditRemoved', 'waitingAsksEditRemoved'],
	['waiting.asksDeleteRemoved', 'waitingAsksDeleteRemoved'],
	['waiting.changedByRemoved', 'waitingChangedByRemoved'],
	['waiting.deletedByRemoved', 'waitingDeletedByRemoved'],
	['challenges.leaderboard', 'challengesLeaderboard'],
	// An event's answers and the controls beside them: a help guide quotes one
	// label, and it has to be the one on the reader's screen (decisions § 3617).
	['clubEvent.imIn', 'eventRsvpGoing'],
	['rsvpStatus.maybe', 'eventRsvpMaybe'],
	['clubEvent.cantMakeIt', 'eventRsvpDeclined'],
	['rsvpStatus.going', 'clubDetailGoing'],
	['rsvpStatus.waitlisted', 'eventRsvpWaitlisted'],
	['clubEvent.addToCalendar', 'clubEventAddToCalendar'],
	['clubEvent.addOccurrenceToCalendar', 'clubEventAddOccurrenceToCalendar'],
	['clubEvent.addSeriesToCalendar', 'clubEventAddSeriesToCalendar'],
	['clubEvent.cancelOccurrence', 'eventCancelOccurrence'],
	['clubEvent.cancelEvent', 'eventCancelEvent'],
	['clubEvent.cancelSeries', 'eventCancelSeries'],
	['clubEvent.reinstateOccurrence', 'eventReinstateOccurrence'],
	['clubEvent.reinstateEvent', 'eventReinstateEvent'],
	['clubEvent.editEvent', 'eventEditTitle'],
	['clubEvent.waitlistOfferHeld', 'eventWaitlistOfferHeld'],
	// The rest of the event page, its editor and the report reasons
	// (decisions § 3655).
	['clubEvent.membersOnly', 'clubEventMembersOnly'],
	['clubEvent.postUpdateButton', 'eventPostUpdate'],
	['clubEvent.getDirections', 'eventGetDirections'],
	['clubEvent.getDirectionsTo', 'eventGetDirectionsTo'],
	['clubEvent.targetPaceLabel', 'eventTargetPace'],
	['clubEvent.recordDnf', 'eventRecordDnf'],
	['clubEvent.recordDns', 'eventRecordDns'],
	['clubEvent.removeMine', 'eventRemoveMine'],
	['clubEvent.noResultsYet', 'eventNoResults'],
	['clubEvent.noPhotosYet', 'eventNoPhotosYet'],
	['clubEvent.whichRunPhoto', 'eventWhichRunPhoto'],
	['clubEvent.cancelRaceTitle', 'eventRaceCancelRace'],
	['clubEvent.disciplineLabel', 'eventEditorDiscipline'],
	['eventEditor.discipline', 'eventEditorDiscipline'],
	['session.discipline', 'eventEditorDiscipline'],
	['eventEditor.disciplinePlaceholder', 'eventEditorDisciplinePlaceholder'],
	['eventEditor.membersOnlyToggle', 'eventEditorMembersOnlyToggle'],
	['eventEditor.membersOnlyHint', 'eventEditorMembersOnlyHint'],
	['eventEditor.catSocial', 'eventEditorCatSocial'],
	['eventEditor.categoryHint', 'eventEditorCategoryHint'],
	['eventEditor.freqNone', 'eventFormRecurOneOff'],
	['eventEditor.repeatEndHint', 'eventFormRepeatEndHint'],
	['eventEditor.gymRoutineNone', 'eventFormGymRoutineNone'],
	['session.event.planNone', 'eventFormSessionPlanNone'],
	['session.event.planFailed', 'clubEventSessionPlanSaveFailed'],
	['reportDialog.reasonHarassmentLabel', 'reportReasonHarassment'],
	['reportDialog.reasonInappropriateLabel', 'reportReasonInappropriate'],
	['reportDialog.reasonImpersonationLabel', 'reportReasonImpersonation'],
	// The club page, a photo's caption, an event that does not repeat and an
	// imported race result.
	['discover.oneOff', 'discoverOneOff'],
	['clubEvent.recurrenceOneOff', 'eventRecurrenceOneOff'],
	['clubHome.inviteOnly', 'clubDetailInviteOnly'],
	['clubHome.rejectRequestTitle', 'clubDetailDenyTitle'],
	['clubHome.replyPlaceholder', 'clubDetailWriteReplyHint'],
	['clubHome.sessionTemplatesTitle', 'clubDetailSessionTemplatesTitle'],
	['clubHome.sessionAdopted', 'clubDetailSessionAdopted'],
	['clubHome.gymRoutineTemplatesTitle', 'clubDetailGymRoutineTemplatesTitle'],
	['clubHome.gymRoutineTemplatesHint', 'clubDetailGymRoutineTemplatesHint'],
	['runPhotos.editCaption', 'runPhotosEditCaption'],
	['routePhotos.editCaption', 'routePhotosEditCaption'],
	['clubPhotos.editCaption', 'clubPhotosEditCaption'],
	['runPhotos.captionUpdateFailed', 'runPhotosCaptionError'],
	['routePhotos.captionUpdateFailed', 'routePhotosCaptionError'],
	['clubPhotos.captionUpdateFailed', 'clubPhotosCaptionError'],
	['races.importResult', 'racesImportResult'],
	['races.matchPrompt', 'racesMatchPrompt'],
	['races.matchConfirm', 'racesMatchConfirm'],
	['races.imported', 'racesImported'],
	['races.officialResult', 'racesOfficialResult'],
	['clubEvent.occurrenceCancelled', 'eventOccurrenceCancelled'],
	['clubEvent.cancelSeriesBody', 'eventCancelSeriesBody'],
	['explore.buildHere', 'exploreBuildRouteHere'],
];

// The same words, where the two catalogues name the count differently.
const SAME_BUT_FOR_THE_COUNT: [web: string, arb: string][] = [['clubHome.goingCount', 'clubDetailGoingCount']];
const withoutCountName = (text: string) =>
	text
		.replace(/\{\w+, plural, */g, '{plural, ')
		.replace(/#|\{\w+\}/g, '{}')
		.replace(/ \{/g, '{');

// The phone sets these headings in capitals; the words are the web's.
const CAPITALS_ON_PHONE: [web: string, arb: string][] = [
	['clubEvent.pickOccurrence', 'eventPickOccurrence'],
	['clubEvent.postUpdateTitle', 'eventPostUpdateLabel'],
];

// Words a language guide (.claude/agents/i18n/languages/) settled against, in
// the keys they were settled for.
const SETTLED_AGAINST: { locale: Locale; keys: RegExp; words: RegExp; use: string }[] = [
	{ locale: 'pt-BR', keys: /./, words: /\brankings?\b/i, use: 'classificação' },
	{ locale: 'pt-PT', keys: /./, words: /\brankings?\b/i, use: 'classificação' },
	{ locale: 'pt-PT', keys: /./, words: /percursos? (está|estão|foi|foram)( \S+)? encerrad/i, use: 'fechado' },
	{
		locale: 'ja',
		keys: /^(settingsIntegrations\.|integrations|stravaClubs)/,
		words: /接続を?解除|Strava ?(を|の|との)(再)?接続|接続済み/,
		use: '連携',
	},
	{
		locale: 'ja',
		keys: /^(waiting|planAppChange|planDraft|connectedApps)/,
		words: /連携を?解除/,
		use: '接続を解除',
	},
	{ locale: 'ja', keys: /./, words: /連携(した|している|済みの|中の)?アプリ/, use: '接続済みのアプリ' },
	{ locale: 'ja', keys: /^(waiting|planAppChange|planDraft|connectedApps)/, words: /連携/, use: '接続' },
	{ locale: 'en', keys: /^nutrition/, words: /\btemplates?\b/i, use: 'saved meal' },
	{ locale: 'de', keys: /^nutrition/, words: /vorlage/i, use: 'gespeicherte Mahlzeit' },
	{ locale: 'fr', keys: /^nutrition/, words: /mod[èe]les?(?!\p{L})/iu, use: 'repas enregistré' },
	{ locale: 'es', keys: /^nutrition/, words: /plantillas?/i, use: 'comida guardada' },
	{ locale: 'pt-PT', keys: /^nutrition/, words: /\bmodelos?\b/i, use: 'refeição guardada' },
	{ locale: 'pt-BR', keys: /^nutrition/, words: /\bmodelos?\b/i, use: 'refeição salva' },
	{ locale: 'ja', keys: /^nutrition/, words: /テンプレート/, use: '保存した食事' },
	{ locale: 'es', keys: /./, words: /ocurrencias?/i, use: 'fecha' },
	{ locale: 'de', keys: /./, words: /zielpace/i, use: 'Zieltempo' },
	{ locale: 'de', keys: /^(run|route|club)Photos/, words: /beschriftung|fototitel/i, use: 'Bildunterschrift' },
	{ locale: 'es', keys: /^(run|route|club)Photos/, words: /título de la foto/i, use: 'pie de foto' },
	{ locale: 'ja', keys: /^races/, words: /公式記録|記録を(インポート|貼り付け)/, use: '結果' },
];

const ARB_FILE: Record<Locale, string> = {
	en: 'app_en.arb',
	de: 'app_de.arb',
	fr: 'app_fr.arb',
	es: 'app_es.arb',
	'pt-PT': 'app_pt.arb',
	'pt-BR': 'app_pt_BR.arb',
	ja: 'app_ja.arb',
};

for (const loc of SUPPORTED_LOCALES) {
	test(`${loc}: a control named on both platforms reads the same on both`, async () => {
		const web = (await CATALOGUE_LOADERS[loc]()) as Record<string, string>;
		const arb = JSON.parse(readFileSync(resolve(L10N, ARB_FILE[loc]), 'utf8')) as Record<string, string>;
		for (const [w, a] of PAIRS) {
			assert.ok(web[w] && arb[a], `${loc}: ${w} or ${a} is missing`);
			assert.equal(arb[a], web[w], `${loc}: mobile ${a} differs from web ${w}`);
		}
		for (const [w, a] of SAME_BUT_FOR_THE_COUNT) {
			assert.ok(web[w] && arb[a], `${loc}: ${w} or ${a} is missing`);
			assert.match(web[w], /, plural,/, `${loc}: ${w} reads a count of one as a plural`);
			assert.equal(withoutCountName(arb[a]), withoutCountName(web[w]), `${loc}: mobile ${a} differs from web ${w}`);
		}
		for (const [w, a] of CAPITALS_ON_PHONE) {
			assert.ok(web[w] && arb[a], `${loc}: ${w} or ${a} is missing`);
			assert.equal(arb[a], web[w].toLocaleUpperCase(loc), `${loc}: mobile ${a} is not web ${w} in capitals`);
		}
	});
}

for (const { locale, keys, words, use } of SETTLED_AGAINST) {
	test(`${locale}: both platforms say ${use}, the word its language guide settled on`, async () => {
		const web = (await CATALOGUE_LOADERS[locale]()) as Record<string, string>;
		const arb = JSON.parse(readFileSync(resolve(L10N, ARB_FILE[locale]), 'utf8')) as Record<string, unknown>;
		for (const catalogue of [web, arb]) {
			const read = Object.entries(catalogue).filter(
				(e): e is [string, string] => typeof e[1] === 'string' && !e[0].startsWith('@') && keys.test(e[0]),
			);
			assert.ok(read.length > 0, `${locale}: no key matches ${keys}`);
			assert.deepEqual(
				read.filter(([, text]) => words.test(text)),
				[],
			);
		}
	});
}

test('es: the help guides and emails call one date of a series a fecha, as the event page does', () => {
	const guides = resolve(HERE, '../help/translations/es');
	const files = readdirSync(guides).map((name) => resolve(guides, name));
	assert.ok(files.length > 0);
	files.push(resolve(HERE, '../../../../job_worker/internal/email_i18n.go'));
	for (const file of files) {
		assert.doesNotMatch(readFileSync(file, 'utf8'), /ocurrencias?|sesi(ón|ones) canceladas?/i, file);
	}
});
