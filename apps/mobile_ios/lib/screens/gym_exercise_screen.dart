import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppSemanticColors,
        AppSpace,
        EmptyState,
        ListCard,
        ListSkeleton,
        PageHeader,
        PageState,
        ProgressBar,
        PushedPage;

import '../backend_timeout.dart';
import '../exercise_history.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../local_gym_store.dart';
import '../metrics.dart';
import '../preferences.dart';
import '../widgets/error_state.dart';
import '../widgets/metric_label.dart';
import '../widgets/single_flight.dart';
import '../widgets/top_banner.dart';
import 'gym_detail_screen.dart';
import 'gym_screen.dart' show gymFullSetHistory;
import '../screen_names.dart';

/// Per-exercise progression over time — mobile mirror of web `/gym/exercise`.
/// Headline latest est-1RM + delta vs the first session, then a most-recent
/// -first session list with an e1RM-relative bar and a new-e1RM PR badge.
class GymExerciseScreen extends StatefulWidget {
  final ApiClient? api;
  final LocalGymStore store;
  final String exerciseName;

  const GymExerciseScreen({
    super.key,
    required this.api,
    required this.store,
    required this.exerciseName,
  });

  @override
  State<GymExerciseScreen> createState() => _GymExerciseScreenState();
}

class _GymExerciseScreenState extends State<GymExerciseScreen> {
  @override
  void initState() {
    super.initState();
    widget.store.addListener(_onStoreChange);
    widget.store.ensureOlderSets(widget.api);
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStoreChange);
    super.dispose();
  }

  void _onStoreChange() {
    if (!mounted) return;
    widget.store.keepOlderSets(widget.api);
    setState(() {});
  }

  void _retryOlder() => widget.store.retryOlderSets(widget.api);

  final _open = SingleFlight();
  String? _opening;

  /// A session from behind the newest page is not on this phone yet, so it is
  /// read first.
  Future<void> _openWorkout(String workoutId) => _open.openOnce(() async {
    if (widget.store.byId(workoutId) == null) {
      final there = await _fetchWorkout(workoutId);
      if (!mounted || there == null) return;
      if (!there) {
        showTopBanner(context, AppLocalizations.of(context).gymWorkoutGone);
        return;
      }
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.gymWorkout.settings,
        builder: (_) => GymDetailScreen(
          api: widget.api,
          store: widget.store,
          workoutId: workoutId,
        ),
      ),
    );
  });

  /// Whether the server has the workout; null when it was not opened, said
  /// here if that was a failure.
  Future<bool?> _fetchWorkout(String workoutId) async {
    final api = widget.api;
    final reader = api?.userId;
    setState(() => _opening = workoutId);
    try {
      if (api == null || reader == null) throw StateError('signed out');
      return await widget.store
          .pullOne(api, workoutId, mayWrite: () => api.userId == reader)
          .timeout(kBackendLoadTimeout);
    } catch (e) {
      debugPrint('gym_exercise_screen: reading the workout failed: $e');
      if (mounted) {
        showTopBanner(
            context, AppLocalizations.of(context).gymWorkoutOpenFailed);
      }
      return null;
    } finally {
      if (mounted) setState(() => _opening = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final progress =
        exerciseProgress(gymFullSetHistory(widget.store), widget.exerciseName);
    final title = progress?.exerciseName ?? widget.exerciseName;
    return PushedPage(
      title: title,
      body: widget.store.olderSetsMissing && !widget.store.olderSetsFailed
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: [
                PageHeader(
                  title: title,
                  padding: const EdgeInsets.only(bottom: AppSpace.sm),
                ),
                ListSkeleton.section(
                    label: l10n.commonLoading, hasLeading: false),
              ],
            )
          : progress == null
          ? PageState(
              title: title,
              child: widget.store.olderSetsFailed
                  ? AppErrorState(
                      message: l10n.gymExerciseLoadError, onRetry: _retryOlder)
                  : EmptyState(
                      icon: Icons.fitness_center,
                      title: l10n.gymExerciseEmpty,
                    ))
          : _body(progress, title, theme, l10n),
    );
  }

  Widget _body(ExerciseProgress p, String title, ThemeData theme,
      AppLocalizations l10n) {
    final tag = localeToTag(Localizations.localeOf(context));
    // Most-recent first (sessions come oldest-first).
    final reversed = p.sessions.reversed.toList();
    // Without the older sessions each row still says what was lifted that day;
    // the count, the change since the first and the badges would be guesses.
    final complete = !widget.store.olderSetsMissing;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        PageHeader(
          title: title,
          padding: const EdgeInsets.only(bottom: AppSpace.sm),
        ),
        if (widget.store.olderSetsFailed)
          AppErrorState.inline(
              message: l10n.gymOlderLoadFailed, onRetry: _retryOlder),
        if (complete) _headline(p, theme, l10n),
        const SizedBox(height: 16),
        for (final s in reversed)
          _sessionRow(s, p, tag, theme, l10n, complete: complete),
      ],
    );
  }

  Widget _headline(ExerciseProgress p, ThemeData theme, AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 4,
          children: [
            if (p.latestEst1RmKg != null) ...[
              Text(
                WeightFormat.format(p.latestEst1RmKg, activeWeightUnit),
                style: theme.textTheme.headlineMedium?.copyWith(
                  color: AppSemanticColors.ofTheme(theme).primaryText,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                metricText(l10n, Metric.e1rm, variant: 'best').toUpperCase(),
                style: theme.textTheme.labelSmall
                    ?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      letterSpacing: 0.8,
                    ),
              ),
              const MetricInfoButton(metric: Metric.e1rm),
            ],
            if (p.est1RmDeltaKg != null) _deltaChip(p.est1RmDeltaKg!, theme, l10n),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          l10n.gymRecordsSessions(p.sessions.length),
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _deltaChip(double delta, ThemeData theme, AppLocalizations l10n) {
    final mag = WeightFormat.format(delta.abs(), activeWeightUnit);
    final String text;
    final IconData icon;
    final Color color;
    if (delta == 0) {
      text = l10n.gymSinceFirstFlat;
      icon = Icons.trending_flat;
      color = theme.colorScheme.onSurfaceVariant;
    } else if (delta > 0) {
      text = l10n.gymSinceFirstUp(mag);
      icon = Icons.trending_up;
      color = AppSemanticColors.ofTheme(theme).success;
    } else {
      text = l10n.gymSinceFirstDown(mag);
      icon = Icons.trending_down;
      color = theme.colorScheme.onSurfaceVariant;
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 2),
        // Flexible: at 320 dp and 2x the change since the first session ran
        // past the header's edge.
        Flexible(
          child: Text(
            text,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: color, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }

  Widget _sessionRow(
    ExerciseSession s,
    ExerciseProgress p,
    String tag,
    ThemeData theme,
    AppLocalizations l10n, {
    required bool complete,
  }) {
    final dt = DateTime.tryParse(s.startedAt);
    final dateText = dt == null ? s.startedAt : formatDateMed(dt.toLocal(), tag);
    return ListCard(
      margin: const EdgeInsets.only(bottom: AppSpace.sm),
      dense: true,
      onTap: () => _openWorkout(s.workoutId),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          dateText,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (complete && s.isWeightPr) _prBadge(theme, l10n.gymPrWeight),
                        if (complete && s.isEst1RmPr)
                          _prBadge(theme,
                              metricText(l10n, Metric.e1rm, variant: 'best')),
                        if (_opening == s.workoutId)
                          SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2,
                                semanticsLabel: l10n.commonLoading),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Flexible: at 320 dp and 2x the top set beside the date
                  // and badges ran past the card's edge.
                  Flexible(
                    child: Text(
                      _topSetLine(s),
                      textAlign: TextAlign.end,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              if (s.bestEst1RmKg != null) ...[
                const SizedBox(height: 8),
                if (complete) ...[
                  ProgressBar(value: _barFraction(s, p)),
                  const SizedBox(height: 6),
                ],
                Wrap(
                  spacing: 16,
                  children: [
                    Text(
                      '${WeightFormat.format(s.bestEst1RmKg, activeWeightUnit)} '
                      '${metricText(l10n, Metric.e1rm, variant: 'best')}',
                      style: theme.textTheme.bodySmall,
                    ),
                    if (s.volumeKg > 0)
                      Text(
                        '${WeightFormat.format(s.volumeKg, activeWeightUnit)} ${l10n.gymVolumeLabel}',
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                ),
              ],
            ],
          ),
    );
  }

  Widget _prBadge(ThemeData theme, String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: theme.colorScheme.primary,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onPrimary,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
          ),
        ),
      );

  /// Bar fraction: each session's e1rm relative to the best, so the visual
  /// climbs toward 1 at the PR session. Floors at 0.04 like the web bar.
  double _barFraction(ExerciseSession s, ExerciseProgress p) {
    final best = p.bestEst1RmKg;
    if (best == null || best <= 0 || s.bestEst1RmKg == null) return 0;
    final pct = (s.bestEst1RmKg! / best * 100).round();
    final clamped = pct < 4 ? 4 : pct;
    return clamped / 100;
  }

  String _topSetLine(ExerciseSession s) {
    final w = WeightFormat.format(s.topWeightKg, activeWeightUnit);
    return s.topWeightReps != null ? '$w × ${_numStr(s.topWeightReps!)}' : w;
  }

  static String _numStr(num v) {
    if (v is int) return v.toString();
    if (v == v.roundToDouble()) return v.toInt().toString();
    return v.toString();
  }
}
