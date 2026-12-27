package internal

// The data-export-ready notification's one load-bearing property
// (decisions.md § 729).
//
// The follow-up that asked for this message stood unbuilt for months
// with a specific reason: an asynchronous mail announcing a 10-minute
// signed URL would arrive stale. What answered that objection was not
// the message getting faster — it was § 717 refusing to store the URL
// at all. The row holds an object PATH, the status endpoint signs at
// read time, and the message therefore carries a link to the page and
// nothing else.
//
// The moment this notification carries a URL of its own, the original
// objection is back and every recipient gets a link that may already be
// spent. So the absence is asserted rather than left to the copy.

import (
	"regexp"
	"strconv"
	"strings"
	"testing"
)

const exportReadyKind = "data_export_ready"

func TestDataExportNotification_PointsAtThePageAndNowhereElse(t *testing.T) {
	base := "https://threkir.com"
	row := NotificationRow{Kind: exportReadyKind, UserID: "usr-1"}
	got := pathForKind(exportReadyKind, base, row)
	if got != base+"/settings/account/data" {
		t.Fatalf("target=%q, want the account page", got)
	}
	// No id of any kind. The export lives in `data_export_jobs`, which
	// the notifications projection has no column for and does not need —
	// the endpoint answers for the subject's LATEST export.
	if strings.Contains(got, "?") || strings.Contains(got, "usr-1") {
		t.Fatalf("target=%q carries state it should not", got)
	}
}

func TestDataExportNotification_CarriesNoDownloadUrlInAnyLocale(t *testing.T) {
	base := "https://threkir.com"
	row := NotificationRow{Kind: exportReadyKind, UserID: "usr-1"}
	// Every catalogue, plus an unknown tag so the English fallback is
	// exercised on the same terms.
	locales := make([]string, 0, len(emailCatalogue)+1)
	for loc := range emailCatalogue {
		locales = append(locales, loc)
	}
	locales = append(locales, "zz")

	for _, loc := range locales {
		mail := renderNotificationEmail(row, base, loc)
		for _, part := range []struct {
			name string
			text string
		}{
			{"subject", mail.Subject},
			{"preheader", mail.Preheader},
			{"body", mail.Body},
			{"html", mail.HTML},
		} {
			lower := strings.ToLower(part.text)
			for _, banned := range []string{"token=", "/object/sign/", "signedurl", "expiresin", "/storage/v1/"} {
				if strings.Contains(lower, banned) {
					t.Errorf("%s %s carries %q — a signed URL in this message "+
						"restores the staleness objection § 729 answered", loc, part.name, banned)
				}
			}
		}
		if mail.Subject == "" || mail.Body == "" {
			t.Errorf("%s: the notification rendered empty", loc)
		}
		// The only link the message needs is the page, and the
		// preferences link every notification mail carries.
		if !strings.Contains(mail.Body, base+"/settings/account") {
			t.Errorf("%s: the body does not link to the account page", loc)
		}
	}
}

func TestDataExportNotification_ThePerKindKeyCannotPromoteItPastAMutedPush(t *testing.T) {
	// mailer_test's TestKindMute_OnlyEverSubtracts pins this direction on
	// email. Push is the channel that matters most here: § 724 refused a
	// background poller on the grounds that iOS background refresh is
	// opportunistic, so a locked-phone push is how a mobile subject
	// learns the archive landed — and a per-kind key that could switch it
	// back on past a channel mute would be a way to reach a runner who
	// turned pushes off.
	if !shouldPush(exportReadyKind, map[string]interface{}{"push_notifications": pushModeImportant}) {
		t.Error("the export notice must push under the default mode")
	}
	if shouldPush(exportReadyKind, map[string]interface{}{
		"push_notifications": pushModeOff, "notify_data_export_ready": "on",
	}) {
		t.Error("a per-kind 'on' promoted the kind past push_notifications=off")
	}
}

func TestDataExportNotification_TheInboxRowIsNeverWithheld(t *testing.T) {
	// The mute has exactly the scope the channel settings have, which is
	// the OUTBOUND channels. A subject who silenced the mail still finds
	// the archive announced in their own inbox.
	muted := map[string]interface{}{
		"email_notifications":      emailModeOff,
		"push_notifications":       pushModeOff,
		"notify_data_export_ready": "off",
	}
	if shouldEmail(exportReadyKind, muted) || shouldPush(exportReadyKind, muted) {
		t.Fatal("the outbound channels must be silent")
	}
	// The inbox row is written by notify_data_export_ready() in SQL,
	// which consults no preference at all — the worker only reports
	// whether the RPC was the call that announced.
	src := readWorkerSource(t, "handler_data_export.go")
	for _, banned := range []string{"kindMuted", "shouldEmail", "shouldPush", "prefs"} {
		if strings.Contains(src, banned) {
			t.Errorf("the export handler consults %q; the inbox row is not the mute's scope", banned)
		}
	}
}

// sqlExportWindowDays reads the day count out of the definition of fn that is
// live after every migration, so a later migration that moves the window is
// the one the copy is held to.
func sqlExportWindowDays(t *testing.T, fn, column string) int {
	t.Helper()
	ms, err := readMigrations(migrationsDir(t))
	if err != nil {
		t.Fatal(err)
	}
	file, body, ok := lastFunctionBody(ms, fn)
	if !ok {
		t.Fatalf("no migration defines %s", fn)
	}
	m := regexp.MustCompile(regexp.QuoteMeta(column) + ` < now\(\) - interval '(\d+) days'`).FindStringSubmatch(body)
	if m == nil {
		t.Fatalf("no retention window on %s in %s (%s)", column, fn, file)
	}
	days, err := strconv.Atoi(m[1])
	if err != nil {
		t.Fatal(err)
	}
	return days
}

// The window is SQL's (expire_stale_export_jobs); the messages about it have to
// name the same number, in the push as well as the email.
func TestDataExportNotification_SaysHowLongTheArchiveIsKept(t *testing.T) {
	days := strconv.Itoa(sqlExportWindowDays(t, "expire_stale_export_jobs", "d.finished_at"))
	named := regexp.MustCompile(`(^|\D)` + days + `(\D|$)`)
	for loc, catalogue := range emailCatalogue {
		ready, expired := catalogue["data_export_ready"], catalogue["data_export_expired"]
		for name, text := range map[string]string{
			"ready preheader (the push body)": ready.preheader,
			"ready body":                      strings.Join(ready.body, " "),
			"expired body":                    strings.Join(expired.body, " "),
		} {
			if !named.MatchString(text) {
				t.Errorf("%s %s does not say %s days: %q", loc, name, days, text)
			}
		}
	}
}

// The row expires, the bytes are swept and the reaper erases on three separate
// statements of the window. A message can only name one number, so they are
// held to each other here.
func TestDataExportNotification_TheRowAndTheBytesShareOneWindow(t *testing.T) {
	row := sqlExportWindowDays(t, "expire_stale_export_jobs", "d.finished_at")
	bytes := sqlExportWindowDays(t, "cleanup_stale_export_blobs", "created_at")
	if row != bytes {
		t.Errorf("the row expires after %d days and the SQL sweep deletes after %d", row, bytes)
	}
	if ExportReapRetentionDays != row {
		t.Errorf("ExportReapRetentionDays = %d, the row expires after %d days", ExportReapRetentionDays, row)
	}
}

func TestDataExportNotification_TheExpiredNoticeSharesTheExportMute(t *testing.T) {
	const kind = "data_export_expired"
	all := map[string]interface{}{"email_notifications": emailModeAll, "push_notifications": pushModeAll}
	if !shouldEmail(kind, all) || !shouldPush(kind, all) {
		t.Error("someone who asked for everything is not told")
	}
	all["notify_data_export_ready"] = "off"
	if shouldEmail(kind, all) || shouldPush(kind, all) {
		t.Error("the export mute does not cover the expired notice")
	}
}
