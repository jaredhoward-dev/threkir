import type { Guide } from '../types';

export const guide: Guide = {
	id: 'your-plan-adjusts-when-you-miss-a-session',
	title: 'Your plan adjusts when you miss a session',
	summary: 'With Pro, your plan changes your next runs when you miss a key session, a long run or several days, and you can always keep the original week.',
	kind: 'explainer',
	category: 'running',
	audience: ['runner'],
	requires: ['pro'],
	platforms: ['web', 'android', 'ios'],
	routes: ['/plans/[id]'],
	sections: [
		{
			heading: 'What it does',
			blocks: [
				{
					type: 'p',
					text: 'Life gets in the way of a plan. When you miss a key session, a long run or several days in a row, Threkir works out what your next runs should look like and, with Pro, changes them for you. You do not have to tap anything.',
				},
				{
					type: 'p',
					text: 'After a change, your plan shows what changed and why.',
				},
			],
		},
		{
			heading: 'What sets it off',
			blocks: [
				{
					type: 'list',
					items: [
						'You miss a key session, such as a tempo or interval run.',
						'You miss a long run.',
						'You miss several days in a row.',
						'You come back after a break of a week or more and choose to keep your plan as it is.',
						'You start your plan again after four weeks or more away.',
					],
				},
				{
					type: 'p',
					text: 'Threkir checks when you open your plan, so a change appears the next time you look at it, not the moment you miss a run. An easy run you miss is simply let go: nothing changes for it.',
				},
			],
		},
		{
			heading: 'What it never does',
			blocks: [
				{
					type: 'list',
					items: [
						'It never asks for more running than the week had before the change.',
						'It never moves your race day.',
						'It never touches the taper, the easier weeks before your race, or race week.',
						'It never changes days that have already passed.',
						'It never changes a plan your coach gave you without telling your coach. While they are your coach, they can see what changed, but only you can keep the original week.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'A session may move to another day of the same week, get shorter or be left out. Nothing moves to a different week.',
				},
			],
		},
		{
			heading: 'Keeping the original week',
			blocks: [
				{
					type: 'p',
					text: 'If you would rather have the week as it was, choose to keep the original week where the change is shown. Your sessions go back to the days and distances they had before, except any you have already run, skipped or changed since, or whose day has passed.',
				},
				{
					type: 'p',
					text: 'You can do this even after your Pro has ended.',
				},
				{
					type: 'p',
					text: 'If your coach gave you the plan and has already seen the change, Threkir tells them when at least one session goes back.',
				},
			],
		},
		{
			heading: 'Pro and free',
			blocks: [
				{
					type: 'p',
					text: 'Your training plan is free. So are the suggestions you accept yourself, such as making up a missed long run.',
				},
				{
					type: 'p',
					text: 'The plan adjusting itself is part of Pro. Without Pro your plan stays as it is, and Threkir tells you what Pro would have changed.',
				},
				{
					type: 'p',
					text: 'See [[guide:what-pro-includes|What Pro includes]], or open [[route:/settings/upgrade|Pro & support]].',
				},
			],
		},
	],
	related: ['what-pro-includes', 'adjust-a-plan-with-ai'],
};
