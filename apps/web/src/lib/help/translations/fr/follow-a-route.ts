import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'follow-a-route',
	title: "Suivre un itinéraire",
	summary: "Choisissez un itinéraire enregistré, voyez dans quel sens il va et laissez le téléphone montrer et annoncer chaque virage et ce qu'il reste à courir.",
	sections: [
		{
			heading: "Choisir un itinéraire et son sens",
			blocks: [
				{ type: 'p', text: "Créez un itinéraire sur le site ou le téléphone, ou importez un fichier. Les itinéraires ajoutés sur le site arrivent d'eux-mêmes sur le téléphone." },
				{
					type: 'steps',
					items: [
						"Ouvrez l'itinéraire sur le téléphone. Sur la carte, la flèche verte est le départ, le drapeau rouge l'arrivée, et les flèches du tracé indiquent le sens. Une boucle a un seul drapeau vert.",
						"Pour aller dans l'autre sens, activez **Courir en sens inverse**. Le tracé, les virages et les repères de parcours changent ensemble, et l'itinéraire enregistré reste tel quel.",
						"Touchez **Démarrer la course**.",
					],
				},
				{ type: 'p', text: "Vous pouvez aussi partir de la page de course : touchez le bouton **Aucun parcours** pour voir vos itinéraires et, sous **Signets**, ceux d'autres personnes que vous avez mis en signet. Une fois un itinéraire choisi, le bouton affiche son nom." },
				{ type: 'note', tone: 'tip', text: "Vous allez là où il n'y a pas de réseau ? Activez d'abord **Enregistrer hors ligne** sur la page de l'itinéraire et attendez qu'elle indique que la carte est enregistrée." },
			],
		},
		{
			heading: "Ce que la carte vous dit",
			blocks: [
				{
					type: 'list',
					items: [
						"La flèche et la distance en haut à gauche de la carte sont votre prochain virage. Une seconde flèche plus petite signifie qu'un autre virage suit aussitôt.",
						"La pastille en haut à droite est ce qu'il reste de l'itinéraire. Avant que vous le rejoigniez, elle indique à quelle distance il se trouve, et sur une boucle elle compte les tours.",
						"Si la distance indique « environ », le signal GPS est faible et le téléphone se base sur la distance que vous avez courue.",
					],
				},
			],
		},
		{
			heading: "Les virages annoncés",
			blocks: [
				{ type: 'p', text: "Avec **Guidage vocal virage par virage** activé, le téléphone annonce chaque virage à l'avance avec sa distance, puis à nouveau quand vous y êtes. Deux virages rapprochés sont annoncés ensemble. Il dit aussi quand l'itinéraire est terminé." },
			],
		},
		{
			heading: "Si vous quittez l'itinéraire",
			blocks: [
				{ type: 'p', text: "Une fois que vous avez rejoint l'itinéraire, si vous vous en éloignez de plus de 40 mètres, le téléphone vous prévient et dit de quel côté il se trouve. La flèche en haut à gauche indique alors le chemin du retour. Il vous le dit aussi quand vous y êtes revenu." },
			],
		},
		{
			heading: "Les points venus d'un fichier",
			blocks: [
				{ type: 'p', text: "Les ravitaillements, barrières et autres points d'un fichier GPX deviennent des **Repères de parcours** sur l'itinéraire importé. En sens inverse, les barrières et objectifs comptés depuis le départ sont omis, car ils valent pour l'autre sens." },
			],
		},
		{
			heading: "Sur une montre",
			blocks: [
				{
					type: 'list',
					items: [
						"Wear OS : marquez l'itinéraire avec **Marquer pour afficher sur la montre**, puis choisissez-le sur la montre avant de partir.",
						"Apple Watch : ouvrez l'itinéraire sur votre iPhone, touchez **Partager**, puis **Envoyer à l'Apple Watch**.",
					],
				},
				{ type: 'p', text: "La montre affiche ce qu'il reste et vibre quand vous quittez l'itinéraire. Les flèches et les annonces de virage sont sur le téléphone uniquement." },
			],
		},
	],
	sources: {
		"title": "6b71180eb02fa43c",
		"summary": "8caa006df588a693",
		"s0.heading": "6a1203de8a73c559",
		"s0.b0": "fad92261610415b3",
		"s0.b1.i0": "3100da946ff3ceb7",
		"s0.b1.i1": "313f3248d6322bc2",
		"s0.b1.i2": "016b0466691c988f",
		"s0.b2": "129fe0495723935b",
		"s0.b3": "538a0d7fde7e7dc9",
		"s1.heading": "f714e82b7b534003",
		"s1.b0.i0": "4455f53714b5201e",
		"s1.b0.i1": "bcd78b5ecb35d802",
		"s1.b0.i2": "7403b1505450b752",
		"s2.heading": "6e4420cc80c054b4",
		"s2.b0": "50d17738a82a88d5",
		"s3.heading": "b8852e7be544e5e4",
		"s3.b0": "93a02b57078631e1",
		"s4.heading": "d2e803ad7e9ec955",
		"s4.b0": "d6d1fd8f487a915d",
		"s5.heading": "29dbbb6fed3c33df",
		"s5.b0.i0": "247f929481664e86",
		"s5.b0.i1": "3e4ed1a5fc65df90",
		"s5.b1": "67e1201de1889513"
	},
};
