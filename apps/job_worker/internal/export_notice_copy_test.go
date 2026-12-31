package internal

import (
	"encoding/json"
	"os"
	"regexp"
	"strings"
	"testing"
)

var exportNoticeKinds = []string{"data_export_ready", "data_export_failed", "data_export_expired"}
var exportNoticeFormats = []string{"csv", "gpx", "backup"}

func exportRow(kind string, format *string) NotificationRow {
	return NotificationRow{ID: "n-1", UserID: "usr-1", Kind: kind, ExportFormat: format}
}

func TestExportNoticeCopy_EveryLocaleNamesEveryFormat(t *testing.T) {
	for loc := range emailCatalogue {
		if _, ok := exportNames[loc]; !ok {
			t.Errorf("%s: no export names", loc)
		}
		if _, ok := exportNoticeLines[loc]; !ok {
			t.Errorf("%s: no export notice lines", loc)
		}
		for _, kind := range exportNoticeKinds {
			if got := strings.Count(exportNoticeLines[loc][kind], "{name}"); got != 1 {
				t.Errorf("%s %s: {name} appears %d times, want once", loc, kind, got)
			}
			seen := map[string]bool{}
			for _, format := range exportNoticeFormats {
				f := format
				line := exportNoticeLine(exportRow(kind, &f), loc)
				name := exportNames[loc][format]
				if name == "" || !strings.HasPrefix(line, name) || strings.Contains(line, "{name}") {
					t.Errorf("%s %s %s: line %q does not lead with %q", loc, kind, format, line, name)
				}
				seen[line] = true
			}
			if loc == "en" && len(seen) != len(exportNoticeFormats) {
				t.Errorf("%s: the three formats do not read differently", kind)
			}
		}
	}
	if len(exportNames) != len(emailCatalogue) || len(exportNoticeLines) != len(emailCatalogue) {
		t.Errorf("export copy has a locale the catalogue lacks")
	}
}

func TestExportNoticeCopy_NamedOnEmailWebPushAndNativePush(t *testing.T) {
	base := "https://threkir.com"
	format := "gpx"
	for _, kind := range exportNoticeKinds {
		for loc := range emailCatalogue {
			row := exportRow(kind, &format)
			want := exportNoticeLine(row, loc)
			if mail := renderNotificationEmail(row, base, loc); mail.Subject != want || !strings.Contains(mail.Body, want) {
				t.Errorf("%s %s: email subject %q, want %q in subject and body", loc, kind, mail.Subject, want)
			}
			raw, err := renderWebPushPayload(row, base, loc)
			if err != nil {
				t.Fatal(err)
			}
			var web webPushPayload
			if err := json.Unmarshal(raw, &web); err != nil {
				t.Fatal(err)
			}
			if web.Title != want || web.Body == "" {
				t.Errorf("%s %s: web push title %q body %q, want title %q", loc, kind, web.Title, web.Body, want)
			}
			if native := renderNativeMessage(row, base, loc); native.Title != want || native.Body == "" {
				t.Errorf("%s %s: native push title %q, want %q", loc, kind, native.Title, want)
			}
		}
	}
}

func TestExportNoticeCopy_NoFormatOrAnUnknownOneKeepsTheUnnamedCopy(t *testing.T) {
	base := "https://threkir.com"
	unknown, empty := "parquet", ""
	for _, kind := range exportNoticeKinds {
		for loc := range emailCatalogue {
			plain := lookupEmailStrings(loc, kind)
			for name, format := range map[string]*string{"null": nil, "unknown": &unknown, "empty": &empty} {
				row := exportRow(kind, format)
				if got := exportNoticeLine(row, loc); got != "" {
					t.Errorf("%s %s %s: named line %q, want none", loc, kind, name, got)
				}
				if mail := renderNotificationEmail(row, base, loc); mail.Subject != plain.subject || mail.Subject == "" {
					t.Errorf("%s %s %s: subject %q, want the catalogue's %q", loc, kind, name, mail.Subject, plain.subject)
				}
				if native := renderNativeMessage(row, base, loc); native.Title != plain.heading {
					t.Errorf("%s %s %s: push title %q, want %q", loc, kind, name, native.Title, plain.heading)
				}
			}
		}
	}
	format := "backup"
	if got := exportNoticeLine(NotificationRow{Kind: "kudos", ExportFormat: &format}, "en"); got != "" {
		t.Errorf("a kudos row was named %q", got)
	}
	if got := exportNoticeLine(exportRow("data_export_ready", &format), "zz"); !strings.HasPrefix(got, "Everything") {
		t.Errorf("an unknown locale answered %q, want the English line", got)
	}
}

// The subject names one of three exports and the paragraphs under it are
// shared, so a paragraph that calls the export an account export, or its file
// an archive, contradicts a subject naming a list of runs.
func TestExportNoticeCopy_ParagraphsNameNoExportKind(t *testing.T) {
	oneKindOnly := map[string]*regexp.Regexp{
		"en":    regexp.MustCompile(`(?i)account export|archive|backup`),
		"de":    regexp.MustCompile(`(?i)kontoexport|archiv|backup`),
		"fr":    regexp.MustCompile(`(?i)export de compte|archive|sauvegarde`),
		"es":    regexp.MustCompile(`(?i)exportación de (la )?cuenta|copia de seguridad`),
		"ja":    regexp.MustCompile(`アカウントのエクスポート|アーカイブ|バックアップ`),
		"pt-PT": regexp.MustCompile(`(?i)exportação d[ae] conta|cópia de segurança`),
		"pt-BR": regexp.MustCompile(`(?i)exportação d[ae] conta|backup`),
	}
	for loc := range emailCatalogue {
		banned, ok := oneKindOnly[loc]
		if !ok {
			t.Errorf("%s: no words listed for this locale", loc)
			continue
		}
		for _, kind := range exportNoticeKinds {
			s := lookupEmailStrings(loc, kind)
			for _, text := range append([]string{s.preheader}, s.body...) {
				if hit := banned.FindString(text); hit != "" {
					t.Errorf("%s %s: %q says %q, which is not true of every export", loc, kind, text, hit)
				}
			}
		}
	}
}

// The names are the Download my data screen's own words, so they are read
// from the web catalogues the screen draws from.
func TestExportNoticeNames_AreTheScreensWords(t *testing.T) {
	keys := map[string]string{
		"backup": "dataDownload.everything",
		"csv":    "dataDownload.list",
		"gpx":    "settingsAccount.cloudExport",
	}
	for loc, names := range exportNames {
		src, err := os.ReadFile("../../web/src/lib/i18n/locales/" + loc + ".ts")
		if err != nil {
			t.Fatalf("%s: %v", loc, err)
		}
		for format, key := range keys {
			m := regexp.MustCompile(`(?m)^\s*"` + regexp.QuoteMeta(key) + `": "([^"]*)",?$`).FindSubmatch(src)
			if m == nil {
				t.Errorf("%s: web catalogue has no %s", loc, key)
				continue
			}
			if string(m[1]) != names[format] {
				t.Errorf("%s %s: worker says %q, the screen says %q", loc, format, names[format], m[1])
			}
		}
	}
}

func TestNotificationFetch_SelectsExportFormat(t *testing.T) {
	src, err := os.ReadFile("supabase.go")
	if err != nil {
		t.Fatal(err)
	}
	if got := strings.Count(string(src), ",refunded,export_format,"); got != 3 {
		t.Errorf("export_format is in %d of the 3 notification projections", got)
	}
}
