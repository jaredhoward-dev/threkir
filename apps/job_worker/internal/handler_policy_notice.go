package internal

import (
	"context"
	"errors"
	"fmt"
	"net/textproto"
	"strings"
	"time"
)

const policyNoticeTemplate = "policy_notice"

const (
	policyNoticeSent        = "sent"
	policyNoticeUnconfirmed = "unconfirmed"
	policyNoticeRefused     = "refused"
)

// policyNotices is the closed set of notices this worker can write, by
// private.policy_notices key: the catalogue entry and the section it links to.
var policyNotices = map[string]struct{ copyKey, path string }{
	"connector_changes": {"policy_notice_connector", "/privacy#ai-connectors"},
}

// handlePolicyNoticeEmail sends one account its policy change notice
// (decisions § 3204). A service message the policy promises to everyone, so
// no preference gates it; the claim leaves out the addresses that cannot be
// mailed and counts them.
//
// At most once, unlike the rest of the worker's mail: the claim comes before
// the send, and a send whose fate is unknown is recorded `unconfirmed` and
// never repeated. A refused send is handed back, and the database's tick
// queues it again, so this returns nil for it: a job retry as well would be a
// second retry schedule.
//
// An unknown notice is left unclaimed for a newer worker.
func (w *Worker) handlePolicyNoticeEmail(ctx context.Context, p LifecycleEmailPayload) error {
	if _, ok := policyNotices[p.NoticeKey]; !ok {
		w.Log.Warn("policy_notice: unknown notice; leaving it queued", "notice", p.NoticeKey)
		return nil
	}

	claim, err := w.Backend.ClaimPolicyNoticeEmail(ctx, p.NoticeKey, p.UserID)
	if err != nil {
		return fmt.Errorf("claim policy notice: %w", err)
	}
	if !claim.Send {
		return nil
	}

	msg, _ := renderPolicyNotice(p.NoticeKey, w.AppBaseURL, claim.Locale)
	sendErr := w.Email.Send(ctx, claim.Email, msg)
	outcome, code := policyNoticeOutcome(sendErr)

	// The job's context may be what ended the send, and an unrecorded answer
	// costs the account its email.
	finishCtx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 10*time.Second)
	defer cancel()
	for attempt := 1; ; attempt++ {
		err = w.Backend.FinishPolicyNoticeEmail(finishCtx, p.NoticeKey, p.UserID, outcome, code)
		if err == nil || attempt == 3 {
			break
		}
		sleep(finishCtx, time.Duration(attempt)*policyNoticeFinishBackoff)
	}
	if err != nil {
		return fmt.Errorf("record policy notice: %w", err)
	}
	w.Log.Info("policy_notice: handled", "notice", p.NoticeKey, "user_id", p.UserID, "outcome", outcome, "code", code)
	return nil
}

var policyNoticeFinishBackoff = 500 * time.Millisecond

func policyNoticeOutcome(err error) (outcome, code string) {
	var refused *textproto.Error
	var unanswered *unansweredSendError
	switch {
	case err == nil:
		return policyNoticeSent, ""
	case errors.As(err, &unanswered):
		return policyNoticeUnconfirmed, "no_answer"
	case errors.As(err, &refused):
		return policyNoticeRefused, fmt.Sprintf("smtp_%d", refused.Code)
	default:
		return policyNoticeRefused, "not_connected"
	}
}

func renderPolicyNotice(noticeKey, baseURL, locale string) (Email, bool) {
	notice, ok := policyNotices[noticeKey]
	if !ok {
		return Email{}, false
	}
	loc := normalizeEmailLocale(locale)
	s := lookupEmailStrings(loc, notice.copyKey)
	return composeEmail(emailContent{
		logoURL:   emailLogoURL(baseURL),
		lang:      loc,
		subject:   s.subject,
		preheader: s.preheader,
		heading:   s.heading,
		body:      s.body,
		ctaLabel:  s.cta,
		ctaURL:    strings.TrimRight(baseURL, "/") + notice.path,
		footer:    lookupEmailShared(loc).footerTransactional,
		// No preferences link or List-Unsubscribe: nothing there stops it.
	}), true
}
