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
					],
				},
			],
		},
		{
			heading: 'What a connected app can change',
			blocks: [
				{
					type: 'p',
					text: 'A connected app can make changes only where Threkir has switched them on. The consent screen lists them, so you agree to all of it once.',
				},
				{
					type: 'list',
					items: [
						'Your own session plans: create, edit and delete them.',
						'Your food log, if you have given health-data consent: add meals, and change or delete meals it added in the last 30 days.',
						'Your training: log a run you tell it about, and move, edit, add or skip planned workouts. A change can be undone until the workout is done or changed again, and a change to a plan from your coach goes to your coach first unless you choose otherwise. It can also draft a whole new plan, which starts only when you start it yourself in the app.',
						'Your weekly distance goal and your other run goals, only after you say yes: set, change or remove them. Each change can be undone.',
						'Your gym routines: create new ones, and delete the ones it created. Routines you made stay as they are.',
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
