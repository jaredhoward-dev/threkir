package internal

// The worker's half of private.requeue_lost_jobs (migration 20280331110000,
// decisions § 3178). The sweep takes back a `running` job on the assumption
// that no live attempt lasts that long and that each kind's answer to "may it
// run twice" is known; both are facts of this package, so they are read from
// the SQL and compared here.

import (
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strconv"
	"testing"
	"time"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/dataexport"
)

// lastPrivateFunction returns the body of the newest definition of a private
// SQL function.
func lastPrivateFunction(t *testing.T, name string) string {
	t.Helper()
	files, err := filepath.Glob(filepath.Join(migrationsDir(t), "*.sql"))
	if err != nil {
		t.Fatal(err)
	}
	sort.Strings(files)
	re := regexp.MustCompile(`(?is)create (?:or replace )?function private\.` + name + `\(.*?\$\$(.*?)\$\$`)
	body := ""
	for _, f := range files {
		raw, err := os.ReadFile(f)
		if err != nil {
			t.Fatal(err)
		}
		for _, m := range re.FindAllStringSubmatch(string(raw), -1) {
			body = m[1]
		}
	}
	if body == "" {
		t.Fatalf("no definition of private.%s found", name)
	}
	return body
}

func TestLostJobs_EveryKindHasTheSameAnswerInTheWorkerAndTheDatabase(t *testing.T) {
	body := lastPrivateFunction(t, "job_repeatable")
	list := func(answer string) []string {
		m := regexp.MustCompile(`(?s)p_kind in \(([^)]*)\) then ` + answer).FindStringSubmatch(body)
		if m == nil {
			t.Fatalf("no %s list in private.job_repeatable", answer)
		}
		var out []string
		for _, q := range reQuoted.FindAllStringSubmatch(m[1], -1) {
			out = append(out, q[1])
		}
		return out
	}
	yes, no := list("true"), list("false")

	for _, kind := range jobKindAllowlist(t) {
		inYes, inNo := slices.Contains(yes, kind), slices.Contains(no, kind)
		if inYes == inNo {
			t.Errorf("%s: needs exactly one answer in private.job_repeatable (true=%v false=%v), "+
				"with its reason in deployment.md § A job whose worker dies", kind, inYes, inNo)
		}
		if unrepeatableKinds[kind] != inNo {
			t.Errorf("%s: unrepeatableKinds says %v and private.job_repeatable the opposite", kind, unrepeatableKinds[kind])
		}
	}
	if len(no) != len(unrepeatableKinds) {
		t.Errorf("private.job_repeatable refuses %v, unrepeatableKinds holds %d kinds", no, len(unrepeatableKinds))
	}
}

func TestLostJobs_TheWaitOutlastsAnyLiveAttempt(t *testing.T) {
	body := lastPrivateFunction(t, "job_lost_after")
	minutes := func(pattern string) time.Duration {
		m := regexp.MustCompile(pattern + ` interval '(\d+) minutes'`).FindStringSubmatch(body)
		if m == nil {
			t.Fatalf("no %q in private.job_lost_after", pattern)
		}
		n, _ := strconv.Atoi(m[1])
		return time.Duration(n) * time.Minute
	}
	const (
		claimAnswer = 30 * time.Second // SupabaseClient.HTTP's timeout
		lastWrite   = 10 * time.Second // recordExportFailure, rememberStravaRun
		sweepEvery  = 5 * time.Minute  // cron 'requeue-lost-jobs'
	)
	around := claimAnswer + lastWrite + reportTimeout
	w := &Worker{}

	generic, export := minutes("else"), minutes("'data_export' then")
	if live := w.handleTimeoutFor("map_match") + around; generic <= live {
		t.Errorf("a job is called lost after %v, and a live attempt can last %v", generic, live)
	}
	if live := w.handleTimeoutFor("data_export") + around; export <= live {
		t.Errorf("an export is called lost after %v, and a live attempt can last %v", export, live)
	}
	if total := export + sweepEvery + ExportJobTimeout; total >= dataexport.ExportJobStaleAfter {
		t.Errorf("an export that lost one attempt can take %v, past the %v its reader allows",
			total, dataexport.ExportJobStaleAfter)
	}
	// The sweep's own index-friendly bound must not be tighter than the wait.
	if m := regexp.MustCompile(`locked_at < now\(\) - interval '(\d+) minutes'`).
		FindStringSubmatch(lastPrivateFunction(t, "requeue_lost_jobs")); m == nil ||
		m[1] != strconv.Itoa(int(generic/time.Minute)) {
		t.Errorf("requeue_lost_jobs' first bound %v should be the generic wait %v", m, generic)
	}
}

func TestLostJobs_KillTimeoutCoversTheShutdown(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("..", "fly.toml"))
	if err != nil {
		t.Fatal(err)
	}
	m := regexp.MustCompile(`(?m)^kill_timeout = "(\d+)s"`).FindStringSubmatch(string(raw))
	if m == nil {
		t.Fatal("fly.toml sets no kill_timeout, so Fly kills the worker 5 s into its shutdown")
	}
	n, _ := strconv.Atoi(m[1])
	need := shutdownReportTimeout + DefaultShutdownGrace + 10*time.Second + shutdownReportTimeout + 5*time.Second
	if kill := time.Duration(n) * time.Second; kill < need {
		t.Errorf("kill_timeout=%v, and stopping can take %v", kill, need)
	}
}
