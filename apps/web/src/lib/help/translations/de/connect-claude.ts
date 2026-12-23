import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'connect-claude',
	title: 'Claude mit deinem Training verbinden',
	summary: 'Lass Claude deine Läufe und deinen Plan lesen, sieh, was es sehen oder ändern kann und was nicht, und entferne seinen Zugriff, wann du willst.',
	sections: [
		{
			heading: 'Claude verbinden',
			blocks: [
				{
					type: 'steps',
					items: [
						'Öffne in Claude im Web oder in der Desktop-App die Einstellungen, dann Konnektoren, und füge einen eigenen Konnektor mit dieser Adresse hinzu: https://mcbgrgvegqcmdmtraikl.supabase.co/functions/v1/mcp',
						'Wähle Verbinden. Claude schickt dich zu Threkir; melde dich an, wenn du darum gebeten wirst.',
						'Threkir zeigt, welche App fragt, an welche Adresse du zurückgeschickt wirst und alles, was sie sehen und ändern darf. Erlaube es nur, wenn du das Verbinden selbst von dieser Adresse aus gestartet hast.',
						'Wähle **Zugriff erlauben**, um zu verbinden, oder **Ablehnen**, um abzubrechen. In beiden Fällen geht es zurück zu Claude.',
					],
				},
				{
					type: 'p',
					text: 'Nach dem Verbinden kann Claude dein Training in jedem Chat nutzen, auch in der Claude-App auf dem Handy. Frag es zum Beispiel, wie deine Woche gelaufen ist oder was dein Plan für morgen vorsieht.',
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'Verbundene Apps sind für Mitglieder ab 18 Jahren, und du musst dein Alter bei Threkir vorher bestätigt haben.',
				},
			],
		},
		{
			heading: 'Was Claude sehen kann',
			blocks: [
				{
					type: 'list',
					items: [
						'Deine Laufzusammenfassungen: Datum, Aktivitätsart, Distanz, Zeit, Pace, Bewegungszeit und Bewegungspace, Höhenmeter, Splits pro Kilometer und Meile, Runden, ob du den Lauf eingetippt hast und ob du ihn beendet hast.',
						'Deine Wochensummen, deine Rennen und deine Bestzeiten.',
						'Deine Ziele: dein wöchentliches Distanzziel, deine anderen Laufziele und das Zielrennen und die Zielzeit deines aktuellen Trainingsplans.',
						'Deinen Trainingsplan: vergangene und kommende Workouts mit ihren Schritten und Notizen, wie jedes erledigt wurde und ob du, ein Coach oder eine Vorlage den Plan geschrieben hat. Eine Notiz, die die Herzfrequenz erwähnt, wird zurückgehalten.',
						'Deine Mitmach-Sessions sowie deine Krafttrainings (Übungen, Sätze, Wiederholungen und Gewichte) und Kraftroutinen.',
						'Nur wenn du der Verarbeitung von Gesundheitsdaten zugestimmt hast: den Check-in-Wert (0 bis 10), den du vor einer Mitmach-Session angegeben hast, mit seiner Frage.',
						'Nur wenn du der Verarbeitung von Gesundheitsdaten zugestimmt hast: dein Ernährungstagebuch (Lebensmittel, Kalorien und Nährstoffe jeder Mahlzeit und die Summen jedes Tages), das Wasser, das du jeden Tag eingetragen hast, und deine täglichen Ernährungsziele mit dem, was davon noch übrig ist.',
					],
				},
			],
		},
		{
			heading: 'Was Claude ändern kann',
			blocks: [
				{
					type: 'p',
					text: 'Jede der folgenden Änderungen funktioniert erst, wenn Threkir sie einschaltet. Der Zustimmungsbildschirm listet alle auf, sodass du allem einmal zustimmst.',
				},
				{
					type: 'list',
					items: [
						'Deine eigenen Session-Pläne: sie erstellen, bearbeiten und löschen. Club-Pläne und alles andere bleiben, wie sie sind.',
						'Kraftroutinen: sie mit Übungen, Sätzen, Wiederholungen und Gewichten erstellen und die löschen, die es selbst erstellt hat. Routinen, die du gemacht hast, bleiben, wie sie sind.',
						'Dein Ernährungstagebuch, nur wenn du der Verarbeitung von Gesundheitsdaten zugestimmt hast: Einträge hinzufügen (Lebensmittel, Mahlzeit, Uhrzeit, Kalorien und Nährstoffe) und Einträge ändern oder löschen, die es in den letzten 30 Tagen hinzugefügt hat. Einträge, die du selbst eingetragen hast, kann es nicht ändern.',
						'Dein Training: einen Lauf eintragen, von dem du ihm erzählst (ohne GPS oder Herzfrequenz), und geplante Workouts verschieben, bearbeiten, hinzufügen oder auslassen. Es kann auch einen ganz neuen Plan entwerfen, der erst startet, wenn du ihn selbst in der App startest. Eine Änderung lässt sich rückgängig machen, bis das Workout erledigt oder erneut geändert ist, und ein Plan deines Coaches geht zuerst an deinen Coach, außer du entscheidest anders.',
						'Ein Lauf, den es einträgt, bekommt deine Standard-Sichtbarkeit für neue Läufe: Ist sie öffentlich, kann ihn jeder sehen und deine Follower werden benachrichtigt.',
						'Deine Ziele, erst nachdem du zugestimmt hast: dein wöchentliches Distanzziel und deine anderen Laufziele, die es setzen, ändern oder entfernen kann. Jede Änderung lässt sich rückgängig machen. Zielrennen und Zielzeit deines Plans ändern sich nur über deinen Plan.',
					],
				},
			],
		},
		{
			heading: 'Was Claude nicht sehen kann',
			blocks: [
				{
					type: 'list',
					items: [
						'Deine GPS-Tracks oder wo du gelaufen bist.',
						'Deine Herzfrequenz.',
						'Aus Strava oder Garmin importierte Läufe und alles aus Apple Health oder Health Connect. Claude erfährt nur, wie viele in einer Woche, an einem Tag oder bei einer Planprüfung ausgelassen wurden, ob einer schneller ist als eine Bestzeit, die es zeigt, welche geplanten Workouts einer erledigt hat und ob einer sich mit einem Lauf überschneidet, den es eintragen will.',
						'Dein Gewicht, deine Größe, dein Alter und dein Geschlecht, auch wenn dein Proteinziel deinem Gewicht folgt.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Weil diese vier Quellen ausgelassen werden, können Claudes Wochensummen niedriger sein als die in der App. Unter [[guide:your-data-and-privacy|Deine Daten und Privatsphäre]] erfährst du, wie Threkir mit deinen Daten umgeht.',
				},
			],
		},
		{
			heading: 'Claude trennen',
			blocks: [
				{
					type: 'steps',
					items: [
						'Öffne im Web oder in der App [[route:/settings/integrations|Integrationen]] in den Einstellungen.',
						'Suche unter **Verbundene Apps** Claude, wähle **Zugriff entfernen** und bestätige.',
					],
				},
				{
					type: 'p',
					text: 'Claude verliert den Zugriff sofort. Um es wieder zu nutzen, verbinde es erneut aus Claude heraus.',
				},
				{
					type: 'p',
					text: 'Wenn du Claude von mehreren Stellen aus verbunden hast, listet die Karte im Web jede Verbindung mit ihrem Datum und der Adresse auf, zu der sie dich zurückleitet. Wähle **Entfernen**, um eine zu entfernen, oder **Zugriff entfernen**, um alle zu entfernen.',
				},
				{
					type: 'p',
					text: 'Threkir schickt dir eine E-Mail, sobald eine App mit deinem Konto verbunden wird, damit du eine entfernen kannst, die du nicht kennst.',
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
