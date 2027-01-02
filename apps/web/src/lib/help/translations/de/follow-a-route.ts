import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'follow-a-route',
	title: "Einer Route folgen",
	summary: "Wähle eine gespeicherte Route, sieh, in welche Richtung sie führt, und lass dir vom Handy jede Abbiegung und die Reststrecke zeigen und ansagen.",
	sections: [
		{
			heading: "Route und Richtung wählen",
			blocks: [
				{ type: 'p', text: "Erstelle eine Route auf der Website oder dem Handy oder importiere eine Datei. Routen von der Website kommen von selbst auf das Handy." },
				{
					type: 'steps',
					items: [
						"Öffne die Route auf dem Handy. Der grüne Pfeil auf der Karte ist der Start, die rote Flagge das Ziel, und die Pfeile auf der Linie zeigen den Weg. Eine Runde hat eine grüne Flagge.",
						"Für die andere Richtung schalte **Umgekehrt laufen** ein. Linie, Abbiegungen und Streckenmarker drehen sich mit, und die gespeicherte Route bleibt, wie sie ist.",
						"Tippe auf **Lauf starten**.",
					],
				},
				{ type: 'p', text: "Du kannst auch auf der Laufseite beginnen: Tippe auf die Schaltfläche **Keine Route**, um deine Routen zu sehen und unter **Mit Lesezeichen** Routen anderer, die du dir gemerkt hast. Sobald du eine Route gewählt hast, zeigt die Schaltfläche ihren Namen." },
				{ type: 'note', tone: 'tip', text: "Kein Empfang unterwegs? Schalte vorher auf der Seite der Route **Für offline speichern** ein und warte, bis dort steht, dass die Karte gespeichert ist." },
			],
		},
		{
			heading: "Was die Karte dir zeigt",
			blocks: [
				{
					type: 'list',
					items: [
						"Der Pfeil mit der Entfernung oben links auf der Karte ist deine nächste Abbiegung. Ein kleinerer zweiter Pfeil heißt, dass gleich danach noch eine kommt.",
						"Die Anzeige oben rechts ist die Reststrecke. Bis du die Route erreichst, zeigt sie, wie weit die Route entfernt ist, und auf einer Runde zählt sie die Runden.",
						"Steht „etwa“ bei der Entfernung, ist das GPS-Signal schwach und das Handy rechnet mit der Strecke, die du gelaufen bist.",
					],
				},
			],
		},
		{
			heading: "Gesprochene Abbiegehinweise",
			blocks: [
				{ type: 'p', text: "Ist **Sprachnavigation (Abbiegehinweise)** eingeschaltet, sagt das Handy jede Abbiegung früh mit ihrer Entfernung an und noch einmal, wenn du dort bist. Zwei dicht aufeinanderfolgende werden zusammen angesagt. Es sagt auch, wenn die Route geschafft ist." },
			],
		},
		{
			heading: "Wenn du die Route verlässt",
			blocks: [
				{ type: 'p', text: "Bist du auf der Route gewesen und mehr als 40 Meter von ihr entfernt, warnt dich das Handy und sagt, in welcher Richtung sie liegt. Der Pfeil oben links zeigt dann den Weg zurück. Bist du wieder auf der Route, sagt es auch das." },
			],
		},
		{
			heading: "Punkte aus einer Datei",
			blocks: [
				{ type: 'p', text: "Verpflegungsstellen, Cut-offs und andere Punkte in einer GPX-Datei werden zu **Streckenmarker** auf der importierten Route. In umgekehrter Richtung fehlen Cut-offs und Zielzeiten, die ab dem Start zählen, weil sie zur anderen Richtung gehören." },
			],
		},
		{
			heading: "Auf einer Uhr",
			blocks: [
				{
					type: 'list',
					items: [
						"Wear OS: Markiere die Route mit **Markieren, um auf der Uhr anzuzeigen** und wähle sie vor dem Start auf der Uhr aus.",
						"Apple Watch: Öffne die Route auf deinem iPhone, tippe auf **Teilen** und dann auf **An Apple Watch senden**.",
					],
				},
				{ type: 'p', text: "Die Uhr zeigt die Reststrecke und vibriert, wenn du die Route verlässt. Abbiegepfeile und gesprochene Hinweise gibt es nur auf dem Handy." },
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
