package internal

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/textproto"
	"os"
	"strings"
	"testing"
	"time"
)

const testNotice = "connector_changes"

func policyNoticeJob(noticeKey, userID string) *Job {
	p, _ := json.Marshal(map[string]string{
		"user_id": userID, "template": "policy_notice", "notice_key": noticeKey,
	})
	return &Job{ID: 1, Kind: "lifecycle_email", Payload: p}
}

func claimFor(userID, locale string) map[string]PolicyNoticeClaim {
	return map[string]PolicyNoticeClaim{userID: {Send: true, Email: userID + "@example.test", Locale: locale}}
}

func withFastPolicyRetries(t *testing.T) {
	t.Helper()
	old := policyNoticeFinishBackoff
	policyNoticeFinishBackoff = time.Millisecond
	t.Cleanup(func() { policyNoticeFinishBackoff = old })
}

func TestPolicyNotice_SendsOnceAndRecords(t *testing.T) {
	be := &fakeBackend{policyClaims: claimFor("u1", "de")}
	sender := &fakeEmailSender{}
	w := newEmailTestWorker(be, sender)

	for range 2 {
		if err := w.handleLifecycleEmail(context.Background(), policyNoticeJob(testNotice, "u1")); err != nil {
			t.Fatalf("handler: %v", err)
		}
	}
	if len(sender.sent) != 1 {
		t.Fatalf("a redelivered job sent %d emails, want 1", len(sender.sent))
	}
	if sender.sent[0].to != "u1@example.test" {
		t.Errorf("sent to %q", sender.sent[0].to)
	}
	if want := emailCatalogue["de"]["policy_notice_connector"].subject; sender.sent[0].msg.Subject != want {
		t.Errorf("subject %q, want the German %q", sender.sent[0].msg.Subject, want)
	}
	if len(be.policyFinished) != 1 || be.policyFinished[0] != "connector_changes|u1|sent|" {
		t.Errorf("recorded %v", be.policyFinished)
	}
}

func TestPolicyNotice_NothingLeavesWithoutAClaim(t *testing.T) {
	sender := &fakeEmailSender{}
	be := &fakeBackend{}
	w := newEmailTestWorker(be, sender)
	if err := w.handleLifecycleEmail(context.Background(), policyNoticeJob(testNotice, "u1")); err != nil {
		t.Fatalf("a refused claim is not an error: %v", err)
	}

	be.policyClaimErr = errors.New("rpc down")
	if err := w.handleLifecycleEmail(context.Background(), policyNoticeJob(testNotice, "u1")); err == nil {
		t.Error("a claim that could not be asked for must fail the job")
	}
	if len(sender.sent) != 0 || len(be.policyFinished) != 0 {
		t.Errorf("sent=%d recorded=%v", len(sender.sent), be.policyFinished)
	}
}

func TestPolicyNotice_NoSenderOrUnknownNoticeLeavesTheClaim(t *testing.T) {
	be := &fakeBackend{policyClaims: claimFor("u1", "en")}
	if err := newEmailTestWorker(be, nil).handleLifecycleEmail(context.Background(), policyNoticeJob(testNotice, "u1")); err != nil {
		t.Fatalf("no sender: %v", err)
	}
	if err := newEmailTestWorker(be, &fakeEmailSender{}).handleLifecycleEmail(context.Background(), policyNoticeJob("a_later_notice", "u1")); err != nil {
		t.Fatalf("unknown notice: %v", err)
	}
	if len(be.policyClaims) != 1 {
		t.Error("the claim was taken by a worker that cannot send the notice")
	}
}

func TestPolicyNotice_FailedSendIsRecordedNotRetriedByTheJob(t *testing.T) {
	cases := []struct {
		name string
		err  error
		want string
	}{
		{"refused by the server", fmt.Errorf("smtp send: %w", &textproto.Error{Code: 451, Msg: "u1@example.test later"}), "refused|smtp_451"},
		{"never connected", &net.OpError{Op: "dial", Err: errors.New("refused")}, "refused|not_connected"},
		{"no answer after the message", fmt.Errorf("smtp send: %w", &unansweredSendError{io.EOF}), "unconfirmed|no_answer"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			be := &fakeBackend{policyClaims: claimFor("u1", "en")}
			w := newEmailTestWorker(be, &fakeEmailSender{err: c.err})
			if err := w.handleLifecycleEmail(context.Background(), policyNoticeJob(testNotice, "u1")); err != nil {
				t.Fatalf("the tick owns the retry, so the job is done: %v", err)
			}
			if want := "connector_changes|u1|" + c.want; len(be.policyFinished) != 1 || be.policyFinished[0] != want {
				t.Errorf("recorded %v, want %q", be.policyFinished, want)
			}
		})
	}
}

func TestPolicyNotice_AnswerIsRecordedPastAFailureAndACancelledJob(t *testing.T) {
	withFastPolicyRetries(t)
	be := &fakeBackend{policyClaims: claimFor("u1", "en"), policyFinishErrs: 2}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	w := newEmailTestWorker(be, &fakeEmailSender{})
	if err := w.handleLifecycleEmail(ctx, policyNoticeJob(testNotice, "u1")); err != nil {
		t.Fatalf("handler: %v", err)
	}
	if len(be.policyFinished) != 1 {
		t.Errorf("recorded %v", be.policyFinished)
	}

	be = &fakeBackend{policyClaims: claimFor("u1", "en"), policyFinishErrs: 9}
	if err := newEmailTestWorker(be, &fakeEmailSender{}).handleLifecycleEmail(context.Background(), policyNoticeJob(testNotice, "u1")); err == nil {
		t.Error("an answer nobody could record must be reported")
	}
}

func TestPolicyNotice_EveryLocaleSaysItAndLinksToTheSection(t *testing.T) {
	page, err := os.ReadFile("../../web/src/routes/privacy/+page.svelte")
	if err != nil {
		t.Fatal(err)
	}
	for key, notice := range policyNotices {
		anchor := notice.path[strings.Index(notice.path, "#")+1:]
		if !strings.Contains(string(page), `id="`+anchor+`"`) {
			t.Errorf("%s links to #%s, which /privacy does not have", key, anchor)
		}
		subjects := map[string]string{}
		for _, loc := range emailLocales {
			s, ok := emailCatalogue[loc][notice.copyKey]
			if !ok {
				t.Fatalf("%s has no %s copy", key, loc)
			}
			if other, dup := subjects[s.subject]; dup {
				t.Errorf("%s: %s and %s share a subject", key, loc, other)
			}
			subjects[s.subject] = loc
			msg, ok := renderPolicyNotice(key, "https://threkir.test/", loc)
			if !ok {
				t.Fatalf("%s/%s did not render", key, loc)
			}
			if !strings.Contains(msg.Body, "https://threkir.test"+notice.path) {
				t.Errorf("%s/%s does not link to its section", key, loc)
			}
			if !strings.Contains(msg.Body, "30") {
				t.Errorf("%s/%s does not say when it starts", key, loc)
			}
			if msg.ListUnsubscribe != "" || strings.Contains(msg.Body, notificationPrefsPath) {
				t.Errorf("%s/%s offers an opt-out that does not stop it", key, loc)
			}
		}
	}
}

var actsAtOnceMark = map[string]string{
	"en":    "retiring a shoe or bike",
	"de":    "einen Schuh oder ein Rad ausmustern",
	"fr":    "mettre à la retraite une paire de chaussures ou un vélo",
	"es":    "retirar unas zapatillas o una bicicleta",
	"ja":    "シューズやバイクの引退",
	"pt-BR": "aposentar um tênis ou uma bicicleta",
	"pt-PT": "aposentar uns ténis ou uma bicicleta",
}

var fourExceptions = map[string]string{
	"en":    "four exceptions",
	"de":    "vier Ausnahmen",
	"fr":    "quatre exceptions",
	"es":    "cuatro excepciones",
	"ja":    "例外が4つ",
	"pt-BR": "quatro exceções",
	"pt-PT": "quatro exceções",
}

// The connector notice is one notice for the whole plan (issue #1684): what
// is read, what is changed straight away, the level, Threkir's own question
// and its exceptions, the trash, from when, and where to disconnect.
func TestPolicyNotice_ConnectorCopyCoversTheWholeChange(t *testing.T) {
	en := emailCatalogue["en"]["policy_notice_connector"].body
	for _, part := range []string{
		"gym workouts",
		"correct or remove what they added",
		"change your training plans, your goals and your session plans",
		"All of this happens straight away, except that a change to a plan your coach gave you goes to your coach first, unless you choose to apply it yourself. Threkir does not ask you about it itself.",
		"Threkir cannot check that it did",
		"a level you choose for each assistant",
		"finished sessions, meals, saved meals, recipes and water totals",
		"and five settings: your distance, pace and weight units, the first day of your week and your default activity",
		"Threkir asks you itself",
		"before any of these is changed or deleted, and nothing changes unless you say yes",
		"Threkir also asks you itself before a plan is ended, because that cannot be undone.",
		"There are four exceptions, which happen straight away without Threkir asking: retiring a shoe or bike, tagging a run with a shoe or bike, renaming a saved route, and linking a run to a saved route",
		"and linking a run to a saved route. You can undo all four.",
		"restored for 28 days",
		"run titles and notes are a separate choice for each assistant",
		"health-data consent",
		"30 days after this email",
		"If you do not connect an assistant, nothing changes for you",
		"Settings, under Integrations, Connected apps",
	} {
		if !strings.Contains(strings.Join(en, "\n"), part) {
			t.Errorf("the English notice no longer says %q", part)
		}
	}
	for _, said := range []string{"tagging a run with one", "nutrition plan", "Some smaller actions happen at once"} {
		if strings.Contains(strings.Join(en, "\n"), said) {
			t.Errorf("the English notice again says %q", said)
		}
	}
	for _, loc := range emailLocales {
		body := emailCatalogue[loc]["policy_notice_connector"].body
		if len(body) != len(en) {
			t.Fatalf("%s has %d paragraphs, English has %d", loc, len(body), len(en))
		}
		// Paragraph 3 is what happens straight away with no question from
		// Threkir, so it must not name the level or the 28 days of paragraph 4.
		if !strings.Contains(body[2], "Threkir") || strings.Contains(body[2], "28") {
			t.Errorf("%s: the paragraph on immediate changes lost Threkir or took the 28 days", loc)
		}
		// Paragraph 4 is the level: Threkir's own question, its exceptions by
		// the shoe each locale's notice names in paragraph 2, and the 28 days.
		if !strings.Contains(body[3], "28") || !strings.Contains(body[3], "Threkir") {
			t.Errorf("%s: the paragraph on editing and deleting lost the 28 days or Threkir's own question", loc)
		}
		if mark := actsAtOnceMark[loc]; mark == "" || !strings.Contains(body[3], mark) {
			t.Errorf("%s: the paragraph on editing and deleting no longer names the actions Threkir does not ask about", loc)
		}
		if count := fourExceptions[loc]; count == "" || !strings.Contains(body[3], count) {
			t.Errorf("%s: the paragraph on editing and deleting no longer counts its exceptions", loc)
		}
		if strings.Contains(body[2]+body[3], "Before each edit or delete") {
			t.Errorf("%s: the notice again says Threkir asks before each edit or delete", loc)
		}
		if !strings.Contains(body[5], "30") {
			t.Errorf("%s: the paragraph on timing lost the 30 days", loc)
		}
	}
}

func TestPolicyNotice_InboxRowAddsNoSecondEmailOrPush(t *testing.T) {
	all := map[string]interface{}{"email_notifications": "all", "push_notifications": "all"}
	if shouldEmail("policy_notice", all) || shouldPush("policy_notice", all) {
		t.Error("the inbox row must stay in the inbox: the notice has its own email")
	}
}

// smtpScript answers one conversation on a loopback port. dropAt closes the
// connection instead of answering that step.
func smtpScript(t *testing.T, dropAt string, answers map[string]string) string {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	go func() {
		conn, err := ln.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		r := bufio.NewReader(conn)
		reply := func(step, line string) bool {
			if step == dropAt {
				return false
			}
			if a, ok := answers[step]; ok {
				line = a
			}
			fmt.Fprintf(conn, "%s\r\n", line)
			return true
		}
		if !reply("GREETING", "220 test") {
			return
		}
		inBody := false
		for {
			line, err := r.ReadString('\n')
			if err != nil {
				return
			}
			line = strings.TrimRight(line, "\r\n")
			step, answer := strings.ToUpper(strings.Fields(line + " x")[0]), "250 ok"
			switch {
			case inBody && line != ".":
				continue
			case inBody:
				inBody, step = false, "BODY"
			case step == "DATA":
				inBody, answer = true, "354 go"
			case step == "QUIT":
				answer = "221 bye"
			}
			if !reply(step, answer) {
				return
			}
		}
	}()
	return ln.Addr().String()
}

func TestSMTPSender_TellsARefusalFromAnUnknownAnswer(t *testing.T) {
	cases := []struct {
		name    string
		dropAt  string
		answers map[string]string
		want    string
	}{
		{name: "accepted", want: "sent|"},
		{name: "accepted, then the goodbye is lost", dropAt: "QUIT", want: "sent|"},
		{name: "recipient refused", answers: map[string]string{"RCPT": "550 no such user"}, want: "refused|smtp_550"},
		{name: "message refused", answers: map[string]string{"BODY": "554 no"}, want: "refused|smtp_554"},
		{name: "dropped before the message", dropAt: "RCPT", want: "refused|not_connected"},
		{name: "dropped after the message", dropAt: "BODY", want: "unconfirmed|no_answer"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			s := &SMTPSender{Addr: smtpScript(t, c.dropAt, c.answers), From: "Threkir <noreply@example.test>"}
			outcome, code := policyNoticeOutcome(s.Send(context.Background(), "u1@example.test", Email{Subject: "s", Body: "b"}))
			if got := outcome + "|" + code; got != c.want {
				t.Errorf("got %q, want %q", got, c.want)
			}
		})
	}
}

// The database tests and the fake backend both pass if the worker spells a
// parameter wrong, so the request itself is pinned.
func TestPolicyNoticeRPCsNameTheDatabaseParameters(t *testing.T) {
	var got []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			t.Error(err)
		}
		// Marshalling a map sorts its keys.
		b, _ := json.Marshal(body)
		got = append(got, r.URL.Path+" "+string(b))
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"send":true,"email":"r@example.com","locale":"de"}`))
	}))
	defer srv.Close()

	c := NewSupabaseClient(srv.URL, "service")
	claim, err := c.ClaimPolicyNoticeEmail(context.Background(), "connector_changes", "u1")
	if err != nil || claim != (PolicyNoticeClaim{Send: true, Email: "r@example.com", Locale: "de"}) {
		t.Fatalf("claim = %+v, %v", claim, err)
	}
	if err := c.FinishPolicyNoticeEmail(context.Background(), "connector_changes", "u1", "sent", ""); err != nil {
		t.Fatal(err)
	}
	if err := c.FinishPolicyNoticeEmail(context.Background(), "connector_changes", "u1", "refused", "smtp_550"); err != nil {
		t.Fatal(err)
	}
	want := []string{
		`/rest/v1/rpc/claim_policy_notice_email {"p_notice_key":"connector_changes","p_user_id":"u1"}`,
		`/rest/v1/rpc/finish_policy_notice_email {"p_notice_key":"connector_changes","p_outcome":"sent","p_user_id":"u1"}`,
		`/rest/v1/rpc/finish_policy_notice_email {"p_error":"smtp_550","p_notice_key":"connector_changes","p_outcome":"refused","p_user_id":"u1"}`,
	}
	if strings.Join(got, "\n") != strings.Join(want, "\n") {
		t.Errorf("requests:\n%s\nwant:\n%s", strings.Join(got, "\n"), strings.Join(want, "\n"))
	}
}
