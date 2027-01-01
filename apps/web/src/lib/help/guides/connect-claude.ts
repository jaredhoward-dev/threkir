import type { Guide } from '../types';

export const guide: Guide = {
	id: 'connect-claude',
	title: 'Connect Claude to your training',
	summary: 'Let Claude read your runs and plan, see what it can and cannot see or change, and remove its access when you want.',
	kind: 'how-to',
	category: 'account',
	audience: ['runner'],
	platforms: ['web'],
	routes: ['/settings/integrations', '/oauth/consent'],
	sections: [
		{
			heading: 'Connect Claude',
			blocks: [
				{
					type: 'steps',
					items: [
						'In Claude on the web or the desktop app, open Settings, then Connectors, and add a custom connector with this address: https://mcbgrgvegqcmdmtraikl.supabase.co/functions/v1/mcp',
						'Choose Connect. Claude sends you to Threkir; sign in if you are asked to.',
						'Threkir shows which app is asking, the address it will send you back to, and everything it will be able to see and change. Only allow it if you started connecting from that address.',
						'Select **Allow access** to connect, or **Deny** to stop. Either way you go back to Claude.',
					],
				},
				{
					type: 'p',
					text: 'Once connected, Claude can use your training in any chat, including in the Claude phone app. Ask it things like how your week went or what your plan has for tomorrow.',
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'Connected apps are for members aged 18 and over, and you need to have confirmed your age on Threkir first. To use Threkir in Claude Code, add it on Claude as above and sign in to Claude Code with the same Claude account. Adding this address in Claude Code itself does not work yet.',
				},
			],
		},
		{
			heading: 'What a connected app can see',
			blocks: [
				{
					type: 'list',
					items: [
						'Your run summaries: date, activity type, distance, time, pace, moving time and moving pace, climb, splits and laps.',
						'Your weekly totals, your goals, your races and your personal records.',
						'Your training plan, past and upcoming, with each workout\'s steps and notes. A note that mentions heart rate is held back.',
						'Your follow-along sessions, your gym workouts (exercises, sets, reps and loads) and your gym routines.',
						'Only if you have given health-data consent: your food log, the water you logged each day, your daily nutrition targets and the check-in score you gave before a follow-along session.',
						'Only once Threkir switches it on, and only for an app you turn it on for: the titles and notes of your runs. It is a separate choice for each app, off until you turn it on, because notes can hold health details. One that mentions heart rate is held back.',
						'Only once Threkir switches it on: your shoes and bikes, the names and distances of your saved routes, your badges, streaks and challenges, and your units, first day of the week and default activity.',
						'Only once Threkir switches it on, and only if you have given health-data consent: your readiness and training load scores, and your saved meals, recipes and nutrition plan.',
					],
				},
			],
		},
		{
			heading: 'What a connected app can change',
			blocks: [
				{
					type: 'p',
					text: 'A connected app can make changes only where Threkir has switched them on. The consent screen lists them before you connect.',
				},
				{
					type: 'list',
					items: [
						'Your own session plans: create, edit and delete them.',
						'Your food log, if you have given health-data consent: add meals, and change or delete meals it added in the last 30 days.',
						'Your training: log a run you tell it about, and move, edit, add or skip planned workouts. A change can be undone until the workout is done or changed again, and a change to a plan from your coach goes to your coach first unless you choose otherwise. It can remove a run it logged if you have not changed it since. It can also draft a whole new plan, which starts only when you start it yourself in the app.',
						'Your weekly distance goal and your other run goals, only after you say yes: set, change or remove them. Each change can be undone.',
						'Your gym routines: create new ones, and delete the ones it created.',
						'Only once Threkir switches it on: log a gym workout or follow-along session you tell it about, and remove one it logged if you have not changed it since.',
						'Only once Threkir switches it on, and only if you have given health-data consent: save a body weight you tell it.',
						'Only once Threkir switches it on: mark a planned workout done or not done; pause, resume or rename a plan; add or change a race and its goal time; and add shoes and bikes.',
						'Only once Threkir switches it on, and only if you have given health-data consent: add water you tell it you drank, and change or remove water it added in the last 30 days. This does not let it change water you added yourself.',
						'Only once Threkir switches it on, and only if you have given health-data consent: log one of your saved meals or recipes. This does not let it change the saved meal or recipe itself.',
						'Only once Threkir switches it on, and only if you have given health-data consent: create a nutrition plan if you are not following one. It cannot change or remove a nutrition plan.',
					],
				},
			],
		},
		{
			heading: 'Editing and deleting what you entered',
			blocks: [
				{
					type: 'p',
					text: 'A connected app cannot edit or delete the runs, gym workouts, routines, finished follow-along sessions and meals you entered yourself unless you allow it. You can do that only once Threkir switches it on. This is how it works from then on:',
				},
				{
					type: 'list',
					items: [
						'Only once Threkir switches it on, you choose a level for each app: read only; add; or add, edit and delete. If Threkir then switches on something that a connected app\'s consent screen did not list, it stays off for that app until you connect it again or allow it.',
						'For most of these changes, Threkir asks you first, and you approve it in the chat or in Threkir. Only once Threkir switches it on, the question can show up in the chat. It comes from Threkir, and it shows what you have now and what it would change to. Only your own answer counts. If you do not answer, nothing changes: the question waits for 24 hours under **Waiting for you**, in **Account** in Settings. A few changes happen straight away. You can undo these: retiring a shoe or bike, tagging a run with a shoe or bike, renaming a saved route, linking a run to it. Ending a plan cannot be undone, so Threkir always asks you first: your plan ends only when you say yes.',
						'What the app deletes stays in **Recently deleted**, under **Account** in Settings, for 28 days. You can restore it, or delete it for good at any time. See [[guide:your-data-and-privacy|Your data and privacy]].',
						'Activities from Apple Health, Health Connect, Strava and Garmin stay as they are. So do the distance and time of a run you recorded.',
						'With the last level it can also change your shoes, bikes, saved routes, water, saved meals, recipes, units, first day of the week and default activity.',
					],
				},
			],
		},
		{
			heading: 'What a connected app cannot see',
			blocks: [
				{
					type: 'list',
					items: [
						'Your GPS tracks or where you ran.',
						'Your heart rate.',
						'Anything from four sources: Apple Health, Health Connect, Strava and Garmin. A connected app only learns small facts about them, such as how many were left out of a week, so it can tell you when some are missing.',
						'Your weight, height, age and sex.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Because those four sources are left out, a connected app\'s weekly totals can be lower than the ones in Threkir. See [[guide:your-data-and-privacy|Your data and privacy]] for how Threkir handles your data.',
				},
			],
		},
		{
			heading: 'Disconnect an app',
			blocks: [
				{
					type: 'steps',
					items: [
						'On the web, open [[route:/settings/integrations|Integrations]] in Settings.',
						'Under **Connected apps**, find the app and select **Remove access**, then confirm.',
					],
				},
				{
					type: 'p',
					text: 'The app loses access straight away. To use it again, connect it again from that app.',
				},
			],
		},
	],
	related: ['your-data-and-privacy', 'import-your-history'],
};
