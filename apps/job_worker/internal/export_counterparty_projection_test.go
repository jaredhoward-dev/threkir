package internal

import (
	"slices"
	"strings"
	"testing"
)

// The two export sections that read rows a counterparty also has a stake in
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
			withheld: []string{"original_body", "coach_message_id", "deleted_partner_key"},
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
		if s.name == "event_orders_as_buyer.json" && s.sel != "*" {
			t.Errorf("the buyer's own orders ship in full; got select %q", s.sel)
		}
	}
}
