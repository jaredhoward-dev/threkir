<script lang="ts">
	import SeoHead from '#lib/components/SeoHead.svelte';
	import { normaliseSiteUrl } from '#lib/share/share_meta.ts';

	const lastUpdated = '2026-12-29';

	let { data } = $props();
</script>

<SeoHead
	title="Consumer Health Data Privacy Policy — Threkir"
	description="How Threkir collects, uses, and shares consumer health data, and the rights of Washington residents under the My Health My Data Act."
	canonical={`${normaliseSiteUrl(data.siteUrl)}/health-data-notice`}
/>

<div class="legal-page">
	<h1>Consumer Health Data Privacy Policy</h1>
	<p class="lead">
		This notice supplements our <a href="/privacy">Privacy Policy</a> for residents of Washington
		State (under the My Health My Data Act) and of other US states with consumer-health-data laws.
		It describes the health data Threkir collects, why, who can receive it, and your rights.
	</p>
	<p class="meta">Last updated: {lastUpdated}</p>

	<h2>1. Consumer health data we collect</h2>
	<ul>
		<li><strong>Heart rate</strong>, when you pair a sensor or import from a connected service, and only with your health-data consent: without it, heart rate shows on screen while you record but is not saved, and an import keeps the activity without it.</li>
		<li><strong>Body measurements and profile health data</strong>: height, weight history and activity level, if you enter them, and your gender and any cycle or pregnancy details. Height, weight history, gender and cycle or pregnancy details are kept only with your health-data consent, which also covers the heart-rate targets in your plans, your heart-rate medication setting and any use of your date of birth as health data.</li>
		<li><strong>Nutrition data</strong>: food-log entries, macro targets, and hydration amounts, if you use the nutrition features. The food log is kept only with your health-data consent.</li>
		<li><strong>Session check-in scores</strong>: the 0 to 10 answer you give, with its question, when a follow-along session plan asks how your body feels before you start. You are only asked, and the score is only kept, with your health-data consent.</li>
		<li><strong>Exercise data</strong>: runs, gym workouts, step counts, and derived fitness metrics.</li>
		<li><strong>Precise location</strong>: GPS tracks of your activities and, if you enable it, live location during a run.</li>
		<li><strong>Race medical data</strong>: at organised events using medical weigh-ins, your weight and any medical hold or note recorded by event staff (scrubbed after 90 days).</li>
	</ul>

	<h2>2. Why we collect it (and consent)</h2>
	<p>
		We collect this data only to provide the features you use — recording and displaying your
		activities, computing training and nutrition targets, powering the AI Coach when you open it,
		and running the safety features you enable. Heart rate, the food log and the other health data
		section 1 says need your health-data consent are kept only with that explicit in-app consent, which you can withdraw at any
		time; section 4 says where, and what withdrawing erases. We do not use consumer health data for advertising, and we
		<strong>do not sell consumer health data</strong> — so no "sale" authorization is ever
		requested.
	</p>

	<h2>3. Who can receive it</h2>
	<p>
		Apart from an AI assistant you connect yourself (below), consumer health data is shared only
		with the processors we use to run the service (our
		database and hosting providers, and the AI provider when you use the Coach) — the full list,
		with what each receives, is in the
		<a href="/privacy#sub-processors">Privacy Policy's sub-processor section</a>. Other users see your activity data only according to your sharing settings, and
		your tracks are clipped around your privacy zones before anyone else sees them. We do not
		share consumer health data with advertisers or data brokers.
	</p>
	<p data-testid="ai-connector">
		If you connect an AI assistant such as Claude to your account, it can read your run summaries
		(distance, duration, pace, moving time, elevation, and splits per kilometre and mile), weekly totals, training plans with their workouts'
		steps and notes (a note that mentions heart rate is held back), races, your goals, personal records,
		follow-along sessions and gym log (your logged gym workouts with their sets, reps and loads,
		and your gym routines), and, only if you have given health-data consent, your food log
		(each entry's food, calories and nutrients, and each day's totals, the water you logged each
		day, and your daily nutrition
		targets and what is left of them, but not the weight, height, age or sex they are worked out
		from) and the check-in
		scores you gave before a follow-along session, and only after
		you approve it on Threkir's consent screen. It never
		receives your heart rate, heart-rate targets, GPS tracks, runs imported from Strava or Garmin, or data
		from Apple Health or Health Connect, beyond how many of those activities a week, a day or a
		plan check left out, whether one holds a faster record, that one completed a planned workout
		(so that one happened that day), and whether one overlaps a run it tries to log. Apart from what the next two paragraphs describe, the only things it can change are your own session plans, your gym routines (it can create
		one, and delete one it created), your gym workouts and follow-along sessions (it can log one you
		tell it about, and remove one it logged if you have not changed it since), your training (a run you
		tell it about, which it can remove again if you have not changed it since, and your planned workouts, which it can move, edit, add, skip or bring back,
		with an undo), your weekly distance goal and other run goals (after you say yes, with an
		undo) and, only with your health-data consent, your food log (it can add entries, and
		change or delete the ones it added in the last 30 days) and your body weight (it can save a
		weight you tell it, and is not sent the weights on your account), once we switch each on. Its
		provider handles what it reads under that provider's own terms. Disconnect it at any time
		under Settings → Integrations → Connected apps; the
		<a href="/privacy#ai-connectors">Privacy Policy</a> has the full list.
	</p>
	<p data-testid="ai-connector-more">
		Only once we switch each on, it can also read the titles and notes of your runs (only for an
		assistant you turn that on for, a separate choice that is off until you do, because notes can hold
		health details; one that mentions heart rate is held back), your shoes and bikes, the name and distance of your saved routes, your
		badges, streaks and challenges, and your units, first day of the week and default activity; and,
		only with your health-data consent, your readiness and training load scores (not the heart rate they
		may be worked out from) and your saved meals, recipes and nutrition plan. Those scores
		and totals leave out the activities it cannot read. Only once we switch each on, it can also mark a
		planned workout done or not done, pause, resume, rename or end a plan, add or change a race and its
		goal time, add shoes and bikes, and, only with your health-data consent, add water, log a saved
		meal or recipe and create a nutrition plan.
	</p>
	<p data-testid="ai-connector-edits">
		Only once we switch it on, and only for an assistant you allow to do it, it can also edit or
		delete what you entered yourself: your runs, gym workouts, gym routines, finished follow-along
		sessions, shoes, bikes, saved routes and five settings (distance, pace and weight units, first day of the week and default
		activity) and, only with your health-data consent, your meals, water, saved meals and recipes. It
		cannot change your nutrition plan. An assistant that is already connected does not get this by itself: you choose it
		for each one. Once we switch that choice on, anything new we switch on after it that an assistant's
		consent screen did not list stays off until you connect that assistant again or allow it under
		Connected apps. Threkir asks you before an edit or delete to your runs, gym workouts, gym
		routines, finished follow-along sessions, meals, water, saved meals, recipes and the five
		settings, and you approve it in the chat or in Threkir. Only once we switch it on, Threkir may
		show its own question in the chat. What is there now is taken from our own records; what it would
		become is what the assistant asked for, as we stored it, and the question marks it as coming from
		the app. Only your own answer counts, and a question you do not answer changes nothing: the
		request waits in Threkir for 24 hours. Threkir does not ask you itself about anything else an
		assistant changes. That is everything the two paragraphs above list, such as changes to your
		planned workouts, goals and session plans, and, for an assistant you allow to edit and delete,
		five more: retiring a shoe or bike, setting which shoe or bike you used for a run, renaming a
		saved route, linking a run to a saved route, and ending a plan. You can undo the first four. Ending a plan
		cannot be undone. All of those take effect at once:
		the assistant must ask you first, and at most we rely on the assistant telling us that you agreed,
		so connect only an assistant you trust. What an assistant
		deletes is kept for 28 days in Recently deleted, where you can restore it or delete it for good
		without waiting. Until it is erased it is in your account archive, and deleting your
		account erases it too. If you withdraw health-data consent, we erase at once the meals held there,
		and any heart rate or session check-in score held with the other items.
	</p>

	<h2>4. Your rights</h2>
	<ul>
		<li><strong>Access</strong>: ask for a full account archive: choose <strong>Everything</strong> under <strong>Download my data</strong>, in Your data on the Account page (Settings → Account on the web, Account in the app's You tab). We build it on our servers as machine-readable JSON, with all of your consumer health data, and keep it for you to download for 7 days.</li>
		<li><strong>Withdraw consent</strong>: on the web, untick the health-data consent box under Settings → Body metrics and press Save demographics, or untick it on the Account page and press Save Profile. In the app, open Body metrics under Profile in the You tab, turn off the switch at the top of the screen (in English it reads "Store health data"; it is the switch whose description lists the health data it covers), and tap Save. You are then asked to confirm, because withdrawing permanently erases your gender, height, weight history, any cycle or pregnancy details, the heart rate recorded with your activities, the heart-rate targets in your plans, your heart-rate medication setting, your food log and your session check-in scores, and stops us using your date of birth as health data. Your activities themselves are kept. Your date of birth stays on your account as an age record, because it also keeps under-18 members out of people search.</li>
		<li><strong>Delete</strong>: delete individual entries (runs, weights, food logs) in-app, or the whole account via Settings → Account → Delete account on the web, or Account → Delete account in the app's You tab. Deletion cascades through our systems and our processors on the schedule in the Privacy Policy.</li>
		<li><strong>Appeal</strong>: if we decline a request, you may appeal by replying to our decision or emailing <a href="mailto:privacy@threkir.com">privacy@threkir.com</a> with "Appeal" in the subject. If the appeal fails, Washington residents may contact the <a href="https://www.atg.wa.gov/" target="_blank" rel="noopener noreferrer">Washington Attorney General</a>.</li>
	</ul>

	<h2>5. Contact</h2>
	<p>
		<a href="mailto:privacy@threkir.com">privacy@threkir.com</a>
	</p>
</div>

<style>
	.legal-page {
		max-width: 48rem;
		margin: 0 auto;
		padding: var(--page-padding-y) var(--page-padding-x);
		line-height: 1.6;
	}
	h1 {
		margin-top: 0;
	}
	h2 {
		margin-top: var(--space-2xl);
		font-size: 1.25rem;
	}
	.lead {
		font-size: 1.1rem;
		color: var(--color-text-secondary);
	}
	.meta {
		color: var(--color-text-tertiary);
		font-size: 0.875rem;
		margin-bottom: var(--space-2xl);
	}
	ul {
		padding-inline-start: 1.25rem;
	}
	li {
		margin-bottom: var(--space-xs);
	}
</style>
