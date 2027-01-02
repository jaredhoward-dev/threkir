import type { Guide } from '../types';

export const guide: Guide = {
	id: 'follow-a-route',
	title: "Follow a route",
	summary: "Choose a saved route, see which way it goes, and let the phone show and say each turn and what is left to run.",
	kind: 'how-to',
	category: 'running',
	audience: ['runner'],
	platforms: ['android', 'ios'],
	routes: ['/routes/[id]'],
	sections: [
		{
			heading: "Choose a route and its direction",
			blocks: [
				{ type: 'p', text: "Build a route on the website or the phone, or import a file. Routes you add on the website reach the phone by themselves." },
				{
					type: 'steps',
					items: [
						"Open the route on the phone. The green arrow on the map is the start, the red flag is the finish, and the arrows on the line show the way. A loop has one green flag.",
						"To go the other way round, turn on **Run it in reverse**. The line, the turns and the course markers all change over, and the saved route stays as it is.",
						"Tap **Start run**.",
					],
				},
				{ type: 'p', text: "You can also start from the Run page: tap the **No route** button to see your routes and, under **Bookmarked**, other people's routes you have bookmarked. Once you choose a route, the button shows its name." },
				{ type: 'note', tone: 'tip', text: "Going where there is no signal? Turn on **Save for offline** on the route's page first, and wait until it says the map is saved." },
			],
		},
		{
			heading: "What the map tells you",
			blocks: [
				{
					type: 'list',
					items: [
						"The arrow and distance at the top left of the map are your next turn. A smaller second arrow means another turn follows straight after.",
						"The chip at the top right is what is left of the route. Until you reach the route it shows how far away the route is, and on a loop it counts laps.",
						"If the distance says \"about\", the GPS signal is weak and the phone is working from how far you have run.",
					],
				},
			],
		},
		{
			heading: "Spoken turns",
			blocks: [
				{ type: 'p', text: "With **Turn-by-turn voice cues** on, the phone says each turn early, with its distance, and again when you reach it. Two turns close together are said as one. It also says when the route is complete." },
			],
		},
		{
			heading: "If you leave the route",
			blocks: [
				{ type: 'p', text: "Once you have joined the route and are more than 40 metres from it, the phone warns you and says which way the route is. The arrow at the top left then points the way back. You are told again when you are back on it." },
			],
		},
		{
			heading: "Points that came with a file",
			blocks: [
				{ type: 'p', text: "Aid stations, cut-offs and other points in a GPX file become **Course markers** on the route you import. Running in reverse leaves out cut-offs and target times counted from the start, because they belong to the other direction." },
			],
		},
		{
			heading: "On a watch",
			blocks: [
				{
					type: 'list',
					items: [
						"Wear OS: star the route with **Star to show on watch**, then choose it on the watch before you start.",
						"Apple Watch: open the route on your iPhone, tap **Share**, then **Send to Apple Watch**.",
					],
				},
				{ type: 'p', text: "The watch shows what is left and buzzes when you leave the route. Turn arrows and spoken turns are on the phone only." },
			],
		},
	],
	related: ['record-your-first-run', 'import-your-history'],
};
