import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'your-data-and-privacy',
	title: 'Deine Daten und deine Privatsphäre',
	summary: 'Sieh nach, was andere sehen können, wähle, wer neue Läufe sieht, lade alles herunter, was wir über dich speichern, und lösche dein Konto.',
	sections: [
		{
			heading: 'Was andere sehen können',
			blocks: [
				{
					type: 'list',
					items: [
						'Deine Profilseite mit Anzeigenamen, Bild, Follower-Zahlen und deinen öffentlichen Läufen kann jeder öffnen, der ihren Link hat. Bei einem privaten Profil sehen nur Follower, die du annimmst, deine Läufe und Follower-Listen; siehe [[guide:private-profile-and-follow-requests|Dein Profil privat machen und Follower annehmen]].',
						'Läufe, die du öffentlich machst, erscheinen in deinem Profil und im Feed. Private Läufe sind nur für dich sichtbar.',
						'Deine Mitgliedschaft in einem öffentlichen Club und alles, was du dort postest, können alle sehen, die den Club sehen können.',
						'Solange du einen Live-Link teilst, kann jeder mit dem Link den laufenden Lauf sehen.',
						'Ein Foto, für das du **Auf der Rennseite zeigen** wählst, erscheint bei einem öffentlichen Lauf, der mit einem Rennen verknüpft ist, mit Bildunterschrift und deinem Namen auf der öffentlichen Seite dieses Rennens. Nimm das Häkchen heraus oder mach den Lauf privat, um es wieder zu entfernen.',
					],
				},
				{
					type: 'p',
					text: 'Datenschutzzonen kürzen Anfang und Ende deiner Aufzeichnungen überall dort, wo andere sie sehen. Siehe [[guide:privacy-zones|Dein Zuhause mit Datenschutzzonen verbergen]].',
				},
			],
		},
		{
			heading: 'Wählen, wer neue Läufe sieht',
			blocks: [
				{
					type: 'steps',
					items: [
						'Öffne im Web in den Einstellungen [[route:/settings/privacy|Datenschutz & Teilen]] und wähle eine **Standardsichtbarkeit für neue Läufe**. In der Handy-App ist es **Standard-Datenschutz für Läufe** unter **Datenschutz & Teilen** im Tab **Du**.',
						'Um einen einzelnen Lauf später zu ändern, öffne ihn und tippe unter seinem Titel auf **Privat** oder **Öffentlich**. Bevor ein Lauf öffentlich wird, fragen wir nach und zeigen dir, was deine Datenschutzzonen verbergen.',
					],
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'Nur **Öffentlich** macht neue Läufe für andere sichtbar. Läufe haben noch keine Einstellung „nur Follower“ – wählst du Follower als Standard, bleiben neue Läufe privat, und deine Follower sehen sie nicht.',
				},
				{
					type: 'list',
					items: [
						'**Mich in der Namenssuche anzeigen**: Schalte das aus, damit dein Konto nicht in Namenssuchen erscheint. Dein Profil und deine öffentlichen Läufe kann trotzdem jeder öffnen, der den Link hat.',
						'**Mich unter „Läufer in der Nähe“ anzeigen**, wo angeboten: standardmäßig aus. Ist es an, können dich Läufer in der Nähe des von dir festgelegten Gebiets finden. Gespeichert wird nur ein ungefähres Gebiet, nie dein Live-Standort.',
					],
				},
			],
		},
		{
			heading: 'Deine Daten herunterladen',
			blocks: [
				{
					type: 'p',
					text: 'Öffne im Web in den Einstellungen **Konto** und wähle unter **Deine Daten** die Option **Meine Daten herunterladen**. Die Handy-App hat denselben Bildschirm unter **Konto** im Tab **Du**.',
				},
				{
					type: 'list',
					items: [
						'**Alles**: eine ZIP-Datei mit einer Liste deiner Läufe für eine Tabellenkalkulation, einer GPX-Datei für jeden Lauf mit Karte, die andere Lauf-Apps importieren können, und einer vollständigen Kopie deines Kontos samt Coach-Chats und Nachrichten, die du wiederherstellen kannst. Sie wird auf unserem Server erstellt, du kannst die App also schließen; wir sagen dir Bescheid, wenn sie fertig ist, und sie wird 7 Tage lang aufbewahrt.',
						'**Eine Liste meiner Läufe**: eine Tabellendatei mit einer Zeile pro Lauf, in deinen Einheiten und deiner Ortszeit.',
						'**Andere Formate** enthält die bisherigen Optionen: ein auf deinem Gerät erstelltes Backup, deine Läufe als JSON im Web und die GPX-Dateien für sich. Kostenlose Konten können unseren Server zweimal pro Stunde um einen Download bitten, Pro-Konten achtmal.',
						'Um eine Kopie zurückzuholen, öffne unter **Deine Daten** die Option **Läufe importieren** und wähle **Eine Kopie wiederherstellen**.',
					],
				},
			],
		},
		{
			heading: 'Etwas Gelöschtes wiederherstellen',
			blocks: [
				{
					type: 'p',
					text: 'Erst wenn Threkir es freischaltet: Ein Ernährungseintrag, ein Gym-Workout, eine Gym-Routine, ein Session-Plan, eine gespeicherte Mahlzeit oder ein Rezept, das du löschst, kommt unter **Zuletzt gelöscht** und bleibt dort 28 Tage. Danach wird es endgültig gelöscht. Solange es nicht freigeschaltet ist, ist alles, was du löschst, sofort endgültig weg.',
				},
				{
					type: 'steps',
					items: [
						'Öffne im Web in den Einstellungen **Konto** und dann **Zuletzt gelöscht** unter **Deine Daten**. In der Handy-App findest du es unter **Konto** im Tab **Du**.',
						'Wähle **Wiederherstellen**, um etwas zurückzuholen. Die Seite zeigt, wie viel Zeit jeweils noch bleibt.',
						'Um etwas früher zu entfernen, wähle **Endgültig löschen** und bestätige. Im Web kannst du **Endgültig löschen** auch direkt wählen, wenn du ein Gym-Workout, eine Gym-Routine oder einen Session-Plan löschst.',
					],
				},
				{
					type: 'p',
					text: 'Wenn ein Club-Kurs eine Gym-Routine oder einen Session-Plan verwendet, den du löschst, verliert der Kurs ihn sofort. Beim Wiederherstellen kommt er nur zurück in den Kurs, wenn du den Kurs noch organisierst und seitdem nichts anderes angehängt wurde.',
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'Läufe werden getrennt freigeschaltet. Danach kommt ein wiederhergestellter Lauf mit Karte, Fotos, Kudos und Kommentaren zurück. Wenn Threkir sagt, dass sich das Löschen nicht rückgängig machen lässt, ist der Lauf sofort endgültig weg.',
				},
			],
		},
		{
			heading: 'Dein Konto löschen',
			blocks: [
				{
					type: 'steps',
					items: [
						'Lade zuerst alles herunter, was du behalten möchtest. Das Löschen kann nicht rückgängig gemacht werden.',
						'Öffne im Web in den Einstellungen **Konto** und wähle **Konto löschen** unter **Gefahrenzone**. Öffne in der Handy-App **Konto** im Tab **Du** und tippe auf **Konto löschen**.',
						'Gib zur Bestätigung LÖSCHEN ein und wähle dann im Web **Mein Konto löschen** oder in der App **Löschen**.',
					],
				},
				{
					type: 'p',
					text: 'Dadurch werden dein Konto, deine Läufe, Routen, Aufzeichnungen, Club-Mitgliedschaften und Einstellungen dauerhaft von unseren Servern entfernt. Wenn du es in der Handy-App löschst, werden deine Läufe und Routen auch von diesem Handy entfernt, einschließlich noch nicht hochgeladener. Läufe, die nie zu diesem Konto gehört haben, bleiben dort.',
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Du kommst nicht in die App? [[route:/delete-account|Konto löschen]] erklärt, wie du die Löschung ohne die App beantragen kannst.',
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
