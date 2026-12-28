import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:ui_kit/ui_kit.dart'
    show AppSpace, FieldColumn, ListCard, SectionHeader;

import '../gym_prs.dart' show namesAnExercise, normaliseExerciseName;
import '../l10n/locale_support.dart';
import '../l10n/number_format.dart';
import '../l10n/gen/app_localizations.dart';
import 'char_limit_counter.dart';
import 'entry_field_grid.dart';
import '../metrics.dart';
import '../local_routine_store.dart';
import '../offline_sync_store.dart' show AccountMark;
import '../preferences.dart';
import '../routine_edit.dart';
import 'full_screen_form.dart';
import 'metric_label.dart';
import '../screen_names.dart';

/// Open the routine builder as a fullscreen dialog. Pass [seedExercises] /
/// [seedTitle] to prefill it (e.g. the output of `routineFromWorkout` for a
/// "Save as routine" promotion). Resolves the created routine's id when saved,
/// null when the user backed out.
///
/// With [existing] it edits that routine, whose author the caller has checked,
/// and resolves its id. [onSaveUnfinished], when a session of the routine is
/// still open, keeps its [unfinishedSets] as they are and answers whether that
/// worked; the form offers it first.
///
/// Flutter twin of web `RoutineEditor.svelte`: a free-text exercise name with
/// history autocomplete, a per-exercise modality picker that swaps the target
/// field, a superset toggle that brackets adjacent exercises into a group, a
/// progression scheme + params selector, and per-set set-type + rest. Writes
/// through [LocalRoutineStore] so building a routine works offline.
Future<String?> showRoutineBuilderSheet({
  required BuildContext context,
  required LocalRoutineStore store,
  List<RoutineSeedExercise>? seedExercises,
  String seedTitle = '',
  List<String> suggestions = const [],
  StoredRoutine? existing,
  int unfinishedSets = 0,
  Future<bool> Function()? onSaveUnfinished,
}) {
  final l10n = AppLocalizations.of(context);
  final formKey = GlobalKey<_RoutineBuilderSheetState>();
  return showFullScreenForm<String>(
    context,
    name: ScreenName.routineForm,
    title: existing == null
        ? l10n.gymRoutineEditorNewTitle
        : l10n.gymRoutineEditorEditTitle,
    isDirty: () => formKey.currentState?.isDirty ?? false,
    isBusy: () => formKey.currentState?.isBusy ?? false,
    builder: (ctx) => RoutineBuilderSheet(
      key: formKey,
      store: store,
      seedExercises: seedExercises,
      seedTitle: seedTitle,
      suggestions: suggestions,
      existing: existing,
      unfinishedSets: unfinishedSets,
      onSaveUnfinished: onSaveUnfinished,
    ),
  );
}

/// One prefilled exercise block for the builder. Weight is kept as canonical
/// kg; the builder formats it into the display unit for the entry field. Reps
/// / RPE arrive as display strings (mirrors web `PrefillExercise`).
class RoutineSeedExercise {
  RoutineSeedExercise({required this.name, required this.sets});
  final String name;
  final List<RoutineSeedSet> sets;
}

class RoutineSeedSet {
  RoutineSeedSet({this.reps = '', this.weightKg, this.rpe = ''});
  final String reps;
  final double? weightKg;
  final String rpe;
}

const _setTypes = <String>[
  'warmup',
  'working',
  'dropset',
  'amrap',
  'failure',
  'backoff',
];
const _modalities = <String>[
  'weight_reps',
  'time',
  'distance',
  'bodyweight_reps',
];
const _schemes = <String>[
  'none',
  'linear',
  'double_progression',
  'five_by_five',
  'percent_cycle',
  'rpe_autoreg',
];

class RoutineBuilderSheet extends StatefulWidget {
  final LocalRoutineStore store;
  final List<RoutineSeedExercise>? seedExercises;
  final String seedTitle;
  final List<String> suggestions;
  final StoredRoutine? existing;
  final int unfinishedSets;
  final Future<bool> Function()? onSaveUnfinished;
  const RoutineBuilderSheet({
    super.key,
    required this.store,
    this.seedExercises,
    this.seedTitle = '',
    this.suggestions = const [],
    this.existing,
    this.unfinishedSets = 0,
    this.onSaveUnfinished,
  });

  @override
  State<RoutineBuilderSheet> createState() => _RoutineBuilderSheetState();
}

class _RoutineBuilderSheetState extends State<RoutineBuilderSheet> {
  late final TextEditingController _titleCtl;
  late final TextEditingController _notesCtl;
  late List<_EditExercise> _exercises;
  // Per-field validation state (sign_up_screen idiom): the title error
  // renders on the title field, a missing exercise name on
  // the empty name fields. _error stays for save
  // FAILURES only.
  String? _titleError;
  RoutineProblem? _problem;
  String? _error;
  bool _saving = false;
  late final AccountMark _mark;
  late bool _unfinished = widget.onSaveUnfinished != null;

  static final _weight = RoutineWeightFormat(
    show: (kg) => kg == null
        ? ''
        : _displayStr(WeightFormat.toDisplay(kg, activeWeightUnit)),
    parse: (raw) => WeightFormat.parseToKg(raw, activeWeightUnit),
  );

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _mark = widget.store.accountMark();
    _titleCtl =
        TextEditingController(text: existing?.title ?? widget.seedTitle);
    _notesCtl = TextEditingController(text: existing?.notes);
    _exercises = existing == null
        ? _initExercises(widget.seedExercises)
        : [
            for (final ex in editExercisesFrom(existing.exercises, _weight))
              _EditExercise.from(ex),
          ];
    _initialSnapshot = _snapshot();
  }

  late final String _initialSnapshot;

  // Fires on anything typed, and reads clean again once it is typed back.
  String _snapshot() => [
        _titleCtl.text,
        _notesCtl.text,
        exercisesSnapshot([for (final ex in _exercises) ex.toEdit()]),
      ].join('\u0004');

  /// A save in flight; the form cannot be closed until it lands.
  bool get isBusy => _saving;

  bool get isDirty => _snapshot() != _initialSnapshot;

  List<_EditExercise> _initExercises(List<RoutineSeedExercise>? src) {
    if (src == null || src.isEmpty) return [_EditExercise()];
    return [
      for (final ex in src)
        _EditExercise(
          name: ex.name,
          sets: ex.sets.isEmpty
              ? null
              : [
                  for (final s in ex.sets)
                    _EditSet(
                      reps: s.reps,
                      // Canonical kg -> display unit for the entry field.
                      weight: _weight.show(s.weightKg),
                    ),
                ],
        ),
    ];
  }

  @override
  void dispose() {
    _titleCtl.dispose();
    _notesCtl.dispose();
    for (final ex in _exercises) {
      ex.dispose();
    }
    super.dispose();
  }

  void _addExercise() => setState(() => _exercises.add(_EditExercise()));

  void _removeExercise(int i) {
    setState(() {
      _exercises.removeAt(i).dispose();
      if (_exercises.isEmpty) _exercises.add(_EditExercise());
    });
  }

  void _moveExercise(int from, int to) {
    setState(() => _exercises = moveExercise(_exercises, from, to));
    SemanticsService.sendAnnouncement(
      View.of(context),
      AppLocalizations.of(context)
          .gymRoutineEditorMoved(to + 1, _exercises.length),
      Directionality.of(context),
    );
  }

  Future<void> _saveUnfinished() async {
    setState(() => _saving = true);
    final kept = await widget.onSaveUnfinished!();
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (kept) _unfinished = false;
    });
  }

  void _addSet(_EditExercise ex) => setState(() => ex.sets.add(_EditSet()));

  void _removeSet(_EditExercise ex, int si) {
    setState(() {
      ex.sets.removeAt(si).dispose();
      if (ex.sets.isEmpty) ex.sets.add(_EditSet());
    });
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final title = _titleCtl.text.trim();
    final form = [for (final ex in _exercises) ex.toEdit()];
    // Validate both in one pass so each invalid field is flagged inline
    // at once (sign_up_screen idiom).
    setState(() {
      _titleError = title.isEmpty ? l10n.gymRoutineEditorNeedTitle : null;
      _problem = routineProblem(form);
      _error = _problem == RoutineProblem.repsRange
          ? l10n.gymRoutineEditorRepsRange
          : null;
    });
    if (title.isEmpty || _problem != null) return;
    final existing = widget.existing;
    // Saving an untouched form would move the routine's version under every
    // other open copy for no change.
    if (existing != null && !isDirty) {
      Navigator.pop(context);
      return;
    }
    if (refuseTooLong(context,
        [_titleCtl, _notesCtl, for (final ex in _exercises) ex.name])) {
      return;
    }
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      final notes = _notesCtl.text.trim();
      final exercises = buildRoutineExercises(form, _weight);
      final stored = existing == null
          ? await widget.store.createLocal(
              mark: _mark,
              title: title,
              notes: notes.isEmpty ? null : notes,
              exercises: exercises,
            )
          : await widget.store.updateLocal(
              existing,
              mark: _mark,
              title: title,
              notes: notes.isEmpty ? null : notes,
              exercises: exercises,
            );
      if (stored == null) throw StateError('the routine is being deleted');
      if (mounted) Navigator.pop(context, stored.id);
    } catch (e) {
      debugPrint('routine_builder_sheet: save failed: $e');
      if (mounted) {
        setState(() {
          _error = l10n.gymRoutineSaveFailed;
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);

    return FullScreenFormBody(
      save: EditorSave(
        label: l10n.gymRoutineEditorSave,
        busy: _saving,
        onPressed: _save,
      ),
      children: [
        if (widget.existing case final existing?) ...[
          if (_unfinished) ...[
            _unfinishedCard(theme, l10n),
            const SizedBox(height: 16),
          ],
          Text(
            [
              l10n.gymRoutineEditorLoggedKept,
              if (existing.clubId != null || existing.isPublicTemplate)
                l10n.gymRoutineEditorSharedNote,
            ].join(' '),
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
        ],
        SectionHeader(label: l10n.gymRoutineEditorTitleLabel),
        const SizedBox(height: 8),
        TextField(
          controller: _titleCtl,
          buildCounter: charLimitCounter(_titleCtl, 120, onlyOver: true),
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            hintText: l10n.gymRoutineEditorTitlePlaceholder,
            errorText: _titleError,
          ),
          onChanged: (_) {
            if (_titleError != null) setState(() => _titleError = null);
          },
        ),
        const SizedBox(height: 20),
        for (var i = 0; i < _exercises.length; i++)
          _exerciseCard(_exercises[i], i, theme, l10n),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _addExercise,
            icon: const Icon(Icons.add),
            label: Text(l10n.gymEditorAddExercise),
          ),
        ),
        const SizedBox(height: 12),
        SectionHeader(label: l10n.gymRoutineEditorNotesLabel),
        const SizedBox(height: 8),
        // semantics-children: names a field that shows no label or hint of its own
        Semantics(
          label: l10n.gymRoutineEditorNotesLabel,
          child: TextField(
            controller: _notesCtl,
            buildCounter: charLimitCounter(_notesCtl, 1000, onlyOver: true),
            maxLines: 2,
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.error),
          ),
        ],
      ],
    );
  }

  Widget _unfinishedCard(ThemeData theme, AppLocalizations l10n) => ListCard(
        margin: EdgeInsets.zero,
        dense: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.gymRoutineEditorUnfinished(widget.unfinishedSets),
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _saving ? null : _saveUnfinished,
              child: Text(l10n.gymDraftSave),
            ),
          ],
        ),
      );

  String _setTypeLabel(String s, AppLocalizations l10n) {
    switch (s) {
      case 'warmup':
        return l10n.gymRoutineSetTypeWarmup;
      case 'working':
        return l10n.gymRoutineSetTypeWorking;
      case 'dropset':
        return l10n.gymRoutineSetTypeDropset;
      case 'amrap':
        return l10n.gymRoutineSetTypeAmrap;
      case 'failure':
        return l10n.gymRoutineSetTypeFailure;
      case 'backoff':
        return l10n.gymRoutineSetTypeBackoff;
    }
    return s;
  }

  String _modalityLabel(String m, AppLocalizations l10n) {
    switch (m) {
      case 'weight_reps':
        return l10n.gymRoutineModalityWeightReps;
      case 'time':
        return l10n.gymRoutineModalityTime;
      case 'distance':
        return l10n.gymRoutineModalityDistance;
      case 'bodyweight_reps':
        return l10n.gymRoutineModalityBodyweightReps;
    }
    return m;
  }

  String _schemeLabel(String s, AppLocalizations l10n) {
    switch (s) {
      case 'none':
        return l10n.gymRoutineProgressionNone;
      case 'linear':
        return l10n.gymRoutineProgressionLinear;
      case 'double_progression':
        return l10n.gymRoutineProgressionDoubleProgression;
      case 'five_by_five':
        return l10n.gymRoutineProgressionFiveByFive;
      case 'percent_cycle':
        return l10n.gymRoutineProgressionPercentCycle;
      case 'rpe_autoreg':
        return l10n.gymRoutineProgressionRpeAutoreg;
    }
    return s;
  }

  Widget _exerciseCard(
      _EditExercise ex, int i, ThemeData theme, AppLocalizations l10n) {
    final isRep =
        ex.modality == 'weight_reps' || ex.modality == 'bodyweight_reps';
    return ListCard(
      key: ObjectKey(ex),
      margin: const EdgeInsets.only(bottom: AppSpace.smPlus),
      dense: true,
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: _nameField(ex, l10n)),
                IconButton(
                  tooltip: l10n.gymEditorRemoveExercise,
                  icon: const Icon(Icons.delete_outline),
                  color: theme.colorScheme.outline,
                  onPressed: () => _removeExercise(i),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: ex.modality,
                isDense: true,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: l10n.gymRoutineModality,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                items: [
                  for (final m in _modalities)
                    DropdownMenuItem(value: m, child: Text(_modalityLabel(m, l10n))),
                ],
                onChanged: (v) =>
                    setState(() => ex.modality = v ?? ex.modality),
              ),
            ),
            const SizedBox(height: 8),
            for (var si = 0; si < ex.sets.length; si++)
              _setRow(ex, ex.sets[si], si, isRep, theme, l10n),
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => _addSet(ex),
                      child: Text(l10n.gymEditorAddSet),
                    ),
                  ),
                ),
                if (_exercises.length > 1) ...[
                  IconButton(
                    tooltip: l10n.gymRoutineEditorMoveUp,
                    icon: const Icon(Icons.arrow_upward),
                    onPressed: i == 0 ? null : () => _moveExercise(i, i - 1),
                  ),
                  IconButton(
                    tooltip: l10n.gymRoutineEditorMoveDown,
                    icon: const Icon(Icons.arrow_downward),
                    onPressed: i == _exercises.length - 1
                        ? null
                        : () => _moveExercise(i, i + 1),
                  ),
                ],
              ],
            ),
            if (i != _exercises.length - 1)
              SwitchListTile(
                value: ex.supersetWithNext,
                onChanged: (v) => setState(() => ex.supersetWithNext = v),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.gymRoutineSupersetToggle,
                    style: theme.textTheme.bodySmall),
              ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              initiallyExpanded: ex.progression != 'none',
              title: Text(l10n.gymRoutineAdvanced, style: theme.textTheme.bodySmall),
              childrenPadding: const EdgeInsets.only(bottom: 8),
              children: [_advancedBody(ex, theme, l10n)],
            ),
          ],
        ),
    );
  }

  Widget _setRow(_EditExercise ex, _EditSet s, int si, bool isRep,
      ThemeData theme, AppLocalizations l10n) {
    // The set's type and its remove button on one line, its numbers in a
    // grid under them, so no name is cut on a phone (issue #1374 TO-7).
    return Padding(
      key: ObjectKey(s),
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: s.setType,
                  isDense: true,
                  isExpanded: true,
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: l10n.gymRoutineSetType,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                  ),
                  items: [
                    for (final t in _setTypes)
                      DropdownMenuItem(
                        value: t,
                        child: Text(_setTypeLabel(t, l10n),
                            overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) => setState(() => s.setType = v ?? s.setType),
                ),
              ),
              IconButton(
                tooltip: l10n.gymEditorRemoveSet,
                icon: const Icon(Icons.close, size: 18),
                color: theme.colorScheme.outline,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () => _removeSet(ex, si),
              ),
            ],
          ),
          const SizedBox(height: 12),
          EntryFieldGrid(
            onChanged: _clearError,
            hints: {
              if (percentTarget(s.toEdit()) case final percent?)
                s.weight: l10n.gymPercentOfMax(
                    formatTrimmed(percent, activeLocaleTag)),
            },
            fields: [
              if (isRep) ...[
                (
                  controller: s.reps,
                  label: l10n.gymRoutineTargetReps,
                  decimal: false,
                ),
                (
                  controller: s.repsMax,
                  label: l10n.gymRoutineTargetRepsMax,
                  decimal: false,
                ),
              ] else if (ex.modality == 'time')
                (
                  controller: s.duration,
                  label: l10n.gymRoutineTargetDuration,
                  decimal: false,
                )
              else
                (
                  controller: s.distance,
                  label: l10n.gymRoutineTargetDistance,
                  decimal: true,
                ),
              if (ex.modality == 'weight_reps')
                (
                  controller: s.weight,
                  label: WeightFormat.label(activeWeightUnit),
                  decimal: true,
                ),
              (
                controller: s.rest,
                label: l10n.gymRoutineRestLabel,
                decimal: false,
              ),
              (
                controller: s.rpe,
                label: metricText(l10n, Metric.rpe),
                decimal: true,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _advancedBody(
      _EditExercise ex, ThemeData theme, AppLocalizations l10n) {
    final unit = WeightFormat.label(activeWeightUnit);
    final scheme = ex.progression;
    return FieldColumn(
      children: [
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: scheme,
          isDense: true,
          decoration: InputDecoration(
            isDense: true,
            labelText: l10n.gymRoutineProgression,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          ),
          items: [
            for (final s in _schemes)
              DropdownMenuItem(value: s, child: Text(_schemeLabel(s, l10n))),
          ],
          onChanged: (v) => setState(() => ex.progression = v ?? ex.progression),
        ),
        if (scheme == 'linear' ||
            scheme == 'double_progression' ||
            scheme == 'five_by_five' ||
            scheme == 'rpe_autoreg') ...[
          _numField(
              ex.increment, l10n.gymRoutineProgressionIncrementLabel(unit), true),
        ],
        if (scheme == 'percent_cycle') ...[
          _numField(
              ex.percent,
              metricText(l10n, Metric.e1rm, variant: 'percent'),
              true),
          Row(
            children: [
              Expanded(
                child: _numField(
                    ex.oneRm,
                    metricText(l10n, Metric.e1rm,
                        variant: 'oneRm', args: {'unit': unit}),
                    true),
              ),
              const MetricInfoButton(metric: Metric.e1rm),
            ],
          ),
        ],
        if (scheme == 'rpe_autoreg') ...[
          Row(
            children: [
              Expanded(
                child: _numField(ex.targetRpe,
                    metricText(l10n, Metric.rpe, variant: 'target'), true),
              ),
              const MetricInfoButton(metric: Metric.rpe),
            ],
          ),
        ],
      ],
    );
  }

  Widget _nameField(_EditExercise ex, AppLocalizations l10n) {
    InputDecoration deco() => InputDecoration(
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          labelText: l10n.gymEditorExerciseLabel,
          hintText: l10n.gymEditorExercisePlaceholder,
          errorText: namesAnExercise(ex.name.text)
              ? null
              : switch (_problem) {
                  RoutineProblem.needExercise =>
                    l10n.gymRoutineEditorNeedExercise,
                  RoutineProblem.needExerciseName when ex.stored != null =>
                    l10n.gymRoutineEditorNeedExerciseName,
                  _ => null,
                },
        );
    void clearNeedExercise(String _) {
      if (_problem != null) setState(() => _problem = null);
    }

    if (widget.suggestions.isEmpty) {
      return TextField(
          controller: ex.name,
          buildCounter: charLimitCounter(ex.name, 120, onlyOver: true),
          focusNode: ex.nameFocus,
          textCapitalization: TextCapitalization.words,
          decoration: deco(),
          onChanged: clearNeedExercise,
        );
    }
    return RawAutocomplete<String>(
      textEditingController: ex.name,
      focusNode: ex.nameFocus,
      optionsBuilder: (value) {
        final q = normaliseExerciseName(value.text);
        if (q.isEmpty) return const Iterable<String>.empty();
        return widget.suggestions
            .where((s) => normaliseExerciseName(s).contains(q))
            .take(6);
      },
      fieldViewBuilder: (context, controller, focusNode, onSubmit) => TextField(
          controller: controller,
          buildCounter: charLimitCounter(controller, 120, onlyOver: true),
          focusNode: focusNode,
          textCapitalization: TextCapitalization.words,
          decoration: deco(),
          onChanged: clearNeedExercise,
          onSubmitted: (_) => onSubmit(),
        ),
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220, maxWidth: 320),
            child: ListView(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              children: [
                for (final o in options)
                  ListTile(
                    dense: true,
                    title: Text(o),
                    onTap: () => onSelected(o),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _clearError() {
    if (_error != null) setState(() => _error = null);
  }

  Widget _numField(
      TextEditingController controller, String hint, bool decimal) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.numberWithOptions(decimal: decimal),
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        labelText: hint,
      ),
      onChanged: (_) => _clearError(),
    );
  }

  /// Render a display-unit weight into an input string, dropping a gratuitous
  /// `.0` (round to 1 decimal so an lbs conversion doesn't show a long tail).
  static String _displayStr(double v) {
    final r = (v * 10).round() / 10;
    if (r == r.roundToDouble()) return r.toInt().toString();
    return r.toString();
  }
}

class _EditSet {
  _EditSet({String reps = '', String weight = ''})
      : this.from(RoutineEditSet(fields: {
          RoutineSetField.reps: reps,
          RoutineSetField.weight: weight,
        }));

  _EditSet.from(this._source)
      : setType = _source.setType,
        _fields = {
          for (final f in RoutineSetField.values)
            f: TextEditingController(text: _source.fields[f]),
        };

  final RoutineEditSet _source;
  final Map<RoutineSetField, TextEditingController> _fields;
  String setType;

  TextEditingController get reps => _fields[RoutineSetField.reps]!;
  TextEditingController get repsMax => _fields[RoutineSetField.repsMax]!;
  TextEditingController get weight => _fields[RoutineSetField.weight]!;
  TextEditingController get rest => _fields[RoutineSetField.rest]!;
  TextEditingController get duration => _fields[RoutineSetField.duration]!;
  TextEditingController get distance => _fields[RoutineSetField.distance]!;
  TextEditingController get rpe => _fields[RoutineSetField.rpe]!;

  RoutineEditSet toEdit() => RoutineEditSet(
        setType: setType,
        fields: {for (final f in _fields.entries) f.key: f.value.text},
        stored: _source.stored,
        shown: _source.shown,
      );

  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
  }
}

class _EditExercise {
  _EditExercise({String name = '', List<_EditSet>? sets})
      : this._(RoutineEditExercise(name: name), sets ?? [_EditSet()]);

  _EditExercise.from(RoutineEditExercise source)
      : this._(source, [for (final s in source.sets) _EditSet.from(s)]);

  _EditExercise._(this._source, this.sets)
      : name = TextEditingController(text: _source.name),
        modality = _source.modality,
        progression = _source.progression,
        supersetWithNext = _source.supersetWithNext,
        _params = {
          for (final f in RoutineParamField.values)
            f: TextEditingController(text: _source.params[f]),
        };

  final RoutineEditExercise _source;
  final TextEditingController name;
  final FocusNode nameFocus = FocusNode();
  final List<_EditSet> sets;
  String modality;
  String progression;
  bool supersetWithNext;
  final Map<RoutineParamField, TextEditingController> _params;

  StoredRoutineExercise? get stored => _source.stored;
  TextEditingController get increment =>
      _params[RoutineParamField.incrementKg]!;
  TextEditingController get percent => _params[RoutineParamField.percent]!;
  TextEditingController get oneRm => _params[RoutineParamField.oneRm]!;
  TextEditingController get targetRpe => _params[RoutineParamField.targetRpe]!;

  RoutineEditExercise toEdit() => RoutineEditExercise(
        name: name.text,
        modality: modality,
        progression: progression,
        supersetWithNext: supersetWithNext,
        params: {for (final p in _params.entries) p.key: p.value.text},
        sets: [for (final s in sets) s.toEdit()],
        stored: _source.stored,
        shown: _source.shown,
      );

  void dispose() {
    name.dispose();
    nameFocus.dispose();
    for (final c in _params.values) {
      c.dispose();
    }
    for (final s in sets) {
      s.dispose();
    }
  }
}
