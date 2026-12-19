package dataexport

import (
	"archive/zip"
	"io"
	"strings"
)

// startHereEntry is the first file of the account archive: what each part
// of the zip is for, in plain words (decisions § 3082).
const startHereEntry = "START-HERE.txt"

// startHereTexts holds the page in each language the app ships. A locale the
// archive does not know reads the English one.
var startHereTexts = map[string]string{
	"en": `Your Threkir data

This zip holds everything your account keeps.

runs.csv
  A list of your runs. Open it in a spreadsheet.

gpx/
  One file for each run with a map. Other running apps can import these.
  Strava takes up to 15 at a time: on strava.com, choose Upload activity,
  then File, and pick up to 15 files.

Everything else
  The full copy of your account: runs, maps, routes, photos, messages and
  settings. To bring it back, open Threkir, go to Settings, then Import runs,
  and choose Restore a copy.

Keep this file private. It holds your maps, your health data and your
messages.
`,
	"de": `Deine Threkir-Daten

Diese ZIP-Datei enthält alles, was dein Konto speichert.

runs.csv
  Eine Liste deiner Läufe. Öffne sie in einer Tabellenkalkulation.

gpx/
  Eine Datei für jeden Lauf mit Karte. Andere Lauf-Apps können sie importieren.
  Strava nimmt bis zu 15 auf einmal: Wähle auf strava.com Aktivität hochladen,
  dann Datei, und wähle bis zu 15 Dateien.

Alles andere
  Die vollständige Kopie deines Kontos: Läufe, Karten, Strecken, Fotos,
  Nachrichten und Einstellungen. Um sie zurückzuholen, öffne Threkir, gehe zu
  Einstellungen, dann Läufe importieren, und wähle Eine Kopie wiederherstellen.

Halte diese Datei privat. Sie enthält deine Karten, deine Gesundheitsdaten und
deine Nachrichten.
`,
	"es": `Tus datos de Threkir

Este zip contiene todo lo que guarda tu cuenta.

runs.csv
  Una lista de tus carreras. Ábrela en una hoja de cálculo.

gpx/
  Un archivo por cada carrera con mapa. Otras apps de running pueden importarlos.
  Strava acepta hasta 15 a la vez: en strava.com, elige Subir actividad, luego
  Archivo, y selecciona hasta 15 archivos.

Todo lo demás
  La copia completa de tu cuenta: carreras, mapas, rutas, fotos, mensajes y
  ajustes. Para recuperarla, abre Threkir, ve a Ajustes, luego Importar
  carreras, y elige Restaurar una copia.

Mantén este archivo en privado. Contiene tus mapas, tus datos de salud y tus
mensajes.
`,
	"fr": `Vos données Threkir

Ce zip contient tout ce que votre compte conserve.

runs.csv
  La liste de vos courses. Ouvrez-la dans un tableur.

gpx/
  Un fichier par course avec carte. D'autres applis de course peuvent les
  importer. Strava en accepte jusqu'à 15 à la fois : sur strava.com, choisissez
  Importer une activité, puis Fichier, et sélectionnez jusqu'à 15 fichiers.

Tout le reste
  La copie complète de votre compte : courses, cartes, parcours, photos,
  messages et réglages. Pour la récupérer, ouvrez Threkir, allez dans Réglages,
  puis Importer des courses, et choisissez Restaurer une copie.

Gardez ce fichier privé. Il contient vos cartes, vos données de santé et vos
messages.
`,
	"ja": `Threkir のデータ

この zip には、アカウントに保存されているすべてのデータが入っています。

runs.csv
  ランの一覧です。表計算ソフトで開けます。

gpx/
  地図のあるランごとに 1 つのファイルです。ほかのランニングアプリに取り込めます。
  Strava は一度に 15 件まで受け付けます。strava.com で「アクティビティをアップロード」、
  「ファイル」の順に選び、ファイルを 15 件まで選んでください。

そのほかのファイル
  アカウントの完全なコピーです（ラン、地図、ルート、写真、メッセージ、設定）。
  元に戻すには、Threkir の「設定」から「ランを取り込む」を開き、
  「コピーを復元」を選んでください。

このファイルは他人に見せないでください。地図、健康データ、メッセージが含まれています。
`,
	"pt-BR": `Seus dados do Threkir

Este zip contém tudo o que sua conta guarda.

runs.csv
  Uma lista das suas corridas. Abra em uma planilha.

gpx/
  Um arquivo para cada corrida com mapa. Outros apps de corrida podem importá-los.
  O Strava aceita até 15 por vez: em strava.com, escolha Enviar atividade,
  depois Arquivo, e selecione até 15 arquivos.

Todo o resto
  A cópia completa da sua conta: corridas, mapas, rotas, fotos, mensagens e
  configurações. Para trazê-la de volta, abra o Threkir, vá em Configurações,
  depois Importar corridas, e escolha Restaurar uma cópia.

Mantenha este arquivo privado. Ele contém seus mapas, seus dados de saúde e
suas mensagens.
`,
	"pt-PT": `Os seus dados do Threkir

Este zip contém tudo o que a sua conta guarda.

runs.csv
  Uma lista das suas corridas. Abra-a numa folha de cálculo.

gpx/
  Um ficheiro por cada corrida com mapa. Outras apps de corrida podem
  importá-los. O Strava aceita até 15 de cada vez: em strava.com, escolha
  Carregar atividade, depois Ficheiro, e selecione até 15 ficheiros.

Todo o resto
  A cópia completa da sua conta: corridas, mapas, percursos, fotografias,
  mensagens e definições. Para a recuperar, abra o Threkir, vá a Definições,
  depois Importar corridas, e escolha Restaurar uma cópia.

Mantenha este ficheiro privado. Contém os seus mapas, os seus dados de saúde e
as suas mensagens.
`,
}

// startHereText is the page for a stored locale: an exact match, then the
// language alone (a bare `pt` reads as Portugal's), then English.
func startHereText(locale string) string {
	if t, ok := startHereTexts[locale]; ok {
		return t
	}
	base := strings.ToLower(strings.SplitN(strings.ReplaceAll(locale, "_", "-"), "-", 2)[0])
	if base == "pt" {
		return startHereTexts["pt-PT"]
	}
	if t, ok := startHereTexts[base]; ok {
		return t
	}
	return startHereTexts["en"]
}

func writeTextEntry(zw *zip.Writer, name, text string) error {
	fw, err := zw.Create(name)
	if err != nil {
		return err
	}
	_, err = io.WriteString(fw, text)
	return err
}
