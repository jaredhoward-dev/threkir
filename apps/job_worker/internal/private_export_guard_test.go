package internal

// Every table in the `private` schema has a recorded data-export decision
// (decisions § 3518). The API does not serve that schema, so nothing there
// reaches the archive by itself, and the public-schema guard cannot see it.
// A table with no decision fails, whether or not it names a user: many of them
// reach a person only through a run or a plan.

import (
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strings"
	"testing"
)

type privateTableDecision struct {
	// The service-only function that exports the subject's rows, or "".
	rpc string
	// Why nothing in the table is exported. Required when rpc is empty.
	out string
	// Every column that names a user, sorted. A new one has to be decided too:
	// one exported leg says nothing about another (decisions § 3509).
	users []string
}

var byUser = []string{"user_id"}

var privateTableDecisions = map[string]privateTableDecision{
	// Exported.
	"app_drafted_plans":          {rpc: "export_connected_app_entries"},
	"challenge_share_joins":      {rpc: "export_share_link_arrivals", users: byUser},
	"connector_app_levels":       {rpc: "export_connected_apps", users: byUser},
	"connector_consent_pages":    {rpc: "export_connected_apps", users: byUser},
	"connector_run_notes":        {rpc: "export_connected_apps", users: byUser},
	"deleted_strava_runs":        {rpc: "export_deleted_strava_runs", users: byUser},
	"followed_strava_activities": {rpc: "export_followed_strava_activities", users: byUser},
	"former_strava_links":        {rpc: "export_former_strava_links", users: byUser},
	"held_strava_activities":     {rpc: "export_held_strava_activities", users: byUser},
	"live_overlay_tokens":        {rpc: "export_live_overlay_settings", users: byUser},
	"mcp_body_weight_requests":   {rpc: "export_connected_app_entries", users: byUser},
	"mcp_food_deletions":         {rpc: "export_connected_app_food_deletions", users: byUser},
	"mcp_gym_routine_requests":   {rpc: "export_connected_app_entries", users: byUser},
	"mcp_gym_workout_requests":   {rpc: "export_connected_app_entries", users: byUser},
	"mcp_logged_runs":            {rpc: "export_connected_app_entries", users: byUser},
	"mcp_session_plan_requests":  {rpc: "export_connected_app_entries", users: byUser},
	"plan_share_starts":          {rpc: "export_share_link_arrivals"},
	"share_link_daily":           {rpc: "export_share_link_visits", users: []string{"owner_id"}},
	"share_ref_codes":            {rpc: "export_share_link_code", users: byUser},
	"signup_share_counted":       {rpc: "export_share_link_arrivals", users: byUser},
	"signup_sources":             {rpc: "export_signup_source", users: byUser},
	"withheld_run_hr":            {rpc: "export_withheld_run_hr", users: byUser},

	// A secret or a key.
	"app_attest_keys":         {users: byUser, out: "a device's attestation key id, public key and use counter; a credential that also shows how a run is checked"},
	"challenge_invite_tokens": {out: "a live invite token; the challenge ships in challenges_created"},
	"run_safety_links":        {out: "live links to the subject's position, swept after 48 hours; the contacts ship in safety_contacts_owned"},

	// How a run or a time is checked. Handing it over shows how to pass.
	"run_attestations":                   {out: "the device check's verdict and reasons on a run; an abuse signal"},
	"run_signal_quality":                 {out: "the recording check's findings on a run; an abuse signal, and the track they are read from ships"},
	"run_track_scored_hash":              {out: "marks a track rewritten after it was scored; an abuse signal"},
	"segment_effort_decision_tombstones": {users: byUser, out: "carries a decision to the same activity uploaded again; exporting it would say how it is matched. The decision and reason on a time that stands ship in global_segment_efforts"},
	"segment_effort_outlier_queue":       {out: "times waiting for the plausibility check, by effort id; an abuse signal"},
	"segment_effort_state_log":           {users: []string{"decided_by"}, out: "who decided what about a time; it names staff. The state and reason in force ship in global_segment_efforts"},

	// Guards against doing something twice. What was done ships.
	"coach_usage_refund_tickets":    {users: byUser, out: "ids that let one Coach message be refunded once; the counts ship in user_coach_usage"},
	"coach_turns":                   {users: byUser, out: "ids of questions already sent to the Coach, so a retry is not answered twice; the messages ship in coach_messages"},
	"follow_request_notices":        {users: []string{"requester_id", "target_id"}, out: "when a request last raised a notice; it names both people, the request ships in follow_requests_* and the notice in notifications"},
	"gym_workout_saves":             {users: byUser, out: "random ids of saves already stored, so a lost answer is not guessed at; the workout and its sets ship in gym_workouts and gym_sets"},
	"mcp_food_requests":             {users: byUser, out: "used request ids, with nothing about the meal; the meals ship in food_log"},
	"mcp_gear_writes":               {users: byUser, out: "the reply to a request id, for a day; the gear ships in gear"},
	"mcp_goal_writes":               {users: byUser, out: "the reply to a request id, for a day; the goals ship in user_settings"},
	"plan_adjustment_coach_notices": {users: []string{"coach_id"}, out: "which coach was told of an adjustment; the adjustment ships in plan_adjustments and the notice in notifications"},
	"park_course_month_notices":     {users: byUser, out: "a month's notice was sent; the notice ships in notifications"},
	"pause_eased_workouts":          {out: "workouts a return from a pause already eased, so they are not eased twice; the workouts ship in training_plans and the change in plan_adjustments"},
	"plan_workout_auto_links":       {out: "a link the matcher made rather than the runner; the link ships in training_plans"},
	"plan_workout_link_refusals":    {out: "a run the matcher must not link to a workout again; ids only, and both sides ship"},
	"policy_notice_deliveries":      {users: byUser, out: "a policy notice was sent, and what became of the email; the notice ships in notifications"},
	"reported_strava_deletions":     {users: byUser, out: "a deletion waiting for a worker, usually minutes; once taken up it ships in followed_strava_activities"},
	"run_file_erasures":             {users: byUser, out: "files waiting to be erased at the subject's own request"},
	"settings_change_times":         {users: byUser, out: "when each setting last changed, so a late change does not replace a newer one; the settings ship in user_settings and user_device_settings"},
	"unsaved_gym_workout_deletes":   {users: byUser, out: "the id of a workout discarded before it was saved, for an hour; nothing was stored under it"},
	"water_intake_requests":         {users: byUser, out: "taps already counted, by request id; the day's total ships in water_intake"},
	"workout_reminder_claims":       {users: byUser, out: "a day's reminder was sent; the reminder ships in notifications"},

	// About the platform, not a person.
	"app_version_policy":          {out: "the oldest app versions allowed"},
	"feature_flags":               {out: "switches"},
	"health_backlog_drain":        {out: "one row of progress for a finished clean-up"},
	"official_catalogue_items":    {out: "ids of the platform's own content"},
	"ops_task_runs":               {out: "which operator tasks ran, and their counts"},
	"policy_notices":              {out: "the notices' sign-off, dates and counts"},
	"recurrence_wallclock_remaps": {out: "counts from one repair of event times"},
	"run_track_same_samples":      {out: "a run id for 15 minutes while its climb is recomputed"},
	"stray_run_file_passes":       {out: "counts from the stray file sweep"},
}

var (
	rePrivateTable = regexp.MustCompile(`create\s+(?:unlogged\s+)?table\s+(?:if\s+not\s+exists\s+)?"?private"?\."?([a-z_][a-z0-9_]*)"?`)
	rePrivateMoved = regexp.MustCompile(`alter\s+table\s+(?:if\s+exists\s+)?(?:only\s+)?(?:public\.)?"?([a-z_][a-z0-9_]*)"?\s+set\s+schema\s+private\b`)
	rePrivateDrop  = regexp.MustCompile(`drop\s+table\s+(?:if\s+exists\s+)?private\.([a-z_][a-z0-9_]*)`)
	rePrivateAlter = regexp.MustCompile(`alter\s+table\s+(?:if\s+exists\s+)?(?:only\s+)?private\.([a-z_][a-z0-9_]*)\s+([^;]*)`)
	// Some of these keys carry their constraint apart from the column, or none.
	rePrivateUserName = regexp.MustCompile(`(?:^|[\s,(])(user_id|owner_id|[a-z_]+_by)\s+uuid\b`)
)

// privateTables replays migration text in order: table -> its user columns.
func privateTables(sqls []string) map[string][]string {
	out := map[string][]string{}
	collect := func(table, text string) {
		for _, re := range []*regexp.Regexp{reUserRefCol, reUserRefConstraint, rePrivateUserName} {
			for _, m := range re.FindAllStringSubmatch(text, -1) {
				if !slices.Contains(out[table], m[1]) {
					out[table] = append(out[table], m[1])
				}
			}
		}
		sort.Strings(out[table])
	}
	for _, sql := range sqls {
		lower := strings.ToLower(reLineComment.ReplaceAllString(sql, ""))
		for _, m := range rePrivateTable.FindAllStringSubmatchIndex(lower, -1) {
			table := lower[m[2]:m[3]]
			out[table] = nil
			if rest := strings.TrimLeft(lower[m[1]:], " \t\r\n"); strings.HasPrefix(rest, "(") {
				collect(table, balancedParenBody(rest, 0))
			}
		}
		for _, m := range rePrivateMoved.FindAllStringSubmatch(lower, -1) {
			out[m[1]] = nil
		}
		for _, m := range rePrivateAlter.FindAllStringSubmatch(lower, -1) {
			if _, ok := out[m[1]]; ok {
				collect(m[1], m[2])
			}
		}
		for _, m := range rePrivateDrop.FindAllStringSubmatch(lower, -1) {
			delete(out, m[1])
		}
	}
	return out
}

func migrationTexts(t *testing.T) []string {
	t.Helper()
	files, err := filepath.Glob(filepath.Join(migrationsDir(t), "*.sql"))
	if err != nil {
		t.Fatalf("glob migrations: %v", err)
	}
	sort.Strings(files)
	var out []string
	for _, f := range files {
		raw, err := os.ReadFile(f)
		if err != nil {
			t.Fatalf("read %s: %v", f, err)
		}
		out = append(out, string(raw))
	}
	return out
}

func undecidedPrivateTables(tables map[string][]string, decisions map[string]privateTableDecision) []string {
	var out []string
	for table, users := range tables {
		d, ok := decisions[table]
		if !ok {
			out = append(out, table)
			continue
		}
		for _, col := range users {
			if !slices.Contains(d.users, col) {
				out = append(out, table+"."+col)
			}
		}
	}
	sort.Strings(out)
	return out
}

func TestPrivateExport_EveryPrivateTableIsDecided(t *testing.T) {
	tables := privateTables(migrationTexts(t))
	if !slices.Contains(tables["follow_request_notices"], "requester_id") ||
		!slices.Contains(tables["share_link_daily"], "owner_id") ||
		!slices.Contains(tables["coach_usage_refund_tickets"], "user_id") {
		t.Fatal("the migration replay no longer finds the user columns it should, so this guard would pass over anything")
	}
	if got := undecidedPrivateTables(tables, privateTableDecisions); len(got) > 0 {
		t.Errorf("nobody has decided whether a person's data export carries these: %v\n"+
			"Add a service-only export function to privateExportSections and PRIVATE_EXPORT_SECTIONS, "+
			"or say in privateTableDecisions why it stays out.", got)
	}
	for table, d := range privateTableDecisions {
		users, ok := tables[table]
		if !ok {
			t.Errorf("decision on private.%s is stale: no migration leaves that table", table)
		}
		for _, col := range d.users {
			if !slices.Contains(users, col) {
				t.Errorf("decision on private.%s names %s, which is not a user column of it", table, col)
			}
		}
		if (d.rpc == "") == (d.out == "") {
			t.Errorf("private.%s needs an export function or a reason, and not both", table)
		}
	}
}

func TestPrivateExport_NewTableOrColumnIsReported(t *testing.T) {
	tables := privateTables([]string{
		`create table private.seen (user_id uuid not null references auth.users (id));
		 create table private.gone (user_id uuid);`,
		`create table if not exists private.fresh (run_id uuid primary key);
		 alter table private.seen add column referrer_id uuid references auth.users (id);
		 create table public.moved (id uuid); alter table public.moved set schema private;
		 -- create table private.commented (user_id uuid);
		 drop table private.gone;`,
	})
	got := undecidedPrivateTables(tables, map[string]privateTableDecision{"seen": {rpc: "x", users: byUser}})
	if want := []string{"fresh", "moved", "seen.referrer_id"}; !slices.Equal(got, want) {
		t.Errorf("undecided = %v, want %v", got, want)
	}
}

// functionBody is the newest definition of a public function in the migrations.
func functionBody(sqls []string, name string) string {
	re := regexp.MustCompile(`(?is)create\s+(?:or\s+replace\s+)?function\s+(?:public\.)?` + name + `\s*\(.*?\$\$(.*?)\$\$`)
	body := ""
	for _, sql := range sqls {
		for _, m := range re.FindAllStringSubmatch(sql, -1) {
			body = reLineComment.ReplaceAllString(m[1], "")
		}
	}
	return body
}

func TestPrivateExport_DecidedFunctionsReadTheirTableAndAreCalled(t *testing.T) {
	sqls := migrationTexts(t)
	called := map[string]bool{heldStravaActivitiesRPC: true, connectedAppsRPC: true}
	for _, s := range privateExportSections {
		called["export_"+s.section] = true
	}
	used := map[string]bool{}
	for table, d := range privateTableDecisions {
		if d.rpc == "" {
			continue
		}
		used[d.rpc] = true
		if !called[d.rpc] {
			t.Errorf("private.%s is decided as exported by %s, which the worker does not call", table, d.rpc)
		}
		if !regexp.MustCompile(`\bprivate\.` + table + `\b`).MatchString(functionBody(sqls, d.rpc)) {
			t.Errorf("%s does not read private.%s", d.rpc, table)
		}
	}
	for rpc := range called {
		if !used[rpc] {
			t.Errorf("%s is called but no table is decided as exported by it", rpc)
		}
	}
	overlay := functionBody(sqls, "export_live_overlay_settings")
	if regexp.MustCompile(`\.token\b|\*`).MatchString(overlay) {
		t.Error("the live overlay token must never be exported")
	}
}

func TestPrivateExport_SectionsMatchTheEdgeFunction(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join(migrationsDir(t), "..", "functions", "export-data", "backup_spec.ts"))
	if err != nil {
		t.Fatalf("read backup_spec.ts: %v", err)
	}
	var twin, own []string
	for _, m := range regexp.MustCompile(`\{ section: '([^']+)', order: '([^']+)' \}`).FindAllStringSubmatch(string(raw), -1) {
		twin = append(twin, m[1]+" by "+m[2])
	}
	for _, s := range privateExportSections {
		own = append(own, s.section+" by "+s.order)
	}
	if len(own) == 0 || !slices.Equal(own, twin) {
		t.Errorf("the worker and the Edge Function export different private sections:\n%v\n%v", own, twin)
	}
}

func TestStreamExportPersonalDataTables_CarriesEveryPrivateSection(t *testing.T) {
	for _, s := range privateExportSections {
		t.Run(s.section, func(t *testing.T) {
			tbl := &clampedTable{table: "rpc/export_" + s.section, total: 1500, failFromOffset: -1}
			out, comp, err := collectExportTables(clampedServer(t, tbl), t.Context(), "user-A")
			if err != nil {
				t.Fatalf("StreamExportPersonalDataTables: %v", err)
			}
			if got := len(out[s.section+".json"]); got != 1500 || comp.Totals[s.section] != 1500 {
				t.Errorf("rows=%d manifest=%d; want all 1500", got, comp.Totals[s.section])
			}
			for _, o := range tbl.orders {
				if o != s.order {
					t.Errorf("order=%q; want %q", o, s.order)
				}
			}

			short := &clampedTable{table: "rpc/export_" + s.section, total: 1500, failFromOffset: 1000}
			_, comp, err = collectExportTables(clampedServer(t, short), t.Context(), "user-A")
			if err != nil {
				t.Fatalf("a section read short must not fail the export: %v", err)
			}
			if !slices.Contains(comp.Incomplete, s.section) {
				t.Errorf("incomplete=%v; want %s named", comp.Incomplete, s.section)
			}
		})
	}
}
