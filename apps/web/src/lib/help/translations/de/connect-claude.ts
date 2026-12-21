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
					text: 'Verbundene Apps sind für Mitglieder ab 18 Jahren, und du musst dein Alter bei Threkir vorher bestätigt haben. Um Threkir in Claude Code zu nutzen, füge es wie oben in Claude hinzu und melde dich in Claude Code mit demselben Claude-Konto an. Diese Adresse direkt in Claude Code hinzuzufügen funktioniert noch nicht.',
				},
			],
		},
		{
			heading: 'Was Claude sehen kann',
			blocks: [
				{
					type: 'list',
					items: [
						'Deine Laufzusammenfassungen: Datum, Aktivitätsart, Distanz, Zeit, Pace, Bewegungszeit und Pace in Bewegung, Höhenmeter, Splits und Runden.',
						'Deine Wochensummen, deine Ziele, deine Rennen und deine Bestzeiten.',
						'Deinen Trainingsplan, vergangen und kommend, mit den Schritten und Notizen jedes Workouts. Eine Notiz, die die Herzfrequenz erwähnt, wird zurückgehalten.',
						'Deine Mitmach-Sessions, deine Krafttrainings (Übungen, Sätze, Wiederholungen und Gewichte) und deine Trainingsroutinen.',
						'Nur wenn du der Verarbeitung von Gesundheitsdaten zugestimmt hast: dein Ernährungstagebuch, das Wasser, das du an jedem Tag eingetragen hast, deine täglichen Ernährungsziele und den Check-in-Wert, den du vor einer Mitmach-Session angegeben hast.',
					],
				},
			],
		},
		{
			heading: 'Was Claude ändern kann',
			blocks: [
				{
					type: 'p',
					text: 'Claude kann nur dort etwas ändern, wo Threkir es eingeschaltet hat. Der Zustimmungsbildschirm listet alles auf, sodass du allem einmal zustimmst.',
				},
				{
					type: 'list',
					items: [
						'Deine eigenen Session-Pläne: sie erstellen, bearbeiten und löschen.',
						'Dein Ernährungstagebuch, wenn du der Verarbeitung von Gesundheitsdaten zugestimmt hast: Mahlzeiten hinzufügen und Mahlzeiten ändern oder löschen, die es in den letzten 30 Tagen hinzugefügt hat.',
						'Dein Training: einen Lauf eintragen, von dem du ihm erzählst, und geplante Workouts verschieben, bearbeiten, hinzufügen oder auslassen. Eine Änderung lässt sich rückgängig machen, bis das Workout erledigt oder erneut geändert ist, und eine Änderung an einem Plan deines Coaches geht zuerst an deinen Coach, außer du entscheidest anders. Es kann auch einen ganz neuen Plan entwerfen, der erst beginnt, wenn du ihn selbst in der App startest.',
						'Dein wöchentliches Distanzziel und deine anderen Laufziele, erst nachdem du Ja gesagt hast: sie festlegen, ändern oder entfernen. Jede Änderung lässt sich rückgängig machen.',
						'Deine Trainingsroutinen: neue anlegen und die selbst angelegten wieder löschen. Routinen, die du erstellt hast, bleiben unverändert.',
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
						'Alles aus vier Quellen: Apple Health, Health Connect, Strava und Garmin. Claude erfährt nur wenige Fakten darüber, etwa wie viele in einer Woche ausgelassen wurden, damit es dir sagen kann, wenn welche fehlen.',
						'Dein Gewicht, deine Größe, dein Alter und dein Geschlecht.',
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
						'Öffne im Web [[route:/settings/integrations|Integrationen]] in den Einstellungen.',
						'Suche unter **Verbundene Apps** Claude, wähle **Zugriff entfernen** und bestätige.',
					],
				},
				{
					type: 'p',
					text: 'Claude verliert den Zugriff sofort. Um es wieder zu nutzen, verbinde es erneut aus Claude heraus.',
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
		's1.heading': '9de94b078fc1b438',
		's1.b0.i0': '7be3a2824944a98b',
		's1.b0.i1': 'a3f85f8691a60cab',
		's1.b0.i2': 'f4027332b856dfed',
		's1.b0.i3': 'a39e0cf3717de8bb',
		's1.b0.i4': '9efded42bad3aa5a',
		's2.heading': '8f5a043812a2a1a5',
		's2.b0': '7f95f67b77f9b049',
		's2.b1.i0': '516994425ad515d4',
		's2.b1.i1': 'fad78ac9ccfa371b',
		's2.b1.i2': 'f6086a82db2c864f',
		's2.b1.i3': '44fab601485f352c',
		's2.b1.i4': 'a5b3df8957d8fb59',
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
