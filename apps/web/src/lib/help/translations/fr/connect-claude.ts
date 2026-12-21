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
					text: 'Les applications connectées sont réservées aux membres de 18 ans et plus, et vous devez d\'abord avoir confirmé votre âge sur Threkir. Claude Code ne peut pas encore se connecter à Threkir.',
				},
			],
		},
		{
			heading: 'Ce que Claude peut voir',
			blocks: [
				{
					type: 'list',
					items: [
						'Les résumés de vos courses : date, type d\'activité, distance, temps, allure, dénivelé et tours.',
						'Vos totaux hebdomadaires, vos courses à venir et vos records personnels.',
						'Votre plan d\'entraînement, passé et à venir, avec les étapes et les notes de chaque séance. Une note qui mentionne la fréquence cardiaque n\'est pas transmise.',
						'Vos séances guidées.',
						'Seulement si vous avez donné votre consentement pour les données de santé : votre journal alimentaire, vos objectifs nutritionnels quotidiens et la note de ressenti donnée avant une séance guidée.',
					],
				},
			],
		},
		{
			heading: 'Ce que Claude peut modifier',
			blocks: [
				{
					type: 'p',
					text: 'Claude ne peut modifier que ce que Threkir a activé. L\'écran de consentement en dresse la liste, vous acceptez donc l\'ensemble une seule fois.',
				},
				{
					type: 'list',
					items: [
						'Vos propres plans de séance : les créer, les modifier et les supprimer.',
						'Votre journal alimentaire, si vous avez donné votre consentement pour les données de santé : ajouter des repas, et modifier ou supprimer les repas qu\'il a ajoutés au cours des 30 derniers jours.',
						'Votre entraînement : enregistrer une course dont vous lui parlez, et déplacer, modifier, ajouter ou sauter des séances prévues. Une modification peut être annulée tant que la séance n\'est pas faite ou modifiée à nouveau, et une modification d\'un plan de votre coach lui est d\'abord envoyée, sauf si vous en décidez autrement.',
					],
				},
			],
		},
		{
			heading: 'Ce que Claude ne peut pas voir',
			blocks: [
				{
					type: 'list',
					items: [
						'Vos traces GPS ou les endroits où vous avez couru.',
						'Votre fréquence cardiaque.',
						'Tout ce qui vient de quatre sources : Apple Health, Health Connect, Strava et Garmin. Claude n\'en apprend que quelques faits, comme le nombre d\'activités laissées de côté dans une semaine, pour pouvoir vous dire quand il en manque.',
						'Votre poids, votre taille, votre âge et votre sexe.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Comme ces quatre sources sont laissées de côté, les totaux hebdomadaires de Claude peuvent être inférieurs à ceux de l\'application. Consultez [[guide:your-data-and-privacy|Vos données et votre vie privée]] pour savoir comment Threkir traite vos données.',
				},
			],
		},
		{
			heading: 'Déconnecter Claude',
			blocks: [
				{
					type: 'steps',
					items: [
						'Sur le web, ouvrez [[route:/settings/integrations|Intégrations]] dans les Paramètres.',
						'Sous **Applications connectées**, trouvez Claude, sélectionnez **Retirer l\'accès**, puis confirmez.',
					],
				},
				{
					type: 'p',
					text: 'Claude perd l\'accès immédiatement. Pour l\'utiliser à nouveau, reconnectez-le depuis Claude.',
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
		's0.b2': '46b5ab49c5c37ddf',
		's1.heading': '9de94b078fc1b438',
		's1.b0.i0': 'f945ed5dcfb3c950',
		's1.b0.i1': '499906be736aa46f',
		's1.b0.i2': 'f4027332b856dfed',
		's1.b0.i3': '3c8e5a2c418f5c1a',
		's1.b0.i4': '51a9ecfab8f05a74',
		's2.heading': '8f5a043812a2a1a5',
		's2.b0': '7f95f67b77f9b049',
		's2.b1.i0': '516994425ad515d4',
		's2.b1.i1': 'fad78ac9ccfa371b',
		's2.b1.i2': '76c4b49b871c1db5',
		's3.heading': '1c45695d70e34218',
		's3.b0.i0': 'e097a8ee8903e42b',
		's3.b0.i1': 'b2e0a2eaaeb3ecb2',
		's3.b0.i2': 'a5e7b9b14129cf11',
		's3.b0.i3': '2b6cd5c37e365cc3',
		's3.b1': 'cd50f859cfb2e2fb',
		's4.heading': 'e5b80a9287804799',
		's4.b0.i0': '444fa84698007fb7',
		's4.b0.i1': 'd31515448c9ae7f8',
		's4.b1': '0c59a7140cb62c0c',
	},
};
