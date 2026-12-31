import type { Guide } from '../types';

export const guide: Guide = {
	id: 'park-courses',
	title: 'Park courses: checkpoints, seasons, months and the boards',
	summary: 'How a park course times your run, why every checkpoint counts, when a season and a month start, and how the Fastest and Most completions boards rank people.',
	kind: 'explainer',
	category: 'running',
	audience: ['runner'],
	platforms: ['web', 'android', 'ios'],
	routes: ['/races', '/explore', '/parks', '/parks/[region]/[park]', '/parks/[region]/[park]/[course]'],
	sections: [
		{
			heading: 'What a park course is',
			blocks: [
				{
					type: 'p',
					text: 'A park course is a fixed time-trial course on a trail in a state or national park. There is no organiser and no race day: run it whenever the park is open, and a run that covers the whole course is timed against it. Find them under **Run any time** on [[route:/races|Races & courses]], nearest first when you set a place, or browse every one under [[route:/parks|Park courses]]. To see them on a map beside routes and races, select **Map** next to Run any time: it opens [[route:/explore|Explore]] with Park courses and Races on. Select **Courses** at the top of Races & courses to list every course on its own, without the race calendar. Select **Filters** to narrow them by length, surface (road, trail or mixed) and shape, or to hide closed courses.',
				},
				{
					type: 'list',
					items: [
						'It is a time trial, not a race. The trail stays open to everyone and nobody marshals it, so follow the park\'s rules and give way to other people on the trail.',
						'Each course page shows the distance, elevation gain, shape, surface and difficulty, where the course line came from, and whether the course is open.',
						'On the phone, select **Run this course** to open the recorder with the course loaded, then press Start when you\'re at the start line. On the web, **See the route** opens the course as a route. Neither is offered while the course is closed.',
						'**Getting there** on the course page says where to park, when the course has a note about it, and gives the start and finish coordinates to copy. When the start is a short walk from where you arrive, it also says how far to walk, and the map draws that walk as a dashed line. Select **Get directions to the car park** (or **Get directions to the trail**, when no car park is known) for directions to where the walk begins, or **Get directions to the start** when the course starts where you arrive.',
						'The course page\'s **Route guide** lists the start, which way to run and the main turns in order, by trail name. Select **Show all steps** for every step, with the bridges, fords, road crossings, surface changes and climbs on the way. It is drafted from map data; until someone has walked it at the park, it says so above the list. The same guide is in the course\'s GPX file.',
						"On the phone, the parks and courses you have opened are kept on the phone, so a course page and **Run this course** still open in a park with no signal. The page then says when its copy was saved; select **Refresh** once you have signal to load the latest.",
					],
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'A closed course takes no new times: a run over it while it is closed is not timed, and the times it already has stay on its boards. Please don\'t run it until it reopens. The page shows when its status was last checked.',
				},
			],
		},
		{
			heading: 'Checkpoints: why shortcuts never count',
			blocks: [
				{
					type: 'p',
					text: 'Besides the start and the finish, a course can have checkpoints along the way. Your run is only timed when it passes every checkpoint, in order, between the start and the finish. A run that cuts a corner, skips a switchback or takes a path across the middle misses a checkpoint and gets no time.',
				},
				{
					type: 'p',
					text: 'Stay on the marked trail. Cutting a trail damages it, and parks treat it as a breach of their rules.',
				},
			],
		},
		{
			heading: 'Seasons follow the park\'s clock',
			blocks: [
				{
					type: 'p',
					text: 'A season is a calendar year in the park\'s own time zone, not yours. The boards start again at midnight on 1 January where the park is.',
				},
				{
					type: 'p',
					text: 'For example, a run that starts at 22:00 on 31 December in a Virginia park counts for that year, even if your phone is set to a time zone where it is already 1 January.',
				},
			],
		},
		{
			heading: 'The Fastest board',
			blocks: [
				{
					type: 'list',
					items: [
						'**Fastest** ranks each runner by their best time on the course. You appear once, with your best run.',
						'It shows this year by default. Select **This month** for the month so far, or **All time** for the best times ever.',
						'Filter by gender or age band. The age filter only includes runners who have given health-data consent, so the filtered board may be shorter than the full board.',
					],
				},
			],
		},
		{
			heading: 'The Most completions board',
			blocks: [
				{
					type: 'p',
					text: '**Most completions** rewards the regulars. It counts the days you completed the course, in the park\'s time zone, so running several laps on one day counts as one.',
				},
			],
		},
		{
			heading: 'Months: a fresh board every month',
			blocks: [
				{
					type: 'p',
					text: 'Both boards also run month by month. A month is a calendar month in the park\'s time zone, from midnight on the 1st to midnight on the 1st of the next month, so a run at 23:30 on 31 October where the park is counts for October.',
				},
				{
					type: 'list',
					items: [
						'Select **This month** to see the month so far, and use the arrows beside the month\'s name to look back at earlier months.',
						'Each course on a park\'s page shows how many people have run it this month.',
						'A park course time on your run\'s page shows its place that month and that year, such as #2 in November, #9 in 2026. The **Park course** sticker on a shared image shows the month\'s place, and the year\'s place too when it is in the top 10.',
						'When a month ends where the park is, your inbox gets a notice with your best time that month on each course you ran. Turn it off with **Park course months**: on the web in [[route:/settings/notifications|Notifications]], in the phone app under **Notifications** in the **You** tab.',
						'The park months badges count the months in which you completed a park course, at 3, 6, 12 and 24 months. They count completions, never places.',
					],
				},
			],
		},
		{
			heading: 'Who appears on the boards',
			blocks: [
				{
					type: 'list',
					items: [
						'You need to be signed in to see the boards. Signed out, a course page still shows the course and a **Sign in** link.',
						'A time from a run other people can\'t see isn\'t shown to them.',
						'You won\'t see people you have blocked, and they won\'t see you.',
					],
				},
				{
					type: 'note',
					tone: 'caution',
					text: "A run is checked against park courses on our servers shortly after it's saved or imported, from any device. A new time can take a few minutes to appear on a board.",
				},
			],
		},
		{
			heading: 'Group runs on a course',
			blocks: [
				{
					type: 'p',
					text: 'A club can hold its group run on a park course, and so can anyone who posts a group run. When you create or edit a Group run or a Cycle, use **Runs a park course** to find an open course by its name or its park\'s name, and pick it. The course is linked to the event, not copied onto it: leave Distance empty and the event shows the course\'s length.',
				},
				{
					type: 'list',
					items: [
						'Picking a course shows the park\'s rules with it: a group run or an event in a park may need a permit from the park, so check with the park first.',
						'Only an open course can be picked. If it closes later, the event keeps the link and says the course is closed, or when a seasonal closure ends.',
						'The event page names the course and opens its page. **Course times from this run** lists the times that people going to the run set on the course, from 30 minutes before the start to 2 hours after. They are times, not race places, and you only see times from runs you are allowed to see.',
						'For a weekly run, the list keeps the latest run\'s times for a day after it, then moves on to the next week.',
						'A course page lists the next five group runs on it under **Group runs on this course**, and a park page lists those in the park under **Group runs in this park**. When there are more than five, a button under the list shows the next ones.',
						'To change the course later, edit the event, or select **Remove course** to take it off. An organiser finds **Edit event** in the **Event actions** menu at the top of the event on the web, and on the event\'s screen on the phone.',
					],
				},
			],
		},
	],
	related: ['how-segment-times-are-measured', 'import-your-history', 'record-your-first-run'],
};
