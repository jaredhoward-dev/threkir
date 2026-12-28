import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:ui_kit/ui_kit.dart' show AppSpace;

import '../l10n/gen/app_localizations.dart';

/// Why a tapped Near me, Use my location or Locate found nothing, and the one
/// way on from it: a refused permission opens the app's settings, everything
/// else tries again. Every screen that calls `locateForBrowse` says it this
/// way (decisions § 3481).
class LocateProblem {
  final String message;
  final bool opensSettings;

  const LocateProblem._(this.message, {this.opensSettings = false});

  /// Never the raw exception text, which is English and names plugin
  /// internals.
  factory LocateProblem.from(AppLocalizations l10n, Object error) =>
      switch (error) {
        PermissionDeniedException() => LocateProblem._(
            l10n.locationErrorPermissionDenied,
            opensSettings: true),
        LocationServiceDisabledException() =>
          LocateProblem._(l10n.locationErrorServicesOff),
        TimeoutException() => LocateProblem._(l10n.locationErrorNoFix),
        _ => LocateProblem._(l10n.nearYouLocationUnavailable),
      };
}

/// Open settings or Try again, whichever [problem] calls for.
class LocateProblemButton extends StatelessWidget {
  final LocateProblem problem;
  final VoidCallback onRetry;

  const LocateProblemButton({
    super.key,
    required this.problem,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return problem.opensSettings
        ? TextButton(
            key: const Key('locate-open-settings'),
            onPressed: () => unawaited(Geolocator.openAppSettings()),
            child: Text(l10n.runOpenSettings),
          )
        : TextButton(
            key: const Key('locate-try-again'),
            onPressed: onRetry,
            child: Text(l10n.errorStateRetry),
          );
  }
}

/// The problem and its button for a list, a card or a filter sheet; the map
/// pages draw the same two in their own panels.
class LocateProblemNote extends StatelessWidget {
  final LocateProblem problem;
  final VoidCallback onRetry;

  const LocateProblemNote({
    super.key,
    required this.problem,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: AppSpace.xs),
        Semantics(
          liveRegion: true,
          child: Text(
            problem.message,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.error),
          ),
        ),
        LocateProblemButton(problem: problem, onRetry: onRetry),
      ],
    );
  }
}
