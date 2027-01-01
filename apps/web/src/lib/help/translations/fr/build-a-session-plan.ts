import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'build-a-session-plan',
	title: 'Créer un plan de séance de yoga, de pilates ou de mobilité',
	summary: 'Rédigez une séquence minutée de postures tenues, d\'enchaînements et de répétitions, avec mouvements par côté et indications, puis enseignez-la, joignez-la à un cours et suivez-la.',
	sections: [
		{
			heading: 'Où le créer',
			blocks: [
				{
					type: 'p',
					text: 'Les plans de séance se rédigent sur le web. L\'app mobile les liste et les lance, mais n\'a pas encore d\'éditeur.',
				},
				{
					type: 'list',
					items: [
						'Pour vous-même : ouvrez [[route:/plans/new|Nouveau plan]] et choisissez **Plan de séance**, ou appuyez sur **Nouvelle séance** dans [[route:/sessions|Séances]].',
						'Pour votre club : dans l\'onglet **Modèles** du club, appuyez sur **Ajouter un modèle** et choisissez **Plan de séance**. Il est aussitôt enregistré comme modèle de club.',
					],
				},
			],
		},
		{
			heading: 'Le remplir',
			blocks: [
				{
					type: 'steps',
					items: [
						'Donnez-lui un **Titre** qui nomme la séquence, comme « Flow d\'ouverture des hanches, 45 min ».',
						'Ouvrez **Options** et ajoutez une **Discipline** (par exemple Vinyasa yoga) et le **Matériel** à prévoir, comme un tapis ou un reformer.',
						'Appuyez si vous le souhaitez sur **Ajouter un bloc** pour le découper en sections comme Échauffement, Debout et Retour au calme. Un plan sans blocs se déroule d\'une traite.',
						'Appuyez sur **Ajouter un mouvement** pour chaque posture ou exercice et saisissez son nom dans **Mouvement**.',
						'Choisissez son **Type** : **Tenue** pour une posture minutée, **Flow** pour un enchaînement de mouvements minuté, ou **Répét.** pour un exercice compté. Saisissez ensuite les **Secondes** ou les **Répétitions**.',
						'Appuyez sur un mouvement de la liste pour le rouvrir. **Monter** et **Descendre** changent sa place et, au-delà du bord d\'un bloc, le font passer dans le suivant.',
						'Cochez **Par côté (gauche & droite)** pour tout ce qui se fait de chaque côté. Le mouvement est exécuté une fois de chaque côté, il dure donc deux fois plus longtemps.',
						'Pour faire un mouvement plusieurs fois de suite, réglez **Nombre de fois**, jusqu\'à 20, et si vous le souhaitez un **Repos entre deux (s)**. Quand **Par côté (gauche & droite)** est coché, **Ordre des côtés** permet de choisir **Gauche puis droite à chaque fois** ou **Toutes à gauche, puis toutes à droite**.',
						'Ajoutez si vous le souhaitez un **Tempo** et une **Indication**, la consigne de respiration ou d\'alignement affichée à côté du mouvement pendant qu\'on le suit.',
						'Vérifiez la durée estimée que l\'éditeur calcule pour vous, puis appuyez sur **Enregistrer**.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Les noms de mouvements sont suggérés à partir de vos plans précédents pendant la saisie. Choisir une suggestion garantit que la même posture est écrite de la même façon partout.',
				},
			],
		},
		{
			heading: 'Le joindre à un cours',
			blocks: [
				{
					type: 'list',
					items: [
						'En créant un cours, choisissez le plan sous **Plan de séance**.',
						'Le cours est déjà créé ? Sur la page du cours, les organisateurs appuient sur **Associer à un événement de cours** dans la carte **Séquence de la séance**.',
					],
				},
				{
					type: 'p',
					text: 'Les participants voient alors la séquence complète sur la page du cours. Un plan privé reste privé pour tous les autres, mais les personnes inscrites au cours auquel vous le joignez peuvent le voir.',
				},
			],
		},
		{
			heading: 'Le suivre',
			blocks: [
				{
					type: 'p',
					text: 'Ouvrez le plan et appuyez sur **Démarrer la séance**. Appuyez sur **Démarrer** pour chaque mouvement minuté, sauf si vous avez désactivé **M\'attendre entre les étapes**. Pour les répétitions, appuyez sur **Terminer le mouvement** une fois fini. Vous pouvez mettre en **Pause**, **Reprendre** ou **Passer** une étape. Pour vous arrêter plus tôt, appuyez sur **Arrêter la séance** et choisissez **Vérifier et enregistrer**. Ce choix, ou la fin du dernier mouvement, ouvre un résumé de ce que vous avez fait et passé. Appuyez-y sur **Enregistrer la séance** pour l\'ajouter à votre journal de muscu.',
				},
				{
					type: 'p',
					text: 'Vous avez passé un mouvement ? Dans le résumé, appuyez sur **Faire maintenant** à côté, avant d\'enregistrer. Pour continuer plus tard, appuyez sur **Arrêter la séance** et choisissez **S\'arrêter pour l\'instant**. La séance reste sur cet appareil pendant 12 heures : ouvrez-y le plan et appuyez sur **Reprendre** pour repartir du début de l\'étape où vous étiez. Commencer une autre séance ou vous déconnecter la supprime. Rien n\'est ajouté à votre journal de muscu avant l\'enregistrement.',
				},
				{
					type: 'p',
					text: 'L\'app mobile propose le même suivi, lit les indications à voix haute, garde l\'écran allumé et continue de compter le temps si vous passez à une autre app. Sur le web, appuyez sur le haut-parleur en haut, **Activer la voix**, pour entendre quoi faire et pendant combien de temps.',
				},
			],
		},
		{
			heading: 'Le partager',
			blocks: [
				{
					type: 'list',
					items: [
						'Les deux se trouvent sous **Plus d\'actions**. **Rendre public** permet à tout le monde de le trouver et de le suivre. **Copier le lien de partage** rend le plan public et copie un lien qui fonctionne sans connexion.',
						'**Publier dans un club** : choisissez le club dans **Choisir un club…** et appuyez sur **Publier**. Il apparaît sous **Modèles de séance** dans l\'onglet **Modèles** du club, et les membres appuient sur **Adopter** pour obtenir leur propre copie.',
					],
				},
			],
		},
	],
	sources: {
		title: '2761214d4528b755',
		summary: '6ed93f306126bfd5',
		's0.heading': '75ab7687d1fdc4e6',
		's0.b0': '4c2393e2453c0847',
		's0.b1.i0': 'be6a427f8e3575ab',
		's0.b1.i1': '43033b89a725981f',
		's1.heading': 'd222e97495049181',
		's1.b0.i0': 'e1da2dcf855fd8cd',
		's1.b0.i1': '01906bb879797c4e',
		's1.b0.i2': '2e19d15f6adb30c7',
		's1.b0.i3': '4178a74d986586c6',
		's1.b0.i4': '0784d90b050afd0c',
		's1.b0.i5': '6424918abef60188',
		's1.b0.i6': '03673097f36c78e9',
		's1.b0.i7': '0671d0519638cb3a',
		's1.b0.i8': 'd02405ef4e9be33a',
		's1.b0.i9': '4f883b9f98fe5258',
		's1.b1': '63d86fc0ace9cb60',
		's2.heading': '27bf4831df1b4047',
		's2.b0.i0': '08f6e2680c9d0de7',
		's2.b0.i1': '91f068b693756ac2',
		's2.b1': '9021887b2281f1ca',
		's3.heading': '273869c12606c741',
		's3.b0': '88903c7e919a48da',
		's3.b1': 'eb52c9ffe948e7d3',
		's3.b2': 'a15c92fb040b8db4',
		's4.heading': '692991f8b622c079',
		's4.b0.i0': 'f1319aa8413cafdc',
		's4.b0.i1': '21ced8342dc5228c',
	},
};
