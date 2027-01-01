import 'package:core_models/core_models.dart' show EventRow;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show FieldColumn, PromptedField, wrappingChoiceChip;

import '../event_park_course_picker.dart'
    show isParkCourseNotLiveError, parkCourseIdForSave;
import '../device_timezone.dart';
import '../column_limits.dart';
import '../auth_error.dart';
import '../backend_timeout.dart';
import '../event_category.dart';
import '../event_gym_template.dart';
import '../event_pricing.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../minor_units.dart';
import '../recurrence.dart'
    show instantForWallInZoneOrLocal, wallTimeInZoneOrLocal;
import '../social_service.dart';
import '../typed_decimal.dart';
import 'char_limit_counter.dart';
import 'event_park_course_picker.dart';
import 'error_state.dart';
import 'full_screen_form.dart';
import 'gym_routine_picker.dart';
import 'session_plan_picker.dart';
import '../screen_names.dart';
import 'confirm_destructive.dart';

/// Full-screen dialog for creating a new event under a club, or editing
/// [existing]. Mirrors the web `EventEditor.svelte` (one-off / weekly /
/// biweekly / monthly, with an optional end date or occurrence count,
/// capacity, a series price for a host who can take payments, and a session
/// plan for a class). As on web, an edit covers the descriptive fields and
/// the park course; the recurrence, the price and the class's plan or
/// routine each have their own write path and are not shown.
/// Presentation goes through [showFullScreenForm], the shared
/// create/edit-entity wrapper.
///
/// Resolves to `'ok'` when the event was saved cleanly, to a localized
/// message when it was created but a follow-up write (its price or its
/// session plan) failed — the caller shows it, and the host fixes it on the
/// event — and to null when the form was dismissed.
Future<String?> showEventFormSheet(
  BuildContext context, {
  required SocialService social,
  required String clubId,
  bool clubIsPublic = true,
  EventRow? existing,
  Future<String?> Function() deviceTimeZone = deviceIanaTimeZoneOrNull,
}) {
  final formKey = GlobalKey<_EventFormState>();
  final l10n = AppLocalizations.of(context);
  return showFullScreenForm<String>(
    context,
    name: ScreenName.eventForm,
    title: existing == null ? l10n.eventFormTitle : l10n.eventEditTitle,
    isDirty: () => formKey.currentState?.isDirty ?? false,
    isBusy: () => formKey.currentState?.isBusy ?? false,
    builder: (_) => _EventForm(
        key: formKey,
        social: social,
        clubId: clubId,
        clubIsPublic: clubIsPublic,
        existing: existing,
        deviceTimeZone: deviceTimeZone),
  );
}

class _EventForm extends StatefulWidget {
  final SocialService social;
  final String clubId;
  // The members-only toggle is only meaningful in a public club (a private
  // club's events are already members-only via the club gate), so it's hidden
  // for a private club.
  final bool clubIsPublic;
  // The event being edited; null for a new one.
  final EventRow? existing;
  // The zone the picked date + time are read in, stamped on the event so its
  // recurrence stays on the organiser's wall clock for every viewer.
  final Future<String?> Function() deviceTimeZone;
  const _EventForm({
    super.key,
    required this.social,
    required this.clubId,
    this.clubIsPublic = true,
    this.existing,
    this.deviceTimeZone = deviceIanaTimeZoneOrNull,
  });

  @override
  State<_EventForm> createState() => _EventFormState();
}

class _EventFormState extends State<_EventForm> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _meetLabel = TextEditingController();
  final _distanceKm = TextEditingController();
  final _durationMin = TextEditingController();
  final _discipline = TextEditingController();
  final _capacity = TextEditingController();
  final _count = TextEditingController();
  final _price = TextEditingController();
  final _currency = TextEditingController(text: 'usd');
  final _salesClose = TextEditingController(text: '0');
  String _category = 'run';
  String _parkCourseId = '';
  String? _parkCourseRefusal;
  DateTime? _until;
  String? _sessionPlanId;
  List<({String id, String title})> _sessionPlans = const [];
  bool _sessionPlansFailed = false;
  // Or one of the club's gym routine templates (decisions § 1869). A class
  // carries one or the other, never both.
  String? _gymRoutineId;
  List<({String id, String title})> _gymRoutines = const [];
  bool _gymRoutinesFailed = false;
  bool _chargesEnabled = false;
  bool _payoutRead = false;
  bool _payoutFailed = false;
  bool _charge = false;
  String _refundPolicy = kDefaultEventRefundPolicy;
  String? _capacityError;
  String? _countError;
  String? _priceError;
  String? _currencyError;
  String? _salesCloseError;
  // Minute precision, like the pickers: the web editor reads and writes the
  // start to the minute, so seconds here would make its first save move the
  // instant every RSVP is keyed to.
  DateTime _starts = defaultEventStart(DateTime.now());

  String _recurrence = 'none'; // none | weekly | biweekly | monthly
  bool _isPublic = true;
  bool _busy = false;
  // Title validation renders inline on the title field; _error stays for
  // save failures only.
  String? _titleError;
  String? _error;
  late String _initialSnapshot;

  // An edit reads and writes the start on the event's own clock, so a host
  // abroad sees the time the event's runners see.
  DateTime? _initialStarts;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) _prefill(e);
    _initialSnapshot = _snapshot();
    if (e == null) {
      _loadPayoutCapability();
      _loadSessionPlans();
      _loadGymRoutines();
    }
  }

  void _prefill(EventRow e) {
    _title.text = e.title;
    _description.text = e.description ?? '';
    _meetLabel.text = e.meetLabel ?? '';
    final distance = e.distanceM;
    if (distance != null) {
      _distanceKm.text = (distance / 1000)
          .toStringAsFixed(2)
          .replaceFirst(RegExp(r'\.?0+$'), '');
    }
    if (e.durationMin case final d?) _durationMin.text = '$d';
    _discipline.text = e.discipline ?? '';
    if (e.capacity case final c?) _capacity.text = '$c';
    _category = e.category;
    _parkCourseId = e.parkCourseId ?? '';
    _isPublic = e.isPublic;
    final wall = wallTimeInZoneOrLocal(e.startsAt, e.timezone);
    _starts = DateTime(wall.year, wall.month, wall.day, wall.hour, wall.minute);
    _initialStarts = _starts;
  }

  /// The instant to write for the start, or null when the host left it alone.
  DateTime? _movedStart() {
    final e = widget.existing;
    if (e == null || _starts == _initialStarts) return null;
    return instantForWallInZoneOrLocal(
        DateTime.utc(_starts.year, _starts.month, _starts.day, _starts.hour,
            _starts.minute),
        e.timezone);
  }

  /// The three option reads run apart, so one that fails leaves the others and
  /// the form usable (L4).
  Future<void> _loadPayoutCapability() async {
    if (_payoutFailed) setState(() => _payoutFailed = false);
    try {
      final payout = await widget.social
          .fetchPayoutCapability()
          .timeout(kBackendLoadTimeout);
      if (!mounted) return;
      final wasDirty = isDirty;
      setState(() {
        _payoutRead = true;
        _chargesEnabled = payout?.chargesEnabled ?? false;
        final seeded = payout?.defaultCurrency;
        if (seeded != null && seeded.isNotEmpty) _currency.text = seeded;
      });
      if (!wasDirty) _initialSnapshot = _snapshot();
    } catch (e) {
      debugPrint('event form payout capability load failed: $e');
      if (mounted) setState(() => _payoutFailed = true);
    }
  }

  Future<void> _loadSessionPlans() async {
    try {
      final plans = await widget.social.fetchSessionPlanOptions();
      if (!mounted) return;
      setState(() {
        _sessionPlans = plans;
        _sessionPlansFailed = false;
      });
    } catch (e) {
      debugPrint('event form session plans load failed: $e');
      if (mounted) setState(() => _sessionPlansFailed = true);
    }
  }

  Future<void> _loadGymRoutines() async {
    try {
      final routines =
          await widget.social.fetchClubGymRoutineOptions(widget.clubId);
      if (!mounted) return;
      setState(() {
        _gymRoutines = routines;
        _gymRoutinesFailed = false;
      });
    } catch (e) {
      debugPrint('event form gym routines load failed: $e');
      if (mounted) setState(() => _gymRoutinesFailed = true);
    }
  }

  String _snapshot() => [
        _title.text,
        _description.text,
        _meetLabel.text,
        _distanceKm.text,
        _durationMin.text,
        _discipline.text,
        _category,
        _parkCourseId,
        _recurrence,
        _isPublic.toString(),
        _starts.toIso8601String(),
        _capacity.text,
        _count.text,
        _until?.toIso8601String() ?? '',
        _sessionPlanId ?? '',
        _gymRoutineId ?? '',
        _charge.toString(),
        _price.text,
        _currency.text,
        _salesClose.text,
        _refundPolicy,
      ].join('\u0000');

  /// A save in flight; the form cannot be closed until it lands.
  bool get isBusy => _busy;

  bool get isDirty => _snapshot() != _initialSnapshot;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _meetLabel.dispose();
    _distanceKm.dispose();
    _durationMin.dispose();
    _discipline.dispose();
    _capacity.dispose();
    _count.dispose();
    _price.dispose();
    _currency.dispose();
    _salesClose.dispose();
    super.dispose();
  }

  // Hiding a field leaves its controller text intact, so a user who types
  // a distance then switches to a class would silently submit it. Clear
  // the now-irrelevant fields the moment the category leaves the set that
  // owns them, mirroring the web editor's pickCategory.
  void _pickCategory(String next) {
    if (_category == next) return;
    setState(() {
      _category = next;
      if (!isAthleticEventCategory(next)) {
        _distanceKm.clear();
      }
      if (next != 'class') {
        _discipline.clear();
        _sessionPlanId = null;
        _gymRoutineId = null;
      }
    });
  }

  Future<void> _pickDateTime() async {
    final earliest = DateTime.now().subtract(const Duration(days: 1));
    final date = await showDatePicker(
      context: context,
      initialDate: _starts,
      // An edited event that already started may keep its own date.
      firstDate: _starts.isBefore(earliest) ? _starts : earliest,
      lastDate: DateTime.now().add(const Duration(days: 365 * 2)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_starts),
    );
    if (time == null || !mounted) return;
    setState(() {
      _starts = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    });
  }

  Future<void> _pickUntil() async {
    final first = DateTime(_starts.year, _starts.month, _starts.day);
    final date = await showDatePicker(
      context: context,
      initialDate: _until ?? DateTime(first.year, first.month, first.day + 28),
      firstDate: first,
      lastDate: DateTime(first.year + 5, first.month, first.day),
    );
    if (date == null || !mounted) return;
    // Inclusive, as web's "Ends on": the series runs to the end of that day.
    setState(() => _until = DateTime(date.year, date.month, date.day, 23, 59, 59));
  }

  Future<void> _submit() async {
    if (refuseTooLong(
        context, [_discipline, _title, _description, _meetLabel])) {
      return;
    }
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    final title = _title.text.trim();
    final capacity = parseOptionalWhole(_capacity.text, min: 1);
    final recurring = _recurrence != 'none';
    final count = recurring
        ? parseOptionalWhole(_count.text, min: 1, max: eventRecurrenceCountMax)
        : (value: null, ok: true);
    final priced = _charge && _chargesEnabled;
    final price = priced ? parseEventPrice(_price.text) : null;
    final currency = priced ? parseCurrencyCode(_currency.text) : null;
    final salesClose = priced
        ? parseOptionalWhole(_salesClose.text,
            min: 0, max: eventSalesCloseMaxMinutes)
        : (value: null, ok: true);
    // An empty title used to return silently — Create looked dead. Flag
    // the field instead (sign_up_screen idiom), and every other refused
    // field beside it, so one press shows everything that needs fixing.
    setState(() {
      _titleError = title.isEmpty ? l10n.eventFormErrTitle : null;
      _capacityError = capacity.ok ? null : l10n.eventFormErrCapacity;
      _countError = count.ok ? null : l10n.eventFormErrCount;
      _priceError = priced && price == null ? l10n.eventFormErrPrice : null;
      _currencyError =
          priced && currency == null ? l10n.eventFormErrCurrency : null;
      _salesCloseError = salesClose.ok ? null : l10n.eventFormErrSalesClose;
    });
    if (title.isEmpty ||
        !capacity.ok ||
        !count.ok ||
        _priceError != null ||
        _currencyError != null ||
        !salesClose.ok) {
      return;
    }
    final athletic = isAthleticEventCategory(_category);
    final distance = athletic ? parseTypedDecimal(_distanceKm.text) : null;
    final duration = int.tryParse(_durationMin.text.trim());
    final discipline = _category == 'class' ? _discipline.text.trim() : null;
    final existing = widget.existing;
    if (existing != null) {
      await _saveEdit(existing,
          title: title,
          distance: distance,
          duration: duration,
          discipline: discipline,
          capacity: capacity.value);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Recurrence mapping mirrors `apps/web/src/lib/social/recurrence.ts`:
      // weekly → FREQ=WEEKLY, biweekly → WEEKLY+INTERVAL=2 (we collapse
      // to "weekly_alt" via a byday hint for v1), monthly → MONTHLY.
      String? freq;
      String? byday;
      switch (_recurrence) {
        case 'weekly':
          freq = 'weekly';
          break;
        case 'biweekly':
          freq = 'biweekly';
          break;
        case 'monthly':
          freq = 'monthly';
          break;
      }
      if (freq != null) {
        // ISO weekday byday hint for repeat-on-same-DOW behaviour.
        const dow = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
        byday = dow[(_starts.weekday - 1) % 7];
      }
      final timezone = await widget.deviceTimeZone();
      final created = await widget.social.createEvent(
        clubId: widget.clubId,
        title: title,
        startsAt: _starts,
        category: _category,
        discipline: discipline,
        gymTemplate: _category == 'class'
            ? gymTemplateFromInputs(discipline, duration)
            : null,
        description:
            _description.text.trim().isEmpty ? null : _description.text.trim(),
        durationMin: duration,
        meetLabel:
            _meetLabel.text.trim().isEmpty ? null : _meetLabel.text.trim(),
        distanceM: distance == null ? null : distance * 1000,
        capacity: capacity.value,
        recurrenceFreq: freq,
        recurrenceUntil: freq == null ? null : _until,
        recurrenceCount: freq == null ? null : count.value,
        // `recurrence_byday` is a text[] column — wrap the single
        // weekday code in a one-element list so postgrest receives a
        // JSON array, not a bare string.
        recurrenceByDay: byday == null ? null : [byday],
        // In a private club every event is members-only regardless; the toggle
        // is hidden there and we leave this public (the column is moot — the
        // club gate already restricts read + discovery skips the club).
        isPublic: widget.clubIsPublic ? _isPublic : true,
        timezone: timezone,
        parkCourseId: parkCourseIdForSave(_category, _parkCourseId),
      );
      // Pricing and the session plan are separate writes with their own
      // gates (the charges-enabled trigger, the organiser trigger). The event
      // exists whichever of them fails, so a failure is reported, not retried
      // here — a second Create would make a second event.
      String? followUpFailure;
      if (priced) {
        try {
          await widget.social.setEventPricing(
            eventId: created.id,
            priceCents: toMinorUnits(price!, currency!),
            currency: currency,
            refundPolicy: _refundPolicy,
            salesCloseOffsetMinutes: salesClose.value ?? 0,
          );
        } catch (pe) {
          debugPrint('event pricing write failed: $pe');
          followUpFailure = l10n.eventFormPricingFailed;
        }
      }
      if (_category == 'class' && _sessionPlanId != null) {
        try {
          await widget.social.setEventSessionPlan(created.id, _sessionPlanId);
        } catch (se) {
          debugPrint('event session plan attach failed: $se');
          followUpFailure ??= l10n.eventFormSessionPlanFailed;
        }
      } else if (_category == 'class' && _gymRoutineId != null) {
        try {
          await widget.social.setEventGymRoutine(created.id, _gymRoutineId);
        } catch (ge) {
          debugPrint('event gym routine attach failed: $ge');
          followUpFailure ??= l10n.eventFormGymRoutineFailed;
        }
      }
      if (!mounted) return;
      Navigator.of(context).pop<String?>(followUpFailure ?? 'ok');
    } catch (e) {
      debugPrint('event create failed: $e');
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      setState(() {
        _busy = false;
        if (isParkCourseNotLiveError(e)) {
          _parkCourseRefusal = l10n.eventCoursePickerNotLive;
          _error = l10n.eventCoursePickerNotLiveSummary;
        } else {
          _error = friendlyError(l10n, e);
        }
      });
    }
  }

  /// An athletic event with race sessions or results that becomes a class or
  /// social event hides its leaderboard and race controls, so the host is
  /// asked first, as on web. True when the save may go ahead.
  Future<bool> _confirmCategoryChange(EventRow existing) async {
    if (!isAthleticEventCategory(existing.category) ||
        isAthleticEventCategory(_category)) {
      return true;
    }
    setState(() => _busy = true);
    final atRisk = await widget.social.eventHasAthleticData(existing.id);
    if (!mounted) return false;
    setState(() => _busy = false);
    if (!atRisk) return true;
    final l10n = AppLocalizations.of(context);
    // single-flight: _busy is set across the read above and _submit drops a second tap.
    final ok = await confirmDestructive(
      context,
      title: l10n.eventEditCategoryChangeTitle,
      body: l10n.eventEditCategoryChangeWarning,
      confirmLabel: l10n.eventEditCategoryChangeConfirm,
      confirmKey: const Key('event-form-category-change-confirm'),
    );
    return ok;
  }

  Future<void> _saveEdit(
    EventRow existing, {
    required String title,
    required double? distance,
    required int? duration,
    required String? discipline,
    required int? capacity,
  }) async {
    if (!await _confirmCategoryChange(existing) || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.social.updateEvent(
        existing.id,
        title: title,
        category: _category,
        discipline: discipline,
        gymTemplate: _category == 'class'
            ? gymTemplateFromInputs(discipline, duration)
            : null,
        description: _description.text,
        startsAt: _movedStart(),
        durationMin: duration,
        meetLabel: _meetLabel.text,
        distanceM: distance == null ? null : distance * 1000,
        parkCourseId: parkCourseIdForSave(_category, _parkCourseId),
        capacity: capacity,
        isPublic: widget.clubIsPublic ? _isPublic : true,
      );
      if (!mounted) return;
      Navigator.of(context).pop<String?>('ok');
    } catch (e) {
      debugPrint('event update failed: $e');
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      setState(() {
        _busy = false;
        if (isParkCourseNotLiveError(e)) {
          _parkCourseRefusal = l10n.eventCoursePickerNotLive;
          _error = l10n.eventCoursePickerNotLiveSummary;
        } else {
          _error = friendlyError(l10n, e);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final athletic = isAthleticEventCategory(_category);
    // An edit leaves the recurrence, the price and the class's plan or
    // routine alone: each has its own write path, as on web.
    final editing = widget.existing != null;
    return FullScreenFormBody(
      save: EditorSave(
        label: editing ? l10n.eventEditSave : l10n.eventFormCreate,
        busy: _busy,
        onPressed: _submit,
      ),
      children: [
            Text(l10n.eventEditorCategory, style: theme.textTheme.labelLarge),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              children: [
                for (final option in [
                  ('run', l10n.eventEditorCatRun),
                  ('cycle', l10n.eventEditorCatCycle),
                  ('class', l10n.eventEditorCatClass),
                  ('social', l10n.eventEditorCatSocial),
                ])
                  wrappingChoiceChip(
                    label: option.$2,
                    selected: _category == option.$1,
                    onSelected: (_) => _pickCategory(option.$1),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              l10n.eventEditorCategoryHint,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            FieldColumn(children: [
              if (_category == 'class') ...[
                TextField(
                  controller: _discipline,
                  buildCounter: charLimitCounter(_discipline, 60),
                  decoration: InputDecoration(
                    labelText: l10n.eventEditorDiscipline,
                    hintText: l10n.eventEditorDisciplinePlaceholder,
                  ),
                ),
                if (!editing) ...[
                if (_sessionPlansFailed)
                  AppErrorState.inline(
                    key: const Key('event-form-session-plan-error'),
                    message: l10n.eventFormSessionPlansLoadFailed,
                    onRetry: _loadSessionPlans,
                  )
                else
                SessionPlanPicker(
                  fieldKey: const Key('event-form-session-plan'),
                  value: _sessionPlanId,
                  plans: _sessionPlans,
                  onChanged: (v) => setState(() {
                    _sessionPlanId = v;
                    if (v != null) _gymRoutineId = null;
                  }),
                ),
                if (_gymRoutinesFailed)
                  AppErrorState.inline(
                    key: const Key('event-form-gym-routine-error'),
                    message: l10n.eventFormGymRoutinesLoadFailed,
                    onRetry: _loadGymRoutines,
                  )
                else
                GymRoutinePicker(
                  fieldKey: const Key('event-form-gym-routine'),
                  value: _gymRoutineId,
                  routines: _gymRoutines,
                  onChanged: (v) => setState(() {
                    _gymRoutineId = v;
                    if (v != null) _sessionPlanId = null;
                  }),
                ),
                ],
              ],
              TextField(
                controller: _title,
                autofocus: true,
                buildCounter: charLimitCounter(_title, 120),
                decoration: InputDecoration(
                  labelText: l10n.eventFormTitleLabel,
                  errorText: _titleError,
                ),
                onChanged: (_) {
                  if (_titleError != null) setState(() => _titleError = null);
                },
              ),
              InkWell(
                onTap: _pickDateTime,
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: l10n.eventFormStartsAt,
                    suffixIcon: const Icon(Icons.event),
                  ),
                  child: Text(formatDateTime(
                      _starts, localeToTag(Localizations.localeOf(context)))),
                ),
              ),
              TextField(
                controller: _description,
                maxLines: 3,
                buildCounter: charLimitCounter(
                    _description, columnLength('events.description')),
                decoration: InputDecoration(
                  labelText: l10n.eventFormDescriptionLabel,
                ),
              ),
              TextField(
                controller: _meetLabel,
                buildCounter: charLimitCounter(_meetLabel, 120),
                decoration: InputDecoration(
                  labelText: l10n.eventFormMeetLabel,
                  hintText: l10n.eventFormMeetHint,
                ),
              ),
              Row(
                children: [
                  if (athletic) ...[
                    Expanded(
                      child: TextField(
                        controller: _distanceKm,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: l10n.eventFormDistanceLabel,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: TextField(
                      controller: _durationMin,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: l10n.eventFormDurationLabel,
                      ),
                    ),
                  ),
                ],
              ),
              if (athletic) ...[
                const SizedBox(height: 8),
                EventParkCoursePicker(
                  social: widget.social,
                  initialCourseId: widget.existing?.parkCourseId,
                  refusal: _parkCourseRefusal,
                  onChanged: (id) => setState(() {
                    _parkCourseId = id ?? '';
                    _parkCourseRefusal = null;
                  }),
                ),
              ],
              TextField(
                key: const Key('event-form-capacity'),
                controller: _capacity,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: l10n.eventFormCapacity,
                  helperText: l10n.eventFormCapacityHint,
                  errorText: _capacityError,
                ),
                onChanged: (_) {
                  if (_capacityError != null) {
                    setState(() => _capacityError = null);
                  }
                },
              ),
            ]),
            if (!editing) ...[
            const SizedBox(height: 12),
            Text(l10n.eventFormRecurrence, style: theme.textTheme.labelLarge),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              children: [
                for (final option in [
                  ('none', l10n.eventFormRecurOneOff),
                  ('weekly', l10n.eventFormRecurWeekly),
                  ('biweekly', l10n.eventFormRecurBiweekly),
                  ('monthly', l10n.eventFormRecurMonthly),
                ])
                  wrappingChoiceChip(
                    label: option.$2,
                    selected: _recurrence == option.$1,
                    onSelected: (_) =>
                        setState(() => _recurrence = option.$1),
                  ),
              ],
            ),
            if (_recurrence != 'none') ...[
              const SizedBox(height: 8),
              FieldColumn(children: [
                InkWell(
                  key: const Key('event-form-until'),
                  onTap: _pickUntil,
                  child: InputDecorator(
                    decoration: InputDecoration(
                      labelText: l10n.eventFormEndsOn,
                      suffixIcon: _until == null
                          ? const Icon(Icons.event)
                          : IconButton(
                              tooltip: l10n.eventFormEndsOnClear,
                              icon: const Icon(Icons.clear),
                              onPressed: () => setState(() => _until = null),
                            ),
                    ),
                    child: Text(_until == null
                        ? l10n.eventFormEndsOnNone
                        : formatDateMed(_until!,
                            localeToTag(Localizations.localeOf(context)))),
                  ),
                ),
                TextField(
                  key: const Key('event-form-count'),
                  controller: _count,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: l10n.eventFormEndAfter,
                    helperText: l10n.eventFormRepeatEndHint,
                    helperMaxLines: 3,
                    errorText: _countError,
                  ),
                  onChanged: (_) {
                    if (_countError != null) setState(() => _countError = null);
                  },
                ),
              ]),
            ],
            ],
            if (widget.clubIsPublic) ...[
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: !_isPublic,
                onChanged: (v) => setState(() => _isPublic = !v),
                title: Text(l10n.eventEditorMembersOnlyToggle),
                subtitle: Text(l10n.eventEditorMembersOnlyHint),
              ),
            ],
            if (!editing) ...[
            const SizedBox(height: 4),
            SwitchListTile(
              key: const Key('event-form-charge'),
              contentPadding: EdgeInsets.zero,
              value: _charge && _chargesEnabled,
              onChanged: _chargesEnabled
                  ? (v) => setState(() => _charge = v)
                  : null,
              title: Text(l10n.eventFormCharge),
              subtitle: _payoutFailed
                  ? null
                  : Text(!_payoutRead
                      ? l10n.commonLoading
                      : _chargesEnabled
                          ? l10n.eventFormChargeHint
                          : l10n.eventFormChargeNeedsPayout),
            ),
            if (_payoutFailed)
              AppErrorState.inline(
                key: const Key('event-form-payout-error'),
                message: l10n.eventFormPayoutLoadFailed,
                onRetry: _loadPayoutCapability,
              ),
            if (_charge && _chargesEnabled) ...[
              FieldColumn(children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        key: const Key('event-form-price'),
                        controller: _price,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          labelText: l10n.eventFormPrice,
                          errorText: _priceError,
                        ),
                        onChanged: (_) {
                          if (_priceError != null) {
                            setState(() => _priceError = null);
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        key: const Key('event-form-currency'),
                        controller: _currency,
                        maxLength: 3,
                        decoration: InputDecoration(
                          labelText: l10n.eventFormCurrency,
                          errorText: _currencyError,
                          counterText: '',
                        ),
                        onChanged: (_) {
                          if (_currencyError != null) {
                            setState(() => _currencyError = null);
                          }
                        },
                      ),
                    ),
                  ],
                ),
                PromptedField(
                  prompt: l10n.eventFormSalesClose,
                  field: TextField(
                    key: const Key('event-form-sales-close'),
                    controller: _salesClose,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      helperText: l10n.eventFormSalesCloseHint,
                      helperMaxLines: 2,
                      errorText: _salesCloseError,
                    ),
                    onChanged: (_) {
                      if (_salesCloseError != null) {
                        setState(() => _salesCloseError = null);
                      }
                    },
                  ),
                ),
                DropdownButtonFormField<String>(
                  key: const Key('event-form-refund-policy'),
                  initialValue: _refundPolicy,
                  isExpanded: true,
                  decoration:
                      InputDecoration(labelText: l10n.eventFormRefundPolicy),
                  items: [
                    for (final p in kEventRefundPolicies)
                      DropdownMenuItem<String>(
                        value: p,
                        child: Text(eventRefundPolicyLabel(l10n, p)),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _refundPolicy = v);
                  },
                ),
              ]),
            ],
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
          ],
        );
  }

}

/// A new event's default start: tomorrow, an hour later than [now], to the
/// minute. Stepped through the calendar so a DST change overnight still lands
/// on tomorrow's wall-clock hour.
@visibleForTesting
DateTime defaultEventStart(DateTime now) =>
    DateTime(now.year, now.month, now.day + 1, now.hour + 1, now.minute);
