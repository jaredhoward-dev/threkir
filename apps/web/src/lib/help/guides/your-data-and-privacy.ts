import type { Guide } from '../types';

export const guide: Guide = {
	id: 'your-data-and-privacy',
	title: 'Your data and privacy',
	summary: 'See what other people can see, choose who sees new runs, download everything we hold about you, and delete your account.',
	kind: 'explainer',
	category: 'account',
	audience: ['everyone'],
	platforms: ['web', 'android', 'ios'],
	routes: ['/settings/privacy', '/settings/account', '/delete-account', '/u/[id]'],
	sections: [
		{
			heading: 'What other people can see',
			blocks: [
				{
					type: 'list',
					items: [
						'Your profile page, with your display name, picture, follower counts and your public runs, can be opened by anyone with its link. With a private profile, only followers you approve see your runs and follower lists; see [[guide:private-profile-and-follow-requests|Make your profile private and approve followers]].',
						'Runs you make public appear on your profile and in the feed. Private runs are visible only to you.',
						'Membership of a public club, and anything you post there, can be seen by people who can see the club.',
						'While you share a live link, the run in progress can be seen by anyone with the link.',
						'A photo you mark **Show on race page**, on a public run linked to a race, appears on that race\'s public page with its caption and your name. Untick it, or make the run private, to take it down.',
					],
				},
				{
					type: 'p',
					text: 'Privacy zones trim the start and end of your tracks wherever someone else sees them. See [[guide:privacy-zones|Hide your home with privacy zones]].',
				},
			],
		},
		{
			heading: 'Choose who sees new runs',
			blocks: [
				{
					type: 'steps',
					items: [
						'On the web open [[route:/settings/privacy|Privacy & sharing]] in Settings and pick a **Default Visibility for New Runs**. In the phone app, it is **Default run privacy** under **Privacy & sharing** in the **You** tab.',
						'To change a single run later, open it and tap the **Private** or **Public** chip under its title. Making a run public asks first, and shows what your privacy zones will hide.',
					],
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'Only **Public** makes new runs visible to others. Runs don\'t have a followers-only setting yet, so choosing followers as your default keeps new runs private, and your followers won\'t see them.',
				},
				{
					type: 'list',
					items: [
						'**Show me in name search**: turn off to keep your account out of name searches. Your profile and public runs can still be opened by anyone who has the link.',
						'**Show me in Runners nearby**, where it is offered: off by default. When on, runners near the area you set can find you. Only a rough area is stored, never your live location.',
					],
				},
			],
		},
		{
			heading: 'Download your data',
			blocks: [
				{
					type: 'p',
					text: 'On the web, open **Account** in Settings and choose **Download my data** under **Your data**. The phone app has the same screen under **Account** in the **You** tab.',
				},
				{
					type: 'list',
					items: [
						'**Everything**: one zip with a list of your runs for a spreadsheet, a GPX file for each run with a map that other running apps can import, and a full copy of your account, coach chats and messages included, that you can restore. It is built on our server, so you can close the app; we tell you when it is ready, and it is kept for 7 days.',
						'**A list of my runs**: a spreadsheet file with one row per run, in your units and your local time.',
						'**Other formats** has the older choices: a backup made on your device, your runs as JSON on the web, and the GPX files on their own. Free accounts can ask our server for a download twice an hour, Pro accounts eight times.',
						'To bring a copy back, open **Import runs** under **Your data** and choose **Restore a copy**.',
					],
				},
			],
		},
		{
			heading: 'Restore something you deleted',
			blocks: [
				{
					type: 'p',
					text: 'Only once Threkir switches it on: a food entry, gym workout, gym routine, session plan, saved meal or recipe you delete goes to **Recently deleted** and stays there for 28 days. After that it is deleted for good. While it is not switched on, anything you delete is gone for good straight away.',
				},
				{
					type: 'steps',
					items: [
						'On the web, open **Account** in Settings, then **Recently deleted** under **Your data**. In the phone app, it is under **Account** in the **You** tab.',
						'Select **Restore** to put an item back. The page shows how long each item has left.',
						'To remove an item sooner, select **Delete for good** and confirm. On the web, you can also choose **Delete for good** when you delete a gym workout, gym routine or session plan.',
					],
				},
				{
					type: 'p',
					text: 'If a club class uses a gym routine or session plan you delete, the class loses it straight away. Restoring puts it back on the class only if you still organise the class and nothing else was attached to it since.',
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'Runs are switched on separately. Once they are, a run you restore comes back with its map, photos, kudos and comments. If Threkir says a delete can\'t be undone, the run is gone for good straight away.',
				},
			],
		},
		{
			heading: 'Delete your account',
			blocks: [
				{
					type: 'steps',
					items: [
						'Download anything you want to keep first. Deletion cannot be undone.',
						'On the web, open **Account** in Settings and select **Delete Account** under **Danger Zone**. In the phone app, open **Account** in the **You** tab and tap **Delete account**.',
						'Type DELETE to confirm, then select **Delete my account** on the web or **Delete** in the app.',
					],
				},
				{
					type: 'p',
					text: 'This permanently removes your account, runs, routes, tracks, club memberships and preferences from our servers. If you delete it in the phone app, your runs and routes are also removed from that phone, including any not uploaded yet. Runs that were never part of this account stay there.',
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Can\'t get into the app? [[route:/delete-account|Delete your account]] explains how to ask for deletion without it.',
				},
			],
		},
	],
	related: ['privacy-zones', 'private-profile-and-follow-requests', 'live-tracking-and-safety', 'what-pro-includes'],
};
