package internal

import (
	"slices"
	"strings"
	"testing"
)

// The export sections that read rows a counterparty also has a stake in
// project an explicit column list rather than `*`, so a column a later
// migration adds is withheld until someone decides it belongs to the
// subject (Art 15(4)). Twin of the backup_spec.test.ts cases.
func TestExportPersonalDataSpecs_CounterpartySectionsWithholdInternals(t *testing.T) {
	cases := []struct {
		entry    string
		all      []string // every column the migrations define
		withheld []string
	}{
		{
			// 20261026_001 + route_id, unsent_at, deleted_partner_key,
			// conversation_id, seen_at, edited_at, original_body, kind,
			// coach_message_id, image_id, is_group.
			entry: "direct_messages_received.json",
			all: []string{
				"id", "sender_id", "recipient_id", "body", "created_at", "read_at", "route_id",
				"unsent_at", "deleted_partner_key", "conversation_id", "seen_at", "edited_at",
				"original_body", "kind", "coach_message_id", "image_id", "is_group",
			},
			withheld: []string{"coach_message_id", "deleted_partner_key"},
		},
		{
			// 20261229_001 + refund_initiated_at (20270303_001).
			entry: "event_orders_as_host.json",
			all: []string{
				"id", "event_id", "instance_start", "buyer_user_id", "host_user_id",
				"stripe_checkout_session_id", "stripe_payment_intent_id", "amount_cents", "currency",
				"platform_fee_cents", "status", "created_at", "paid_at", "refunded_at", "reserved_until",
				"refund_initiated_at",
			},
			withheld: []string{"buyer_user_id", "stripe_checkout_session_id", "stripe_payment_intent_id", "reserved_until"},
		},
		{
			// 20270213_001 + refunded_cents (20270620_001), client_request_id
			// (20270620000002).
			entry: "donations_given.json",
			all: []string{
				"id", "fundraiser_id", "donor_user_id", "owner_user_id", "display_name", "message",
				"stripe_checkout_session_id", "stripe_payment_intent_id", "amount_cents", "currency",
				"platform_fee_cents", "status", "is_anonymous", "created_at", "paid_at", "refunded_at",
				"refunded_cents", "client_request_id",
			},
			withheld: []string{"owner_user_id", "platform_fee_cents", "client_request_id"},
		},
		{
			entry: "donations_received.json",
			all: []string{
				"id", "fundraiser_id", "donor_user_id", "owner_user_id", "display_name", "message",
				"stripe_checkout_session_id", "stripe_payment_intent_id", "amount_cents", "currency",
				"platform_fee_cents", "status", "is_anonymous", "created_at", "paid_at", "refunded_at",
				"refunded_cents", "client_request_id",
			},
			withheld: []string{
				"id", "donor_user_id", "owner_user_id", "display_name", "message", "is_anonymous",
				"stripe_checkout_session_id", "stripe_payment_intent_id", "platform_fee_cents",
				"client_request_id",
			},
		},
	}
	specs := exportPersonalDataSpecs("user-A")
	for _, c := range cases {
		var sel string
		for _, s := range specs {
			if s.name == c.entry {
				sel = s.sel
			}
		}
		if sel == "" {
			t.Fatalf("%s is no longer exported", c.entry)
		}
		got := strings.Split(sel, ",")
		slices.Sort(got)
		var want []string
		for _, col := range c.all {
			if !slices.Contains(c.withheld, col) {
				want = append(want, col)
			}
		}
		slices.Sort(want)
		if !slices.Equal(got, want) {
			t.Errorf("%s select = %v, want %v", c.entry, got, want)
		}
	}
	for _, s := range specs {
		if s.name == "donations_given.json" && s.filter != "donor_user_id=eq.user-A" {
			t.Errorf("donations given are the ones the subject gave; got filter %q", s.filter)
		}
		if s.name == "donations_received.json" && s.filter != "owner_user_id=eq.user-A" {
			t.Errorf("donations received are the ones to the subject's fundraisers; got filter %q", s.filter)
		}
		if s.name == "fundraisers.json" && (s.filter != "owner_user_id=eq.user-A" || s.sel != "*") {
			t.Errorf("a fundraiser ships in full to who runs it; got filter %q, select %q", s.filter, s.sel)
		}
		if s.name == "event_orders_as_buyer.json" && s.sel != "*" {
			t.Errorf("the buyer's own orders ship in full; got select %q", s.sel)
		}
	}
}
