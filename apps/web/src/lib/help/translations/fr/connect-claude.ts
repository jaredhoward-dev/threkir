import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'connect-claude',
	title: 'Connecter Claude à votre entraînement',
	summary: 'Laissez Claude lire vos courses et votre plan, voyez ce qu\'il peut voir ou modifier et ce qu\'il ne peut pas, et retirez son accès quand vous le souhaitez.',
	sections: [
		{
			heading: 'Connecter Claude',
			blocks: [
				{
					type: 'steps',
					items: [
						'Dans Claude sur le web ou dans l\'application de bureau, ouvrez les Paramètres, puis Connecteurs, et ajoutez un connecteur personnalisé avec cette adresse : https://mcbgrgvegqcmdmtraikl.supabase.co/functions/v1/mcp',
						'Choisissez Connecter. Claude vous envoie vers Threkir ; connectez-vous si on vous le demande.',
						'Threkir indique quelle application demande l\'accès, l\'adresse vers laquelle vous serez renvoyé et tout ce qu\'elle pourra voir et modifier. N\'autorisez que si vous avez vous-même lancé la connexion depuis cette adresse.',
						'Sélectionnez **Autoriser l\'accès** pour connecter, ou **Refuser** pour arrêter. Dans les deux cas, vous revenez à Claude.',
					],
				},
				{
					type: 'p',
					text: 'Une fois connecté, Claude peut utiliser votre entraînement dans n\'importe quelle conversation, y compris dans l\'application Claude sur téléphone. Demandez-lui par exemple comment s\'est passée votre semaine ou ce que votre plan prévoit demain.',
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'Les applications connectées sont réservées aux membres de 18 ans et plus, et vous devez d\'abord avoir confirmé votre âge sur Threkir. Pour utiliser Threkir dans Claude Code, ajoutez-le dans Claude comme ci-dessus, puis connectez-vous à Claude Code avec le même compte Claude. Ajouter cette adresse directement dans Claude Code ne fonctionne pas encore.',
				},
			],
		},
		{
			heading: 'Ce qu\'une application connectée peut voir',
			blocks: [
				{
					type: 'list',
					items: [
						'Les résumés de vos courses : date, type d\'activité, distance, temps, allure, temps en mouvement et allure en mouvement, dénivelé, temps intermédiaires et tours.',
						'Vos totaux hebdomadaires, vos objectifs, vos épreuves et vos records personnels.',
						'Votre plan d\'entraînement, passé et à venir, avec les étapes et les notes de chaque séance. Une note qui mentionne la fréquence cardiaque n\'est pas transmise.',
						'Vos séances guidées, vos séances de musculation (exercices, séries, répétitions et charges) et vos routines de musculation.',
						'Seulement si vous avez donné votre consentement aux données de santé : votre journal alimentaire, l\'eau que vous avez notée chaque jour, vos objectifs nutritionnels quotidiens et la note de ressenti donnée avant une séance guidée.',
						'Uniquement quand Threkir l\'active, et seulement pour une application pour laquelle vous l\'activez : les titres et les notes de vos courses. C\'est un choix à part pour chaque application, désactivé tant que vous ne l\'activez pas, car les notes peuvent contenir des informations de santé. Un titre ou une note qui mentionne la fréquence cardiaque n\'est pas transmis.',
						'Uniquement quand Threkir l\'active : vos chaussures et vélos, le nom et la distance de vos itinéraires enregistrés, vos badges, séries et défis, ainsi que vos unités, le premier jour de votre semaine et votre activité par défaut.',
						'Uniquement quand Threkir l\'active, et seulement si vous avez donné votre consentement aux données de santé : vos scores d\'état de forme et de charge d\'entraînement, ainsi que vos repas enregistrés, vos recettes et votre plan nutritionnel.',
					],
				},
			],
		},
		{
			heading: 'Ce qu\'une application connectée peut modifier',
			blocks: [
				{
					type: 'p',
					text: 'Une application connectée ne peut modifier que ce que Threkir a activé. L\'écran de consentement en dresse la liste avant la connexion.',
				},
				{
					type: 'list',
					items: [
						'Vos propres plans de séance : les créer, les modifier et les supprimer.',
						'Votre journal alimentaire, si vous avez donné votre consentement aux données de santé : ajouter des repas, et modifier ou supprimer les repas qu\'elle a ajoutés au cours des 30 derniers jours.',
						'Votre entraînement : enregistrer une course dont vous lui parlez, et déplacer, modifier, ajouter ou ignorer des séances prévues. Une modification peut être annulée tant que la séance n\'est pas faite ou modifiée à nouveau, et une modification d\'un plan de votre coach lui est d\'abord envoyée, sauf si vous en décidez autrement. Elle peut retirer une course qu\'elle a enregistrée si vous ne l\'avez pas modifiée depuis. Elle peut aussi préparer un tout nouveau plan, qui ne démarre que lorsque vous le lancez vous-même dans l\'app.',
						'Votre objectif de distance hebdomadaire et vos autres objectifs de course, seulement après votre accord : les définir, les modifier ou les supprimer. Chaque modification peut être annulée.',
						'Vos routines de musculation : en créer de nouvelles et supprimer celles qu\'elle a créées.',
						'Uniquement quand Threkir l\'active : enregistrer une séance de musculation ou une séance guidée dont vous lui parlez, et retirer une séance qu\'elle a enregistrée si vous ne l\'avez pas modifiée depuis.',
						'Uniquement quand Threkir l\'active, et seulement si vous avez donné votre consentement aux données de santé : enregistrer un poids que vous lui indiquez.',
						'Uniquement quand Threkir l\'active : marquer une séance prévue comme faite ou non faite ; mettre un plan en pause, le reprendre ou le renommer ; ajouter ou modifier une épreuve et son temps visé ; et ajouter des chaussures et des vélos.',
						'Uniquement quand Threkir l\'active, et seulement si vous avez donné votre consentement aux données de santé : ajouter l\'eau que vous lui dites avoir bue, et modifier ou supprimer l\'eau qu\'elle a ajoutée au cours des 30 derniers jours. Cela ne lui permet pas de modifier l\'eau que vous avez ajoutée vous-même.',
						'Uniquement quand Threkir l\'active, et seulement si vous avez donné votre consentement aux données de santé : noter un de vos repas enregistrés ou une de vos recettes. Cela ne lui permet pas de modifier le repas enregistré ou la recette.',
						'Uniquement quand Threkir l\'active, et seulement si vous avez donné votre consentement aux données de santé : créer un plan nutritionnel si vous n\'en suivez aucun. Elle ne peut ni modifier ni supprimer un plan nutritionnel.',
					],
				},
			],
		},
		{
			heading: 'Modifier et supprimer ce que vous avez saisi',
			blocks: [
				{
					type: 'p',
					text: 'Une application connectée ne peut pas modifier ni supprimer les courses, séances de musculation, routines, séances guidées terminées et repas que vous avez saisis vous-même, sauf si vous l\'autorisez. Vous ne pouvez le faire que quand Threkir l\'active. Voici comment cela fonctionne à partir de ce moment :',
				},
				{
					type: 'list',
					items: [
						'Uniquement quand Threkir l\'active, vous choisissez un niveau pour chaque application : lecture seule ; ajout ; ou ajout, modification et suppression. Si Threkir active ensuite quelque chose qui ne figurait pas sur l\'écran de consentement d\'une application connectée, cela reste désactivé pour elle tant que vous ne la reconnectez pas ou ne l\'autorisez pas.',
						'Pour la plupart de ces modifications, Threkir vous demande d\'abord votre accord, et vous le donnez dans la conversation ou dans Threkir. Uniquement quand Threkir l\'active, la question peut s\'afficher dans la conversation. Elle vient de Threkir et montre ce que vous avez maintenant et ce que cela deviendrait. Seule votre propre réponse compte. Si vous ne répondez pas, rien ne change : la question attend 24 heures dans **En attente de votre réponse**, sous **Compte** dans les Réglages. Quelques modifications se font tout de suite. Vous pouvez annuler celles-ci : retirer une paire de chaussures ou un vélo, indiquer la paire de chaussures ou le vélo utilisé pour une course, renommer un itinéraire enregistré, y associer une course. Mettre fin à un plan ne peut pas être annulé, donc Threkir vous demande toujours d\'abord votre accord : votre plan ne prend fin que si vous dites oui.',
						'Ce que l\'application supprime reste 28 jours dans **Supprimés récemment**, sous **Compte** dans les Réglages. Vous pouvez le restaurer, ou le supprimer définitivement à tout moment. Voir [[guide:your-data-and-privacy|Vos données et votre vie privée]].',
						'Les activités d\'Apple Santé, de Santé Connect, de Strava et de Garmin restent inchangées. La distance et le temps d\'une course que vous avez enregistrée en direct aussi.',
						'Avec le dernier niveau, elle peut aussi modifier vos chaussures, vélos, itinéraires enregistrés, eau notée, repas enregistrés, recettes, unités, premier jour de la semaine et activité par défaut.',
					],
				},
			],
		},
		{
			heading: 'Ce qu\'une application connectée ne peut pas voir',
			blocks: [
				{
					type: 'list',
					items: [
						'Vos traces GPS ou les endroits où vous avez couru.',
						'Votre fréquence cardiaque.',
						'Tout ce qui vient de quatre sources : Apple Santé, Santé Connect, Strava et Garmin. Une application connectée n\'en apprend que quelques faits, comme le nombre d\'activités laissées de côté dans une semaine, pour pouvoir vous dire quand il en manque.',
						'Votre poids, votre taille, votre âge et votre sexe.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Comme ces quatre sources sont laissées de côté, les totaux hebdomadaires d\'une application connectée peuvent être inférieurs à ceux de Threkir. Consultez [[guide:your-data-and-privacy|Vos données et votre vie privée]] pour savoir comment Threkir traite vos données.',
				},
			],
		},
		{
			heading: 'Déconnecter une application',
			blocks: [
				{
					type: 'steps',
					items: [
						'Sur le web, ouvrez [[route:/settings/integrations|Intégrations]] dans les Réglages.',
						'Sous **Applications connectées**, trouvez l\'application, sélectionnez **Retirer l\'accès**, puis confirmez.',
					],
				},
				{
					type: 'p',
					text: 'L\'application perd l\'accès immédiatement. Pour l\'utiliser à nouveau, reconnectez-la depuis cette application.',
				},
			],
		},
	],
	sources: {
		'title': '243429f98990f181',
		'summary': 'a62dd741e093c021',
		's0.heading': 'afbabbba4f2d2481',
		's0.b0.i0': '7e474de1af2372a0',
		's0.b0.i1': '9482f2ecd0dba5e3',
		's0.b0.i2': '83259a825df789f9',
		's0.b0.i3': '567f0bfda9b46a03',
		's0.b1': '955f6395e9720d9f',
		's0.b2': 'd6d42c3a6d02baee',
		's1.heading': '2e1291aa439efb1c',
		's1.b0.i0': '7be3a2824944a98b',
		's1.b0.i1': 'a3f85f8691a60cab',
		's1.b0.i2': 'f4027332b856dfed',
		's1.b0.i3': 'a39e0cf3717de8bb',
		's1.b0.i4': '9efded42bad3aa5a',
		's1.b0.i5': '420724303ab577c0',
		's1.b0.i6': 'eb28db4dfa83e03f',
		's1.b0.i7': 'da9db59c998938bf',
		's2.heading': 'c6c431deae8bd02c',
		's2.b0': '93ec7ebd022f6e0e',
		's2.b1.i0': '516994425ad515d4',
		's2.b1.i1': 'fad78ac9ccfa371b',
		's2.b1.i2': '0f351b994abbfcb6',
		's2.b1.i3': '44fab601485f352c',
		's2.b1.i4': '1655523eb54383bb',
		's2.b1.i5': '7780e86679692e75',
		's2.b1.i6': 'bb6dfccffc38d8c0',
		's2.b1.i7': '223c71b7128210b7',
		's2.b1.i8': '6def49498f387157',
		's2.b1.i9': 'f46549de63c02e2e',
		's2.b1.i10': '8fa49ce2ebc5848f',
		's3.heading': 'cc8afd6e855b7d29',
		's3.b0': '7de1ebcaa92433c0',
		's3.b1.i0': '39ffe2ebde18564a',
		's3.b1.i1': 'ede4f7346e11902f',
		's3.b1.i2': '407a4961140c83a6',
		's3.b1.i3': '32523a7b9225867c',
		's3.b1.i4': 'd2fdd25b4fad99ac',
		's4.heading': '67feff885012246b',
		's4.b0.i0': 'e097a8ee8903e42b',
		's4.b0.i1': 'b2e0a2eaaeb3ecb2',
		's4.b0.i2': '05edcff2de08ddfa',
		's4.b0.i3': '2b6cd5c37e365cc3',
		's4.b1': 'ef16fc85624d833a',
		's5.heading': '74deb654c313954d',
		's5.b0.i0': '444fa84698007fb7',
		's5.b0.i1': 'fc8d53f95c0e7fa5',
		's5.b1': '9a70ab5e7b789189',
	},
};
