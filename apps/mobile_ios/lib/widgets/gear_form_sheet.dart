import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show FieldColumn;

import '../auth_error.dart';
import '../backend_timeout.dart';
import '../l10n/gen/app_localizations.dart';
import '../local_gear_store.dart';
import '../offline_sync_store.dart' show AccountMark;
import '../preferences.dart';
import '../typed_decimal.dart';
import '../undo_queue.dart';
import 'char_limit_counter.dart';
import 'error_state.dart';
import 'full_screen_form.dart';
import 'top_banner.dart';
import 'undo_bar.dart';
import '../screen_names.dart';

/// Full-screen dialog for creating or editing a gear row. Returns
/// a [GearFormResult] carrying the saved row's id + the purchased_at
/// date the user picked (so the caller can drive a backfill prompt
/// against past runs); `null` on cancel. Mirrors the web
/// `+page.svelte` form on /settings/gear — same fields, same
/// unit-aware retirement-target input. Presentation goes through
/// [showFullScreenForm], the shared create/edit-entity wrapper.
///
/// Writes go through [LocalGearStore] so offline edits are persisted
/// + queued for the next server drain.
class GearFormResult {
  GearFormResult({
    required this.gearId,
    required this.name,
    required this.kind,
    required this.isNew,
    this.purchasedAt,
  });
  final String gearId;
  final String name;
  final String kind;
  final bool isNew;
  final DateTime? purchasedAt;
}

/// Observations deleted in this run of the app, hidden by id until Undo or a
/// failed delete. The delete reaches the server only when its undo window
/// closes, so a form opened meanwhile still reads the row, and so does a read
/// that was already out when the delete landed.
final _removedWear = ValueNotifier<Set<String>>(const {});

void _hideWear(String id) => _removedWear.value = {..._removedWear.value, id};

void _showWear(String id) => _removedWear.value = {
      for (final held in _removedWear.value)
        if (held != id) held,
    };

/// Observations saved in this run of the app, oldest first: a read sent before
/// one landed answers without it, the read of a form opened since included.
final _savedWear = ValueNotifier<List<GearWearLogRow>>(const []);

@visibleForTesting
void debugResetRemovedWear() => _removedWear.value = const {};

Future<GearFormResult?> showGearFormSheet({
  required BuildContext context,
  required LocalGearStore store,
  required Preferences preferences,
  required String kind,
  Map<String, dynamic>? existing,
  ApiClient? api,
}) {
  final l10n = AppLocalizations.of(context);
  final formKey = GlobalKey<_GearFormSheetState>();
  return showFullScreenForm<GearFormResult>(
    context,
    name: ScreenName.gearForm,
    title: existing != null
        ? l10n.gearFormTitleEdit
        : (kind == 'shoe'
            ? l10n.gearFormTitleAddShoes
            : l10n.gearFormTitleAddBike),
    isDirty: () => formKey.currentState?.isDirty ?? false,
    isBusy: () => formKey.currentState?.isBusy ?? false,
    builder: (_) => _GearFormSheet(
      key: formKey,
      store: store,
      preferences: preferences,
      kind: kind,
      existing: existing,
      api: api,
    ),
  );
}

class _GearFormSheet extends StatefulWidget {
  final LocalGearStore store;
  final Preferences preferences;
  final String kind;
  final Map<String, dynamic>? existing;
  final ApiClient? api;
  const _GearFormSheet({
    super.key,
    required this.store,
    required this.preferences,
    required this.kind,
    this.existing,
    this.api,
  });

  @override
  State<_GearFormSheet> createState() => _GearFormSheetState();
}

class _GearFormSheetState extends State<_GearFormSheet> {
  final _name = TextEditingController();
  final _brand = TextEditingController();
  final _model = TextEditingController();
  final _target = TextEditingController();
  final _notes = TextEditingController();
  final _wearNote = TextEditingController();
  late final AccountMark _mark;
  StoredGear? _opened;
  DateTime? _purchasedAt;
  bool _saving = false;

  // Wear log — only loaded when editing an existing item AND an api is
  // wired. Online-only, mirroring the gear-backfill sheet: wear logs are
  // not part of the offline LocalGearStore pipeline.
  String? _gearId;
  List<GearWearLogRow> _wearLogs = const [];
  bool _wearLoading = false;
  bool _wearFailed = false;

  /// How much of [_savedWear] had landed when the read [_wearLogs] came from
  /// was sent. The read holds those rows; it may lack any saved since.
  int _savedBeforeRead = _savedWear.value.length;
  bool _wearAdding = false;
  String? _wearArea;

  static const _wearAreas = ['outsole', 'midsole', 'upper', 'other'];

  @override
  void initState() {
    super.initState();
    _removedWear.addListener(_onWearChanged);
    _savedWear.addListener(_onWearChanged);
    _mark = widget.store.accountMark();
    final e = widget.existing;
    if (e != null) {
      _name.text = e['name'] as String? ?? '';
      _brand.text = e['brand'] as String? ?? '';
      _model.text = e['model'] as String? ?? '';
      _notes.text = e['notes'] as String? ?? '';
      final p = e['purchased_at'] as String?;
      if (p != null && p.isNotEmpty) _purchasedAt = DateTime.tryParse(p);
      final t = e['target_distance_m'] as num?;
      if (t != null) {
        final div =
            widget.preferences.unit == DistanceUnit.mi ? 1609.344 : 1000.0;
        _target.text = (t.toDouble() / div).toStringAsFixed(0);
      }
      _gearId = e['id'] as String?;
      if (_gearId case final id?) _opened = widget.store.byId(id);
      if (_gearId != null && widget.api != null) _loadWearLogs();
    }
    _initialSnapshot = _snapshot();
  }

  late final String _initialSnapshot;

  String _snapshot() => [
        _name.text,
        _brand.text,
        _model.text,
        _target.text,
        _notes.text,
        _purchasedAt?.toIso8601String() ?? '',
      ].join('\u0000');

  /// A save in flight; the form cannot be closed until it lands.
  bool get isBusy => _saving;

  // The wear-note composer commits through its own Add button, so pending
  // text / area there is loseable work too.
  bool get isDirty =>
      _snapshot() != _initialSnapshot ||
      _wearNote.text.trim().isNotEmpty ||
      _wearArea != null;

  @override
  void dispose() {
    _removedWear.removeListener(_onWearChanged);
    _savedWear.removeListener(_onWearChanged);
    _name.dispose();
    _brand.dispose();
    _model.dispose();
    _target.dispose();
    _notes.dispose();
    _wearNote.dispose();
    super.dispose();
  }

  void _onWearChanged() => setState(() {});

  List<GearWearLogRow> _shownWearLogs() {
    final read = {for (final log in _wearLogs) log.id};
    final savedSince = _savedWear.value
        .skip(_savedBeforeRead)
        .where((log) => log.gearId == _gearId && !read.contains(log.id));
    return [
      for (final log in [...savedSince.toList().reversed, ..._wearLogs])
        if (!_removedWear.value.contains(log.id)) log,
    ];
  }

  Future<void> _loadWearLogs() async {
    final api = widget.api;
    final gearId = _gearId;
    if (api == null || gearId == null) return;
    final savedBefore = _savedWear.value.length;
    setState(() {
      _wearLoading = true;
      _wearFailed = false;
    });
    try {
      final logs =
          await api.fetchGearWearLogs(gearId).timeout(kBackendLoadTimeout);
      if (!mounted) return;
      setState(() {
        _wearLogs = logs;
        _savedBeforeRead = savedBefore;
      });
    } catch (e) {
      // L4: a failed wear-log read is said in the section, never blocks the
      // gear form.
      debugPrint('gear wear log load error: $e');
      if (mounted) setState(() => _wearFailed = true);
    } finally {
      if (mounted) setState(() => _wearLoading = false);
    }
  }

  Future<void> _addWearLog() async {
    if (refuseTooLong(context, [_wearNote])) return;
    final api = widget.api;
    final gearId = _gearId;
    final note = _wearNote.text.trim();
    if (api == null || gearId == null || note.isEmpty) return;
    final area = _wearArea;
    final l10n = AppLocalizations.of(context);
    final account = api.userId;
    // The form may be closed before the answer, and a failure still has to be
    // said.
    final bannerContext = Navigator.of(context, rootNavigator: true).context;
    setState(() => _wearAdding = true);
    try {
      final created = await api.addGearWearLog(
        gearId: gearId,
        note: note,
        area: area,
      );
      _savedWear.value = [..._savedWear.value, created];
      if (!mounted) return;
      // Only the note that was sent is done with: the field may hold the next
      // one by now.
      if (_wearNote.text.trim() == note) {
        setState(() {
          _wearNote.clear();
          if (_wearArea == area) _wearArea = null;
        });
      }
    } catch (e) {
      debugPrint('gear wear log add error: $e');
      final message = l10n.gearWearLogAddError(friendlyError(l10n, e));
      if (mounted) {
        showTopBanner(context, message);
      } else if (bannerContext.mounted && api.userId == account) {
        final name = (widget.existing?['name'] as String? ?? '').trim();
        showTopBanner(
            bannerContext, name.isEmpty ? message : '$name: $message');
      }
    } finally {
      if (mounted) setState(() => _wearAdding = false);
    }
  }

  /// A wear-log observation is one line of text its owner typed, with no
  /// children and no Storage object, so it takes undo rather than a confirm
  /// (decisions § 514). This affordance lives inside a full-screen form
  /// route — the case web had to widen a Tab trap for (§ 521). On this
  /// platform the undo pill is a ROOT overlay entry, which lands above the
  /// modal barrier and therefore stays in the semantics tree, so a TalkBack
  /// user can reach it; `undo_bar_test.dart` pins that, and pins that a
  /// SnackBar in the same position would not be reachable.
  void _deleteWearLog(GearWearLogRow log) {
    final api = widget.api;
    if (api == null) return;
    final l10n = AppLocalizations.of(context);
    // The form may be closed before the window is, and the failure still has to
    // be said.
    final bannerContext = Navigator.of(context, rootNavigator: true).context;
    _hideWear(log.id);
    deferDestructive(
      context,
      DeferredDestruction(
        message: l10n.gearWearLogRemoved,
        // The queue skips `restore` when the account changed while the delete
        // was out, and the row is still there for its owner.
        commit: () async {
          try {
            await api.deleteGearWearLog(log.id);
          } catch (_) {
            _showWear(log.id);
            rethrow;
          }
        },
        restore: () => _showWear(log.id),
        onCommitError: (e) {
          debugPrint('gear wear log delete error: $e');
          if (!bannerContext.mounted) return;
          showTopBanner(bannerContext,
              l10n.gearWearLogDeleteError(friendlyError(l10n, e)));
        },
      ),
    );
  }

  String _wearAreaLabel(AppLocalizations l10n, String area) {
    switch (area) {
      case 'outsole':
        return l10n.gearWearLogAreaOutsole;
      case 'midsole':
        return l10n.gearWearLogAreaMidsole;
      case 'upper':
        return l10n.gearWearLogAreaUpper;
      default:
        return l10n.gearWearLogAreaOther;
    }
  }

  int? _parseTargetMetres() {
    final raw = _target.text.trim();
    if (raw.isEmpty) return null;
    final n = parseTypedDecimal(raw);
    if (n == null || n <= 0) return null;
    final mult =
        widget.preferences.unit == DistanceUnit.mi ? 1609.344 : 1000.0;
    return (n * mult).round();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _purchasedAt ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (!mounted) return;
    if (picked != null) setState(() => _purchasedAt = picked);
  }

  Future<void> _save() async {
    if (refuseTooLong(context, [_name, _brand, _model, _notes])) return;
    final name = _name.text.trim();
    if (name.isEmpty) return;
    setState(() => _saving = true);
    try {
      final brand = _brand.text.trim();
      final model = _model.text.trim();
      final notes = _notes.text.trim();
      String savedId;
      if (widget.existing != null) {
        savedId = widget.existing!['id'] as String;
        final changed = await widget.store.updateLocal(savedId, {
          'name': name,
          'brand': brand.isEmpty ? null : brand,
          'model': model.isEmpty ? null : model,
          'purchased_at':
              _purchasedAt?.toIso8601String().substring(0, 10),
          'target_distance_m': _parseTargetMetres(),
          'notes': notes.isEmpty ? null : notes,
        }, mark: _mark, opened: _opened);
        if (!changed) throw StateError('the gear is no longer in the store');
      } else {
        final created = await widget.store.createLocal(
          mark: _mark,
          kind: widget.kind,
          name: name,
          brand: brand.isEmpty ? null : brand,
          model: model.isEmpty ? null : model,
          purchasedAt: _purchasedAt,
          targetDistanceM: _parseTargetMetres(),
          notes: notes.isEmpty ? null : notes,
        );
        savedId = created.id;
      }
      if (!mounted) return;
      Navigator.pop(
        context,
        GearFormResult(
          gearId: savedId,
          name: name,
          kind: widget.kind,
          isNew: widget.existing == null,
          purchasedAt: _purchasedAt,
        ),
      );
    } catch (e) {
      debugPrint('gear form save error: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      final l10n = AppLocalizations.of(context);
      showTopBanner(
          context,
          l10n.gearFormSaveError(_mark.mayWrite
              ? friendlyError(l10n, e)
              : l10n.accountChangedNotSaved));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final unitLabel = widget.preferences.unit == DistanceUnit.mi ? 'mi' : 'km';
    final wearLogs = _shownWearLogs();
    return FullScreenFormBody(
      save: EditorSave(
        label: _saving
            ? l10n.gearFormSaving
            : widget.existing != null
                ? l10n.gearFormSave
                : l10n.gearFormAdd,
        busy: _saving,
        onPressed: _save,
      ),
      children: [
            FieldColumn(children: [
              TextField(
                controller: _name,
                decoration: InputDecoration(
                  labelText: l10n.gearFormNameLabel,
                  hintText: l10n.gearFormNameHint,
                ),
                buildCounter: charLimitCounter(_name, 80),
              ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _brand,
                      decoration:
                          InputDecoration(labelText: l10n.gearFormBrandLabel),
                      buildCounter: charLimitCounter(_brand, 60),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _model,
                      decoration:
                          InputDecoration(labelText: l10n.gearFormModelLabel),
                      buildCounter: charLimitCounter(_model, 60),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: _pickDate,
                      child: InputDecorator(
                        decoration:
                            InputDecoration(labelText: l10n.gearFormBoughtLabel),
                        child: Text(_purchasedAt == null
                            ? l10n.gearFormBoughtPick
                            : _purchasedAt!.toIso8601String().substring(0, 10)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _target,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: l10n.gearFormRetireAt(unitLabel),
                        hintText: l10n.gearFormRetireHint,
                      ),
                    ),
                  ),
                ],
              ),
              TextField(
                controller: _notes,
                decoration: InputDecoration(labelText: l10n.gearFormNotesLabel),
                buildCounter: charLimitCounter(_notes, 500),
                maxLines: 3,
              ),
            ]),
            if (_gearId != null && widget.api != null) ...[
              const SizedBox(height: 8),
              const Divider(),
              const SizedBox(height: 8),
              Text(l10n.gearWearLogHeading,
                  style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(
                l10n.gearWearLogHint,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              FieldColumn(children: [
                TextField(
                  controller: _wearNote,
                  decoration: InputDecoration(
                    labelText: l10n.gearWearLogAddNote,
                    hintText: l10n.gearWearLogNoteHint,
                  ),
                  buildCounter: charLimitCounter(_wearNote, 500),
                  maxLines: 2,
                ),
                DropdownButtonFormField<String?>(
                  isExpanded: true,
                  initialValue: _wearArea,
                  decoration:
                      InputDecoration(labelText: l10n.gearWearLogArea),
                  items: [
                    DropdownMenuItem<String?>(
                      value: null,
                      child: Text(l10n.gearWearLogAreaNone),
                    ),
                    for (final a in _wearAreas)
                      DropdownMenuItem<String?>(
                        value: a,
                        child: Text(_wearAreaLabel(l10n, a)),
                      ),
                  ],
                  onChanged: (v) => setState(() => _wearArea = v),
                ),
              ]),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _wearAdding ? null : _addWearLog,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(_wearAdding
                      ? l10n.gearWearLogAdding
                      : l10n.gearWearLogAdd),
                ),
              ),
              const SizedBox(height: 12),
              if (_wearFailed)
                AppErrorState.inline(
                  key: const Key('gear-wear-log-error'),
                  message: l10n.gearWearLogLoadFailed,
                  onRetry: _loadWearLogs,
                )
              else if (_wearLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Center(
                      child: SizedBox(
                          height: 18,
                          width: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))),
                )
              else if (wearLogs.isEmpty)
                Text(l10n.gearWearLogEmpty,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant)),
              for (final log in wearLogs)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(log.note),
                  subtitle: Text([
                    log.loggedOn.toIso8601String().substring(0, 10),
                    if (log.area != null) _wearAreaLabel(l10n, log.area!),
                  ].join(' · ')),
                  trailing: IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    tooltip: l10n.gearWearLogDelete,
                    onPressed: () => _deleteWearLog(log),
                  ),
                ),
            ],
          ],
        );
  }
}
