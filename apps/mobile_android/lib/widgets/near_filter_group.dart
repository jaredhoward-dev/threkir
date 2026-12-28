import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show FilterSheetGroup;

import '../l10n/gen/app_localizations.dart';
import 'locate_problem.dart';

/// The Near group that opens the Filters sheet of the Events tab and of
/// Races & courses: Anywhere and Near me over a place field. Near me is the
/// one control in either sheet that may raise the system's location prompt
/// (decisions § 3481).
class NearFilterGroup extends StatelessWidget {
  /// Starts the keys of the controls: `<prefix>-near-me` and so on.
  final String keyPrefix;
  final bool anywhere;
  final bool nearMe;
  final bool locating;
  final LocateProblem? locateProblem;
  final TextEditingController placeController;
  final String placeLabel;

  /// Why the typed place filters nothing.
  final String? placeError;
  final VoidCallback onAnywhere;
  final VoidCallback onNearMe;
  final ValueChanged<String>? onPlaceChanged;
  final ValueChanged<String>? onPlaceSubmitted;

  const NearFilterGroup({
    super.key,
    required this.keyPrefix,
    required this.anywhere,
    required this.nearMe,
    required this.locating,
    required this.locateProblem,
    required this.placeController,
    required this.placeLabel,
    required this.placeError,
    required this.onAnywhere,
    required this.onNearMe,
    this.onPlaceChanged,
    this.onPlaceSubmitted,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FilterSheetGroup(
          title: l10n.discoverNearLabel,
          chips: [
            ChoiceChip(
              key: Key('$keyPrefix-near-anywhere'),
              label: Text(l10n.discoverNearAnywhere),
              selected: anywhere,
              onSelected: (_) => onAnywhere(),
            ),
            ChoiceChip(
              key: Key('$keyPrefix-near-me'),
              label: Text(l10n.discoverNearMe),
              selected: nearMe,
              onSelected: locating ? null : (_) => onNearMe(),
            ),
          ],
        ),
        TextField(
          key: Key('$keyPrefix-near-place'),
          controller: placeController,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.place),
            labelText: placeLabel,
            isDense: true,
            errorText: placeError,
            errorMaxLines: 5,
          ),
          onChanged: onPlaceChanged,
          onSubmitted: onPlaceSubmitted,
        ),
        if (locateProblem case final problem?)
          LocateProblemNote(
            key: Key('$keyPrefix-near-problem'),
            problem: problem,
            onRetry: onNearMe,
          ),
        const SizedBox(height: 16),
      ],
    );
  }
}
