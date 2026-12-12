import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'park-collections',
	title: "Park-Sammlungen: Parks abhaken, Abzeichen verdienen, Parks in deiner Nähe finden",
	summary: "Was eine Sammlung ist, wie ein Park seinen Haken bekommt, warum ein Park mit mehreren Gebieten einmal zählt, die vier Abzeichenstufen und wie Parks in deiner Nähe funktioniert.",
	sections: [
		{
			heading: "Was eine Park-Sammlung ist",
			blocks: [
				{ type: 'p', text: "Eine Park-Sammlung ist eine Liste von Parks, die du abhakst, indem du in jedem eine Parkstrecke läufst: die Nationalparks der USA, die Parks von Virginia. Du findest sie unter [[route:/collections|Park-Sammlungen]] oder in der Leiste unter **Jederzeit laufen** auf [[route:/races|Rennen & Strecken]]. Jede Karte zeigt, wie viele Parks die Liste hat und, wenn du angemeldet bist, wie viele du abgehakt hast, etwa **4 von 32**." },
				{
					type: 'list',
					items: [
						"Eine Sammlung ist eine Regel, keine feste Liste. Kommt ein neuer Park mit einer Strecke dazu und passt zur Regel, nimmt er von selbst an der Liste teil.",
						"Eine Parkseite nennt unter **Teil von**, in welchen Sammlungen der Park ist, mit deinem Fortschritt in jeder.",
						"Öffne eine Sammlung, um ihre Checkliste zu sehen: jeder Park, **Erledigt** oder **Noch nicht**, und der Tag, an dem du ihn gelaufen bist. Abgemeldet erscheint die Checkliste trotzdem, mit der Zeile **Melde dich an, um zu sehen, welche du gelaufen bist**.",
					],
				},
			],
		},
		{
			heading: "Wie ein Park seinen Haken bekommt",
			blocks: [
				{ type: 'p', text: "Ein Park ist abgehakt, wenn ein Lauf von dir auf irgendeiner Parkstrecke darin gemessen wurde, nach derselben Regel wie bei den Park-Abzeichen: ein Lauf zu Fuß, aufgezeichnet oder importiert, der jeden Kontrollpunkt einer Strecke passiert, während die Strecke geöffnet ist. Angezeigt wird der Tag des frühesten solchen Laufs. Du musst nichts drücken: Die Haken werden jedes Mal aus deinen Läufen berechnet, wenn du die Liste öffnest." },
				{
					type: 'list',
					items: [
						"Ein Park, der als mehrere Gebiete geladen ist, ist ein Park. Die fünf Gebiete von Yellowstone sind ein Haken, und die Checkliste nennt den ganzen Park, mit der Zahl der Gebiete daneben.",
						"Ein Park, von dessen Strecken keine geöffnet ist, zeigt **Derzeit geschlossen**. Er bleibt auf der Liste, zählt aber erst wieder zur Gesamtzahl, wenn eine Strecke wieder öffnet. So blockiert dich eine Sperrung nicht und lässt keinen Park stehen, den niemand laufen kann.",
						"Ein Lauf auf einer gesperrten Strecke bekommt keine Zeit und keinen Haken. Ein Haken, den du bei geöffneter Strecke verdient hast, bleibt nur, solange die Strecke geöffnet ist.",
					],
				},
				{ type: 'note', tone: 'caution', text: "Ein Lauf wird kurz nach dem Speichern oder Importieren auf unseren Servern mit den Parkstrecken abgeglichen. Ein neuer Haken kann ein paar Minuten brauchen, bis er erscheint." },
			],
		},
		{
			heading: "Die Abzeichen",
			blocks: [
				{ type: 'p', text: "Jede Sammlung hat ihre eigene Abzeichenleiter mit vier Stufen, verdient bei einem Viertel, der Hälfte, drei Vierteln und allen Parks, die sich laufen lassen: Bronze bei 25 %, Silber bei 50 %, Gold bei 75 % und Platin bei 100 %. Der Anteil wird über die Parks mit einer geöffneten Strecke gerechnet, dieselbe Gesamtzahl, die die Checkliste zeigt, sodass Abzeichen und Checkliste immer übereinstimmen." },
				{
					type: 'list',
					items: [
						"Ein Abzeichen wird nie zurückgenommen. Ein später zur Liste hinzugefügter Park senkt deinen Anteil, aber jede verdiente Stufe bleibt.",
						"Eine Sammlung mit weniger als drei laufbaren Parks vergibt kein Abzeichen, egal wie viele davon du gelaufen bist.",
						"Sammlungs-Abzeichen erscheinen mit deinen anderen Abzeichen in deinem Profil und im Feed, benannt nach dem Anteil der Liste und nicht nach der Sammlung, die die Checkliste daneben nennt.",
					],
				},
			],
		},
		{
			heading: "Parks in deiner Nähe",
			blocks: [
				{ type: 'p', text: "Am Ende von [[route:/collections|Park-Sammlungen]] listet **Parks in deiner Nähe** die Parks mit einer Strecke auf, die einem Ort am nächsten liegen. Im Web wählst du **Meinen Standort verwenden**, und dein Browser wird danach gefragt, oder du gibst unter **Ort oder Postleitzahl** einen Ort oder eine Postleitzahl ein und wählst einen der angebotenen Orte; angeboten werden nur Orte mit einem Park in Reichweite. In der App beginnt die Liste bei der zuletzt angesehenen Kartenansicht oder einem Standort, den die App bereits hat, ohne Nachfrage. Wähle dann einen Radius unter **Im Umkreis von**: 25, 50, 100 oder 200 km. Jeder Park verlinkt auf seine Seite und zeigt, wie weit er entfernt ist." },
				{ type: 'note', tone: 'tip', text: "Die Liste wird auf deinem Gerät berechnet, und der Ort dient nur zum Sortieren. Dein Standort wird nirgendwohin gesendet; einen Ort oder eine Postleitzahl, die du eingibst, sucht der Kartenanbieter, wie bei jeder Ortssuche in der App. Nichts wird gespeichert, deshalb gibt es dafür kein Abzeichen, und es ist keine Sammlung, die du abhaken kannst." },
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
