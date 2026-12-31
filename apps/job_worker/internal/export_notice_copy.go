package internal

import "strings"

// exportNames[locale][format] is the name the Download my data screen gives
// each export a person can ask for, word for word: web's
// `dataDownload.everything` (backup), `dataDownload.list` (csv) and
// `settingsAccount.cloudExport` (gpx). TestExportNoticeNames_AreTheScreensWords
// holds them equal to the web catalogues.
var exportNames = map[string]map[string]string{
	"en":    {"backup": "Everything", "csv": "A list of my runs", "gpx": "Cloud export (GPX zip)"},
	"de":    {"backup": "Alles", "csv": "Eine Liste meiner Läufe", "gpx": "Cloud-Export (GPX-ZIP)"},
	"fr":    {"backup": "Tout", "csv": "La liste de mes courses", "gpx": "Export cloud (zip GPX)"},
	"es":    {"backup": "Todo", "csv": "Una lista de mis carreras", "gpx": "Exportación en la nube (zip GPX)"},
	"ja":    {"backup": "すべて", "csv": "ランの一覧", "gpx": "クラウドエクスポート (GPX zip)"},
	"pt-PT": {"backup": "Tudo", "csv": "Uma lista das minhas corridas", "gpx": "Exportação na nuvem (zip GPX)"},
	"pt-BR": {"backup": "Tudo", "csv": "Uma lista das minhas corridas", "gpx": "Exportação na nuvem (zip GPX)"},
}

// exportNoticeLines[locale][kind] is the one line that names the export, with
// {name} where the screen's word goes. The name leads and stands outside the
// sentence, so no locale has to bend it to a gender or a case.
var exportNoticeLines = map[string]map[string]string{
	"en": {
		"data_export_ready":   "{name}: your download is ready",
		"data_export_failed":  "{name}: we couldn't make your download. Try again from Settings",
		"data_export_expired": "{name}: your download was removed after 7 days. Ask for a new one any time",
	},
	"de": {
		"data_export_ready":   "{name}: Dein Download ist fertig",
		"data_export_failed":  "{name}: Wir konnten deinen Download nicht erstellen. Versuch es in den Einstellungen noch einmal",
		"data_export_expired": "{name}: Dein Download wurde nach 7 Tagen entfernt. Du kannst jederzeit einen neuen anfordern",
	},
	"fr": {
		"data_export_ready":   "{name} : votre téléchargement est prêt",
		"data_export_failed":  "{name} : nous n'avons pas pu préparer votre téléchargement. Réessayez depuis les réglages",
		"data_export_expired": "{name} : votre téléchargement a été supprimé après 7 jours. Demandez-en un nouveau quand vous voulez",
	},
	"es": {
		"data_export_ready":   "{name}: tu descarga está lista",
		"data_export_failed":  "{name}: no pudimos preparar tu descarga. Inténtalo de nuevo desde Ajustes",
		"data_export_expired": "{name}: tu descarga se eliminó a los 7 días. Pide una nueva cuando quieras",
	},
	"ja": {
		"data_export_ready":   "{name}：ダウンロードの準備ができました",
		"data_export_failed":  "{name}：ダウンロードを作成できませんでした。設定からもう一度お試しください",
		"data_export_expired": "{name}：ダウンロードは7日後に削除されました。いつでももう一度リクエストできます",
	},
	"pt-PT": {
		"data_export_ready":   "{name}: a sua transferência está pronta",
		"data_export_failed":  "{name}: não foi possível preparar a sua transferência. Tente de novo nas Definições",
		"data_export_expired": "{name}: a sua transferência foi removida ao fim de 7 dias. Peça uma nova quando quiser",
	},
	"pt-BR": {
		"data_export_ready":   "{name}: seu download está pronto",
		"data_export_failed":  "{name}: não foi possível preparar seu download. Tente de novo em Configurações",
		"data_export_expired": "{name}: seu download foi removido após 7 dias. Peça um novo quando quiser",
	},
}

// exportNoticeLine is the line naming the export a data_export_* row is about
// (notifications.export_format, migration 20280803100000), or "" when the row
// is another kind, carries no format (written before the column) or carries
// one this build has no name for. "" means: keep the catalogue's unnamed copy.
func exportNoticeLine(n NotificationRow, loc string) string {
	if n.ExportFormat == nil {
		return ""
	}
	lines, ok := exportNoticeLines[loc]
	if !ok {
		loc, lines = "en", exportNoticeLines["en"]
	}
	line, name := lines[n.Kind], exportNames[loc][*n.ExportFormat]
	if line == "" || name == "" {
		return ""
	}
	return strings.Replace(line, "{name}", name, 1)
}

// notificationStrings is the copy for one notification row in one (already
// normalized) locale: the catalogue entry copyKeyFor picks, with the subject
// and heading replaced by the line that names the export when the row says
// which one. Email, web push and native push all resolve through here.
func notificationStrings(n NotificationRow, loc string) emailStrings {
	s := lookupEmailStrings(loc, copyKeyFor(n))
	if line := exportNoticeLine(n, loc); line != "" {
		s.subject = line
		s.heading = line
	}
	return s
}
