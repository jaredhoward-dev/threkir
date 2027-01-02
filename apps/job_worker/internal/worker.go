package internal

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"math"
	"net"
	"net/http"
	"net/textproto"
	"net/url"
	"runtime/debug"
	"strings"
	"sync"
	"time"

	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/linesurvey"
	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/livehub"
	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/nativepush"
	"github.com/jaredhoward-dev/threkir/apps/job_worker/internal/webpush"
)

// Backend is the subset of SupabaseClient methods the worker needs.
// Defining it as an interface here lets tests substitute a fake
// implementation without standing up a real Supabase stack.
type Backend interface {
	ClaimNextJob(ctx context.Context, workerID, kindFilter string) (*Job, error)
	FinishJob(ctx context.Context, jobID int64, resultStatus string, errMsg *string) error
	DeferJob(ctx context.Context, jobID int64, delaySeconds int, errMsg *string) (string, error)
	DownloadTrack(ctx context.Context, path string) ([]TrackPoint, error)
	UploadMatchedTrack(ctx context.Context, path string, points []TrackPoint) error
	UpdateMatchedTrackRow(ctx context.Context, runID string, src TrackSource, row MatchedTrackRow) error
	ReadRunTrackSource(ctx context.Context, runID string) (TrackSource, error)
	ReadRunForAutoLink(ctx context.Context, runID string) (RunLinkInfo, error)
	FindMatchingRoutes(ctx context.Context, userID string, track []TrackPoint, toleranceM float64, maxResults int) ([]RouteMatchCandidate, error)
	LinkRunToRoute(ctx context.Context, runID, routeID string) error
	// Token-refresh path — used by the kind='token_refresh' handler
	// that replaces apps/backend/supabase/functions/refresh-tokens.
	FetchExpiringStravaIntegrations(ctx context.Context, within time.Duration) ([]IntegrationRow, error)
	GetIntegrationTokens(ctx context.Context, userID, provider string) (*TokenPair, error)
	// SetIntegrationTokensCAS is the compare-and-set variant used by
	// the refresh path to avoid races between cron + on-demand
	// refresh + webhook refresh. Returns `applied = true` when the
	// vault row matched expected + the write went through, false
	// when another caller already rotated. /audit/strava High #3.
	SetIntegrationTokensCAS(ctx context.Context, userID, provider, expectedRefreshToken, accessToken, refreshToken string, tokenExpiry time.Time) (applied bool, err error)
	// RecordRefreshRefusal ends the link, or backs it off for a day, only
	// while it still holds the refresh token that was refused. False means it
	// did not: another refresh or a reconnect replaced it.
	RecordRefreshRefusal(ctx context.Context, userID, provider, refusedRefreshToken string, endsLink bool) (recorded bool, err error)
	// TryConsumeStravaQuota gates the aggregate Strava-API call
	// rate at 90% of Strava's published limits (90/15min + 900/day).
	// Returns true → caller may proceed, false → caller must back
	// off so the app doesn't trip Strava's per-app suspension.
	// /audit/strava May 2026 Medium #7.
	TryConsumeStravaQuota(ctx context.Context) (allowed bool, err error)
	// Strava webhook ingest path — used by the kind='strava_event'
	// handler that replaces apps/backend/supabase/functions/strava-webhook.
	FindIntegrationUserByAthlete(ctx context.Context, provider string, athleteID int64) (string, error)
	// StravaLinksOfAthlete is every account linked to the athlete, now or
	// before, for a deletion: the runs outlive the link.
	StravaLinksOfAthlete(ctx context.Context, athleteID int64) ([]StravaLink, error)
	// DisconnectDeauthorizedAthlete acts on the athlete revoking our access:
	// the database judges each live link and cuts it under one lock. `refused`
	// is a link whose grant the provider has said is gone, or nil.
	DisconnectDeauthorizedAthlete(ctx context.Context, provider string, athleteID, eventTime int64, refused *DeauthorizedLink) ([]DeauthorizedLink, error)
	// SetJobPayload replaces the payload of a job this worker is running.
	SetJobPayload(ctx context.Context, jobID int64, payload json.RawMessage) error
	// FindStravaRun is the run already here for a Strava activity, or nil.
	FindStravaRun(ctx context.Context, userID string, stravaActivityID int64) (*StravaRunRef, error)
	// FetchRunsNear pulls every run within a time window of the candidate
	// (across ALL sources) so the handler can skip an activity already
	// present under another provider or under another Strava id: the
	// near-duplicate guard the per-source strava_id key misses.
	FetchRunsNear(ctx context.Context, userID string, aroundMs int64, toleranceS int) (HeldRuns, error)
	// InsertStravaRun saves the activity unless a run that is not in `seen`
	// has started near it since: ErrStravaRunAppeared, with nothing saved.
	InsertStravaRun(ctx context.Context, userID string, act *StravaActivity, seen []string) (*IngestedRunInfo, error)
	// SettleStravaTrack points a run at its stored track with the bests inside
	// it, or, with an empty trackURL, records that Strava has no track.
	SettleStravaTrack(ctx context.Context, runID, trackURL string, bests map[string]*int) error
	LinkStravaGear(ctx context.Context, runID string, gear *StravaGear) error
	// SetRunAudience writes a run's visibility and the Strava audience last
	// seen for it (seen "" drops the record) only while the run is still as
	// `read` found it, and reports whether it was.
	SetRunAudience(ctx context.Context, read *StravaRunRef, isPublic, followersOnly bool, seen string) (bool, error)
	// FollowsStravaActivity is whether the run here for the activity came over
	// the Strava link, so an edit or a deletion there may reach it.
	FollowsStravaActivity(ctx context.Context, userID string, activityID int64) (bool, error)
	// TakeStravaEdit and RemoveRunDeletedOnStrava answer the outcomes the SQL
	// functions of the same names document (migration 20280628140200).
	TakeStravaEdit(ctx context.Context, userID string, activityID int64, edit StravaEdit) (string, error)
	RemoveRunDeletedOnStrava(ctx context.Context, userID string, activityID, deletedAt int64, confirmed bool) (string, error)
	ReportStravaDeletion(ctx context.Context, athleteID, activityID, eventTime int64) error
	// Webhook dedupe — bound to the `webhook_events` table. Returned
	// `inserted == false` means the row already existed (Strava-side
	// retry); the caller treats that as "ack 200, skip ingest".
	InsertWebhookEvent(ctx context.Context, provider, eventID string) (inserted bool, err error)
	DeleteWebhookEvent(ctx context.Context, provider, eventID string) error
	// Photo-process path — fetches + replaces a photo in the
	// `run-photos` Storage bucket. Used by `handlePhotoProcess` to
	// strip EXIF before the photo is visible to non-owner viewers
	// (see `decisions.md` § 36 + the `run_photos` storage gate).
	DownloadPhoto(ctx context.Context, path string) (body []byte, contentType string, err error)
	UploadPhoto(ctx context.Context, path string, body []byte, contentType string) error
	// UpdatePhotoThumb512Path PATCHes run_photos.thumb_512_path
	// after the worker has uploaded the resized variant. Clients use
	// the column to decide whether to fetch the smaller file (gallery
	// fast-paint) or fall back to the original.
	UpdatePhotoThumb512Path(ctx context.Context, photoID, path string) error
	// Route-photo-process path — the route_photos sibling of the run-photo
	// methods above (kind='route_photo_process', migration 20270224_001).
	// Same download → strip → thumbnail → PATCH shape, against the
	// `route-photos` bucket + `route_photos` table.
	DownloadRoutePhoto(ctx context.Context, path string) (body []byte, contentType string, err error)
	UploadRoutePhoto(ctx context.Context, path string, body []byte, contentType string) error
	UpdateRoutePhotoThumb512Path(ctx context.Context, photoID, path string) error
	// Club-photo-process path — the club_photos sibling of the run-photo
	// methods above (kind='club_photo_process', migration 20270301_001).
	// Same download → strip → 512w thumbnail → PATCH contract against the
	// `club-photos` bucket + `club_photos` table.
	// Export retention path — used by the kind='export_blob_reap' handler.
	// Listing carries each object's creation time because that is what the
	// window selects on, and the DELETE goes through the Storage API because
	// that is the only caller that erases the bytes rather than the row
	// (decisions § 1049 / § 1112).
	ListStorageObjectsWithMeta(ctx context.Context, bucket, prefix string) ([]StorageObject, error)
	DeleteStorageObjects(ctx context.Context, bucket string, paths []string) error
	// Route-photo orphan path — kind='route_photo_orphan_sweep' (migration
	// 20271106000020). The `route_photo_orphan_paths` RPC returns at most
	// `limit` route-photos objects no route_photos row references; nil
	// `paths` is the 24-hour-graced backstop, non-nil restricts it to those
	// paths. Empty while the server-side gate is off.
	RoutePhotoOrphanPaths(ctx context.Context, paths []string, limit int) ([]string, error)
	// Direct-message image path — kind='dm_image_process' and
	// kind='dm_image_orphan_sweep' (migration 20271213121604, issue #1216).
	// FetchDmImage returns (nil, nil) for a row that no longer exists.
	// DownloadDmImage reads at most maxBytes and returns ErrDmImageTooLarge
	// past that. Every method reports errors without the object path, which
	// names the sender.
	FetchDmImage(ctx context.Context, imageID string) (*DmImage, error)
	DownloadDmImage(ctx context.Context, path string, maxBytes int64) ([]byte, error)
	UploadDmImage(ctx context.Context, path string, body []byte) error
	MarkDmImageReady(ctx context.Context, imageID string, width, height int) (bool, error)
	MarkDmImageRejected(ctx context.Context, imageID string) (bool, error)
	DmImageOrphanPaths(ctx context.Context, paths []string, limit int) ([]string, error)
	// Club-logo orphan path — kind='club_logo_orphan_sweep' (migration
	// 20280213110000). The `club_logo_orphan_paths` RPC returns at most
	// `limit` avatars objects at clubs/<uuid>/logo.{jpg,png,webp} whose club row is gone.
	// Empty while the server-side gate is off.
	ClubLogoOrphanPaths(ctx context.Context, limit int) ([]string, error)
	// RunFilesToErase is the kind='run_file_erase' worklist (migration
	// 20280501100000): files of runs deleted for good or purged from Recently
	// deleted, at most `limit`, never one of a live or a trashed run.
	RunFilesToErase(ctx context.Context, limit int) ([]RunFileToErase, error)
	DownloadClubPhoto(ctx context.Context, path string) (body []byte, contentType string, err error)
	UploadClubPhoto(ctx context.Context, path string, body []byte, contentType string) error
	UpdateClubPhotoThumb512Path(ctx context.Context, photoID, path string) error
	// Notification-email path — used by the kind='notification_email'
	// handler (migration 20261130_001). The notifications AFTER INSERT
	// trigger enqueues one job per recipient; the handler reads the row,
	// the recipient's channel preference, and their address, then sends.
	FetchNotificationForEmail(ctx context.Context, notificationID string) (*NotificationRow, error)
	FetchUserSettingsPrefs(ctx context.Context, userID string) (map[string]interface{}, error)
	FetchUserEmail(ctx context.Context, userID string) (string, error)
	MarkNotificationEmailed(ctx context.Context, notificationID string) error
	// RunInProgress reports whether a run is still being recorded. False for a
	// run that was saved, or is gone.
	RunInProgress(ctx context.Context, runID string) (bool, error)
	// Lifecycle-email path — used by the kind='lifecycle_email' handler
	// (migration 20261202_001). The send-once guard reads + writes
	// lifecycle_email_log so a job retry can't re-send a welcome.
	LifecycleEmailAlreadySent(ctx context.Context, userID, template string) (bool, error)
	RecordLifecycleEmail(ctx context.Context, userID, template string) error
	// Policy change notice (migration 20280422120200). The claim is taken
	// before the send and is what keeps the email to one per account; finish
	// records what became of it.
	ClaimPolicyNoticeEmail(ctx context.Context, noticeKey, userID string) (PolicyNoticeClaim, error)
	FinishPolicyNoticeEmail(ctx context.Context, noticeKey, userID, outcome, errCode string) error
	// Account-deletion receipt path — the send-once guard for the
	// account_deleted lifecycle template (migration 20270217_001). It can't
	// use lifecycle_email_log (that FK-cascades away with the deleted user),
	// so it's keyed by a hash of the address in the non-cascading
	// account_deletion_receipts table. emailHash is hex SHA-256 of the
	// lowercased, trimmed address.
	AccountDeletionReceiptAlreadySent(ctx context.Context, emailHash string) (bool, error)
	RecordAccountDeletionReceipt(ctx context.Context, emailHash string) error
	// Web-push path — used by the kind='web_push' handler (migration
	// 20261219_001), the sibling consumer of the same notifications row the
	// email handler reads. WebPushSentAt is the per-channel idempotency
	// guard; subscriptions are the per-device browser registrations on
	// user_device_settings.prefs.push_subscription; ClearPushSubscription
	// prunes a dead one when the push service 404/410s it.
	FetchNotificationForWebPush(ctx context.Context, notificationID string) (*NotificationRow, error)
	MarkNotificationWebPushed(ctx context.Context, notificationID string) error
	FetchPushSubscriptions(ctx context.Context, userID string) ([]PushSubscriptionRow, error)
	ClearPushSubscription(ctx context.Context, userID, deviceID string) error
	// Native-push path — used by the kind='native_push' handler (migration
	// 20270212_001), the third consumer of the same notifications row the
	// email + web-push handlers read. NativePushSentAt is the per-channel
	// idempotency guard; device tokens are the per-device FCM/APNs
	// registrations on device_tokens (is_notifications_enabled = true);
	// ClearDeviceToken prunes a dead one (FCM UNREGISTERED / APNs 410).
	FetchNotificationForNativePush(ctx context.Context, notificationID string) (*NotificationRow, error)
	MarkNotificationNativePushed(ctx context.Context, notificationID string) error
	FetchDeviceTokens(ctx context.Context, userID string) ([]DeviceTokenRow, error)
	ClearDeviceToken(ctx context.Context, token string) error
	// Weekly-digest path — kind='weekly_digest' (migration 20270108_001),
	// engagement mail BEHIND THE GATE. IsEmailSuppressed is the hard-block
	// check the handler MUST run before any send; BuildWeeklyDigest assembles
	// the bounded per-user weekly summary from existing data.
	IsEmailSuppressed(ctx context.Context, email string) (bool, error)
	BuildWeeklyDigest(ctx context.Context, userID string, since time.Time) (DigestSummary, error)
	// Art 20 export path — kind='data_export' (migration 20270603_001).
	// The `jobs` row is the queue entry; `data_export_jobs` is the
	// durable state the subject's status read sees, so the handler
	// stamps it at the start of an attempt and records the outcome.
	// GetDataExportJob returns ErrExportJobGone when the row has
	// cascaded away with a deleted account.
	GetDataExportJob(ctx context.Context, exportJobID string) (*ExportJobRow, error)
	LatestDataExportJob(ctx context.Context, userID string) (*ExportJobRow, error)
	// Both writes are conditional and report whether a row matched:
	// false means the row was closed under the attempt (stalled,
	// expired, or built by another delivery) and must stay closed.
	MarkDataExportRunning(ctx context.Context, exportJobID, startedAt string) (bool, error)
	FinishDataExportJob(ctx context.Context, exportJobID string, res ExportJobResult) (bool, error)
	// NotifyDataExportReady writes the subject's `data_export_ready`
	// inbox row once the archive has landed (migration 20270607_001,
	// decisions.md § 729). Idempotent server-side against an
	// at-least-once redelivery; reports whether it was the caller that
	// announced.
	NotifyDataExportReady(ctx context.Context, exportJobID string) (bool, error)
	// NotifyDataExportFailed is the same for an export that could not be
	// made (migration 20280224100000, decisions § 3017).
	NotifyDataExportFailed(ctx context.Context, exportJobID string) (bool, error)
	// Distance-recompute path — kind='distance_recompute', enqueued by the
	// owner-only request_distance_recompute RPC. Replays the stored track
	// through the spec-v1.2 smoother (internal/gpsdistance) and rewrites
	// runs.distance_m plus the four fastest_* embedded bests. ReadRunForDistanceRecompute returns ErrRunNotFound
	// for a deleted run; UpdateRunDistance returns
	// ErrRunChangedDuringRecompute when its track_url + metadata CAS misses.
	ReadRunForDistanceRecompute(ctx context.Context, runID string) (*DistanceRecomputeRun, error)
	DownloadRecordedTrack(ctx context.Context, path string) (*RecordedTrack, error)
	UpdateRunDistance(ctx context.Context, read *DistanceRecomputeRun, upd RunDistanceUpdate) error
	// UploadSmoothedSidecar writes `{user_id}/{run_id}.smoothed.json.gz`, the
	// smoother's per-waypoint positions plus the fingerprint of the track
	// they were computed from (smoothed_sidecar.go). Written after a
	// recompute and, for a watch run, after its map_match.
	UploadSmoothedSidecar(ctx context.Context, path string, sc *SmoothedSidecar) error
	// Duration-repair path — kind='duration_repair', enqueued once by
	// migration 20271218000002 for each run it capped at the ten-day bound
	// that has a track. ReadRunForDurationRepair returns ErrRunNotFound for a
	// deleted run; UpdateRunDuration returns ErrRunChangedDuringDurationRepair
	// when its duration + track_url + flag CAS misses. The track is read with
	// DownloadRecordedTrack.
	ReadRunForDurationRepair(ctx context.Context, runID string) (*DurationRepairRun, error)
	UpdateRunDuration(ctx context.Context, read *DurationRepairRun, durationS int) error
	// Run-climb path — kind='run_climb' (decisions § 3107). ReadRunForClimb
	// returns ErrRunNotFound for a deleted run. ListRunsMissingClimb pages
	// the runs with a track and no stored climb by id. RecordRunClimb writes
	// only over a null, and only while the track's Storage version is the one
	// read (with ReadRunTrackSource) before the download, and reports whether
	// it wrote. The track is read with DownloadRecordedTrack.
	ReadRunForClimb(ctx context.Context, runID string) (*ClimbRun, error)
	ListRunsMissingClimb(ctx context.Context, afterID string, limit int) ([]ClimbRun, error)
	RecordRunClimb(ctx context.Context, runID, trackURL, trackVersion string, climbM float64) (bool, error)
	EnqueueRunClimbBackfill(ctx context.Context, afterID string) error
	// Run-motion path — kind='run_motion' (decisions § 3123). ReadRunForMotion
	// returns ErrRunNotFound for a deleted run. ListRunsWithTrack pages every
	// run with a track by id; StoredMotionSource says which bytes and split
	// axis distance run_motion's figures came from, so the backfill skips a run
	// already done. RecordRunMotion stores only while the track's Storage
	// version and the run's axis distance are the ones read before the
	// download, and reports whether it wrote.
	ReadRunForMotion(ctx context.Context, runID string) (*MotionRun, error)
	ListRunsWithTrack(ctx context.Context, afterID string, limit int) ([]MotionRun, error)
	StoredMotionSource(ctx context.Context, runID string) (StoredMotion, error)
	RecordRunMotion(ctx context.Context, runID, trackURL, trackVersion string, axisM *float64, movingS *int64, km, mi []MotionSplit) (bool, error)
	EnqueueRunMotionBackfill(ctx context.Context, afterID string) error
	// MarkRunTrackSameSamples declares that the next upload of a run's track,
	// replacing fromVersion, keeps every altitude sample, so the Storage
	// trigger keeps its climb (the heart-rate erase's rewrite).
	MarkRunTrackSameSamples(ctx context.Context, runID, fromVersion string) error
	// Health-data consent (decisions § 2514). HealthDataConsented answers
	// whether a runner may keep heart rate (the strava_event stream). The
	// health_hr_erase path pages the runner's runs and rewrites their
	// Storage objects; sidecars go through DeleteStorageObjects.
	HealthDataConsented(ctx context.Context, userID string) (bool, error)
	ListRunsForHealthErase(ctx context.Context, userID, afterID string, limit int) ([]HealthEraseRun, error)
	// ListTrashedRunsForHealthErase is the same for the runs in Recently
	// deleted, which have no row in runs.
	ListTrashedRunsForHealthErase(ctx context.Context, userID, afterID string, limit int) ([]HealthEraseRun, error)
	DownloadRunsObject(ctx context.Context, path string) ([]byte, error)
	UploadRunsObject(ctx context.Context, path string, body []byte, contentType string) error
	// Road-distance path — the map_match handler's last step. Reads the run
	// with its linked route's surface and writes metadata.distance_map_matched_m
	// through a track_url + metadata CAS; UpdateRunMetadata returns
	// ErrRunMetadataChanged on a miss.
	ReadRunForRoadDistance(ctx context.Context, runID string) (*RoadDistanceRun, error)
	UpdateRunMetadata(ctx context.Context, read *RoadDistanceRun, trackURL string, metadata json.RawMessage) error
	// Segment-match path — kind='segment_match' (migration 20271117002392).
	// Hands the job's payload to the `segment-match` Edge Function, which
	// runs the canonical TS matcher and writes the efforts; an *HTTPError
	// carries its status so the classifier retries a 5xx and fails a 4xx.
	InvokeSegmentMatch(ctx context.Context, payload json.RawMessage) error
	// Course-line-survey path — kind='course_line_survey' (issue #1588).
	// The source RPC answers nil when the survey may not run;
	// ClipTrackForUser is the non-owner rule `clip-public-track` applies,
	// and the only way a track reaches the measurement. That rule trims a
	// track's ends, so PrivacyZonesForUser feeds the handler's own check of
	// every fix left in the middle.
	CourseLineSurveySource(ctx context.Context, courseID string) (*CourseLineSurveySource, error)
	ClipTrackForUser(ctx context.Context, userID string, points json.RawMessage) (json.RawMessage, error)
	PrivacyZonesForUser(ctx context.Context, userID string) ([]livehub.PrivacyZone, error)
	RecordCourseLineSurvey(ctx context.Context, courseID string, matcherVersion int, lineVersion string, stations []linesurvey.Station) (int, error)
}

// WebPushSender is the transport for kind='web_push' jobs. Production wires
// *webpush.Sender; tests substitute a fake recorder. Returns the push-service
// HTTP status (so the handler can prune a 404/410, retry a 429/5xx) and a
// non-nil error only on a transport failure before the request completes.
type WebPushSender interface {
	Send(ctx context.Context, sub webpush.Subscription, payload []byte) (int, error)
}

// NativePushSender is the transport for kind='native_push' jobs. Production
// wires *nativepush.Sender (one FCM HTTP v1 POST per device, Android and iOS
// alike); tests substitute a fake recorder. Returns the push-service HTTP
// status (so the handler can prune a 404/410, retry a 429/5xx) and a non-nil
// error only on a transport failure before the request completed.
type NativePushSender interface {
	Send(ctx context.Context, token string, msg nativepush.Message) (int, error)
}

// StravaRefresher is the upstream OAuth call used by handleTokenRefresh.
// Production wires *StravaClient; tests substitute a fake to avoid
// hitting Strava during unit runs.
type StravaRefresher interface {
	Refresh(ctx context.Context, refreshToken string) (*StravaTokenResponse, error)
}

// StravaIngestor is the upstream interface used by handleStravaEvent
// for the per-event activity fetch + track-stream upload. Wider than
// StravaRefresher so the token-refresh handler doesn't carry these
// methods; production wires *StravaClient (which implements both).
type StravaIngestor interface {
	FetchActivity(ctx context.Context, accessToken string, activityID int64) (StravaActivityResult, error)
	FetchStreams(ctx context.Context, accessToken string, activityID int64) (map[string]StravaStream, error)
	Refresh(ctx context.Context, refreshToken string) (*StravaTokenResponse, error)
}

// Config bundles tunables. Defaults are conservative — short poll
// interval keeps latency low when the queue's busy, exponential
// backoff caps avoid hammering the matching upstream when it's down.
type Config struct {
	WorkerID      string
	PollInterval  time.Duration // sleep between empty claims
	HandleTimeout time.Duration // per-job timeout
	// ExportTimeout is the per-attempt timeout for kind='data_export'
	// only. A deep-history archive is dominated by per-object Storage
	// fetches and does not fit the generic HandleTimeout; capping it
	// there would make the queued rail worse than the synchronous
	// endpoint it replaces, which had no clock at all. Zero falls back
	// to ExportJobTimeout.
	ExportTimeout  time.Duration
	TransientDelay int // seconds; the first retry's wait, see retryDelaySeconds
	// ShutdownGrace is how long a job already running may go on once the
	// worker is told to stop. Zero falls back to DefaultShutdownGrace.
	ShutdownGrace time.Duration
}

const (
	// DefaultShutdownGrace covers an email, a push or a map match, which end
	// in a second or two; a longer job is cut off and handed back.
	DefaultShutdownGrace = 10 * time.Second
	// shutdownReportTimeout bounds each queue call made while stopping. A
	// claim in flight, the grace and the report (with the last write some
	// handlers make in between) have to fit fly.toml's kill_timeout.
	shutdownReportTimeout = 5 * time.Second
	// reportTimeout bounds finish_job and defer_job. private.job_lost_after
	// (migration 20280331110000) counts on it.
	reportTimeout = 30 * time.Second
)

// errWorkerStopping is the cancellation cause of a job cut off by a shutdown.
var errWorkerStopping = errors.New("worker stopping")

// unrepeatableKinds are not run again once an attempt may have got part way:
// bulk mail with no record of what was sent. The reasons are in deployment.md
// § A job whose worker dies, and private.job_repeatable holds the same answer
// for a worker that died; lost_jobs_test.go keeps the two equal.
var unrepeatableKinds = map[string]bool{
	"weekly_digest":  true,
	"lifecycle_drip": true,
}

// outlive returns a context that carries ctx's values and ends `grace` after
// ctx does, with errWorkerStopping as its cause.
func outlive(ctx context.Context, grace time.Duration) (context.Context, context.CancelFunc) {
	out, cancel := context.WithCancelCause(context.WithoutCancel(ctx))
	stop := context.AfterFunc(ctx, func() {
		sleep(out, grace)
		cancel(errWorkerStopping)
	})
	return out, func() {
		stop()
		cancel(context.Canceled)
	}
}

// claim lets a claim already sent to the database finish when the worker is
// told to stop: dropping the answer would leave a claimed job with no worker.
func (w *Worker) claim(ctx context.Context, workerID, filter string) (*Job, error) {
	claimCtx, cancel := outlive(ctx, shutdownReportTimeout)
	defer cancel()
	return w.Backend.ClaimNextJob(claimCtx, workerID, filter)
}

// Worker drains background jobs forever. Stops when ctx is
// cancelled. Two loops run: one for everything, one for the urgent lane
// only (urgentLaneFilter). Each claims at most one job, dispatches, and
// loops back, so at most two handlers run at once. Run multiple processes for horizontal scale; the
// SQL `for update skip locked` in claim_next_job makes that safe.
//
// Drains any kind the dispatcher knows about. Today: `map_match`
// + `token_refresh`. Strava-webhook / data-export will land as
// additional cases — see `dispatch`.
type Worker struct {
	Backend Backend
	Matcher Matcher
	// Strava is the OAuth-refresh + activity-fetch upstream. Nil
	// disables both `token_refresh` and `strava_event` dispatch
	// paths; jobs of those kinds fall through to the
	// "Strava client not configured" failure branch.
	// Wired in main.go when STRAVA_CLIENT_ID + STRAVA_CLIENT_SECRET
	// are both set.
	Strava StravaIngestor
	// TokenSaveWait is the first wait before a refreshed Strava pair that could
	// not be stored is saved again; each later one is four times longer. Zero is
	// 250 ms.
	TokenSaveWait time.Duration
	// Email is the transport for kind='notification_email' jobs. Nil
	// disables the send path — the handler finishes those jobs done but
	// leaves the notification rows pending so a later email-enabled
	// deploy can still send them. Wired in main.go when SMTP_HOST is set.
	Email EmailSender
	// WebPush is the transport for kind='web_push' jobs. Nil disables the
	// send path — the handler finishes those jobs done but leaves the
	// notification rows pending so a later VAPID-enabled deploy can still
	// send. Wired in main.go when VAPID_PUBLIC_KEY + VAPID_PRIVATE_KEY are set.
	WebPush WebPushSender
	// NativePush is the transport for kind='native_push' jobs. Nil disables the
	// send path — the handler finishes those jobs done but leaves the
	// notification rows pending so a later credentialed deploy can still send.
	// Wired in main.go when the FCM credentials are present.
	NativePush NativePushSender
	// Sms is the transport for kind='safety_sms' jobs (the overdue-runner
	// SMS escalation leg). Nil disables the send path — the handler finishes
	// those jobs done without sending, which is the fail-closed default: the
	// parallel safety_email 'overdue' job is the guaranteed floor, so a
	// missing SMS provider never suppresses the alert. Wired in main.go when
	// SMS_PROVIDER + the provider credentials are all set.
	Sms SmsSender
	// DataExport builds the archive for kind='data_export' jobs. Nil
	// disables the path — unlike the optional transports above, the
	// handler then FAILS the export row rather than finishing quietly,
	// because a subject is waiting on a status that would otherwise say
	// `queued` for ever. Wired in main.go whenever the export endpoint
	// is (both need the same service-role Storage access).
	DataExport DataExportBuilder
	// AppBaseURL is the web origin used to build deep links + the
	// unsubscribe URL in rendered email (APP_BASE_URL). Empty falls back
	// to relative-looking links; production sets it.
	AppBaseURL string
	// DigestUnsubSecret is the operator secret keying the stateless RFC 8058
	// unsubscribe HMAC for the weekly digest (WEEKLY_DIGEST_UNSUB_SECRET).
	// Empty → no List-Unsubscribe header / footer link is rendered (the
	// fail-safe: a missing secret yields no link, never a forgeable one).
	// The digest handler still sends — only the one-click unsubscribe is
	// degraded — but enabling the actual digest SEND is a separate
	// CISO/counsel-gated step (no pg_cron schedule ships here).
	DigestUnsubSecret string
	// DeletionAuditKey is the operator secret keying the account-deletion
	// receipt's send-once digest (DELETION_AUDIT_KEY, the same env var
	// delete-account reads for hashUserIdForAudit). Empty -> the legacy
	// unkeyed SHA-256 of the address, which an adversary holding a candidate
	// address can recompute to ask the table whether that person deleted their
	// account; set -> HMAC-SHA256 over a domain-separated input, which ends
	// that test rather than time-bounding it (decisions § 1551, § 1600).
	// Absent by default on purpose: nothing changes until an operator
	// provisions it, and a keyed worker reads BOTH digests so the changeover
	// re-sends no receipt.
	DeletionAuditKey string
	Config           Config
	Log              *slog.Logger
	// OnPollTick fires after every claim attempt of the main loop (whether or not a job
	// was returned). Used by the /health server to distinguish "queue
	// empty" from "loop wedged" — see main.go. Safe to leave nil; the
	// loop calls only when the hook is set.
	OnPollTick func()
}

// Run is the worker loop. Returns nil on graceful shutdown (ctx
// cancelled), a non-nil error if a fatal pre-loop check fails.
func (w *Worker) Run(ctx context.Context) error {
	if w.Config.WorkerID == "" {
		return errors.New("worker: WorkerID is required")
	}
	if w.Config.PollInterval <= 0 {
		w.Config.PollInterval = 2 * time.Second
	}
	if w.Config.HandleTimeout <= 0 {
		w.Config.HandleTimeout = 5 * time.Minute
	}
	if w.Config.TransientDelay <= 0 {
		w.Config.TransientDelay = 30
	}
	w.Log.Info("worker started", "id", w.Config.WorkerID)

	// Safety messages and pushes get a loop of their own, so they wait behind
	// no other job, however long it runs (a data export takes minutes). The
	// main loop still claims them first when both are free.
	var urgent sync.WaitGroup
	urgent.Add(1)
	go func() {
		defer urgent.Done()
		w.drain(ctx, w.Config.WorkerID+"/urgent", urgentLaneFilter, nil)
	}()
	// Empty filter → any kind the dispatcher knows about. New kinds plug into
	// `dispatch` without touching this claim.
	w.drain(ctx, w.Config.WorkerID, "", w.OnPollTick)
	urgent.Wait()
	w.Log.Info("worker shutting down", "reason", ctx.Err())
	return nil
}

// urgentLaneFilter makes claim_next_job take urgent-lane jobs only (migration
// 20280217100000, decisions § 3018). A database without that migration reads
// it as a kind no job has and answers no job, so the second loop idles and the
// main loop drains everything, as before.
const urgentLaneFilter = "lane:urgent"

// drain claims and handles jobs matching filter until ctx ends. onTick fires
// after every claim attempt; only the main loop reports to /health.
func (w *Worker) drain(ctx context.Context, workerID, filter string, onTick func()) {
	for ctx.Err() == nil {
		job, err := w.claim(ctx, workerID, filter)
		// Heartbeat fires after the claim returns — including the
		// error and empty-queue paths. /health reads this; a stuck
		// claim (DB down, network gone) won't bump it and the
		// endpoint flips to 503 once the heartbeat ages past 5x
		// PollInterval.
		if onTick != nil {
			onTick()
		}
		if err != nil {
			// Claim failures are infrastructural — DB is down,
			// service key is wrong, etc. Log and back off rather
			// than spinning the CPU. Don't return: a transient
			// blip shouldn't kill the worker on Fly.io.
			w.Log.Error("claim_next_job failed", "err", err)
			sleep(ctx, w.Config.PollInterval)
			continue
		}
		if job == nil {
			sleep(ctx, w.Config.PollInterval)
			continue
		}

		w.handle(ctx, job)
	}
}

// RunExports drains only `data_export` jobs, beside Run.
//
// The queue is first come, first served, and one Strava import puts a job per
// run in front of whatever is asked for next. Somebody waiting on their own
// archive then watched it sit for as long as the import took, and past
// ExportJobStaleAfter was told it had stopped responding. Run still claims
// exports too; SKIP LOCKED keeps the two from taking the same one.
func (w *Worker) RunExports(ctx context.Context) {
	poll := w.Config.PollInterval
	if poll <= 0 {
		poll = 2 * time.Second
	}
	for ctx.Err() == nil {
		job, err := w.claim(ctx, w.Config.WorkerID, "data_export")
		if err != nil && ctx.Err() == nil {
			w.Log.Error("claim_next_job failed", "err", err, "kind", "data_export")
		}
		if err != nil || job == nil {
			sleep(ctx, poll)
			continue
		}
		w.handle(ctx, job)
	}
}

// handle wraps the per-job work with a timeout + result reporting.
// Always reports back to the queue: a permanent error is
// finish_job(failed, …); a transient one is defer_job(delay, …); a panicking
// handler is caught by dispatchSafely and reported as permanent.
//
// When the worker is told to stop, the job has ShutdownGrace to end by itself
// and is then cut off and handed back, spending the attempt. A job whose
// process dies mid-handle (SIGKILL, OOM), or whose report never reaches the
// database, stays `running` until private.requeue_lost_jobs takes it back
// (migration 20280331110000, decisions § 3178).
func (w *Worker) handle(ctx context.Context, job *Job) {
	grace := w.Config.ShutdownGrace
	if grace <= 0 {
		grace = DefaultShutdownGrace
	}
	runCtx, cancelRun := outlive(ctx, grace)
	defer cancelRun()
	jobCtx, cancel := context.WithTimeout(runCtx, w.handleTimeoutFor(job.Kind))
	defer cancel()

	logger := w.Log.With("job_id", job.ID, "kind", job.Kind, "attempt", job.Attempts)
	logger.Info("handling job")

	err := w.dispatchSafely(jobCtx, job)

	reportWithin := reportTimeout
	if ctx.Err() != nil {
		reportWithin = shutdownReportTimeout
	}
	ctx, cancelReport := context.WithTimeout(context.WithoutCancel(ctx), reportWithin)
	defer cancelReport()

	if err == nil {
		if ferr := w.Backend.FinishJob(ctx, job.ID, "done", nil); ferr != nil {
			logger.Error("finish_job(done) failed", "err", ferr)
		}
		logger.Info("job done")
		return
	}

	if cutOff(jobCtx, err) {
		w.handBack(ctx, job, err, logger)
		return
	}

	var dropped *droppedError
	if errors.As(err, &dropped) {
		if ferr := w.Backend.FinishJob(ctx, job.ID, "cancelled", ptr(dropped.reason)); ferr != nil {
			logger.Error("finish_job(cancelled) failed", "err", ferr)
		}
		logger.Info("job dropped", "reason", dropped.reason)
		return
	}

	// Classify: transient errors get defer_job; everything else is
	// finish_job(failed). HTTP 5xx + network timeouts are transient;
	// 4xx (bad payload, missing run, RLS denial) is permanent. Same
	// shape as the watch's drain classifier.
	msg := err.Error()
	if isTransient(err) {
		delay := retryDelaySeconds(w.Config.TransientDelay, job)
		var later *RetryAfterError
		if errors.As(err, &later) {
			delay = int(later.After / time.Second)
		}
		status, derr := w.Backend.DeferJob(ctx, job.ID, delay, ptr(msg))
		switch {
		case derr != nil:
			logger.Error("defer_job failed", "err", derr)
		case status == "failed":
			// Retry budget exhausted — defer_job terminated the job
			// instead of re-queuing it (migration 20261201_001). Log it
			// as a failure, not a deferral, so the line matches the row
			// the jobs-failed-alert will surface.
			logger.Error("job failed (retries exhausted)", "attempts", job.Attempts, "err", err)
		case status == "":
			// defer_job acts on a running row only.
			logger.Warn("job is no longer this worker's; nothing deferred", "err", err)
		default:
			logger.Warn("job deferred", "delay_s", delay, "err", err)
		}
		return
	}
	if ferr := w.Backend.FinishJob(ctx, job.ID, "failed", ptr(msg)); ferr != nil {
		logger.Error("finish_job(failed) failed", "err", ferr)
	}
	logger.Error("job failed", "err", err)
}

// retryDelaySeconds is the wait after a transient failure: base, then four
// times longer after each further attempt, at most an hour. At the queue's
// default of five attempts that is about 42 minutes, so mail and pushes outlast
// an outage of the service that carries them. An export keeps the short wait:
// somebody is watching it, and it has two attempts.
//
// A safety alert is tried every base seconds for its first two and a half
// minutes, and then every two minutes: an outage that ends must not leave it
// waiting. jobs_safety_attempts gives it thirty attempts, about fifty minutes.
func retryDelaySeconds(base int, job *Job) int {
	delay := base
	attempt, longest := job.Attempts, maxRetryDelaySeconds
	switch job.Kind {
	case "data_export":
		return delay
	case "safety_email", "safety_sms":
		attempt -= safetyQuickRetries - 1
		longest = maxSafetyRetryDelaySeconds
	}
	for i := int16(1); i < attempt && delay < longest; i++ {
		delay *= 4
	}
	return max(base, min(delay, longest))
}

// droppedError ends a job whose work is no longer wanted. The row is closed as
// cancelled and keeps the reason.
type droppedError struct{ reason string }

func (e *droppedError) Error() string { return e.reason }

const (
	maxRetryDelaySeconds       = 3600
	maxSafetyRetryDelaySeconds = 120
	safetyQuickRetries         = 5
)

// credentialsRefusedError is a push service refusing this deployment's own
// credentials. It says nothing about the device, so the notification is not
// marked as sent. Retried unless another of the runner's devices already got
// it: a broken key stays broken, and each retry would alert that device again.
type credentialsRefusedError struct {
	service   string
	status    int
	delivered bool
}

func (e *credentialsRefusedError) Error() string {
	return fmt.Sprintf("%s refused our own credentials (status %d)", e.service, e.status)
}

// cutOff reports whether the shutdown, rather than the job, ended this attempt.
func cutOff(jobCtx context.Context, err error) bool {
	var pErr *panicError
	return errors.Is(context.Cause(jobCtx), errWorkerStopping) && !errors.As(err, &pErr)
}

// handBack returns a job the shutdown cut off to the queue, for the next
// worker to claim at once. defer_job fails it when that was its last attempt.
func (w *Worker) handBack(ctx context.Context, job *Job, err error, logger *slog.Logger) {
	msg := errWorkerStopping.Error() + ": " + err.Error()
	if unrepeatableKinds[job.Kind] {
		msg += "; this kind is not safe to run twice"
		if ferr := w.Backend.FinishJob(ctx, job.ID, "failed", ptr(msg)); ferr != nil {
			logger.Error("finish_job(failed) failed", "err", ferr)
		}
		logger.Error("job cut off by the shutdown and not run again", "err", err)
		return
	}
	status, derr := w.Backend.DeferJob(ctx, job.ID, 0, ptr(msg))
	if derr != nil {
		logger.Error("defer_job failed", "err", derr)
		return
	}
	logger.Warn("job cut off by the shutdown and handed back", "status", status, "err", err)
}

// handleTimeoutFor is the per-attempt clock. Every kind takes the
// generic HandleTimeout except `data_export` — see Config.ExportTimeout.
// The zero-checks live here rather than only in Run so a handler driven
// directly (tests, a future one-shot runner) gets the same bounds.
func (w *Worker) handleTimeoutFor(kind string) time.Duration {
	if kind == "data_export" {
		if w.Config.ExportTimeout > 0 {
			return w.Config.ExportTimeout
		}
		return ExportJobTimeout
	}
	if w.Config.HandleTimeout > 0 {
		return w.Config.HandleTimeout
	}
	return 5 * time.Minute
}

// panicError wraps a value recovered from a panicking job handler. It is a
// distinct type so isTransient can refuse it outright: a panic message is
// arbitrary text and the substring sniffing below would happily read
// `index out of range` in a stack that also mentions "timeout" as a network
// blip worth retrying. A panic is a bug, never a condition that clears on its
// own.
type panicError struct {
	value any
}

func (e *panicError) Error() string {
	return fmt.Sprintf("panic in job handler: %v", e.value)
}

// dispatchSafely runs the per-kind handler behind a panic barrier.
//
// Without it a single panicking handler ends the PROCESS, not the job: the
// worker loop runs in main's own goroutine alongside the live-spectator hub,
// the data-export endpoints, the Strava webhook, the unsubscribe endpoint and
// the bounce webhook, all of which share this binary. One malformed payload
// would therefore stop live tracking for every spectator watching every runner
// — the layered-resilience contract says an auxiliary failure may not take a
// lower layer with it.
//
// The recovered panic is reported as a PERMANENT failure so the row is stamped
// `failed`. A job that killed the process instead would be taken back by
// private.requeue_lost_jobs and kill the next one too, once per attempt it has.
func (w *Worker) dispatchSafely(ctx context.Context, job *Job) (err error) {
	defer func() {
		if r := recover(); r != nil {
			w.Log.Error("job handler panicked",
				"job_id", job.ID,
				"kind", job.Kind,
				"panic", fmt.Sprint(r),
				"stack", string(debug.Stack()))
			err = &panicError{value: r}
		}
	}()
	return w.dispatch(ctx, job)
}

// dispatch picks the per-kind handler. New job types plug in here —
// alongside a migration widening `jobs_kind_chk` and a case in
// `apps/backend/supabase/tests/jobs_kind_allowlist_test.sql`, the
// three-file rule migration 20260822_001 documents.
func (w *Worker) dispatch(ctx context.Context, job *Job) error {
	switch job.Kind {
	case "map_match":
		return w.handleMapMatch(ctx, job)
	case "token_refresh":
		return w.handleTokenRefresh(ctx, job)
	case "strava_event":
		return w.handleStravaEvent(ctx, job)
	case "photo_process":
		return w.handlePhotoProcess(ctx, job)
	case "route_photo_process":
		return w.handleRoutePhotoProcess(ctx, job)
	case "club_photo_process":
		return w.handleClubPhotoProcess(ctx, job)
	case "notification_email":
		return w.handleNotificationEmail(ctx, job)
	case "lifecycle_email":
		return w.handleLifecycleEmail(ctx, job)
	case "safety_email":
		return w.handleSafetyEmail(ctx, job)
	case "safety_sms":
		return w.handleSafetySms(ctx, job)
	case "security_email":
		return w.handleSecurityEmail(ctx, job)
	case "club_verification_email":
		return w.handleClubVerificationEmail(ctx, job)
	case "web_push":
		return w.handleWebPush(ctx, job)
	case "native_push":
		return w.handleNativePush(ctx, job)
	case "weekly_digest":
		return w.handleWeeklyDigest(ctx, job)
	case "lifecycle_drip":
		return w.handleLifecycleDrip(ctx, job)
	case "data_export":
		return w.handleDataExport(ctx, job)
	case "export_blob_reap":
		return w.handleExportBlobReap(ctx, job)
	case "route_photo_orphan_sweep":
		return w.handleRoutePhotoOrphanSweep(ctx, job)
	case "dm_image_process":
		return w.handleDmImageProcess(ctx, job)
	case "dm_image_orphan_sweep":
		return w.handleDmImageOrphanSweep(ctx, job)
	case "club_logo_orphan_sweep":
		return w.handleClubLogoOrphanSweep(ctx, job)
	case "run_file_erase":
		return w.handleRunFileErase(ctx, job)
	case "distance_recompute":
		return w.handleDistanceRecompute(ctx, job)
	case "duration_repair":
		return w.handleDurationRepair(ctx, job)
	case "run_climb":
		return w.handleRunClimb(ctx, job)
	case "run_motion":
		return w.handleRunMotion(ctx, job)
	case "health_hr_erase":
		return w.handleHealthHrErase(ctx, job)
	case "segment_match":
		return w.handleSegmentMatch(ctx, job)
	case "course_line_survey":
		return w.handleCourseLineSurvey(ctx, job)
	default:
		return fmt.Errorf("unknown job kind %q", job.Kind)
	}
}

// handleMapMatch is the production handler for map_match jobs.
//
// Re-upload race handling. A run's track_url is fixed once set, so a client
// that re-uploads the track (web save, mobile sync, a backup restore)
// replaces the bytes behind the same path; what changes is the Storage
// object's version. The worker reads the path and that version together
// before downloading, and every result it writes is conditional on both:
// record_map_match_result refuses a matched-track row, and the
// runs_road_distance_matches_track trigger refuses a road distance, for any
// version but the one now stored (migration 20270719000020). A rewrite
// also resets run_matched_tracks to pending from a trigger on
// storage.objects, and finish_job puts a map_match job back in the queue
// when it ends with the row still pending — so a job whose result was
// refused, or whose write a rewrite undid, is matched again rather than
// left behind by the queue's one-job-per-run dedupe.
func (w *Worker) handleMapMatch(ctx context.Context, job *Job) error {
	var p MapMatchPayload
	if err := json.Unmarshal(job.Payload, &p); err != nil {
		return fmt.Errorf("bad payload: %w", err)
	}
	if p.RunID == "" || p.UserID == "" {
		return errors.New("payload missing run_id or user_id")
	}

	src, err := w.Backend.ReadRunTrackSource(ctx, p.RunID)
	if err != nil {
		return fmt.Errorf("read track_url: %w", err)
	}
	trackURL := src.URL

	raw, err := w.Backend.DownloadTrack(ctx, trackURL)
	if err != nil {
		return fmt.Errorf("download track: %w", err)
	}

	var matched []TrackPoint
	var road RoadMatch
	if rm, ok := w.Matcher.(RoadDistanceMatcher); ok {
		matched, road, err = rm.MatchWithRoadDistance(ctx, raw)
	} else {
		matched, err = w.Matcher.Match(ctx, raw)
	}
	if err != nil {
		return fmt.Errorf("match: %w", err)
	}

	// Pre-write recheck. Skips the upload + write when the track has
	// already moved on — saves a wasted Storage write. The conditional
	// write below is what closes the window after it.
	current, err := w.Backend.ReadRunTrackSource(ctx, p.RunID)
	if err != nil {
		return fmt.Errorf("recheck track_url: %w", err)
	}
	if current != src {
		w.Log.Info(
			"track changed mid-match; discarding stale result",
			"run_id", p.RunID,
			"matched_against", trackURL,
			"current", current.URL,
		)
		return nil
	}

	// "Skipped" is a deliberate non-failure outcome — too few points
	// to align (indoor / no-GPS), or the matcher decided the noise
	// floor was too high. The status update lets the client tell
	// "matcher decided no" apart from "matcher hasn't run yet".
	//
	// Both write paths are conditional on src; an ErrStaleSourceTrackURL
	// means the track was replaced between recheck and write. Discard
	// cleanly: finish_job re-queues this job because the row is pending.
	if len(matched) < 2 {
		err := w.Backend.UpdateMatchedTrackRow(ctx, p.RunID, src, MatchedTrackRow{
			Status:           "skipped",
			MatchedTrackURL:  nil,
			Algorithm:        w.Matcher.Algorithm(),
			AlgorithmVersion: w.Matcher.Version(),
		})
		if errors.Is(err, ErrStaleSourceTrackURL) {
			w.Log.Info("source_track_url changed before PATCH; discarding stale skip",
				"run_id", p.RunID)
			return nil
		}
		if err != nil {
			return err
		}
	} else {
		matchedPath := fmt.Sprintf("%s/%s.matched.json.gz", p.UserID, p.RunID)
		if err := w.Backend.UploadMatchedTrack(ctx, matchedPath, matched); err != nil {
			return fmt.Errorf("upload matched: %w", err)
		}
		now := time.Now().UTC()
		err := w.Backend.UpdateMatchedTrackRow(ctx, p.RunID, src, MatchedTrackRow{
			Status:           "matched",
			MatchedTrackURL:  &matchedPath,
			MatchedAt:        &now,
			Algorithm:        w.Matcher.Algorithm(),
			AlgorithmVersion: w.Matcher.Version(),
		})
		if errors.Is(err, ErrStaleSourceTrackURL) {
			w.Log.Info("source_track_url changed before PATCH; discarding stale match",
				"run_id", p.RunID,
				"orphaned_storage_path", matchedPath)
			return nil
		}
		if err != nil {
			return err
		}
	}

	// Auto-link is best-effort and independent of match status. Fires
	// for skipped runs too — the spatial overlap question doesn't
	// depend on the matcher's output. A failure here cannot fail the
	// job because the match is already persisted; log and move on.
	if err := w.maybeAutoLinkRoute(ctx, p, raw); err != nil {
		w.Log.Warn("auto-link skipped",
			"run_id", p.RunID,
			"err", err,
		)
	}
	// The road distance runs after auto-link so a route linked just now
	// decides by its surface. Auxiliary like auto-link: the match is
	// already persisted, so a failure is logged and never fails the job. A
	// skipped match still runs it, to clear a figure an older track left.
	if len(matched) < 2 {
		road = RoadMatch{}
	}
	if err := w.updateRoadDistance(ctx, p.RunID, src, raw, road); err != nil {
		w.Log.Warn("road distance skipped",
			"run_id", p.RunID,
			"err", err,
		)
	}
	if err := w.writeWatchSmoothedSidecar(ctx, p.RunID, trackURL, road); err != nil {
		w.Log.Warn("smoothed sidecar skipped",
			"run_id", p.RunID,
			"err", err,
		)
	}
	return nil
}

// maybeAutoLinkRoute looks for a saved route the run's track lies on
// and PATCHes runs.route_id when one passes the confidence threshold.
// Same scoring policy as web/mobile: combined endpoint offset under
// 200 m AND length ratio under 0.20. Either dimension alone produces
// false positives — a run that shares one endpoint with a route, or a
// run that's a sub-section of a longer route. The conjunction is
// trustworthy.
//
// Length comparison uses runs.distance_m (the canonical recorder
// figure) rather than a worker-side haversine of the track. The
// recorder applies movement-quality filters (sub-2m / >100m deltas
// dropped) that the worker can't replay; the stored value is closer
// to truth and matches what web/mobile use.
//
// No-ops when run.route_id is already set (the runner picked one
// at start, or a previous match auto-linked it).
func (w *Worker) maybeAutoLinkRoute(
	ctx context.Context, p MapMatchPayload, raw []TrackPoint,
) error {
	if len(raw) < 2 {
		return nil
	}
	info, err := w.Backend.ReadRunForAutoLink(ctx, p.RunID)
	if err != nil {
		return fmt.Errorf("read run for auto-link: %w", err)
	}
	if info.RouteID != "" {
		return nil
	}
	if info.DistanceM <= 0 {
		// Manual-entry run with no recorded distance, or a pathological
		// row. Nothing to compare against — bail rather than guess.
		return nil
	}
	candidates, err := w.Backend.FindMatchingRoutes(ctx, p.UserID, raw, 100, 5)
	if err != nil {
		return fmt.Errorf("find matching routes: %w", err)
	}
	if len(candidates) == 0 {
		return nil
	}
	best := candidates[0]
	lengthRatio := math.Abs(best.DistanceM-info.DistanceM) / info.DistanceM
	if best.StartOffsetM+best.EndOffsetM >= 200 || lengthRatio >= 0.20 {
		return nil
	}
	if err := w.Backend.LinkRunToRoute(ctx, p.RunID, best.ID); err != nil {
		return fmt.Errorf("link run to route: %w", err)
	}
	w.Log.Info(
		"auto-linked run to route",
		"run_id", p.RunID,
		"route_id", best.ID,
		"route_name", best.Name,
		"start_offset_m", best.StartOffsetM,
		"end_offset_m", best.EndOffsetM,
		"length_ratio", lengthRatio,
	)
	return nil
}

// isRetryableUpstreamStatus reports whether an upstream HTTP status means
// "come back later" rather than "this will never work". Shared by isTransient
// and the Strava refresh sweep so the two can't drift apart on 429.
func isRetryableUpstreamStatus(status int) bool {
	switch status {
	case http.StatusRequestTimeout, http.StatusTooEarly, http.StatusTooManyRequests:
		return true
	}
	return status >= 500 && status < 600
}

// RetryAfterError is a transient failure whose retry must wait After rather
// than Config.TransientDelay: an upstream that said when it will answer again.
// It classifies as whatever Err classifies as.
type RetryAfterError struct {
	Err   error
	After time.Duration
}

func (e *RetryAfterError) Error() string { return e.Err.Error() }
func (e *RetryAfterError) Unwrap() error { return e.Err }

// cutAnswerError is a response whose body stopped part-way. The error under
// it depends on the protocol (an HTTP/2 stream error, a net.OpError, an
// unexpected EOF), so callers match this type instead.
type cutAnswerError struct{ err error }

func (e *cutAnswerError) Error() string { return e.err.Error() }
func (e *cutAnswerError) Unwrap() error { return e.err }

// isTransient classifies an error as worth-retrying. Any request that got no
// complete answer, 5xx upstream, request timeouts, and the retry-shaped 4xx →
// defer + retry. Other 4xx, malformed payload, missing run, RLS denial →
// permanent.
//
// SMTP numbers the other way round: a 4yz reply (a throttled relay, greylisting)
// asks for the message again later and a 5yz refuses it for good.
//
// 429 in particular says "come back later", not "this will never work":
// handler_web_push and nativepush both raise it deliberately meaning retry,
// and classifying it permanent dropped the notification for good and left
// notifications.web_push_sent_at null with no job left to drive it. 408 and
// 425 are the same shape.
func isTransient(err error) bool {
	var pErr *panicError
	if errors.As(err, &pErr) {
		return false
	}
	var hErr *HTTPError
	if errors.As(err, &hErr) {
		return isRetryableUpstreamStatus(hErr.StatusCode)
	}
	var text *unansweredTextError
	if errors.As(err, &text) {
		return text.repeat
	}
	if errors.Is(err, context.DeadlineExceeded) {
		return true
	}
	var refused *credentialsRefusedError
	if errors.As(err, &refused) {
		return !refused.delivered
	}
	var unanswered *unansweredSendError
	if errors.As(err, &unanswered) {
		return true
	}
	var reply *textproto.Error
	if errors.As(err, &reply) {
		return reply.Code >= 400 && reply.Code < 500
	}
	var cut *cutAnswerError
	var netErr *net.OpError
	if errors.As(err, &cut) || errors.As(err, &netErr) {
		return true
	}
	// http.Client reports every failed exchange as a *url.Error; url.Parse uses
	// the same type for an address no retry will mend.
	var exchange *url.Error
	if errors.As(err, &exchange) && exchange.Op != "parse" {
		return true
	}
	msg := strings.ToLower(err.Error())
	for _, marker := range []string{"timeout", "connection refused", "connection reset", "no such host", "i/o timeout", "unexpected eof"} {
		if strings.Contains(msg, marker) {
			return true
		}
	}
	return false
}

func sleep(ctx context.Context, d time.Duration) {
	t := time.NewTimer(d)
	defer t.Stop()
	select {
	case <-ctx.Done():
	case <-t.C:
	}
}

func ptr[T any](v T) *T { return &v }
