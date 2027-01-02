import 'dart:async';
import 'dart:math' as math;

import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show AppSpace, ProgressBar;
import 'package:wakelock_plus/wakelock_plus.dart';

import '../import_failures.dart';
import '../import_refusal.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../strava_import_service.dart';

/// The Strava import's progress, then what it did, inside its card. The
/// result stays until the runner closes it: an import can take an hour, and
/// the person who started it is not watching when it ends.
class StravaImportStatus extends StatefulWidget {
  const StravaImportStatus({
    super.key,
    required this.service,
    required this.onSeeRuns,
  });

  final StravaImportService service;
  final VoidCallback onSeeRuns;

  @override
  State<StravaImportStatus> createState() => _StravaImportStatusState();
}

class _StravaImportStatusState extends State<StravaImportStatus> {
  bool _awake = false;

  @override
  void initState() {
    super.initState();
    widget.service.addListener(_keepAwake);
    _keepAwake();
  }

  @override
  void dispose() {
    widget.service.removeListener(_keepAwake);
    _setAwake(false);
    super.dispose();
  }

  /// A phone left on this screen to finish must not sleep and stop it.
  void _keepAwake() => _setAwake(widget.service.progress.running);

  void _setAwake(bool on) {
    if (_awake == on) return;
    _awake = on;
    (on ? WakelockPlus.enable() : WakelockPlus.disable())
        .catchError((Object e) => debugPrint('import wakelock: $e'));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.service.resultChanges,
        builder: (context, _) {
          final p = widget.service.progress;
          return switch (p.phase) {
            StravaImportPhase.idle => const SizedBox.shrink(),
            StravaImportPhase.done ||
            StravaImportPhase.failed =>
              _result(context, p),
            _ => _running(context, p),
          };
        },
      );

  Widget _running(BuildContext context, StravaImportProgress p) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final toUpload = widget.service.toUpload;
    final uploaded = (p.added - toUpload).clamp(0, p.added);
    final (text, value) = switch (p.phase) {
      StravaImportPhase.reading => (
          l10n.importStravaReading(p.nextRow, p.rows, p.added),
          p.rows == 0 ? null : p.nextRow / p.rows,
        ),
      StravaImportPhase.uploading => (
          l10n.importStravaUploading(uploaded, p.added),
          p.added == 0 ? null : uploaded / p.added,
        ),
      _ => (l10n.importStatusReadingExport, null),
    };
    return Padding(
      key: const Key('strava-import-running'),
      padding: const EdgeInsets.only(top: AppSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text),
          if (value != null) ...[
            const SizedBox(height: AppSpace.sm),
            ProgressBar(value: value),
          ],
          const SizedBox(height: AppSpace.sm),
          Text(l10n.importStravaCanLeave, style: _quiet(theme)),
        ],
      ),
    );
  }

  Widget _result(BuildContext context, StravaImportProgress p) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    final failed = p.phase == StravaImportPhase.failed;
    final error = p.error;
    final first = p.firstRun;
    final last = p.lastRun;
    final photos = p.photos;
    final inTrash = widget.service.inTrash;
    final added = math.max(0, p.added - inTrash);
    final toUpload = widget.service.toUpload;
    final unreadable = widget.service.unreadableMaps;
    final unfit = widget.service.unfitMaps;
    final shared = widget.service.sharedMaps;
    final tooLarge = widget.service.tooLargeMaps;
    final missing = widget.service.missingMaps.total;
    final missingPhotos = widget.service.missingPhotos;
    final photosHeld = widget.service.photosHeldByMap;
    final lines = <String>[
      if (first != null && last != null)
        l10n.importResultDates(formatDateMed(first.toLocal(), tag),
            formatDateMed(last.toLocal(), tag)),
      if (p.alreadyHere > 0) l10n.importResultAlreadyHere(p.alreadyHere),
      if (inTrash > 0) l10n.recentlyDeletedRunsNotAdded(inTrash),
      if (p.filledMaps > 0) l10n.importResultFilledMaps(p.filledMaps),
      if (p.shownMaps > 0) l10n.importResultShownMaps(p.shownMaps),
      if (p.filledPhotos > 0) l10n.importResultFilledPhotos(p.filledPhotos),
      if (p.leftOutTotal > 0) l10n.importResultLeftOut(_kinds(l10n, p.leftOut)),
      if (photos > 0) l10n.importResultPhotos(photos),
      if (missingPhotos > 0) l10n.importResultMissingPhotos(missingPhotos),
      if (photosHeld > 0)
        l10n.importResultPhotosHeld(photosHeld, l10n.runDetailBlockedDropTrack),
      if (toUpload > 0) l10n.importResultToUpload(toUpload),
      if (added > 0) l10n.importResultPrivate,
    ];
    return Padding(
      key: const Key('strava-import-result'),
      padding: const EdgeInsets.only(top: AppSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  failed ? Icons.error_outline : Icons.check_circle,
                  size: 20,
                  color: failed
                      ? theme.colorScheme.error
                      : theme.colorScheme.primary,
                ),
                const SizedBox(width: AppSpace.sm),
                Expanded(
                  child: Text(
                    !failed
                        ? l10n.importResultAdded(added)
                        : error is ImportRefused
                            ? l10n.importStravaFailed(
                                importErrorText(l10n, error))
                            : l10n.importStravaStopped,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
          ),
          if (failed && added > 0) ...[
            const SizedBox(height: AppSpace.sm),
            Text(l10n.importResultAdded(added)),
          ],
          for (final line in lines) ...[
            const SizedBox(height: AppSpace.sm),
            Text(line, style: _quiet(theme)),
          ],
          if (missing > 0) ...[
            const SizedBox(height: AppSpace.sm),
            Text(
              l10n.importResultMissingMaps(missing),
              key: const Key('strava-import-missing-maps'),
              style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
            ),
          ],
          if (unreadable.isNotEmpty)
            ..._mapless(
                l10n,
                theme,
                tag,
                unreadable,
                l10n.importResultUnreadableMaps(unreadable.total),
                const Key('strava-import-unreadable-maps')),
          if (unfit.isNotEmpty)
            ..._mapless(
                l10n,
                theme,
                tag,
                unfit,
                l10n.importResultUnfitMaps(unfit.total),
                const Key('strava-import-unfit-maps')),
          if (shared.isNotEmpty)
            ..._mapless(
                l10n,
                theme,
                tag,
                shared,
                l10n.importResultSharedMaps(shared.total),
                const Key('strava-import-shared-maps')),
          if (tooLarge.isNotEmpty)
            ..._mapless(
                l10n,
                theme,
                tag,
                tooLarge,
                l10n.importResultTooLargeMaps(tooLarge.total),
                const Key('strava-import-too-large-maps')),
          const SizedBox(height: AppSpace.sm),
          Wrap(
            spacing: AppSpace.sm,
            children: [
              if (added + p.alreadyHere > 0)
                FilledButton.tonal(
                  onPressed: widget.onSeeRuns,
                  child: Text(l10n.importResultSeeRuns),
                ),
              TextButton(
                onPressed: () => unawaited(widget.service.dismiss()),
                child: Text(l10n.importResultClose),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// The runs are here, so this is not in the failure report: it names the
  /// ones whose map the archive could not give (decisions § 3239), was not
  /// theirs (§ 3657), or the account cannot hold (§ 3388).
  static List<Widget> _mapless(AppLocalizations l10n, ThemeData theme,
      String tag, ImportFailureLog log, String text, Key key) {
    String day(String? iso) {
      final parsed = iso == null ? null : DateTime.tryParse(iso);
      return parsed == null
          ? l10n.importFailuresNoDate
          : formatDateMed(parsed, tag);
    }

    return [
      const SizedBox(height: AppSpace.sm),
      Text(
        text,
        key: key,
        style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
      ),
      if (log.items.isNotEmpty)
        ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          expandedAlignment: Alignment.centerLeft,
          title: Text(l10n.importResultUnreadableMapsShow,
              style: theme.textTheme.bodyMedium),
          children: [
            for (final f in log.items)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpace.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(f.name, style: theme.textTheme.bodyMedium),
                    Text(day(f.startedAt), style: _quiet(theme)),
                  ],
                ),
              ),
            if (log.truncated > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpace.sm),
                child: Text(l10n.importResultUnreadableMapsMore(log.truncated),
                    style: _quiet(theme)),
              ),
          ],
        ),
    ];
  }

  static TextStyle? _quiet(ThemeData theme) =>
      theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
        height: 1.4,
      );

  static String _kinds(
          AppLocalizations l10n, Map<StravaLeftOutKind, int> leftOut) =>
      [
        for (final kind in StravaLeftOutKind.values)
          if (leftOut[kind] case final n?)
            switch (kind) {
              StravaLeftOutKind.ride => l10n.importLeftOutRide(n),
              StravaLeftOutKind.swim => l10n.importLeftOutSwim(n),
              StravaLeftOutKind.gym => l10n.importLeftOutGym(n),
              StravaLeftOutKind.yoga => l10n.importLeftOutYoga(n),
              StravaLeftOutKind.snow => l10n.importLeftOutSnow(n),
              StravaLeftOutKind.water => l10n.importLeftOutWater(n),
              StravaLeftOutKind.other => l10n.importLeftOutOther(n),
            },
      ].join(l10n.localeName == 'ja' ? '、' : ', ');
}
