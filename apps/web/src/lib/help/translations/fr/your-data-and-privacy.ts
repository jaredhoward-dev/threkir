import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'your-data-and-privacy',
	title: 'Vos données et votre vie privée',
	summary: 'Voyez ce que les autres peuvent voir, choisissez qui voit vos nouvelles courses, téléchargez tout ce que nous détenons sur vous et supprimez votre compte.',
	sections: [
		{
			heading: 'Ce que les autres peuvent voir',
			blocks: [
				{
					type: 'list',
					items: [
						'Votre page de profil, avec votre nom affiché, votre photo, vos nombres d\'abonnés et vos courses publiques, peut être ouverte par toute personne disposant de son lien. Avec un profil privé, seuls les abonnés que vous acceptez voient vos courses et vos listes d\'abonnés ; voir [[guide:private-profile-and-follow-requests|Rendre votre profil privé et accepter des abonnés]].',
						'Les courses que vous rendez publiques apparaissent sur votre profil et dans le fil. Les courses privées ne sont visibles que par vous.',
						'Votre appartenance à un club public, et tout ce que vous y publiez, peut être vu par les personnes qui peuvent voir le club.',
						'Tant que vous partagez un lien en direct, la course en cours peut être vue par toute personne disposant du lien.',
						'Une photo pour laquelle vous cochez **Afficher sur la page de l\'épreuve**, sur une course publique liée à une épreuve, apparaît sur la page publique de cette épreuve avec sa légende et votre nom. Décochez l\'option, ou rendez la course privée, pour la retirer.',
					],
				},
				{
					type: 'p',
					text: 'Les zones de confidentialité masquent le début et la fin de vos traces partout où quelqu\'un d\'autre les voit. Voir [[guide:privacy-zones|Masquer votre domicile avec les zones de confidentialité]].',
				},
			],
		},
		{
			heading: 'Choisir qui voit vos nouvelles courses',
			blocks: [
				{
					type: 'steps',
					items: [
						'Sur le web, ouvrez [[route:/settings/privacy|Confidentialité et partage]] dans les Réglages et choisissez une **Visibilité par défaut des nouvelles courses**. Dans l\'app mobile, il s\'agit de **Confidentialité par défaut des courses** sous **Confidentialité et partage** dans l\'onglet **Vous**.',
						'Pour modifier une seule course plus tard, ouvrez-la et touchez **Privé** ou **Public** sous son titre. Avant qu\'une course devienne publique, l\'app vous demande confirmation et vous montre ce que vos zones de confidentialité masqueront.',
					],
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'Seul **Public** rend les nouvelles courses visibles par les autres. Les courses n\'ont pas encore de réglage réservé aux abonnés : choisir les abonnés par défaut garde donc vos nouvelles courses privées, et vos abonnés ne les verront pas.',
				},
				{
					type: 'list',
					items: [
						'**M\'afficher dans la recherche par nom** : désactivez-le pour que votre compte n\'apparaisse pas dans les recherches par nom. Votre profil et vos courses publiques peuvent toujours être ouverts par toute personne qui a le lien.',
						'**M\'afficher dans Coureurs à proximité**, là où il est proposé : désactivé par défaut. Une fois activé, les coureurs proches de la zone que vous avez définie peuvent vous trouver. Seule une zone approximative est enregistrée, jamais votre position en direct.',
					],
				},
			],
		},
		{
			heading: 'Télécharger vos données',
			blocks: [
				{
					type: 'p',
					text: 'Sur le web, ouvrez **Compte** dans les Réglages et choisissez **Télécharger mes données** sous **Vos données**. L\'appli mobile a le même écran sous **Compte**, dans l\'onglet **Vous**.',
				},
				{
					type: 'list',
					items: [
						'**Tout** : un zip avec la liste de vos courses pour un tableur, un fichier GPX par course avec carte que d\'autres applis de course peuvent importer, et une copie complète de votre compte, discussions avec le coach et messages compris, que vous pouvez restaurer. Il est créé sur notre serveur, vous pouvez donc fermer l\'appli ; nous vous prévenons quand il est prêt, et il est conservé 7 jours.',
						'**La liste de mes courses** : un fichier de tableur avec une ligne par course, dans vos unités et à votre heure locale.',
						'**Autres formats** regroupe les anciens choix : une sauvegarde faite sur votre appareil, vos courses en JSON sur le web et les fichiers GPX seuls. Les comptes gratuits peuvent demander un téléchargement à notre serveur deux fois par heure, les comptes Pro huit fois.',
						'Pour récupérer une copie, ouvrez **Importer des courses** sous **Vos données** et choisissez **Restaurer une copie**.',
					],
				},
			],
		},
		{
			heading: 'Restaurer un élément supprimé',
			blocks: [
				{
					type: 'p',
					text: 'Seulement quand Threkir l\'active : une entrée alimentaire, une séance de gym, une routine de gym, un plan de séance, un repas enregistré ou une recette que vous supprimez va dans **Supprimés récemment** et y reste 28 jours. Ensuite, la suppression est définitive. Tant que ce n\'est pas activé, tout ce que vous supprimez l\'est définitivement, tout de suite.',
				},
				{
					type: 'steps',
					items: [
						'Sur le web, ouvrez **Compte** dans les Réglages, puis **Supprimés récemment** sous **Vos données**. Dans l\'app mobile, vous le trouverez sous **Compte**, dans l\'onglet **Vous**.',
						'Sélectionnez **Restaurer** pour récupérer un élément. La page indique le temps qu\'il reste à chacun.',
						'Pour effacer un élément plus tôt, sélectionnez **Supprimer définitivement** et confirmez. Sur le web, vous pouvez aussi choisir **Supprimer définitivement** au moment de supprimer une séance de gym, une routine de gym ou un plan de séance.',
					],
				},
				{
					type: 'p',
					text: 'Si un cours de club utilise une routine de gym ou un plan de séance que vous supprimez, le cours le perd tout de suite. La restauration ne le rattache au cours que si vous organisez encore ce cours et que rien d\'autre n\'y a été rattaché depuis.',
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'Les courses sont activées séparément. Une fois que c\'est fait, une course restaurée revient avec sa carte, ses photos, ses kudos et ses commentaires. Si Threkir indique qu\'une suppression est irréversible, la course est supprimée définitivement, tout de suite.',
				},
			],
		},
		{
			heading: 'Supprimer votre compte',
			blocks: [
				{
					type: 'steps',
					items: [
						'Téléchargez d\'abord tout ce que vous voulez garder. La suppression est irréversible.',
						'Sur le web, ouvrez **Compte** dans les Réglages et sélectionnez **Supprimer le compte** sous **Zone de danger**. Dans l\'app mobile, ouvrez **Compte** dans l\'onglet **Vous** et touchez **Supprimer le compte**.',
						'Saisissez SUPPRIMER pour confirmer, puis sélectionnez **Supprimer mon compte** sur le web ou **Supprimer** dans l\'app.',
					],
				},
				{
					type: 'p',
					text: 'Cela supprime définitivement votre compte, vos courses, vos itinéraires, vos traces, vos adhésions à des clubs et vos préférences de nos serveurs. Si vous le supprimez dans l\'app du téléphone, vos courses et itinéraires sont aussi supprimés de ce téléphone, y compris ceux qui ne sont pas encore envoyés. Les courses qui n\'ont jamais fait partie de ce compte y restent.',
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Vous n\'arrivez pas à accéder à l\'app ? [[route:/delete-account|Supprimer votre compte]] explique comment demander la suppression sans elle.',
				},
			],
		},
	],
	sources: {
		title: 'd180bf422ce3bba9',
		summary: '2b4cc5410b0eb4b6',
		's0.heading': '4158a516fb61f91b',
		's0.b0.i0': '6ef16a07f5e1d2dc',
		's0.b0.i1': '9a700fce5a4094fc',
		's0.b0.i2': 'dc76446c63a054d2',
		's0.b0.i3': '483ea8dba216e43c',
		's0.b0.i4': 'cc3a91ab3dc6a2a6',
		's0.b1': '0bbe7c39a03a9a09',
		's1.heading': 'ac353e580fc0908f',
		's1.b0.i0': 'bf8692c8ac6194c3',
		's1.b0.i1': '8b40e69003586cd6',
		's1.b1': 'bdd9bb09bf384ad6',
		's1.b2.i0': 'aab065e45ac34e20',
		's1.b2.i1': 'af52470fc68dc9fb',
		's2.heading': 'fdbb4b35c4c483a4',
		's2.b0': 'b5d496dd26578a75',
		's2.b1.i0': 'c8a6a0892d69ccb6',
		's2.b1.i1': '6e5ab8a2a6e18194',
		's2.b1.i2': 'ae5734791b24714c',
		's2.b1.i3': 'b4f249757f7867a1',
		's3.heading': '5aeffd23fd4ffca9',
		's3.b0': '593d7ef6d6436807',
		's3.b1.i0': '2ad6ac4e40c012a8',
		's3.b1.i1': 'ee2da43722923b58',
		's3.b1.i2': '2090bc38fc3836e6',
		's3.b2': '744d7f36954d98c9',
		's3.b3': '22ea5a245447a044',
		's4.heading': '7ab60595358e5d64',
		's4.b0.i0': '1ff19ec591d3e32c',
		's4.b0.i1': '4875a916b34863e4',
		's4.b0.i2': '830592d994cabb71',
		's4.b1': '681b3186030b78d0',
		's4.b2': '4abf7820527a0449',
	},
};
