package internal

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"testing"
	"time"
)

func TestSMTPSender_ARefusalForNowIsRetriedAndOneForGoodIsNot(t *testing.T) {
	refuseAt := func(stage, reply string) func(string) string {
		return func(cmd string) string {
			switch {
			case strings.HasPrefix(cmd, stage):
				return reply
			case cmd == "DATA":
				return "354 go"
			}
			return "250 ok"
		}
	}
	for name, tc := range map[string]struct {
		answer func(string) string
		want   bool
	}{
		"relay throttled at the recipient": {refuseAt("RCPT", "454 Throttling failure: Maximum sending rate exceeded."), true},
		"greylisted":                       {refuseAt("RCPT", "451 4.7.1 Greylisted, please try again"), true},
		"throttled after the message":      {refuseAt(".", "421 Too many messages, slow down"), true},
		"hangs up before the message":      {refuseAt("RCPT", ""), true},
		"unknown mailbox":                  {refuseAt("RCPT", "550 5.1.1 no such user"), false},
		"refused for good, naming a timeout": {refuseAt("RCPT",
			"554 5.4.7 delivery expired: timeout"), false},
	} {
		t.Run(name, func(t *testing.T) {
			s := &SMTPSender{Addr: smtpServer(t, true, tc.answer), From: "a@b.c"}
			err := s.Send(context.Background(), "d@e.f", Email{Subject: "s", Body: "b"})
			if err == nil {
				t.Fatal("no error")
			}
			if got := isTransient(fmt.Errorf("send: %w", err)); got != tc.want {
				t.Fatalf("isTransient(%v)=%t, want %t", err, got, tc.want)
			}
		})
	}
}

func TestTwilioSender_RetriesWhatTwilioWillTakeLater(t *testing.T) {
	for status, want := range map[int]bool{429: true, 500: true, 503: true, 400: false, 401: false} {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
			w.WriteHeader(status)
			_, _ = io.WriteString(w, `{"code":20429,"message":"refused for +15550100"}`)
		}))
		s := &TwilioSender{AccountSID: "AC", AuthToken: "t", From: "+1", HTTP: srv.Client(), BaseURL: srv.URL}
		err := s.Send(context.Background(), "+15550100", "hi")
		srv.Close()
		if err == nil || isTransient(err) != want {
			t.Errorf("status %d: isTransient(%v)=%t, want %t", status, err, isTransient(err), want)
		}
		if err != nil && (strings.Contains(err.Error(), "+15550100") || !strings.Contains(err.Error(), "20429")) {
			t.Errorf("status %d: %q should name Twilio's code and not the phone", status, err)
		}
	}
}

func TestIsTransient_ARequestNobodyAnsweredIsRetried(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		c, _, _ := w.(http.Hijacker).Hijack()
		_ = c.Close()
	}))
	defer srv.Close()
	c := NewSupabaseClient(srv.URL, "k")
	err := c.MarkNotificationEmailed(context.Background(), "n1")
	if err == nil || !isTransient(fmt.Errorf("mark sent: %w", err)) {
		t.Errorf("a dropped connection was final: %v", err)
	}
	if !isTransient(&cutAnswerError{errors.New("stream error: stream ID 1; INTERNAL_ERROR")}) {
		t.Error("an answer cut part-way was final")
	}
	_, parseErr := http.NewRequest(http.MethodGet, "http://[bad", nil)
	if parseErr == nil || isTransient(parseErr) {
		t.Errorf("an address that cannot be read was retried: %v", parseErr)
	}
}

func TestWorker_RetriesWaitLongerEachTime(t *testing.T) {
	for _, tc := range []struct {
		kind    string
		attempt int16
		want    int
	}{
		{"notification_email", 1, 30},
		{"notification_email", 2, 120},
		{"notification_email", 3, 480},
		{"notification_email", 4, 1920},
		{"notification_email", 9, maxRetryDelaySeconds},
		{"data_export", 2, 30},
	} {
		if got := retryDelaySeconds(30, &Job{Kind: tc.kind, Attempts: tc.attempt}); got != tc.want {
			t.Errorf("%s attempt %d waits %d s, want %d", tc.kind, tc.attempt, got, tc.want)
		}
	}

	be := &fakeBackend{openRuns: map[string]bool{"r": true}}
	w := newTestWorker(be, nil)
	w.Email = &SMTPSender{Addr: "127.0.0.1:1", From: "a@b.c"}
	w.Log = slog.New(slog.DiscardHandler)
	w.handle(context.Background(), &Job{ID: 7, Kind: "safety_email", Attempts: 7,
		Payload: []byte(`{"template":"overdue","contact_email":"d@e.f","owner_name":"A","run_id":"r","started_at":"` + time.Now().UTC().Format(time.RFC3339) + `"}`)})
	if len(be.deferred) != 1 || be.deferred[0].DelayS != 80 {
		t.Fatalf("deferred=%+v finished=%+v, want one deferral of 80 s", be.deferred, be.finished)
	}
}

// The attempts are the ones 20280906110000 gives these kinds.
func TestWorker_ASafetyAlertIsTriedEveryHalfMinuteThenEveryTwo(t *testing.T) {
	const maxAttempts = 30
	for _, kind := range []string{"safety_email", "safety_sms"} {
		at, tries := 0, []int{0}
		for attempt := int16(1); attempt < maxAttempts; attempt++ {
			at += retryDelaySeconds(30, &Job{Kind: kind, Attempts: attempt})
			tries = append(tries, at)
		}
		want := []int{0, 30, 60, 90, 120, 150}
		for len(want) < maxAttempts {
			want = append(want, want[len(want)-1]+120)
		}
		if !slices.Equal(tries, want) || at != 3030 {
			t.Errorf("%s is tried at %v s, want %v", kind, tries, want)
		}
	}
}

func TestSafetyAlert_ARetryIsDroppedOnceTheRunHasEnded(t *testing.T) {
	payload := func(template string) []byte {
		return []byte(`{"template":"` + template + `","contact_email":"a@b.c","contact_phone":"+1","run_id":"r1","confirm_token":"t","started_at":"2027-01-01T22:10:00Z"}`)
	}
	for _, tc := range []struct {
		name, template string
		attempt        int16
		open, unread   bool
		sent           bool
	}{
		{"retry, run over", "overdue", 2, false, false, false},
		{"retry, run over", "off_route", 9, false, false, false},
		{"retry, still out", "overdue", 2, true, false, true},
		{"retry, run not readable", "overdue", 2, false, true, true},
		{"first try", "overdue", 1, false, false, true},
		{"finish mail is about a run that is over", "finish", 2, false, false, true},
	} {
		for _, kind := range []string{"safety_email", "safety_sms"} {
			if kind == "safety_sms" && tc.template == "finish" {
				continue
			}
			be := newFakeBackend()
			be.openRuns = map[string]bool{"r1": tc.open}
			if tc.unread {
				be.openRunsErr = &HTTPError{StatusCode: 503}
			}
			mail, sms := &fakeEmailSender{}, &fakeSmsSender{}
			w := newTestWorker(be, nil)
			w.Email, w.Sms = mail, sms
			w.handle(context.Background(), &Job{ID: 1, Kind: kind, Attempts: tc.attempt, Payload: payload(tc.template)})
			if got := len(mail.sent)+len(sms.sent) == 1; got != tc.sent {
				t.Errorf("%s %s/%s: sent = %v, want %v", kind, tc.name, tc.template, got, tc.sent)
			}
			end := be.finished[0]
			if tc.sent && end.Status != "done" {
				t.Errorf("%s %s: ended %q", kind, tc.name, end.Status)
			}
			if !tc.sent && (end.Status != "cancelled" || end.ErrorMsg == nil || !strings.Contains(*end.ErrorMsg, "the run ended")) {
				t.Errorf("%s %s: ended %+v, want cancelled with the reason", kind, tc.name, end)
			}
		}
	}
}

func TestSupabase_RunInProgressAsksForTheRecordingFlag(t *testing.T) {
	answer := `[{"id":"r1"}]`
	var query string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		query = r.URL.Path + "?" + r.URL.Query().Get("id") + "&" + r.URL.Query().Get("metadata->>in_progress")
		_, _ = io.WriteString(w, answer)
	}))
	defer srv.Close()
	c := &SupabaseClient{BaseURL: srv.URL, HTTP: srv.Client()}
	if open, err := c.RunInProgress(context.Background(), "r1"); err != nil || !open || query != "/rest/v1/runs?eq.r1&eq.true" {
		t.Errorf("got %v, %v for %q", open, err, query)
	}
	answer = `[]`
	if open, err := c.RunInProgress(context.Background(), "r1"); err != nil || open {
		t.Errorf("a run that was saved reads as open (%v, %v)", open, err)
	}
}

// Twilio may have taken a text it never answered for, and has no key that makes
// a repeat harmless: only the safety handler asks for one.
func TestTwilioSender_AnUnansweredTextIsRepeatedOnlyForSafety(t *testing.T) {
	texts := 0
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		texts++
		if texts == 1 {
			c, _, _ := w.(http.Hijacker).Hijack()
			_ = c.Close()
			return
		}
		w.WriteHeader(201)
	}))
	s := &TwilioSender{AccountSID: "AC", AuthToken: "t", From: "+1", HTTP: srv.Client(), BaseURL: srv.URL}
	if err := s.Send(context.Background(), "+1", "hi"); err == nil || isTransient(err) {
		t.Errorf("an unanswered text is sent again by default: %v", err)
	}

	texts = 0
	be := newFakeBackend()
	be.openRuns = map[string]bool{"r1": true}
	w := newTestWorker(be, nil)
	w.Sms = s
	for attempt := int16(1); attempt <= 2; attempt++ {
		w.handle(context.Background(), &Job{ID: 1, Kind: "safety_sms", Attempts: attempt,
			Payload: []byte(`{"template":"overdue","contact_phone":"+1","run_id":"r1","started_at":"2027-01-01T22:10:00Z"}`)})
	}
	if texts != 2 || len(be.deferred) != 1 || len(be.finished) != 1 || be.finished[0].Status != "done" {
		t.Errorf("safety text: %d posts, deferred %+v, finished %+v; want it tried again", texts, be.deferred, be.finished)
	}

	srv.Close()
	if err := s.Send(context.Background(), "+1", "hi"); !isTransient(err) {
		t.Errorf("a text that never left is not tried again: %v", err)
	}
}

// Failing the job over the note that a mail went out sends the mail again.
func TestNotificationEmail_AMarkThatFailedIsWrittenAgainWithoutASecondMail(t *testing.T) {
	recordSentBackoff = time.Millisecond
	t.Cleanup(func() { recordSentBackoff = 500 * time.Millisecond })
	be := newFakeBackend()
	n := eventReminderRow()
	be.notifications = map[string]*NotificationRow{n.ID: n}
	be.userEmails = map[string]string{n.UserID: "a@b.c"}
	be.markEmailedErr = io.ErrUnexpectedEOF
	mail := &fakeEmailSender{}
	w := newTestWorker(be, nil)
	w.Email = mail
	w.handle(context.Background(), &Job{ID: 1, Kind: "notification_email", Attempts: 1, Payload: []byte(`{"notification_id":"` + n.ID + `"}`)})
	if len(mail.sent) != 1 || len(be.markedEmailed) != 1 || len(be.deferred) != 0 {
		t.Errorf("mails %d, marks %v, deferred %+v; want one, one and none", len(mail.sent), be.markedEmailed, be.deferred)
	}
}

func TestRecordSent_TriesThreeTimesPastTheEndOfTheJob(t *testing.T) {
	recordSentBackoff = time.Millisecond
	t.Cleanup(func() { recordSentBackoff = 500 * time.Millisecond })
	ended, cancel := context.WithCancel(context.Background())
	cancel()
	calls := 0
	err := recordSent(ended, func(ctx context.Context) error {
		calls++
		if ctx.Err() != nil {
			t.Error("the write inherited the ended job")
		}
		return io.ErrUnexpectedEOF
	})
	if calls != 3 || err == nil {
		t.Errorf("%d tries, err %v; want three and the error", calls, err)
	}
}

func TestSafetyAlert_ALateOneSaysWhenItHappened(t *testing.T) {
	const started, seen = "2027-01-01T22:10:00Z", "2027-01-01T23:45:00Z"
	for _, template := range []string{"overdue", "off_route"} {
		for _, locale := range []string{"en", "de", "fr", "es", "ja", "pt-BR", "pt-PT"} {
			mail, ok := renderSafetyEmail(SafetyEmailPayload{Template: template, RunID: ptr("r"), StartedAt: started, LastSeenAt: seen}, "https://x.test", locale)
			sms, smsOK := renderSafetySms(SafetySmsPayload{Template: template, RunID: ptr("r"), StartedAt: started, LastSeenAt: seen}, "https://x.test", locale)
			if !ok || !smsOK {
				t.Fatalf("%s/%s did not render", template, locale)
			}
			for name, body := range map[string]string{"text": mail.Body, "html": mail.HTML, "sms": sms} {
				for _, when := range []string{"22:10 UTC on 1 Jan", "23:45 UTC on 1 Jan"} {
					if !strings.Contains(body, when) {
						t.Errorf("%s/%s %s does not say %q", template, locale, name, when)
					}
				}
			}
		}
	}
}
