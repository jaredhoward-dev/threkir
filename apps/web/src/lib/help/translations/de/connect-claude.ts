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
			heading: 'Was eine verbundene App sehen kann',
			blocks: [
				{
					type: 'list',
					items: [
						'Deine Laufzusammenfassungen: Datum, Aktivitätsart, Distanz, Zeit, Tempo, Bewegungszeit und Bewegungstempo, Höhenmeter, Splits und Runden.',
						'Deine Wochensummen, deine Ziele, deine Rennen und deine Bestzeiten.',
						'Deinen Trainingsplan, vergangen und kommend, mit den Schritten und Notizen jedes Workouts. Eine Notiz, die die Herzfrequenz erwähnt, wird zurückgehalten.',
						'Deine Mitmach-Einheiten, deine Krafttrainings (Übungen, Sätze, Wiederholungen und Gewichte) und deine Gym-Routinen.',
						'Nur wenn du die Einwilligung zu Gesundheitsdaten erteilt hast: dein Ernährungstagebuch, das Wasser, das du an jedem Tag eingetragen hast, deine täglichen Ernährungsziele und den Check-in-Wert, den du vor einer Mitmach-Einheit angegeben hast.',
						'Erst wenn Threkir es freischaltet und nur für eine App, für die du es einschaltest: die Titel und Notizen deiner Läufe. Das ist für jede App eine eigene Wahl und bleibt aus, bis du sie einschaltest, weil Notizen Angaben zur Gesundheit enthalten können. Erwähnt ein Titel oder eine Notiz die Herzfrequenz, wird sie zurückgehalten.',
						'Erst wenn Threkir es freischaltet: deine Schuhe und Räder, Namen und Distanzen deiner gespeicherten Routen, deine Abzeichen, Serien und Challenges sowie deine Einheiten, deinen ersten Wochentag und deine Standardaktivität.',
						'Erst wenn Threkir es freischaltet und nur, wenn du die Einwilligung zu Gesundheitsdaten erteilt hast: deine Werte für Bereitschaft und Trainingsbelastung sowie deine gespeicherten Mahlzeiten, Rezepte und deinen Ernährungsplan.',
					],
				},
			],
		},
		{
			heading: 'Was eine verbundene App ändern kann',
			blocks: [
				{
					type: 'p',
					text: 'Eine verbundene App kann nur dort etwas ändern, wo Threkir es eingeschaltet hat. Der Zustimmungsbildschirm listet alles auf, bevor du verbindest.',
				},
				{
					type: 'list',
					items: [
						'Deine eigenen Session-Pläne: sie erstellen, bearbeiten und löschen.',
						'Dein Ernährungstagebuch, wenn du die Einwilligung zu Gesundheitsdaten erteilt hast: Mahlzeiten hinzufügen und Mahlzeiten ändern oder löschen, die sie in den letzten 30 Tagen hinzugefügt hat.',
						'Dein Training: einen Lauf eintragen, von dem du ihr erzählst, und geplante Workouts verschieben, bearbeiten, hinzufügen oder überspringen. Eine Änderung lässt sich rückgängig machen, bis das Workout erledigt oder erneut geändert ist, und eine Änderung an einem Plan deines Coachs geht zuerst an deinen Coach, außer du entscheidest anders. Einen Lauf, den sie selbst eingetragen hat, kann sie entfernen, wenn du ihn seitdem nicht geändert hast. Sie kann auch einen ganz neuen Plan entwerfen, der erst beginnt, wenn du ihn selbst in der App startest.',
						'Dein wöchentliches Distanzziel und deine anderen Laufziele, erst nachdem du Ja gesagt hast: sie festlegen, ändern oder entfernen. Jede Änderung lässt sich rückgängig machen.',
						'Deine Gym-Routinen: neue anlegen und die wieder löschen, die sie selbst angelegt hat.',
						'Erst wenn Threkir es freischaltet: ein Krafttraining oder eine Mitmach-Einheit eintragen, von der du ihr erzählst, und einen Eintrag entfernen, den sie selbst angelegt hat, wenn du ihn seitdem nicht geändert hast.',
						'Erst wenn Threkir es freischaltet und nur, wenn du die Einwilligung zu Gesundheitsdaten erteilt hast: ein Körpergewicht speichern, das du ihr nennst.',
						'Erst wenn Threkir es freischaltet: ein geplantes Workout als erledigt oder nicht erledigt markieren; einen Plan pausieren, fortsetzen oder umbenennen; ein Rennen mit seiner Zielzeit hinzufügen oder ändern; und Schuhe und Räder hinzufügen.',
						'Erst wenn Threkir es freischaltet und nur, wenn du die Einwilligung zu Gesundheitsdaten erteilt hast: Wasser eintragen, von dem du ihr erzählst, und Wasser ändern oder löschen, das sie in den letzten 30 Tagen eingetragen hat. Wasser, das du selbst eingetragen hast, kann sie damit nicht ändern.',
						'Erst wenn Threkir es freischaltet und nur, wenn du die Einwilligung zu Gesundheitsdaten erteilt hast: eine gespeicherte Mahlzeit oder ein Rezept protokollieren. Die gespeicherte Mahlzeit oder das Rezept selbst kann sie damit nicht ändern.',
						'Erst wenn Threkir es freischaltet und nur, wenn du die Einwilligung zu Gesundheitsdaten erteilt hast: einen Ernährungsplan anlegen, wenn du gerade keinem folgst. Einen Ernährungsplan ändern oder entfernen kann sie nicht.',
					],
				},
			],
		},
		{
			heading: 'Bearbeiten und löschen, was du eingetragen hast',
			blocks: [
				{
					type: 'p',
					text: 'Läufe, Krafttrainings, Routinen, abgeschlossene Mitmach-Einheiten und Mahlzeiten, die du selbst eingetragen hast, kann eine verbundene App nicht bearbeiten oder löschen, außer du erlaubst es. Das geht erst, wenn Threkir es freischaltet. Ab dann funktioniert es so:',
				},
				{
					type: 'list',
					items: [
						'Erst wenn Threkir es freischaltet, wählst du für jede App eine Stufe: nur lesen; hinzufügen; oder hinzufügen, bearbeiten und löschen. Schaltet Threkir danach etwas frei, das auf dem Zustimmungsbildschirm einer verbundenen App nicht stand, bleibt es für diese App aus, bis du sie erneut verbindest oder es erlaubst.',
						'Bei den meisten dieser Änderungen fragt Threkir dich vorher, und du genehmigst sie im Chat oder in Threkir. Erst wenn Threkir es freischaltet, kann die Frage im Chat erscheinen. Sie kommt von Threkir und zeigt, was du jetzt hast und was daraus würde. Nur deine eigene Antwort zählt. Wenn du nicht antwortest, ändert sich nichts: Die Frage wartet 24 Stunden unter **Wartet auf dich**, in den Einstellungen unter **Konto**. Ein paar Änderungen passieren sofort. Diese kannst du rückgängig machen: einen Schuh oder ein Rad ausmustern, einem Lauf einen Schuh oder ein Rad zuordnen, eine gespeicherte Route umbenennen, einen Lauf mit ihr verknüpfen. Einen Plan zu beenden lässt sich nicht rückgängig machen, deshalb fragt Threkir dich immer vorher: Dein Plan endet nur, wenn du Ja sagst.',
						'Was die App löscht, bleibt 28 Tage unter **Zuletzt gelöscht**, in den Einstellungen unter **Konto**. Du kannst es wiederherstellen oder jederzeit endgültig löschen. Siehe [[guide:your-data-and-privacy|Deine Daten und deine Privatsphäre]].',
						'Aktivitäten aus Apple Health, Health Connect, Strava und Garmin bleiben unverändert. Das gilt auch für Distanz und Zeit eines Laufs, den du aufgezeichnet hast.',
						'Mit der letzten Stufe kann sie auch deine Schuhe, Räder, gespeicherten Routen, Wassermengen, gespeicherten Mahlzeiten, Rezepte, deine Einheiten, deinen ersten Wochentag und deine Standardaktivität ändern.',
					],
				},
			],
		},
		{
			heading: 'Was eine verbundene App nicht sehen kann',
			blocks: [
				{
					type: 'list',
					items: [
						'Deine GPS-Tracks oder wo du gelaufen bist.',
						'Deine Herzfrequenz.',
						'Alles aus vier Quellen: Apple Health, Health Connect, Strava und Garmin. Eine verbundene App erfährt nur wenige Fakten darüber, etwa wie viele in einer Woche ausgelassen wurden, damit sie dir sagen kann, wenn welche fehlen.',
						'Dein Gewicht, deine Größe, dein Alter und dein Geschlecht.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Weil diese vier Quellen ausgelassen werden, können die Wochensummen einer verbundenen App niedriger sein als die in Threkir. Unter [[guide:your-data-and-privacy|Deine Daten und Privatsphäre]] erfährst du, wie Threkir mit deinen Daten umgeht.',
				},
			],
		},
		{
			heading: 'Eine App trennen',
			blocks: [
				{
					type: 'steps',
					items: [
						'Öffne im Web [[route:/settings/integrations|Integrationen]] in den Einstellungen.',
						'Suche unter **Verbundene Apps** die App, wähle **Zugriff entfernen** und bestätige.',
					],
				},
				{
					type: 'p',
					text: 'Die verbundene App verliert den Zugriff sofort. Um sie wieder zu nutzen, stelle die Verbindung in dieser App neu her, nicht in Threkir.',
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
		's1.heading': '2e1291aa439efb1c',
		's1.b0.i0': '7be3a2824944a98b',
		's1.b0.i1': 'a3f85f8691a60cab',
		's1.b0.i2': 'f4027332b856dfed',
		's1.b0.i3': 'a39e0cf3717de8bb',
		's1.b0.i4': '9efded42bad3aa5a',
		's1.b0.i5': '420724303ab577c0',
		's1.b0.i6': 'eb28db4dfa83e03f',
		's1.b0.i7': 'da9db59c998938bf',
		's2.heading': 'c6c431deae8bd02c',
		's2.b0': '93ec7ebd022f6e0e',
		's2.b1.i0': '516994425ad515d4',
		's2.b1.i1': 'fad78ac9ccfa371b',
		's2.b1.i2': '0f351b994abbfcb6',
		's2.b1.i3': '44fab601485f352c',
		's2.b1.i4': '1655523eb54383bb',
		's2.b1.i5': '7780e86679692e75',
		's2.b1.i6': 'bb6dfccffc38d8c0',
		's2.b1.i7': '223c71b7128210b7',
		's2.b1.i8': '6def49498f387157',
		's2.b1.i9': 'f46549de63c02e2e',
		's2.b1.i10': '8fa49ce2ebc5848f',
		's3.heading': 'cc8afd6e855b7d29',
		's3.b0': '7de1ebcaa92433c0',
		's3.b1.i0': '39ffe2ebde18564a',
		's3.b1.i1': 'ede4f7346e11902f',
		's3.b1.i2': '407a4961140c83a6',
		's3.b1.i3': '32523a7b9225867c',
		's3.b1.i4': 'd2fdd25b4fad99ac',
		's4.heading': '67feff885012246b',
		's4.b0.i0': 'e097a8ee8903e42b',
		's4.b0.i1': 'b2e0a2eaaeb3ecb2',
		's4.b0.i2': '05edcff2de08ddfa',
		's4.b0.i3': '2b6cd5c37e365cc3',
		's4.b1': 'ef16fc85624d833a',
		's5.heading': '74deb654c313954d',
		's5.b0.i0': '444fa84698007fb7',
		's5.b0.i1': 'fc8d53f95c0e7fa5',
		's5.b1': '9a70ab5e7b789189',
	},
};
