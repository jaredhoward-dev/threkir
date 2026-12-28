package internal

// Build-time guard for GDPR Art 20 data-export completeness.
//
// exportPersonalDataSpecs (supabase.go) is the single source of truth
// for which personal-data tables the export bundles. The risk it can't
// protect against on its own is a *new* table: someone adds
// `create table foo (... author_id uuid references auth.users ...)` in a
// migration, ships the feature, and silently never wires foo into the
// export — the subject's foo rows are then missing from every DSAR with
// nothing to flag it.
//
// This test closes that hole. It parses every migration for tables that
// carry an owner-style foreign key to auth.users and asserts each one is
// either:
//
//   - covered by the export spec (appears as a spec.table), or
//   - named in exportGuardExclusions with a written reason.
//
// A new owner-FK-bearing table that is neither fails the build until a
// human consciously wires it into the export or excludes it. The
// exclusion list is itself guarded (no stale / no overlap) so it can't
// rot into a rubber stamp.
//
// Scope note: the guard originally keyed only on the literal `user_id`
// column. That left a blind spot — a table that holds the subject's data
// under a differently-named owner column (session_plans.author_id,
// route_photos.owner_id, event_orders.buyer_user_id/host_user_id, …)
// could ship missing from the export with nothing to flag it (the
// 2026-06-20 GDPR Art 20 finding). The guard now keys on ANY owner-style
// FK to auth.users — user_id / author_id / owner_id / buyer_user_id /
// host_user_id / contact_user_id / client_id / donor_user_id / owner_user_id.
// `user_id` is matched by name (some
// user_id columns declare their FK as a separate constraint or live in an
// RPC return table, so a name match is the crisp signal there); the other
// owner names are matched only when the column declaration also carries
// an inline `references auth.users`, so an `owner_id`/`author_id` that
// points at a non-user table can't produce a false positive.
//
// That list of names is still a list, and it missed fundraisers.owner_user_id.
// It also passes a whole table once one leg ships: donations by donor hid
// donations by owner. TestPersonalDataExport_EveryUserReferenceIsDecided
// closes both by asking about each column that references a user, whatever it
// is called (decisions § 3509).

import (
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strings"
	"testing"
)

// exportGuardExclusions names every table that HAS an owner-style FK to
// auth.users but is deliberately not fetched by exportPersonalDataSpecs,
// with the reason. Adding a table here is a conscious decision a reviewer
// can see; the test fails if an entry here stops being a real owner-FK
// table (stale) or starts being covered by the spec (redundant).
var exportGuardExclusions = map[string]string{
	// Exported through dedicated, richer paths rather than the generic
	// one-row-per-table fetch: the GPS tracks ship as GPX/CSV via
	// FetchExportRuns + the runs projection, and routes ship via
	// FetchExportRoutes. Putting them in the generic spec too would
	// double-export them.
	"runs":   "exported via FetchExportRuns (GPX/CSV) + the runs projection, not the generic spec",
	"routes": "exported via FetchExportRoutes, not the generic spec",
	// Derived from the run's own track, which ships in the export; the
	// figures are recomputable from it and carry nothing the track does not.
	"run_motion": "moving time and splits derived from the run's track, which FetchExportRuns ships",

	// Operational tables keyed by user_id that are not Art-20 portable
	// personal data the subject *provided*. They're drained on account
	// deletion (Art 17) instead — see the delete-account EF.
	"rate_limits":         "operational throttle counters; drained on deletion, not part of an Art 20 export",
	"lifecycle_email_log": "internal send-once guard for transactional mail; operational, not Art 20 portable data",
	// The state of the subject's own export REQUESTS (queued/running/
	// ready, the artifact's Storage key, a failure code) — metadata about
	// fulfilling an Art 20 request rather than data the subject provided,
	// and shipping it inside the archive it describes would be circular.
	// Cascades away with the account (Art 17) via its auth.users FK.
	"data_export_jobs": "state of the subject's own Art 20 export requests; operational fulfilment metadata, not portable data they provided — cascades away on deletion",

	// Internal access-control allow-list, not subject-provided personal data:
	// admin status is controller-assigned (an org decision, not data the user
	// gave us under Art 20), and the row's `granted_by` is ANOTHER admin's user
	// id — exporting it to the subject would leak a third party. Admin rows are
	// drained on account deletion (Art 17) via the delete-account path instead.
	// CISO/counsel to confirm this exclusion stands (org SOC 2 / GovRAMP scope).
	"app_admins": "internal access-control allow-list; controller-assigned (not Art-20 user-provided) and granted_by references another admin — drained on deletion, not exported",

	// clubs.owner_id is the subject when they founded a club, but a club is a
	// shared collective entity (name, description, shared membership), not the
	// subject's own portable personal data in the one-row-per-table sense. The
	// subject's relationship to the club ships via club_members; the club row
	// itself belongs to the collective and would leak other members' context if
	// shipped as "the subject's data". Drained/transferred on account deletion
	// (Art 17), not part of the Art 20 portability export.
	// CISO/counsel to confirm this exclusion stands (org SOC 2 / GovRAMP scope).
	// A Vault reference to the Sign in with Apple refresh token, kept only so
	// delete-account can revoke it (App Store Guideline 5.1.1(v)). It is a
	// live credential Apple issued, not data the subject provided, and putting
	// it in an archive would hand out a token that can act on their Apple
	// grant. Taken and revoked on deletion (Art 17).
	"apple_sign_in_tokens": "Sign in with Apple revocation credential (Vault ref); not subject-provided data, and exporting it would leak a live token — revoked and deleted on account deletion",

	// The private calendar-subscription link for the subject's plans. The
	// row holds only the SHA-256 of the URL secret plus when it was made and
	// last read — a credential's hash, not data the subject provided
	// (docs/compliance/retention.md). Cascades away with the account (Art 17).
	"plan_calendar_feeds": "hash of the plan calendar link's URL secret plus its made/last-read stamps; a credential, not subject-provided data (docs/compliance/retention.md) — cascades away on deletion",

	"clubs": "shared collective entity (owner_id is the founder); the subject's link ships via club_members — not Art-20 portable personal data of the subject",
}

func TestPersonalDataExport_EveryOwnerFkTableIsCoveredOrExcluded(t *testing.T) {
	ownerTables := ownerFkTablesFromMigrations(t)
	if len(ownerTables) == 0 {
		t.Fatal("parsed zero owner-FK tables from the migrations — the parser or the " +
			"migrations path is wrong; the guard would silently pass and protect nothing")
	}
	// Sentinel: a few tables we know carry an owner-style FK to auth.users.
	// If the SQL parser silently breaks (regex rot) and stops finding
	// columns, the coverage loop below would pass vacuously — these
	// assertions make that failure mode loud instead. The list deliberately
	// spans both the literal `user_id` form (runs, coach_messages, …) and
	// the differently-named owner columns the widened guard now catches
	// (session_plans.author_id, route_photos.owner_id, event_orders.*_user_id)
	// so a regression in either matching path is loud.
	for _, sentinel := range []string{
		"runs", "coach_messages", "race_pings", "gym_workouts",
		"session_plans", "route_photos", "event_orders", "nutrition_plan_assignments",
		"donations", "fundraisers",
	} {
		if !ownerTables[sentinel] {
			t.Fatalf("parser failed to detect an owner-style FK to auth.users on %q — the "+
				"migration scanner is broken and the export guard is not actually protecting "+
				"anything", sentinel)
		}
	}

	covered := exportSpecCoveredTables()

	var missing []string
	for table := range ownerTables {
		if covered[table] {
			continue
		}
		if _, excluded := exportGuardExclusions[table]; excluded {
			continue
		}
		missing = append(missing, table)
	}
	if len(missing) > 0 {
		sort.Strings(missing)
		t.Errorf("these tables carry an owner-style FK to auth.users (user_id / author_id / "+
			"owner_id / buyer_user_id / host_user_id / contact_user_id / client_id / donor_user_id / owner_user_id) but are not in the "+
			"GDPR Art 20 export spec (exportPersonalDataSpecs) nor in exportGuardExclusions: %v\n"+
			"Wire each into exportPersonalDataSpecs (and its TS twin backup_spec.test.ts), "+
			"or add it to exportGuardExclusions with a reason if it is genuinely not "+
			"portable personal data.", missing)
	}
}

// The exclusion list must not rot: every entry has to still be a real
// owner-FK table, and must not overlap the spec (otherwise it's a
// rubber-stamp that hides nothing).
func TestPersonalDataExport_ExclusionListIsNotStale(t *testing.T) {
	ownerTables := ownerFkTablesFromMigrations(t)
	covered := exportSpecCoveredTables()
	for table, reason := range exportGuardExclusions {
		if reason == "" {
			t.Errorf("exclusion %q has no reason — every exclusion must justify itself", table)
		}
		if !ownerTables[table] {
			t.Errorf("exclusion %q is not (or no longer) a table with an owner-style FK to "+
				"auth.users — remove the stale exclusion", table)
		}
		if covered[table] {
			t.Errorf("exclusion %q is also fetched by the export spec — drop the redundant "+
				"exclusion so the list stays honest", table)
		}
	}
}

// exportGuardColumnExclusions names every column that references a user, in a
// table exportGuardExclusions does not already cover, whose rows are not
// fetched by that column, with the reason.
var exportGuardColumnExclusions = map[string]string{
	// Who did something to a row that is somebody else's.
	"checkpoint_crossings.recorded_by":       "the crossing is the runner's record, weigh-in included; the official who logged it has no claim to it",
	"club_verification_requests.closed_by":   "staff decision on another person's request",
	"club_verification_requests.decided_by":  "staff decision on another person's request",
	"conversation_participants.invited_by":   "the membership row is the invited person's; it ships to them",
	"conversation_participants.removed_by":   "the membership row is the removed person's; it ships to them",
	"event_result_claims.decided_by":         "the claim is the claimant's; the organiser only ruled on it",
	"event_results.organiser_approved_by":    "the result is the runner's; the organiser only approved it",
	"notifications.actor_id":                 "the notification is its recipient's; what the actor did ships from its own table",
	"nutrition_plan_assignments.assigned_by": "every row is a self-assignment today and ships by client_id; an assignment to somebody else is about that client's diary",
	"park_course_nps_alerts.reviewed_by":     "staff review of a park notice, not data about the reviewer beyond their id",
	"park_course_status_actions.actor_id":    "staff change to a park course, not data about the person beyond their id",
	"plan_workouts.updated_by":               "the workout is the plan owner's and ships nested in training_plans; a coach's edit is to the athlete's plan",
	"race_course_suggestions.reviewed_by":    "the suggestion is its author's; the reviewer only ruled on it, and race_listing_audit ships that act to them",
	"reports.reviewed_by":                    "naming a report to its reviewer's export would copy the reporter's complaint to them",
	"run_photos.hidden_by":                   "the photo is its uploader's; the organiser only hid it",
	"training_plans.assigned_by_coach_id":    "the plan is the athlete's; the coach's relationship ships in coaching_as_coach",
	"training_plans.source_author_id":        "the copy belongs to the runner who made it; the author's own plan ships by user_id",
	// Would disclose somebody else's private choice.
	"user_blocks.blocked_id": "telling a person who blocked them discloses the blocker's private choice (Art 15(4))",
	// The subject's, and shipped another way.
	"events.host_user_id": "filled in from author_id when the event is made, so events_authored carries the row; pricing and orders ship by host",
	"user_profiles.id":    "exported as profile.json through FetchExportProfile, not the generic spec",
	// Shared or the platform's own.
	"conversations.created_by":   "a group belongs to its members, any admin can rename it; the subject's link ships in conversation_settings",
	"global_segments.created_by": "the platform's segment catalogue, writable only by its admins",
	"race_sessions.started_by":   "the live state of an event's race, shared by its organisers; the column only says who pressed start",
}

// undecidedUserColumns returns the `table.column` references to a user that
// no spec filters on and no exclusion names. Pure, so its own rejection can be
// pinned.
func undecidedUserColumns(
	refs map[string]map[string]bool,
	specs []exportTableSpec,
	uid string,
	tableExclusions, columnExclusions map[string]string,
) []string {
	shipped := map[string]bool{}
	for _, s := range specs {
		for _, kv := range strings.Split(s.filter, "&") {
			if col, val, ok := strings.Cut(kv, "="); ok && val == "eq."+uid {
				shipped[s.table+"."+col] = true
			}
		}
	}
	var out []string
	for table, cols := range refs {
		if _, ok := tableExclusions[table]; ok {
			continue
		}
		for col := range cols {
			key := table + "." + col
			if _, ok := columnExclusions[key]; !ok && !shipped[key] {
				out = append(out, key)
			}
		}
	}
	sort.Strings(out)
	return out
}

func TestPersonalDataExport_EveryUserReferenceIsDecided(t *testing.T) {
	refs := userReferenceColumns(t)
	// One of each way a migration declares, renames or adds such a column.
	for _, s := range [][2]string{
		{"fundraisers", "owner_user_id"},
		{"segments", "author_id"},
		{"run_photos", "hidden_by"},
		{"event_checkpoints", "created_by"},
		{"user_profiles", "id"},
	} {
		if !refs[s[0]][s[1]] {
			t.Fatalf("the migration replay did not find %s.%s, so this guard would pass over anything", s[0], s[1])
		}
	}
	if refs["segments"]["created_by"] {
		t.Fatal("the replay still reports segments.created_by, which 20261217_001 renamed")
	}

	const uid = "guard-probe-uid"
	specs := exportPersonalDataSpecs(uid)
	if got := undecidedUserColumns(refs, specs, uid, exportGuardExclusions, exportGuardColumnExclusions); len(got) > 0 {
		t.Errorf("these columns say a row is about a user, and nobody has decided whether that user's "+
			"export carries it: %v\nAdd a spec filtered on the column to exportPersonalDataSpecs and its "+
			"TS twin, or name it in exportGuardColumnExclusions with the reason.", got)
	}

	bare := undecidedUserColumns(refs, specs, uid, nil, nil)
	for key, reason := range exportGuardColumnExclusions {
		if reason == "" {
			t.Errorf("exclusion %q has no reason", key)
		}
		table, _, _ := strings.Cut(key, ".")
		if _, ok := exportGuardExclusions[table]; ok || !slices.Contains(bare, key) {
			t.Errorf("exclusion %q is stale: the column is gone, is exported, or its table is excluded whole", key)
		}
	}
}

func TestPersonalDataExport_UndecidedColumnIsReported(t *testing.T) {
	refs := map[string]map[string]bool{
		"donations":   {"donor_user_id": true, "owner_user_id": true},
		"fundraisers": {"owner_user_id": true},
		"clubs":       {"owner_id": true},
		"photos":      {"hidden_by": true},
	}
	specs := []exportTableSpec{
		{name: "donations_given.json", table: "donations", filter: "donor_user_id=eq.U", sel: "*"},
	}
	got := undecidedUserColumns(refs, specs, "U",
		map[string]string{"clubs": "shared"}, map[string]string{"photos.hidden_by": "the uploader's"})
	if want := []string{"donations.owner_user_id", "fundraisers.owner_user_id"}; !slices.Equal(got, want) {
		t.Errorf("undecided = %v, want %v", got, want)
	}
}

// exportSpecCoveredTables is the set of tables the Art 20 export
// actually fetches: every spec.table, plus the two tables fetched
// outside the spec loop (jobs via export_job_counts, run_gear via the
// two-step gear-id fetch). Neither of those two carries an owner-style FK
// column so they never appear in ownerFkTablesFromMigrations, but they
// are listed for honesty / future-proofing.
func exportSpecCoveredTables() map[string]bool {
	covered := map[string]bool{
		"jobs":     true, // counted by the export_job_counts RPC
		"run_gear": true, // fetched via the two-step gear-id list
	}
	for _, s := range exportPersonalDataSpecs("guard-probe-uid") {
		covered[s.table] = true
	}
	return covered
}

// migrationsDir resolves the backend migrations directory relative to
// this package (Go test working dir == package dir). Skips loudly if it
// can't be found so a contributor running the package from an unusual
// cwd gets a clear message rather than a false pass.
func migrationsDir(t *testing.T) string {
	t.Helper()
	dir := filepath.Join("..", "..", "backend", "supabase", "migrations")
	if _, err := os.Stat(dir); err != nil {
		t.Skipf("migrations dir not found at %s (%v) — run from apps/job_worker so the "+
			"export-completeness guard can read the schema", dir, err)
	}
	return dir
}

var (
	// create [if not exists] [public.]"?name"? (
	reCreateTable = regexp.MustCompile(`(?is)create\s+table\s+(?:if\s+not\s+exists\s+)?(?:public\.)?"?([a-z_][a-z0-9_]*)"?\s*\(`)
	// $$ ... $$ dollar-quoted bodies (function bodies) — stripped so a
	// `create table` or owner column inside one can't fool the parser.
	reDollarBody  = regexp.MustCompile(`(?s)\$\$.*?\$\$`)
	reLineComment = regexp.MustCompile(`--[^\n]*`)
	// `user_id` as a column, i.e. at a word boundary not preceded by an
	// identifier char (so `follower_id` / `parent_user_id` don't match).
	// Kept name-only because user_id columns frequently declare their FK as
	// a separate constraint (or appear in RPC return-table signatures), so
	// the bare name is the crisp signal here — same rule the guard has always
	// applied.
	reUserIDCol = regexp.MustCompile(`(?:^|[\s,(])user_id\b`)
	// The differently-named owner columns the widened guard now catches.
	// These are required to carry an inline `references auth.users` on the
	// same column declaration so a same-named column pointing at a DIFFERENT
	// table (a hypothetical `owner_id references clubs`) can't false-positive.
	// `[^,]*` keeps the match inside the single (comma-separated) column def.
	reOwnerFkCol = regexp.MustCompile(
		`(?:^|[\s,(])(?:author_id|owner_id|buyer_user_id|host_user_id|contact_user_id|client_id|donor_user_id|owner_user_id)\s+uuid[^,]*references\s+auth\.users`)
)

var (
	// Any uuid column with an inline reference to a user, whatever its name.
	reUserRefCol = regexp.MustCompile(
		`(?:^|[\s,(])"?([a-z_][a-z0-9_]*)"?\s+uuid\b[^,;]*?references\s+(?:auth\.users|(?:public\.)?user_profiles)\b`)
	// The same reference as a constraint of its own.
	reUserRefConstraint = regexp.MustCompile(
		`foreign\s+key\s*\(\s*"?([a-z_][a-z0-9_]*)"?\s*\)\s*references\s+(?:auth\.users|(?:public\.)?user_profiles)\b`)
)

// userReferenceColumns replays every migration in filename order and returns
// table -> the columns that reference a user, renames and drops applied. Only
// the public schema: the export reads through the API, which serves no other.
func userReferenceColumns(t *testing.T) map[string]map[string]bool {
	t.Helper()
	files, err := filepath.Glob(filepath.Join(migrationsDir(t), "*.sql"))
	if err != nil {
		t.Fatalf("glob migrations: %v", err)
	}
	sort.Strings(files)
	out := map[string]map[string]bool{}
	collect := func(table, sql string) {
		for _, re := range []*regexp.Regexp{reUserRefCol, reUserRefConstraint} {
			for _, m := range re.FindAllStringSubmatch(sql, -1) {
				if out[table] == nil {
					out[table] = map[string]bool{}
				}
				out[table][m[1]] = true
			}
		}
	}
	for _, f := range files {
		raw, err := os.ReadFile(f)
		if err != nil {
			t.Fatalf("read %s: %v", f, err)
		}
		sql := reLineComment.ReplaceAllString(string(raw), "")
		lower := strings.ToLower(reDollarBody.ReplaceAllString(sql, ""))
		for _, m := range reCreateTable.FindAllStringSubmatchIndex(lower, -1) {
			collect(lower[m[2]:m[3]], balancedParenBody(lower, m[1]-1))
		}
		for _, a := range reExportAlter.FindAllStringSubmatch(lower, -1) {
			collect(a[1], a[2])
			if m := reExportRenCol.FindStringSubmatch(a[0]); m != nil && out[a[1]][m[2]] {
				delete(out[a[1]], m[2])
				out[a[1]][m[3]] = true
			}
			for _, m := range reExportDropCol.FindAllStringSubmatch(a[2], -1) {
				delete(out[a[1]], m[1])
			}
		}
	}
	return out
}

// ownerFkTablesFromMigrations parses every *.sql migration and returns
// the set of tables whose CREATE TABLE body declares an owner-style
// foreign key to auth.users — either a `user_id` column (by name) or one
// of the differently-named owner columns (author_id / owner_id /
// buyer_user_id / host_user_id / contact_user_id / client_id /
// donor_user_id / owner_user_id) carrying an inline
// `references auth.users`. Kept dependency-free so it runs under
// `go test` with no network.
func ownerFkTablesFromMigrations(t *testing.T) map[string]bool {
	t.Helper()
	dir := migrationsDir(t)
	files, err := filepath.Glob(filepath.Join(dir, "*.sql"))
	if err != nil {
		t.Fatalf("glob migrations: %v", err)
	}
	if len(files) == 0 {
		t.Fatalf("no .sql migrations found under %s", dir)
	}
	out := map[string]bool{}
	for _, f := range files {
		raw, err := os.ReadFile(f)
		if err != nil {
			t.Fatalf("read %s: %v", f, err)
		}
		sql := reLineComment.ReplaceAllString(string(raw), "")
		sql = reDollarBody.ReplaceAllString(sql, "")
		lower := strings.ToLower(sql)
		for _, m := range reCreateTable.FindAllStringSubmatchIndex(lower, -1) {
			table := lower[m[2]:m[3]]
			body := balancedParenBody(lower, m[1]-1) // m[1]-1 points at the '('
			if reUserIDCol.MatchString(body) || reOwnerFkCol.MatchString(body) {
				out[table] = true
			}
		}
	}
	return out
}

// balancedParenBody returns the text inside the parenthesised group
// that opens at openIdx (which must index a '('). Handles the nested
// parens of column types like numeric(10,2) and inline CHECKs.
func balancedParenBody(s string, openIdx int) string {
	depth := 0
	for i := openIdx; i < len(s); i++ {
		switch s[i] {
		case '(':
			depth++
		case ')':
			depth--
			if depth == 0 {
				return s[openIdx+1 : i]
			}
		}
	}
	return ""
}

// ─────────────────── paging order guard ───────────────────
//
// Offset paging is only stable under a TOTAL order, and PostgREST
// applies none by default: two pages of an unordered read can repeat one
// row and skip another, and a skipped row is one the data subject never
// receives. Every export read is therefore ordered by the table's
// primary key, defaulting to `id` with orderByTable holding the
// exceptions. A new export table whose key is not `id` has to be added
// there — this test fails the build until it is.

var (
	reIDCol = regexp.MustCompile(`(?:^|[\s,(])id\s`)
	// A column added after the fact — `event_results.id` arrived that way
	// (20261028_001), so a create-table-only scan reads it as key-less.
	reAddColumn = regexp.MustCompile(
		`(?is)alter\s+table\s+(?:if\s+exists\s+)?(?:public\.)?"?([a-z_][a-z0-9_]*)"?\s+add\s+column\s+(?:if\s+not\s+exists\s+)?"?([a-z_][a-z0-9_]*)"?`)
)

// createTableBodies parses every migration and returns table -> the text
// inside its CREATE TABLE parens, with any later-added columns appended.
func createTableBodies(t *testing.T) map[string]string {
	t.Helper()
	files, err := filepath.Glob(filepath.Join(migrationsDir(t), "*.sql"))
	if err != nil {
		t.Fatalf("glob migrations: %v", err)
	}
	out := map[string]string{}
	for _, f := range files {
		raw, err := os.ReadFile(f)
		if err != nil {
			t.Fatalf("read %s: %v", f, err)
		}
		sql := reLineComment.ReplaceAllString(string(raw), "")
		sql = reDollarBody.ReplaceAllString(sql, "")
		lower := strings.ToLower(sql)
		for _, m := range reCreateTable.FindAllStringSubmatchIndex(lower, -1) {
			out[lower[m[2]:m[3]]] = balancedParenBody(lower, m[1]-1)
		}
		for _, m := range reAddColumn.FindAllStringSubmatch(lower, -1) {
			if _, ok := out[m[1]]; ok {
				out[m[1]] += ", " + m[2] + " "
			}
		}
	}
	return out
}

func TestExportPaging_EveryExportedTableIsOrderedByItsKey(t *testing.T) {
	bodies := createTableBodies(t)
	if len(bodies) == 0 {
		t.Fatal("parsed no create-table bodies")
	}
	missing := []string{}
	for table := range exportSpecCoveredTables() {
		body, parsed := bodies[table]
		if !parsed {
			continue
		}
		if _, overridden := orderByTable[table]; overridden {
			continue
		}
		if !reIDCol.MatchString(body) {
			missing = append(missing, table)
		}
	}
	sort.Strings(missing)
	if len(missing) > 0 {
		t.Errorf("exported tables with no `id` column and no orderByTable entry — "+
			"offset paging over them can skip rows: %v", missing)
	}

	stale := []string{}
	for table := range orderByTable {
		if body, parsed := bodies[table]; parsed && reIDCol.MatchString(body) {
			stale = append(stale, table)
		}
	}
	sort.Strings(stale)
	if len(stale) > 0 {
		t.Errorf("orderByTable overrides tables that do have an `id`: %v", stale)
	}
}
