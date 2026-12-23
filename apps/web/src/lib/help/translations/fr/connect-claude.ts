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
					text: 'Les applications connectées sont réservées aux membres de 18 ans et plus, et vous devez d\'abord avoir confirmé votre âge sur Threkir.',
				},
			],
		},
		{
			heading: 'Ce que Claude peut voir',
			blocks: [
				{
					type: 'list',
					items: [
						'Le résumé de vos sorties : date, type d\'activité, distance, durée, allure, temps et allure en mouvement, dénivelé, temps intermédiaires par kilomètre et par mile, tours, si vous avez saisi la sortie à la main et si vous l\'avez terminée.',
						'Vos totaux hebdomadaires, vos épreuves et vos records personnels.',
						'Vos objectifs : votre objectif de distance hebdomadaire, vos autres objectifs de course, et l\'épreuve visée et le temps cible de votre plan d\'entraînement en cours.',
						'Votre plan d\'entraînement : séances passées et à venir avec leurs étapes et leurs notes, la façon dont chacune a été faite, et si le plan a été écrit par vous, un coach ou un modèle. Une note qui mentionne la fréquence cardiaque n\'est pas transmise.',
						'Vos séances guidées, ainsi que vos séances de musculation (exercices, séries, répétitions et charges) et vos routines de musculation.',
						'Seulement si vous avez donné votre consentement aux données de santé : le score de ressenti (0 à 10) donné avant une séance guidée, avec sa question.',
						'Seulement si vous avez donné votre consentement aux données de santé : votre journal alimentaire (aliments, calories et nutriments de chaque repas, et totaux de chaque jour), l\'eau que vous avez notée chaque jour, et vos objectifs nutritionnels quotidiens avec ce qu\'il en reste.',
					],
				},
			],
		},
		{
			heading: 'Ce que Claude peut modifier',
			blocks: [
				{
					type: 'p',
					text: 'Chaque modification ci-dessous ne fonctionne qu\'une fois que Threkir l\'a activée. L\'écran de consentement les liste toutes, vous acceptez donc l\'ensemble en une fois.',
				},
				{
					type: 'list',
					items: [
						'Vos propres plans de séance : les créer, les modifier et les supprimer. Les plans de club et tout le reste restent inchangés.',
						'Les routines de musculation : en créer avec leurs exercices, séries, répétitions et charges, et supprimer celles qu\'il a créées. Les routines que vous avez faites restent inchangées.',
						'Votre journal alimentaire, seulement si vous avez donné votre consentement aux données de santé : ajouter des entrées (aliment, repas, heure, calories et nutriments), et modifier ou supprimer les entrées qu\'il a ajoutées au cours des 30 derniers jours. Il ne peut pas modifier les entrées que vous avez saisies vous-même.',
						'Votre entraînement : enregistrer une sortie que vous lui dites avoir faite (sans GPS ni fréquence cardiaque), et déplacer, modifier, ajouter ou sauter des séances prévues. Il peut aussi préparer un tout nouveau plan, qui ne démarre que lorsque vous le lancez vous-même dans l\'application. Une modification peut être annulée jusqu\'à ce que la séance soit faite ou modifiée à nouveau, et un plan de votre coach passe d\'abord par votre coach, sauf si vous choisissez autrement.',
						'Une sortie qu\'il enregistre reçoit votre visibilité par défaut pour les nouvelles sorties : si elle est publique, tout le monde peut la voir et vos abonnés sont prévenus.',
						'Vos objectifs, seulement après votre accord : votre objectif de distance hebdomadaire et vos autres objectifs de course, qu\'il peut définir, modifier ou supprimer. Chaque modification peut être annulée. L\'épreuve visée et le temps cible de votre plan ne changent que par votre plan.',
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
						'Vos traces GPS ou les lieux où vous avez couru.',
						'Votre fréquence cardiaque.',
						'Les sorties importées de Strava ou Garmin, ou toute donnée d\'Apple Santé ou de Health Connect. Claude apprend seulement combien ont été laissées de côté dans une semaine, une journée ou une vérification du plan, si l\'une est plus rapide qu\'un record qu\'il affiche, quelles séances prévues l\'une a validées, et si l\'une chevauche une sortie qu\'il essaie d\'enregistrer.',
						'Votre poids, votre taille, votre âge et votre sexe, même si votre objectif de protéines suit votre poids.',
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
						'Sur le web ou dans l\'application, ouvrez [[route:/settings/integrations|Intégrations]] dans les Paramètres.',
						'Sous **Applications connectées**, trouvez Claude, sélectionnez **Retirer l\'accès**, puis confirmez.',
					],
				},
				{
					type: 'p',
					text: 'Claude perd l\'accès immédiatement. Pour l\'utiliser à nouveau, reconnectez-le depuis Claude.',
				},
				{
					type: 'p',
					text: 'Si vous avez connecté Claude depuis plusieurs endroits, la carte sur le web liste chaque connexion avec sa date et l\'adresse vers laquelle elle vous renvoie. Sélectionnez **Retirer** pour en retirer une, ou **Retirer l\'accès** pour les retirer toutes.',
				},
				{
					type: 'p',
					text: 'Threkir vous envoie un e-mail chaque fois qu\'une application est connectée à votre compte, pour que vous puissiez retirer celle que vous ne reconnaissez pas.',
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
		's0.b2': '2be4827d773de564',
		's1.heading': '9de94b078fc1b438',
		's1.b0.i0': '0af85c0ef3c89f82',
		's1.b0.i1': '499906be736aa46f',
		's1.b0.i2': '94893a11914c47e3',
		's1.b0.i3': '0f19961256fcfd48',
		's1.b0.i4': 'c8871974cf10cc34',
		's1.b0.i5': '5d847328cca2f49a',
		's1.b0.i6': '97ab9ea4a91593bc',
		's2.heading': '8f5a043812a2a1a5',
		's2.b0': '5f3782058b743669',
		's2.b1.i0': 'f5c4be1cdc77bfe9',
		's2.b1.i1': '7329464d93b7c1ed',
		's2.b1.i2': '4ec1c7d27a66f5cf',
		's2.b1.i3': '6a20c6d855a31a77',
		's2.b1.i4': '9106320f40cae592',
		's2.b1.i5': 'db237191a0159a48',
		's3.heading': '1c45695d70e34218',
		's3.b0.i0': 'e097a8ee8903e42b',
		's3.b0.i1': 'b2e0a2eaaeb3ecb2',
		's3.b0.i2': '61f197c5a940d769',
		's3.b0.i3': 'a149482a1ecb1ea6',
		's3.b1': 'cd50f859cfb2e2fb',
		's4.heading': 'e5b80a9287804799',
		's4.b0.i0': '90b29c6cefeaa3c8',
		's4.b0.i1': 'd31515448c9ae7f8',
		's4.b1': '0c59a7140cb62c0c',
		's4.b2': '0aed2da779dd93c4',
		's4.b3': 'e5417af0e192a04d',
	},
};
