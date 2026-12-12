import type { Guide } from '../types';

export const guide: Guide = {
	id: 'park-collections',
	title: 'Park collections: tick off parks, earn the badges, find parks near you',
	summary: 'What a collection is, how a park gets its tick, why a park with several areas counts once, the four badge tiers, and how Parks near you works.',
	kind: 'explainer',
	category: 'running',
	audience: ['runner'],
	platforms: ['web', 'android', 'ios'],
	routes: ['/collections', '/collections/[slug]', '/races', '/parks/[region]/[park]'],
	sections: [
		{
			heading: 'What a park collection is',
			blocks: [
				{
					type: 'p',
					text: 'A park collection is a list of parks to tick off by running a park course in each: the US National Parks, the parks of Virginia. Find them under [[route:/collections|Park collections]], or in the strip under **Run any time** on [[route:/races|Races & courses]]. Each card shows how many parks the list has and, when you are signed in, how many you have ticked, such as **4 of 32**.',
				},
				{
					type: 'list',
					items: [
						'A collection is a rule, not a fixed list. When a new park with a course is added and it fits the rule, it joins the list by itself.',
						'A park page says which collections it is in, under **Part of**, with your progress in each.',
						'Open a collection to see its checklist: every park, **Done** or **Not yet**, and the day you ran it. Signed out, the checklist still shows with a **Sign in to see which you\'ve run** line.',
					],
				},
			],
		},
		{
			heading: 'How a park gets its tick',
			blocks: [
				{
					type: 'p',
					text: 'A park is ticked when a run of yours is timed on any park course in it, the same rule the park badges use: a run on foot, recorded or imported, that passes every checkpoint of a course while the course is open. The day shown is the earliest such run. There is nothing to press: ticks are worked out from your runs each time you open the list.',
				},
				{
					type: 'list',
					items: [
						'A park loaded as several areas is one park. Yellowstone\'s five areas are one tick, and the checklist names the whole park, with the areas counted beside it.',
						'A park none of whose courses is open says **Closed for now**. It stays on the list but does not count towards the total until a course reopens, so a closure neither blocks you nor leaves a park nobody can run.',
						'A run on a course that is closed gets no time and no tick. A tick earned while the course was open stays only while the course is open.',
					],
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'A run is checked against park courses on our servers shortly after it is saved or imported. A new tick can take a few minutes to appear.',
				},
			],
		},
		{
			heading: 'The badges',
			blocks: [
				{
					type: 'p',
					text: 'Every collection has its own badge ladder with four tiers, earned at a quarter, half, three quarters and all of the parks that can be run: bronze at 25%, silver at 50%, gold at 75% and platinum at 100%. The share is counted over the parks with an open course, the same total the checklist shows, so the badge and the checklist always agree.',
				},
				{
					type: 'list',
					items: [
						'A badge is never taken back. A park added to the list later lowers your share but keeps every tier you have earned.',
						'A collection with fewer than three runnable parks awards no badge, however many of them you have run.',
						'Collection badges appear with your other badges on your profile and in the feed, named for the share of the list rather than the collection, which the checklist beside them names.',
					],
				},
			],
		},
		{
			heading: 'Parks near you',
			blocks: [
				{
					type: 'p',
					text: 'At the foot of [[route:/collections|Park collections]], **Parks near you** lists the parks with a course closest to a place. On the web, select **Use my location** and your browser is asked for it, or type a town or postcode under **Town or postcode** and pick one of the places offered; only places with a park in reach are offered. In the app the list starts from the map view you last looked at, or a location the app already has, with no prompt. Choose a radius under **Within**: 25, 50, 100 or 200 km. Each park links to its page and shows how far away it is.',
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'The list is worked out on your device, and the place is used only to sort it. Your location is not sent anywhere; a town or postcode you type is looked up with the map provider, as any place search in the app is. Nothing is stored, so there is no badge for it and it is not a collection you can tick off.',
				},
			],
		},
	],
	related: ['park-courses', 'record-your-first-run', 'import-your-history'],
};
