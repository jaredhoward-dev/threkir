import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' hide Route;
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppBarAction,
        AppMenuButton,
        EmptyState,
        ListCard,
        ListSkeleton,
        PageHeader,
        PageState,
        PushedPage,
        SheetScaffold,
        StatusPill,
        StatusPillSize;

import '../auth_error.dart';
import '../imported_run_id.dart' show ImportAccountChanged;
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../l10n/number_format.dart';
import '../activity_type_labels.dart' show activityTypeLabelFor;
import '../preferences.dart' show UnitFormat, activeDistanceUnit;
import '../settings_sync.dart';
import '../typed_decimal.dart';
import 'settings_preferences_screen.dart' show mapStyleLabel;
import '../widgets/char_limit_counter.dart';
import '../widgets/confirm_destructive.dart';
import '../widgets/error_state.dart';
import '../widgets/form_sheet.dart';
import '../widgets/top_banner.dart';

/// Resolve an l10n key IDENTIFIER carried by an [OverrideKeySpec] to its
/// localized string — the key-not-string convention the `badges` parity pair
/// uses (`badgeText`): the const registry carries identifiers, never English.
/// An unknown identifier falls back to itself — visible and greppable.
@visibleForTesting
String overrideKeyText(AppLocalizations l10n, String key) {
  switch (key) {
    case 'devicesKeyPreferredUnitLabel':
      return l10n.devicesKeyPreferredUnitLabel;
    case 'devicesKeyPreferredUnitHint':
      return l10n.devicesKeyPreferredUnitHint;
    case 'devicesKeyDefaultActivityLabel':
      return l10n.devicesKeyDefaultActivityLabel;
    case 'devicesKeyDefaultActivityHint':
      return l10n.devicesKeyDefaultActivityHint;
    case 'devicesKeyMapStyleLabel':
      return l10n.devicesKeyMapStyleLabel;
    case 'devicesKeyMapStyleHint':
      return l10n.devicesKeyMapStyleHint;
    case 'devicesKeyPaceFormatLabel':
      return l10n.devicesKeyPaceFormatLabel;
    case 'devicesKeyPaceFormatHint':
      return l10n.devicesKeyPaceFormatHint;
    case 'devicesKeyVoiceFeedbackLabel':
      return l10n.devicesKeyVoiceFeedbackLabel;
    case 'devicesKeyVoiceFeedbackHint':
      return l10n.devicesKeyVoiceFeedbackHint;
    case 'devicesKeyVoiceIntervalLabel':
      return l10n.devicesKeyVoiceIntervalLabel;
    case 'devicesKeyVoiceIntervalHint':
      return l10n.devicesKeyVoiceIntervalHint;
    case 'devicesKeyHapticLabel':
      return l10n.devicesKeyHapticLabel;
    case 'devicesKeyHapticHint':
      return l10n.devicesKeyHapticHint;
    case 'devicesKeyKeepScreenOnLabel':
      return l10n.devicesKeyKeepScreenOnLabel;
    case 'devicesKeyKeepScreenOnHint':
      return l10n.devicesKeyKeepScreenOnHint;
    default:
      return key;
  }
}

/// Localized display label for an [OverrideKeySpec].
String overrideKeyLabel(AppLocalizations l10n, OverrideKeySpec spec) =>
    overrideKeyText(l10n, spec.labelKey);

/// Localized hint for an [OverrideKeySpec]; see [overrideKeyLabel].
String overrideKeyHint(AppLocalizations l10n, OverrideKeySpec spec) =>
    overrideKeyText(l10n, spec.hintKey);

/// An override's stored value as the rest of Settings names it. A value this
/// build doesn't know reads as stored.
@visibleForTesting
String overrideValueLabel(AppLocalizations l10n, String key, Object? value) =>
    switch ((key, value)) {
      (_, true) => l10n.commonOn,
      (_, false) => l10n.commonOff,
      ('preferred_unit', 'km') => l10n.setupUnitKm,
      ('preferred_unit', 'mi') => l10n.setupUnitMi,
      ('default_activity_type', final String v) => activityTypeLabelFor(l10n, v),
      ('map_style', final String v) => mapStyleLabel(l10n, v),
      ('units_pace_format', 'min_per_km') => l10n.prefsPaceFormatMinPerKm,
      ('units_pace_format', 'min_per_mi') => l10n.prefsPaceFormatMinPerMi,
      ('units_pace_format', 'kph') => l10n.prefsPaceFormatKph,
      ('units_pace_format', 'mph') => l10n.prefsPaceFormatMph,
      ('voice_feedback_interval_km', final num v) =>
        UnitFormat.distance(v * 1000, activeDistanceUnit),
      ('voice_cue_types', final Map cues) =>
        cues.containsValue(false)
            ? l10n.devicesCuesOff(
                cues.values.where((on) => on == false).length)
            : l10n.commonOn,
      _ => '$value',
    };

/// The name of a setting in a device's own bag. Null for what is no setting
/// (a browser's push subscription, the safety nudge's time stamp) and for a key
/// this build has no name for: neither is listed or counted.
@visibleForTesting
String? devicePrefName(AppLocalizations l10n, String key) {
  for (final spec in overrideKeyRegistry) {
    if (spec.key == key) return overrideKeyLabel(l10n, spec);
  }
  return switch (key) {
    SettingsKeys.voiceCueTypes => l10n.prefsVoiceCueTypesLabel,
    SettingsKeys.dimScreenWhileRecording => l10n.prefsDimScreenWhileRecording,
    SettingsKeys.autoLiveShare => l10n.safetyAutoLiveShareTitle,
    _ => null,
  };
}

Map<String, dynamic> _overridesOf(
        AppLocalizations l10n, UserDeviceSettingRow d) =>
    Map<String, dynamic>.from((d.prefs as Map?) ?? const <String, dynamic>{})
      ..removeWhere((key, _) => devicePrefName(l10n, key) == null);

/// Settings → Devices: the list of devices the current user has signed
/// in on, with rename + remove + per-device override-editor surfaces.
/// Mirrors the web `/settings/devices` screen.
class DevicesScreen extends StatefulWidget {
  final ApiClient api;
  final String currentDeviceId;

  /// What this phone reads its own settings through, so an override changed
  /// here for this phone holds at once.
  final SettingsSyncService? settingsSync;

  const DevicesScreen({
    super.key,
    required this.api,
    required this.currentDeviceId,
    this.settingsSync,
  });

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  bool _loading = true;
  Object? _loadError;
  List<UserDeviceSettingRow> _devices = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // Rows on screen stay through a reload: a rename or a pull used to swap
    // the page for a skeleton.
    setState(() {
      _loading = _devices.isEmpty;
      _loadError = null;
    });
    try {
      final list = await widget.api.fetchMyDevices();
      if (!mounted) return;
      setState(() {
        _devices = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e;
        _loading = false;
      });
    }
  }

  Future<void> _rename(UserDeviceSettingRow d) async {
    final l10n = AppLocalizations.of(context);
    final ctrl = TextEditingController(text: d.label ?? '');
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(l10n.devicesRenameTitle),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          buildCounter: charLimitCounter(ctrl, 80),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.devicesCancel),
          ),
          FilledButton(
            onPressed: () {
              if (refuseTooLong(ctx, [ctrl])) return;
              Navigator.pop(ctx, ctrl.text.trim());
            },
            child: Text(l10n.devicesSave),
          ),
        ],
      ),
    );
    if (next == null) return;
    try {
      await widget.api.updateDeviceLabel(deviceId: d.deviceId, label: next);
      _load();
    } catch (e) {
      debugPrint('[DevicesScreen] rename failed: $e');
      if (!mounted) return;
      showTopBanner(context, l10n.devicesRenameFailed(friendlyError(l10n, e)));
    }
  }

  Future<void> _remove(UserDeviceSettingRow d) async {
    final l10n = AppLocalizations.of(context);
    final isCurrent = d.deviceId == widget.currentDeviceId;
    final ok = await confirmDestructive(
      context,
      title: l10n.devicesRemoveTitle,
      body: isCurrent
          ? l10n.devicesRemoveBodyCurrent
          : l10n.devicesRemoveBodyOther,
      confirmLabel: l10n.devicesRemove,
      cancelLabel: l10n.devicesCancel,
    );
    if (!ok) return;
    try {
      await widget.api.removeDevice(d.deviceId);
      _load();
    } catch (e) {
      debugPrint('[DevicesScreen] remove failed: $e');
      if (!mounted) return;
      showTopBanner(context, l10n.devicesRemoveFailed(friendlyError(l10n, e)));
    }
  }

  Future<void> _editOverrides(UserDeviceSettingRow d) async {
    final prefs = _overridesOf(AppLocalizations.of(context), d);
    // Another account on this phone has this device id too.
    final owner = widget.api.userId;
    final next = await showFormSheet<Map<String, dynamic>>(
      context,
      builder: (_) => _OverridesSheet(initial: prefs),
    );
    if (next == null) return;
    try {
      // Diff-based write: any key dropped on the client clears the
      // server-side override; any key with a new value sets it.
      final changes = <String, Object?>{
        for (final k in <String>{...prefs.keys, ...next.keys})
          if (next[k] != prefs[k]) k: next[k],
      };
      if (changes.isEmpty) return;
      final sync =
          d.deviceId == widget.currentDeviceId ? widget.settingsSync : null;
      if (sync != null) {
        if (widget.api.userId != owner) throw const ImportAccountChanged();
        await sync.updateDevice(changes);
        if (!mounted) return;
        if (changes.keys.any((k) => sync.service?.isDeviceQueued(k) ?? false)) {
          // Offline the list cannot be read again, and it holds the old values.
          setState(() => _devices = [
                for (final row in _devices)
                  row.deviceId == d.deviceId
                      ? row.copyWith(
                          prefs: SettingsService.applyPrefsChanges(
                              Map<String, dynamic>.from(
                                  (row.prefs as Map?) ?? const {}),
                              changes))
                      : row,
              ]);
          showTopBanner(
              context, AppLocalizations.of(context).commonSavedOnPhone);
          return;
        }
      } else {
        for (final MapEntry(:key, :value) in changes.entries) {
          if (widget.api.userId != owner) throw const ImportAccountChanged();
          await widget.api.setDeviceOverride(
            deviceId: d.deviceId,
            platform: d.platform,
            label: d.label,
            key: key,
            value: value,
          );
        }
      }
      _load();
    } catch (e) {
      debugPrint('[DevicesScreen] override save failed: $e');
      if (!mounted) return;
      if (e is SettingsNotAppliedException) _load();
      final l10n = AppLocalizations.of(context);
      showTopBanner(context, l10n.devicesSaveFailed(friendlyError(l10n, e)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return PushedPage(
      title: l10n.devicesTitle,
      body: _loading
          ? PageState(title: l10n.devicesTitle, child: ListSkeleton(label: l10n.commonLoading))
          : _loadError != null
              ? PageState(title: l10n.devicesTitle, child: AppErrorState(message: l10n.devicesLoadError, onRetry: _load))
              : _devices.isEmpty
                  ? PageState(title: l10n.devicesTitle, child: EmptyState(icon: Icons.watch_outlined, title: l10n.devicesEmpty))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: _devices.length + 1,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, index) {
                          if (index == 0) {
                            return PageHeader(
                              title: l10n.devicesTitle,
                              padding: EdgeInsets.zero,
                            );
                          }
                          final d = _devices[index - 1];
                          final isCurrent =
                              d.deviceId == widget.currentDeviceId;
                          final overrideCount = _overridesOf(l10n, d).length;
                          return ListCard.row(
                            margin: EdgeInsets.zero,
                            titleMaxLines: 12,
                            subtitleMaxLines: 6,
                            leading: Icon(
                              _iconFor(d.platform),
                              color: theme.colorScheme.primary,
                            ),
                            title: d.label ?? d.platform,
                            badge: isCurrent
                                ? StatusPill(
                                    label: l10n.devicesThisDevice,
                                    foreground:
                                        theme.colorScheme.onPrimaryContainer,
                                    fill: theme.colorScheme.primaryContainer,
                                    size: StatusPillSize.compact,
                                  )
                                : null,
                            subtitle: l10n.devicesLastSeen(_fmtRelative(
                                    d.lastSeenAt,
                                    l10n,
                                    localeToTag(
                                        Localizations.localeOf(context)))) +
                                (overrideCount > 0
                                    ? '  •  ${l10n.devicesOverrideCount(overrideCount)}'
                                    : ''),
                            trailing: AppMenuButton(
                              actions: [
                                AppBarAction(
                                  icon: const Icon(Icons.edit_outlined),
                                  label: l10n.devicesRename,
                                  description: l10n.devicesRenameDescription,
                                  onPressed: () => _rename(d),
                                ),
                                AppBarAction(
                                  icon: const Icon(Icons.tune),
                                  label: l10n.devicesEditOverrides,
                                  description:
                                      l10n.devicesEditOverridesDescription,
                                  onPressed: () => _editOverrides(d),
                                ),
                                AppBarAction(
                                  icon: const Icon(Icons.delete_outline),
                                  label: l10n.devicesRemove,
                                  destructive: true,
                                  onPressed: () => _remove(d),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
    );
  }

  IconData _iconFor(String platform) {
    switch (platform) {
      case 'ios':
        return Icons.phone_iphone;
      case 'android':
        return Icons.phone_android;
      case 'wear':
      case 'watchos':
        return Icons.watch_outlined;
      case 'web':
        return Icons.public;
      default:
        return Icons.devices_other;
    }
  }

  static String _fmtRelative(DateTime d, AppLocalizations l10n, String localeTag) {
    final ms = DateTime.now().toUtc().difference(d.toUtc()).inMilliseconds;
    final mins = ms ~/ 60000;
    if (mins < 1) return l10n.devicesJustNow;
    if (mins < 60) return l10n.devicesMinutesAgo(mins);
    final hrs = mins ~/ 60;
    if (hrs < 24) return l10n.devicesHoursAgo(hrs);
    final days = hrs ~/ 24;
    if (days < 30) return l10n.devicesDaysAgo(days);
    return formatDateMed(d, localeTag);
  }
}

/// Spec for an override-eligible key. Mirrors the device (`D`) and
/// universal-default-with-device-override (`UD`) entries in
/// [docs/backend/settings.md § Keys] — purely-universal keys (hr_zones, dob,
/// weekly_mileage_goal_m, etc.) aren't exposed here because they have
/// no device-scope semantics.
///
/// `kind` drives the value-editor in [_AddOverrideSheet]:
///   - `bool`  → SwitchListTile
///   - `enum`  → radio list of [options]
///   - `int` → text input parsed to the declared type
///   - `distance` → text input in the runner's unit, stored in km
///
/// [labelKey] / [hintKey] are l10n key IDENTIFIERS resolved through
/// [overrideKeyText] at render time — a const registry can't carry localized
/// strings, and carrying English literals here is exactly how 16 hardcoded
/// strings shipped (issue #666 U4).
@visibleForTesting
class OverrideKeySpec {
  final String key;
  final String labelKey;
  final String hintKey;
  final String kind; // 'bool' | 'enum' | 'int' | 'distance'
  final List<String>? options;

  /// False for a setting nothing reads: not offered, but an override a device
  /// already holds is still listed under its name so it can be removed.
  final bool offered;

  const OverrideKeySpec({
    required this.key,
    required this.labelKey,
    required this.hintKey,
    required this.kind,
    this.options,
    this.offered = true,
  });
}

/// The D + UD-scoped keys from docs/backend/settings.md that admit a per-device
/// override. Keep in lockstep with `SettingsKeys` + the doc table.
@visibleForTesting
const overrideKeyRegistry = <OverrideKeySpec>[
  // UD — universal default, optional per-device override.
  OverrideKeySpec(
    key: 'preferred_unit',
    labelKey: 'devicesKeyPreferredUnitLabel',
    hintKey: 'devicesKeyPreferredUnitHint',
    kind: 'enum',
    options: ['km', 'mi'],
  ),
  OverrideKeySpec(
    key: 'default_activity_type',
    labelKey: 'devicesKeyDefaultActivityLabel',
    hintKey: 'devicesKeyDefaultActivityHint',
    kind: 'enum',
    options: ['run', 'walk', 'hike', 'cycle'],
  ),
  OverrideKeySpec(
    key: 'map_style',
    labelKey: 'devicesKeyMapStyleLabel',
    hintKey: 'devicesKeyMapStyleHint',
    kind: 'enum',
    options: ['streets', 'satellite', 'outdoors', 'dark'],
  ),
  OverrideKeySpec(
    key: 'units_pace_format',
    labelKey: 'devicesKeyPaceFormatLabel',
    hintKey: 'devicesKeyPaceFormatHint',
    kind: 'enum',
    options: ['min_per_km', 'min_per_mi', 'kph', 'mph'],
    offered: false,
  ),
  // D — device-only.
  OverrideKeySpec(
    key: 'voice_feedback_enabled',
    labelKey: 'devicesKeyVoiceFeedbackLabel',
    hintKey: 'devicesKeyVoiceFeedbackHint',
    kind: 'bool',
  ),
  OverrideKeySpec(
    key: 'voice_feedback_interval_km',
    labelKey: 'devicesKeyVoiceIntervalLabel',
    hintKey: 'devicesKeyVoiceIntervalHint',
    kind: 'distance',
  ),
  OverrideKeySpec(
    key: 'haptic_feedback_enabled',
    labelKey: 'devicesKeyHapticLabel',
    hintKey: 'devicesKeyHapticHint',
    kind: 'bool',
  ),
  OverrideKeySpec(
    key: 'keep_screen_on',
    labelKey: 'devicesKeyKeepScreenOnLabel',
    hintKey: 'devicesKeyKeepScreenOnHint',
    kind: 'bool',
  ),
];

/// Modal for the override-editor — lists existing keys with a per-row
/// delete and exposes an "+ Add override" sheet that picks an
/// eligible D / UD key from [overrideKeyRegistry] and prompts the
/// user for a value with the appropriate type-aware editor.
class _OverridesSheet extends StatefulWidget {
  final Map<String, dynamic> initial;
  const _OverridesSheet({required this.initial});

  @override
  State<_OverridesSheet> createState() => _OverridesSheetState();
}

class _OverridesSheetState extends State<_OverridesSheet> {
  late Map<String, dynamic> _current = Map.of(widget.initial);

  Future<void> _addOverride() async {
    // Eligible keys = the registry minus anything already overridden.
    final taken = _current.keys.toSet();
    final eligible =
        overrideKeyRegistry
            .where((s) => s.offered && !taken.contains(s.key))
            .toList();
    if (eligible.isEmpty) {
      showTopBanner(context, AppLocalizations.of(context).devicesEveryKeySet);
      return;
    }
    final entry = await showFormSheet<MapEntry<String, dynamic>>(
      context,
      builder: (_) => _AddOverrideSheet(eligible: eligible),
    );
    if (entry == null) return;
    if (!mounted) return;
    setState(() => _current[entry.key] = entry.value);
  }

  @override
  Widget build(BuildContext context) => SheetDiscardGuard(
        isDirty: () => !mapEquals(_current, widget.initial),
        child: _sheet(context),
      );

  Widget _sheet(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return SheetScaffold(
      padding: const EdgeInsets.all(20),
      actions: OverflowBar(
        alignment: MainAxisAlignment.end,
        overflowAlignment: OverflowBarAlignment.end,
        spacing: 8,
        children: [
          TextButton(
            onPressed: () => Navigator.maybePop(context),
            child: Text(l10n.devicesCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _current),
            child: Text(l10n.devicesSave),
          ),
        ],
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.devicesOverridesSheetTitle,
              style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            l10n.devicesOverridesSheetDesc,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          if (_current.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                l10n.devicesNoOverrides,
                style: theme.textTheme.bodyMedium,
              ),
            )
          else
            for (final entry in _current.entries.toList())
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(devicePrefName(l10n, entry.key) ?? ''),
                subtitle: Text(overrideValueLabel(l10n, entry.key, entry.value)),
                trailing: IconButton(
                  tooltip: l10n.settingsDevicesRemoveOverride,
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _current.remove(entry.key)),
                ),
              ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _addOverride,
              icon: const Icon(Icons.add),
              label: Text(l10n.devicesAddOverride),
            ),
          ),
        ],
      ),
    );
  }
}

/// Bottom sheet that drives the two-step "pick a setting, then a value"
/// flow. Returns the new (key, value) entry on Save, or `null` on
/// Cancel.
class _AddOverrideSheet extends StatefulWidget {
  final List<OverrideKeySpec> eligible;
  const _AddOverrideSheet({required this.eligible});

  @override
  State<_AddOverrideSheet> createState() => _AddOverrideSheetState();
}

class _AddOverrideSheetState extends State<_AddOverrideSheet> {
  OverrideKeySpec? _picked;
  // Editor state — only the shape that matches `_picked!.kind` is read.
  bool _boolValue = false;
  String? _enumValue;
  final TextEditingController _numCtrl = TextEditingController();
  String? _numError;

  @override
  void dispose() {
    _numCtrl.dispose();
    super.dispose();
  }

  void _commit() {
    final l10n = AppLocalizations.of(context);
    final spec = _picked;
    if (spec == null) return;
    dynamic value;
    switch (spec.kind) {
      case 'bool':
        value = _boolValue;
      case 'enum':
        if (_enumValue == null) return;
        value = _enumValue;
      case 'int':
        final parsed = int.tryParse(_numCtrl.text.trim());
        if (parsed == null) {
          setState(() => _numError = l10n.devicesEnterWholeNumber);
          return;
        }
        value = parsed;
      case 'distance':
        final parsed = parseTypedDecimal(_numCtrl.text);
        if (parsed == null) {
          setState(() => _numError = l10n.devicesEnterNumber);
          return;
        }
        final miles = activeDistanceUnit == DistanceUnit.mi;
        final km = miles ? parsed * kMetresPerMile / 1000 : parsed;
        if (km < 0.1 || km > 10) {
          setState(() => _numError = l10n.prefsValueOutOfRange(
              formatTrimmed(0.1, activeLocaleTag),
              formatTrimmed(miles ? 6.2 : 10, activeLocaleTag)));
          return;
        }
        value = km;
      default:
        return;
    }
    Navigator.pop(context, MapEntry(spec.key, value));
  }

  @override
  Widget build(BuildContext context) => SheetDiscardGuard(
        isDirty: () => _numCtrl.text.trim().isNotEmpty,
        child: _sheet(context),
      );

  Widget _sheet(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final spec = _picked;
    return SheetScaffold(
      padding: const EdgeInsets.all(20),
      actions: OverflowBar(
        alignment: MainAxisAlignment.end,
        overflowAlignment: OverflowBarAlignment.end,
        spacing: 8,
        children: [
          TextButton(
            onPressed: () {
              if (spec != null) {
                setState(() {
                  _picked = null;
                  _enumValue = null;
                  _boolValue = false;
                  _numCtrl.clear();
                  _numError = null;
                });
              } else {
                Navigator.maybePop(context);
              }
            },
            child: Text(spec == null ? l10n.devicesCancel : l10n.devicesBack),
          ),
          if (spec != null) ...[
            FilledButton(
              onPressed:
                  spec.kind == 'enum' && _enumValue == null ? null : _commit,
              child: Text(l10n.devicesAdd),
            ),
          ],
        ],
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(spec == null ? l10n.devicesPickKey : overrideKeyLabel(l10n, spec),
              style: theme.textTheme.titleLarge),
          if (spec != null) ...[
            const SizedBox(height: 4),
            Text(overrideKeyHint(l10n, spec), style: theme.textTheme.bodySmall),
          ],
          const SizedBox(height: 12),
          if (spec == null)
            // Key-picker pass — list the eligible registry entries.
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: widget.eligible.length,
                itemBuilder: (_, i) {
                  final s = widget.eligible[i];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(overrideKeyLabel(l10n, s)),
                    subtitle: Text(overrideKeyHint(l10n, s),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        )),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => setState(() => _picked = s),
                  );
                },
              ),
            )
          else
            // Value-editor pass — switch on the spec's declared kind.
            _buildEditor(spec, theme, l10n),
        ],
      ),
    );
  }

  Widget _buildEditor(
      OverrideKeySpec spec, ThemeData theme, AppLocalizations l10n) {
    switch (spec.kind) {
      case 'bool':
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(overrideKeyLabel(l10n, spec)),
          value: _boolValue,
          onChanged: (v) => setState(() => _boolValue = v),
        );
      case 'enum':
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final opt in spec.options ?? const <String>[])
              RadioListTile<String>(
                contentPadding: EdgeInsets.zero,
                title: Text(overrideValueLabel(l10n, spec.key, opt)),
                value: opt,
                groupValue: _enumValue,
                onChanged: (v) => setState(() => _enumValue = v),
              ),
          ],
        );
      case 'int':
      case 'distance':
        return TextField(
          controller: _numCtrl,
          keyboardType: TextInputType.numberWithOptions(
            decimal: spec.kind == 'distance',
          ),
          decoration: InputDecoration(
            labelText: l10n.devicesValue,
            // A resting label hides the unit until the field is tapped.
            floatingLabelBehavior: FloatingLabelBehavior.always,
            suffixText: spec.kind == 'distance'
                ? UnitFormat.distanceLabel(activeDistanceUnit)
                : null,
            errorText: _numError,
            errorMaxLines: 4,
          ),
        );
    }
    return const SizedBox.shrink();
  }
}
