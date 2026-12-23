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
					text: 'Connected apps are for members aged 18 and over, and you need to have confirmed your age on Threkir first.',
				},
			],
		},
		{
			heading: 'What Claude can see',
			blocks: [
				{
					type: 'list',
					items: [
						'Your run summaries: date, activity type, distance, time, pace, moving time and moving pace, climb, splits per kilometre and mile, laps, whether you typed the run in and whether you finished.',
						'Your weekly totals, your races and your personal records.',
						'Your goals: your weekly distance goal, your other run goals, and the goal race and target time of your current training plan.',
						'Your training plan: past and upcoming workouts with their steps and notes, how each one was completed, and whether you, a coach or a template wrote the plan. A note that mentions heart rate is held back.',
						'Your follow-along sessions, and your gym workouts (exercises, sets, reps and loads) and gym routines.',
						'Only if you have given health-data consent: the check-in score (0 to 10) you gave before a follow-along session, with its question.',
						'Only if you have given health-data consent: your food log (each meal\'s food, calories and nutrients, and each day\'s totals), the water you logged each day, and your daily nutrition targets with what is left of them.',
					],
				},
			],
		},
		{
			heading: 'What Claude can change',
			blocks: [
				{
					type: 'p',
					text: 'Each change below works only once Threkir switches it on. The consent screen lists them all, so you agree to all of it once.',
				},
				{
					type: 'list',
					items: [
						'Your own session plans: create, edit and delete them. Club plans and everything else stay as they are.',
						'Gym routines: create them with their exercises, sets, reps and loads, and delete the ones it created. Routines you made stay as they are.',
						'Your food log, only if you have given health-data consent: add entries (food, meal, time, calories and nutrients), and change or delete entries it added in the last 30 days. It cannot change entries you logged yourself.',
						'Your training: log a run you tell it you did (no GPS or heart rate), and move, edit, add or skip planned workouts. It can also draft a whole new plan, which starts only when you start it yourself in the app. A change can be undone until the workout is done or changed again, and a plan from your coach goes to your coach first unless you choose otherwise.',
						'A run it logs gets your default visibility for new runs: if that is public, anyone can see it and your followers are notified.',
						'Your goals, only after you say yes: your weekly distance goal and your other run goals, which it can set, change or remove. Each change can be undone. Your plan\'s goal race and target time change only through your plan.',
					],
				},
			],
		},
		{
			heading: 'What Claude cannot see',
			blocks: [
				{
					type: 'list',
					items: [
						'Your GPS tracks or where you ran.',
						'Your heart rate.',
						'Runs imported from Strava or Garmin, or anything from Apple Health or Health Connect. Claude only learns how many were left out of a week, a day or a plan check, whether one is faster than a record it shows, which planned workouts one completed, and whether one overlaps a run it tries to log.',
						'Your weight, height, age and sex, though your protein target follows your weight.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Because those four sources are left out, Claude\'s weekly totals can be lower than the ones in the app. See [[guide:your-data-and-privacy|Your data and privacy]] for how Threkir handles your data.',
				},
			],
		},
		{
			heading: 'Disconnect Claude',
			blocks: [
				{
					type: 'steps',
					items: [
						'Open [[route:/settings/integrations|Integrations]] in Settings, on the web or in the phone app.',
						'Under **Connected apps**, find Claude and select **Remove access**, then confirm.',
					],
				},
				{
					type: 'p',
					text: 'Claude loses access straight away. To use it again, connect it again from Claude.',
				},
				{
					type: 'p',
					text: 'If you connected Claude from several places, the card on the web lists each connection with its date and the address it sends you back to. Select **Remove** to remove one, or **Remove access** to remove every one.',
				},
				{
					type: 'p',
					text: 'Threkir emails you whenever an app is connected to your account, so you can remove one you do not recognise.',
				},
			],
		},
	],
	related: ['your-data-and-privacy', 'import-your-history'],
};
