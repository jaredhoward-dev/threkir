package internal

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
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

	be := &fakeBackend{}
	w := newTestWorker(be, nil)
	w.Email = &SMTPSender{Addr: "127.0.0.1:1", From: "a@b.c"}
	w.Log = slog.New(slog.DiscardHandler)
	w.handle(context.Background(), &Job{ID: 7, Kind: "safety_email", Attempts: 3,
		Payload: []byte(`{"template":"overdue","contact_email":"d@e.f","owner_name":"A","run_id":"r","started_at":"` + time.Now().UTC().Format(time.RFC3339) + `"}`)})
	if len(be.deferred) != 1 || be.deferred[0].DelayS != 80 {
		t.Fatalf("deferred=%+v finished=%+v, want one deferral of 80 s", be.deferred, be.finished)
	}
}
