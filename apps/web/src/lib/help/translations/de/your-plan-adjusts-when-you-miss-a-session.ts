import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'your-plan-adjusts-when-you-miss-a-session',
	title: 'Dein Plan passt sich an, wenn du eine Einheit verpasst',
	summary: 'Mit Pro ändert dein Plan deine nächsten Läufe, wenn du eine Schlüsseleinheit, einen langen Lauf oder mehrere Tage verpasst, und du kannst die ursprüngliche Woche jederzeit behalten.',
	sections: [
		{
			heading: 'Was es macht',
			blocks: [
				{
					type: 'p',
					text: 'Manchmal kommt das Leben einem Plan dazwischen. Wenn du eine Schlüsseleinheit, einen langen Lauf oder mehrere Tage am Stück verpasst, berechnet Threkir, wie deine nächsten Läufe aussehen sollten, und ändert sie mit Pro für dich. Du musst nichts antippen.',
				},
				{
					type: 'p',
					text: 'Nach einer Änderung zeigt dein Plan, was sich geändert hat und warum.',
				},
			],
		},
		{
			heading: 'Was es auslöst',
			blocks: [
				{
					type: 'list',
					items: [
						'Du verpasst eine Schlüsseleinheit, zum Beispiel einen Tempo- oder Intervalllauf.',
						'Du verpasst einen langen Lauf.',
						'Du verpasst mehrere Tage hintereinander.',
						'Du kommst nach einer Pause von einer Woche oder mehr zurück und entscheidest dich, deinen Plan so zu lassen.',
						'Du startest deinen Plan nach einer Pause von vier Wochen oder mehr neu.',
					],
				},
				{
					type: 'p',
					text: 'Threkir prüft das, wenn du deinen Plan öffnest. Eine Änderung erscheint also beim nächsten Blick auf den Plan, nicht in dem Moment, in dem du einen Lauf verpasst. Ein verpasster lockerer Lauf fällt einfach weg: dafür ändert sich nichts.',
				},
			],
		},
		{
			heading: 'Was es nie macht',
			blocks: [
				{
					type: 'list',
					items: [
						'Es verlangt nie, dass du mehr läufst, als vor der Änderung für diese Woche geplant war.',
						'Es verschiebt nie deinen Wettkampftag.',
						'Es rührt nie das Tapering an, die leichteren Wochen vor deinem Rennen, und auch nicht die Wettkampfwoche.',
						'Es ändert nie Tage, die schon vorbei sind.',
						'Es ändert nie einen Plan, den dir dein Coach gegeben hat, ohne es deinem Coach mitzuteilen. Solange diese Person dein Coach ist, kann sie sehen, was sich geändert hat, aber nur du kannst die ursprüngliche Woche behalten.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Eine Einheit kann auf einen anderen Tag derselben Woche rücken, kürzer werden oder wegfallen. Nichts rückt in eine andere Woche.',
				},
			],
		},
		{
			heading: 'Die ursprüngliche Woche behalten',
			blocks: [
				{
					type: 'p',
					text: 'Wenn du die Woche lieber so hättest, wie sie war, wähle dort, wo die Änderung angezeigt wird, die ursprüngliche Woche. Deine Einheiten gehen auf die Tage und Distanzen zurück, die sie vorher hatten, außer denen, die du schon gelaufen bist, übersprungen oder seitdem geändert hast oder deren Tag vorbei ist.',
				},
				{
					type: 'p',
					text: 'Das geht auch, nachdem dein Pro geendet hat.',
				},
				{
					type: 'p',
					text: 'Wenn dein Coach dir den Plan gegeben und die Änderung schon gesehen hat, teilt Threkir dieser Person mit, wenn mindestens eine Einheit wiederhergestellt wird.',
				},
			],
		},
		{
			heading: 'Pro und kostenlos',
			blocks: [
				{
					type: 'p',
					text: 'Dein Trainingsplan ist kostenlos. Das gilt auch für die Vorschläge, die du selbst annimmst, zum Beispiel einen verpassten langen Lauf nachzuholen.',
				},
				{
					type: 'p',
					text: 'Dass sich der Plan selbst anpasst, gehört zu Pro. Ohne Pro bleibt dein Plan, wie er ist, und Threkir sagt dir, was Pro geändert hätte.',
				},
				{
					type: 'p',
					text: 'Siehe [[guide:what-pro-includes|Was Pro umfasst]] oder öffne [[route:/settings/upgrade|Pro & Unterstützung]].',
				},
			],
		},
	],
	sources: {
		title: 'ae4fc384b8f29add',
		summary: 'd1b5b6b9db2c7ce1',
		's0.heading': 'c74ea9dc9cd25b58',
		's0.b0': '4d4d13be2e6dffff',
		's0.b1': 'e2b30616edcb28af',
		's1.heading': 'dc120e888b431427',
		's1.b0.i0': '04ca151eb4dfbf1e',
		's1.b0.i1': 'ead84f4fb757ca0f',
		's1.b0.i2': '87f21dd47387bac3',
		's1.b0.i3': 'af9ec0cba838f655',
		's1.b0.i4': '1b2a5098052b8ff8',
		's1.b1': '0d3676720732af06',
		's2.heading': 'f19b41939205e435',
		's2.b0.i0': 'b3b37b02fd467db1',
		's2.b0.i1': '7f71eafa5764e403',
		's2.b0.i2': '6767bf794aa65911',
		's2.b0.i3': 'ee4547b1c01ff4ac',
		's2.b0.i4': '063f61535cd2fb1b',
		's2.b1': 'f14c71a464d168d2',
		's3.heading': 'a8db4341666c40cf',
		's3.b0': '26badcfd4e55dca1',
		's3.b1': '7b923dab4d8124c3',
		's3.b2': '037d246d251cccc1',
		's4.heading': '9908f65db822f658',
		's4.b0': '753bb2790000e857',
		's4.b1': 'fc3fed34c71d7381',
		's4.b2': '7f7d781c63c0ddd8',
	},
};
