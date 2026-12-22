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
/// (`LiveCourseDetector.times`), by the name the board knows it by.
typedef CoveredCourse = ({String name, double timeSeconds});

/// The finished-run summary's "You also ran <course> in <time>" lines with
/// Add to board (issue #1661), for a plain run that covered a park course.
///
/// The line shows at once from [covered], offline. The claim needs the
/// server's effort, which exists only after the run uploads and is scored,
/// so once [synced] this asks whether the run is scored and then reads its
/// unclaimed times, which replace [covered]. A tap before then waits for
/// the effort and claims it when it lands; when the upload failed or the
/// score never arrives, the tap fails in words and the time stays claimable
/// from the run's page. Nothing here reaches the summary's own state.
class FinishedCourseClaims extends StatefulWidget {
  const FinishedCourseClaims({
    super.key,
    required this.api,
    required this.runId,
    required this.covered,
    required this.synced,
    required this.syncFailed,
    this.pollInterval = const Duration(seconds: 3),
    this.pollAttempts = 10,
  });

  final ApiClient? api;
  final String runId;
  final List<CoveredCourse> covered;
  final bool synced;
  final bool syncFailed;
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

  Future<void> _poll() async {
    final api = widget.api;
    if (api == null) return;
    _attempts++;
    List<RunParkCourseTime>? found;
    try {
      final scored = await api
          .fetchRunParkCoursesScored(widget.runId)
          .timeout(kBackendLoadTimeout);
      if (scored) {
        final rows = await api
            .fetchRunParkCourseTimes(widget.runId)
            .timeout(kBackendLoadTimeout);
        found = [
          for (final r in rows)
            if (RunParkCourseTime.fromRow(r) case final t when t.unclaimed) t,
        ];
      }
    } catch (e) {
      debugPrint('finished course claims: read failed: $e');
    }
    if (!mounted) return;
    if (found != null) {
      _polling = false;
      final names = {for (final t in found) t.courseName};
      setState(() {
        _server = found;
        for (final name in _wanted.difference(names)) {
          _refused.add(name);
          _errors[name] = AppLocalizations.of(context).courseClaimRefused;
        }
        _wanted.retainAll(names);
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
      for (final name in _wanted) {
        _errors[name] = message;
      }
      _wanted.clear();
    });
  }

  Future<void> _claimWanted() async {
    for (final t in [...?_server]) {
      if (!mounted) return;
      if (_wanted.contains(t.courseName)) await _claim(t);
    }
  }

  void _want(String name) {
    if (widget.syncFailed) {
      setState(
        () => _errors[name] = AppLocalizations.of(context).courseClaimFailed,
      );
      return;
    }
    setState(() {
      _errors.remove(name);
      _wanted.add(name);
    });
    if (widget.synced) _startPolling();
  }

  Future<void> _claim(RunParkCourseTime t) async {
    final api = widget.api;
    if (api == null || _claiming != null) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _claiming = t.effortId;
      _wanted.remove(t.courseName);
      _errors.remove(t.courseName);
    });
    final (:state, :error, reread: _) = await claimCourseTime(
      api,
      l10n,
      t.effortId,
    );
    if (!mounted) return;
    setState(() {
      _claiming = null;
      if (error != null) _errors[t.courseName] = error;
      if (state != null) {
        _server = [
          for (final s in _server ?? const <RunParkCourseTime>[])
            if (s.effortId != t.effortId) s,
        ];
      }
    });
    if (state == null) return;
    showTopBanner(
      context,
      courseClaimBanner(
        l10n,
        state,
        t.courseName,
        formatEffortTime(t.timeSeconds.toDouble()),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final server = _server;
    final lines = <Widget>[
      if (server == null)
        for (final c in widget.covered)
          _line(
            name: c.name,
            seconds: c.timeSeconds,
            busy: _wanted.contains(c.name),
            onAdd: _wanted.contains(c.name) ? null : () => _want(c.name),
          )
      else ...[
        for (final t in server)
          _line(
            name: t.courseName,
            seconds: t.timeSeconds.toDouble(),
            busy: _claiming == t.effortId || _wanted.contains(t.courseName),
            onAdd: _claiming != null ? null : () => _claim(t),
          ),
        for (final c in widget.covered)
          if (_refused.contains(c.name))
            _line(name: c.name, seconds: c.timeSeconds, onAdd: null),
      ],
    ];
    if (lines.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const Key('finished-course-claims'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: lines,
    );
  }

  Widget _line({
    required String name,
    required double seconds,
    required VoidCallback? onAdd,
    bool busy = false,
  }) {
    return Padding(
      key: Key('finished-course-claim-$name'),
      padding: const EdgeInsets.only(top: 12),
      child: CourseClaimLine(
        courseName: name,
        time: formatEffortTime(seconds),
        busy: busy,
        showAdd: _canClaim,
        stacked: true,
        onAdd: onAdd,
        error: _errors[name],
        errorKey: Key('finished-course-claim-error-$name'),
      ),
    );
  }
}
