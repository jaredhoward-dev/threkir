import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'park-collections',
	title: "Collections de parcs : parcs à cocher, badges à gagner, parcs près de vous",
	summary: "Ce qu'est une collection, comment un parc obtient sa coche, pourquoi un parc à plusieurs zones compte une fois, les quatre niveaux de badge et comment fonctionne Parcs près de vous.",
	sections: [
		{
			heading: "Ce qu'est une collection de parcs",
			blocks: [
				{ type: 'p', text: "Une collection de parcs est une liste de parcs à cocher en courant un parcours de parc dans chacun : les parcs nationaux des États-Unis, les parcs de Virginie. Vous les trouverez sous [[route:/collections|Collections de parcs]], ou dans le bandeau sous **À courir quand vous voulez** dans [[route:/races|Épreuves et parcours]]. Chaque carte indique combien de parcs compte la liste et, si vous êtes connecté, combien vous en avez cochés, par exemple **4 sur 32**." },
				{
					type: 'list',
					items: [
						"Une collection est une règle, pas une liste figée. Quand un nouveau parc avec un parcours est ajouté et qu'il correspond à la règle, il rejoint la liste de lui-même.",
						"La page d'un parc indique, sous **Fait partie de**, les collections dont il fait partie, avec votre progression dans chacune.",
						"Ouvrez une collection pour voir sa liste : chaque parc, **Fait** ou **Pas encore**, et le jour où vous l'avez couru. Déconnecté, la liste s'affiche quand même, avec la ligne **Connectez-vous pour voir ceux que vous avez courus**.",
					],
				},
			],
		},
		{
			heading: "Comment un parc obtient sa coche",
			blocks: [
				{ type: 'p', text: "Un parc est coché quand l'une de vos courses a été chronométrée sur n'importe quel parcours de parc qu'il contient, selon la même règle que les badges de parc : une course à pied, enregistrée ou importée, qui passe chaque point de contrôle d'un parcours pendant que ce parcours est ouvert. Le jour affiché est celui de la première course de ce type. Il n'y a rien à appuyer : les coches sont calculées à partir de vos courses chaque fois que vous ouvrez la liste." },
				{
					type: 'list',
					items: [
						"Un parc chargé en plusieurs zones est un seul parc. Les cinq zones de Yellowstone font une seule coche, et la liste nomme le parc entier, avec le nombre de zones à côté.",
						"Un parc dont aucun parcours n'est ouvert indique **Fermé pour l'instant**. Il reste dans la liste mais ne compte dans le total que lorsqu'un parcours rouvre : une fermeture ne vous bloque pas et ne laisse pas un parc que personne ne peut courir.",
						"Une course sur un parcours fermé n'obtient ni temps ni coche. Une coche gagnée pendant que le parcours était ouvert ne reste que tant que le parcours est ouvert.",
					],
				},
				{ type: 'note', tone: 'caution', text: "Une course est comparée aux parcours de parc sur nos serveurs peu après son enregistrement ou son import. Une nouvelle coche peut mettre quelques minutes à apparaître." },
			],
		},
		{
			heading: "Les badges",
			blocks: [
				{ type: 'p', text: "Chaque collection a sa propre échelle de badges à quatre niveaux, gagnés à un quart, la moitié, les trois quarts et la totalité des parcs qui peuvent être courus : bronze à 25 %, argent à 50 %, or à 75 % et platine à 100 %. La part est comptée sur les parcs ayant un parcours ouvert, le même total que celui de la liste, de sorte que le badge et la liste concordent toujours." },
				{
					type: 'list',
					items: [
						"Un badge n'est jamais repris. Un parc ajouté plus tard à la liste fait baisser votre part mais vous gardez chaque niveau gagné.",
						"Une collection de moins de trois parcs courables n'attribue aucun badge, quel que soit le nombre que vous en avez courus.",
						"Les badges de collection apparaissent avec vos autres badges sur votre profil et dans le fil, nommés d'après la part de la liste plutôt que la collection, que la liste à côté nomme.",
					],
				},
			],
		},
		{
			heading: "Parcs près de vous",
			blocks: [
				{ type: 'p', text: "Au bas de [[route:/collections|Collections de parcs]], **Parcs près de vous** liste les parcs avec un parcours les plus proches d'un lieu. Sur le web, sélectionnez **Utiliser ma position** et votre navigateur la demande, ou saisissez une ville ou un code postal sous **Ville ou code postal** et choisissez l'un des lieux proposés ; seuls les lieux avec un parc à portée sont proposés. Dans l'application, la liste part de la dernière vue de carte consultée ou d'une position que l'application a déjà, sans rien demander. Choisissez ensuite un rayon sous **Dans un rayon de** : 25, 50, 100 ou 200 km. Chaque parc mène à sa page et indique à quelle distance il se trouve." },
				{ type: 'note', tone: 'tip', text: "La liste est calculée sur votre appareil, et le lieu ne sert qu'à la trier. Votre position n'est envoyée nulle part ; une ville ou un code postal que vous saisissez est recherché auprès du fournisseur de cartes, comme toute recherche de lieu dans l'application. Rien n'est conservé ; il n'y a donc pas de badge pour cela, et ce n'est pas une collection que vous pouvez cocher." },
			],
		},
	],
	sources: {
		"title": "9d7c7cbeb557dd85",
		"summary": "6a2d866195638646",
		"s0.heading": "8117e33c7184fac2",
		"s0.b0": "fe242f569e438a7d",
		"s0.b1.i0": "bae41ef2c1491695",
		"s0.b1.i1": "eb4e1d38c42d11c6",
		"s0.b1.i2": "b32a128786edfa3c",
		"s1.heading": "edbda43bb70c0160",
		"s1.b0": "4b3df8135899d763",
		"s1.b1.i0": "e6b944bdfa8ca26c",
		"s1.b1.i1": "9925ac8aee2a73dc",
		"s1.b1.i2": "784757b1e62fb5e7",
		"s1.b2": "6315fba145b403f9",
		"s2.heading": "31806a16d01d14d7",
		"s2.b0": "00300fe59f2fd598",
		"s2.b1.i0": "2530583b27428f53",
		"s2.b1.i1": "59ac5c9ffafb2a54",
		"s2.b1.i2": "2f6994c9f75a77a4",
		"s3.heading": "9955cd5f6584476f",
		"s3.b0": "614283446814924a",
		"s3.b1": "3a0454d49986641a",
	},
};
