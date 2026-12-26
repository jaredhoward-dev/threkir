import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';

import '../backend_timeout.dart';
import '../l10n/gen/app_localizations.dart';
import '../park_courses.dart' show RunParkCourseTime;
import '../preferences.dart' show formatEffortTime;
import 'run_park_course_chips.dart';
import 'top_banner.dart';

/// A park course the phone followed in silence on a run that chose none
/// (`LiveCourseDetector.times`): the name its line shows, the board's time,
/// the `global_segments.id` the server's answer names it by, its route, and
/// whether it was run as part of a group run on the course the runner is going
/// to, which the server counts with no tap (null when the phone cannot tell).
typedef CoveredCourse = ({
  String name,
  double timeSeconds,
  String? segmentId,
  String? routeId,
  bool? groupRun,
});

/// The finished-run summary's "You also ran <course> in <time>" lines with
/// Add to board (issue #1661), for a plain run that covered a park course.
///
/// The line shows at once from [covered], offline. The claim needs the
/// server's effort, which exists only after the run uploads and is scored,
/// so once [synced] this asks whether the run is scored and then reads its
/// course times, which replace [covered]: an `unclaimed` one keeps Add to
/// board, and one the server already counts (it holds more of what makes a
/// course chosen than the phone does, a group run for one) says where it
/// stands instead. Until that answer, only a time the phone knows was no
/// group run's says "Not on the board"; any other says it is being checked,
/// and a group run's has no button. A tap before then waits for the effort
/// and claims it when it lands. A tap on a failed upload uploads again
/// ([retrySync]) before it waits. Nothing here reaches the summary's own
/// state.
class FinishedCourseClaims extends StatefulWidget {
  const FinishedCourseClaims({
    super.key,
    required this.api,
    required this.runId,
    required this.covered,
    required this.synced,
    required this.syncFailed,
    this.retrySync,
    this.pollInterval = const Duration(seconds: 3),
    this.pollAttempts = 10,
  });

  final ApiClient? api;
  final String runId;
  final List<CoveredCourse> covered;
  final bool synced;
  final bool syncFailed;

  /// Uploads the run again; throws when that fails. Null leaves a failed
  /// upload to the reads, which find a run something else uploaded since.
  final Future<void> Function()? retrySync;
  final Duration pollInterval;
  final int pollAttempts;

  @override
  State<FinishedCourseClaims> createState() => _FinishedCourseClaimsState();
}

class _FinishedCourseClaimsState extends State<FinishedCourseClaims> {
  List<RunParkCourseTime>? _server;
  final Set<String> _wanted = {};
  final Map<String, String> _errors = {};
  final Set<String> _refused = {};
  String? _claiming;
  Timer? _pollTimer;
  bool _polling = false;
  int _attempts = 0;

  bool get _canClaim => widget.api?.userId != null;

  static String _coveredId(CoveredCourse c) => c.segmentId ?? c.name;

  static String _nameOf(RunParkCourseTime t) =>
      t.courseShortName ?? t.courseName;

  /// The id a server time shares with the phone's line for the same course.
  String _serverId(RunParkCourseTime t) {
    for (final c in widget.covered) {
      final same = c.segmentId != null && t.globalSegmentId != null
          ? c.segmentId == t.globalSegmentId
          : c.name == _nameOf(t) || c.name == t.courseName;
      if (same) return _coveredId(c);
    }
    return t.globalSegmentId ?? t.courseName;
  }

  @override
  void initState() {
    super.initState();
    if (widget.synced) _startPolling();
  }

  @override
  void didUpdateWidget(FinishedCourseClaims oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.synced && !oldWidget.synced) _startPolling();
    if (widget.syncFailed && !oldWidget.syncFailed) _failWaiting();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  void _startPolling() {
    if (_polling || _server != null || !_canClaim) return;
    _polling = true;
    _attempts = 0;
    unawaited(_poll());
  }

  /// The run's course times in every state, once the server has scored it;
  /// null while it has not, and when the read failed.
  Future<List<RunParkCourseTime>?> _readTimes({bool scored = false}) async {
    final api = widget.api;
    if (api == null) return null;
    try {
      if (!scored &&
          !await api
              .fetchRunParkCoursesScored(widget.runId)
              .timeout(kBackendLoadTimeout)) {
        return null;
      }
      final rows = await api
          .fetchRunParkCourseTimes(widget.runId)
          .timeout(kBackendLoadTimeout);
      return [for (final r in rows) RunParkCourseTime.fromRow(r)];
    } catch (e) {
      debugPrint('finished course claims: read failed: $e');
      return null;
    }
  }

  Future<void> _poll() async {
    _attempts++;
    final found = await _readTimes();
    if (!mounted) return;
    if (found != null) {
      _polling = false;
      final timed = {for (final t in found) _serverId(t)};
      final claimable = {
        for (final t in found)
          if (t.unclaimed) _serverId(t),
      };
      setState(() {
        _server = found;
        for (final id in _wanted.difference(timed)) {
          _refused.add(id);
          _errors[id] = AppLocalizations.of(context).courseClaimRefused;
        }
        _wanted.retainAll(claimable);
      });
      await _claimWanted();
      return;
    }
    if (_attempts >= widget.pollAttempts) {
      _polling = false;
      _failWaiting();
      return;
    }
    _pollTimer = Timer(widget.pollInterval, () => unawaited(_poll()));
  }

  void _failWaiting() {
    if (_wanted.isEmpty || !mounted) return;
    final message = AppLocalizations.of(context).courseClaimFailed;
    setState(() {
      for (final id in _wanted) {
        _errors[id] = message;
      }
      _wanted.clear();
    });
  }

  Future<void> _claimWanted() async {
    for (final t in [...?_server]) {
      if (!mounted) return;
      if (t.unclaimed && _wanted.contains(_serverId(t))) await _claim(t);
    }
  }

  Future<void> _want(String id) async {
    setState(() {
      _errors.remove(id);
      _wanted.add(id);
    });
    if (widget.syncFailed) {
      final retry = widget.retrySync;
      if (retry != null) {
        try {
          await retry();
        } catch (e) {
          debugPrint('finished course claims: upload retry failed: $e');
          _failWaiting();
          return;
        }
        if (!mounted) return;
      }
      _startPolling();
      return;
    }
    if (widget.synced) _startPolling();
  }

  Future<void> _claim(RunParkCourseTime t) async {
    final api = widget.api;
    if (api == null || _claiming != null) return;
    final l10n = AppLocalizations.of(context);
    final id = _serverId(t);
    setState(() {
      _claiming = t.effortId;
      _wanted.remove(id);
      _errors.remove(id);
    });
    final (:state, :error, :reread) = await claimCourseTime(
      api,
      l10n,
      t.effortId,
    );
    // Where the time stands now: a claimed one may still not count, and a
    // refused one may have been added elsewhere.
    final fresh = reread ? await _readTimes(scored: true) : null;
    if (!mounted) return;
    final times = fresh ?? _server ?? const <RunParkCourseTime>[];
    setState(() {
      _claiming = null;
      if (error != null) _errors[id] = error;
      if (fresh != null) _server = fresh;
      if (state != null) {
        _server = [
          for (final s in times)
            if (s.effortId != t.effortId) s,
        ];
      }
    });
    if (state == null) return;
    showTopBanner(
      context,
      claimedCourseBanner(l10n, state, t, times, _nameOf(t)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final server = _server;
    final lines = <Widget>[
      if (server == null)
        for (final c in widget.covered)
          _line(
            id: _coveredId(c),
            name: c.name,
            seconds: c.timeSeconds,
            standing: _waitingStanding(l10n, c),
            showAdd: c.groupRun != true,
            busy: _wanted.contains(_coveredId(c)),
            onAdd: _wanted.contains(_coveredId(c))
                ? null
                : () => unawaited(_want(_coveredId(c))),
          )
      else ...[
        for (final t in server)
          if (t.unclaimed)
            _line(
              id: _serverId(t),
              name: _nameOf(t),
              seconds: t.timeSeconds.toDouble(),
              busy: _claiming == t.effortId || _wanted.contains(_serverId(t)),
              onAdd: _claiming != null ? null : () => _claim(t),
            )
          else
            Padding(
              key: Key('finished-course-standing-${_serverId(t)}'),
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                courseClaimBanner(
                  l10n,
                  t.state,
                  _nameOf(t),
                  formatEffortTime(t.timeSeconds.toDouble()),
                  counts: t.countsOnBoards,
                ),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
        for (final c in widget.covered)
          if (_refused.contains(_coveredId(c)))
            _line(
              id: _coveredId(c),
              name: c.name,
              seconds: c.timeSeconds,
              onAdd: null,
            ),
      ],
    ];
    if (lines.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const Key('finished-course-claims'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: lines,
    );
  }

  /// What a line says of its time before the server has answered; null for
  /// "Not on the board", which is certain only of a time that is no group
  /// run's or of a run with no account to upload to.
  String? _waitingStanding(AppLocalizations l10n, CoveredCourse c) {
    if (!_canClaim || c.groupRun == false) return null;
    return widget.synced
        ? l10n.courseClaimChecking
        : l10n.courseClaimCheckedAfterUpload;
  }

  Widget _line({
    required String id,
    required String name,
    required double seconds,
    required VoidCallback? onAdd,
    bool busy = false,
    bool showAdd = true,
    String? standing,
  }) {
    return Padding(
      key: Key('finished-course-claim-$id'),
      padding: const EdgeInsets.only(top: 12),
      child: CourseClaimLine(
        courseName: name,
        time: formatEffortTime(seconds),
        busy: busy,
        showAdd: _canClaim && showAdd,
        standing: standing,
        stacked: true,
        onAdd: onAdd,
        error: _errors[id],
        errorKey: Key('finished-course-claim-error-$id'),
      ),
    );
  }
}
