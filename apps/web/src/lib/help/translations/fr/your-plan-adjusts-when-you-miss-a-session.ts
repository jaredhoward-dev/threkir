import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'your-plan-adjusts-when-you-miss-a-session',
	title: 'Votre plan s\'adapte quand vous manquez une séance',
	summary: 'Avec Pro, votre plan modifie vos prochaines courses quand vous manquez une séance clé, une sortie longue ou plusieurs jours, et vous pouvez toujours garder la semaine d\'origine.',
	sections: [
		{
			heading: 'Ce que ça fait',
			blocks: [
				{
					type: 'p',
					text: 'La vie bouscule parfois un plan. Quand vous manquez une séance clé, une sortie longue ou plusieurs jours de suite, Threkir calcule à quoi devraient ressembler vos prochaines courses et, avec Pro, les modifie pour vous. Vous n\'avez rien à toucher.',
				},
				{
					type: 'p',
					text: 'Après une modification, votre plan indique ce qui a changé et pourquoi.',
				},
			],
		},
		{
			heading: 'Ce qui le déclenche',
			blocks: [
				{
					type: 'list',
					items: [
						'Vous manquez une séance clé, par exemple une séance au seuil ou de fractionné.',
						'Vous manquez une sortie longue.',
						'Vous manquez plusieurs jours de suite.',
						'Vous revenez après une pause d\'une semaine ou plus et vous choisissez de garder votre plan tel quel.',
						'Vous recommencez votre plan après une pause de quatre semaines ou plus.',
					],
				},
				{
					type: 'p',
					text: 'Threkir vérifie quand vous ouvrez votre plan. Une modification apparaît donc la prochaine fois que vous le regardez, pas au moment où vous manquez une course. Une course facile manquée est simplement laissée de côté : rien ne change pour elle.',
				},
			],
		},
		{
			heading: 'Ce qu\'il ne fait jamais',
			blocks: [
				{
					type: 'list',
					items: [
						'Il ne demande jamais plus de course que la semaine n\'en prévoyait.',
						'Il ne déplace jamais le jour J.',
						'Il ne touche jamais à l\'affûtage, les semaines plus légères avant votre épreuve, ni à la semaine de l\'épreuve.',
						'Il ne modifie jamais les jours déjà passés.',
						'Il ne modifie jamais un plan donné par votre coach sans prévenir ce dernier. Tant que cette personne est votre coach, elle peut voir ce qui a changé, mais vous seul pouvez garder la semaine d\'origine.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Une séance peut passer à un autre jour de la même semaine, être raccourcie ou supprimée. Rien ne passe dans une autre semaine.',
				},
			],
		},
		{
			heading: 'Garder la semaine d\'origine',
			blocks: [
				{
					type: 'p',
					text: 'Si vous préférez la semaine telle qu\'elle était, choisissez de garder la semaine d\'origine là où la modification est affichée. Vos séances retrouvent les jours et les distances qu\'elles avaient avant, sauf celles que vous avez déjà courues, ignorées ou modifiées depuis, ou dont le jour est passé.',
				},
				{
					type: 'p',
					text: 'Vous pouvez le faire même après la fin de votre Pro.',
				},
				{
					type: 'p',
					text: 'Si votre coach vous a donné le plan et a déjà vu la modification, Threkir l\'informe quand au moins une séance est rétablie.',
				},
			],
		},
		{
			heading: 'Pro et gratuit',
			blocks: [
				{
					type: 'p',
					text: 'Votre plan d\'entraînement est gratuit. Les suggestions que vous acceptez vous-même le sont aussi, comme rattraper une sortie longue manquée.',
				},
				{
					type: 'p',
					text: 'Le plan qui s\'adapte tout seul fait partie de Pro. Sans Pro, votre plan reste tel quel, et Threkir vous indique ce que Pro aurait modifié.',
				},
				{
					type: 'p',
					text: 'Consultez [[guide:what-pro-includes|Ce que comprend Pro]] ou ouvrez [[route:/settings/upgrade|Pro et soutien]].',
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
