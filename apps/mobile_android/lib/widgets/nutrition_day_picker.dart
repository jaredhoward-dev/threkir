import 'package:flutter/gestures.dart' show Drag;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show FocusSemanticEvent;
import 'package:ui_kit/ui_kit.dart';

import '../a11y_announce.dart';
import '../diary_day.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../l10n/number_format.dart';
import '../nutrition_totals.dart' show ringFraction;
import 'text_measure.dart';

/// The Nutrition tab's day picker: a week that slides, opening into a month
/// that slides too.
///
/// A day in [caloriesByDay] is a day with food on it, 0 kcal included; a day
/// that is absent has nothing logged, once it is one of [knownDays]. The bar
/// is measured against that day's own goal and stops there: how far over
/// a day went is the summary's to say.
class NutritionDayPicker extends StatefulWidget {
  /// The `YYYY-MM-DD` day the diary shows.
  final String selected;
  final DateTime now;

  /// The furthest day that can be picked, today when null.
  final String? latest;

  /// The runner's `week_start_day`: 'monday' or 'sunday'.
  final String weekStartDay;
  final Map<String, int> caloriesByDay;

  /// Each day's own goal, which its exercise raises. A day without one shows
  /// that food was logged and claims no share of a goal.
  final Map<String, int> goals;

  /// The days whose food has loaded. A past day outside them is unknown, not
  /// empty.
  final Set<String> knownDays;
  final ValueChanged<String> onSelect;

  /// Called after the frame with the days a week or month shows, when it
  /// comes into view.
  final ValueChanged<({String from, String to})>? onRangeShown;

  const NutritionDayPicker({
    super.key,
    required this.selected,
    required this.now,
    this.latest,
    required this.weekStartDay,
    required this.caloriesByDay,
    required this.goals,
    required this.knownDays,
    required this.onSelect,
    this.onRangeShown,
  });

  @override
  State<NutritionDayPicker> createState() => _NutritionDayPickerState();
}

class _NutritionDayPickerState extends State<NutritionDayPicker> {
  bool _monthOpen = false;

  /// The first day of the week, or month, holding the furthest day: page 0,
  /// with older ones after it.
  late DateTime _last;

  /// The first day of the week, or month, on screen.
  late DateTime _shown;
  PageController? _pages;
  Drag? _drag;
  final _titleKey = GlobalKey();
  final _titleFocus = FocusNode();

  String get _todayIso => isoDateOf(widget.now);
  String get _latestIso => widget.latest ?? _todayIso;

  DateTime _dayOf(String iso) =>
      diaryWindow(iso)?.start ?? diaryWindow(_todayIso)!.start;

  DateTime _weekOf(String iso) {
    final day = _dayOf(iso);
    final first = widget.weekStartDay == 'sunday'
        ? DateTime.sunday
        : DateTime.monday;
    return DateTime(day.year, day.month, day.day - (day.weekday - first) % 7);
  }

  DateTime _startOf(String iso) {
    if (!_monthOpen) return _weekOf(iso);
    final day = _dayOf(iso);
    return DateTime(day.year, day.month);
  }

  int _pageOf(DateTime start) {
    if (_monthOpen) {
      final months = (_last.year - start.year) * 12 + _last.month - start.month;
      return months < 0 ? 0 : months;
    }
    // UTC midnights, so a clock change inside the span cannot lose a week.
    final days = DateTime.utc(
      _last.year,
      _last.month,
      _last.day,
    ).difference(DateTime.utc(start.year, start.month, start.day)).inDays;
    return days < 0 ? 0 : days ~/ 7;
  }

  DateTime _startAt(int page) => _monthOpen
      ? DateTime(_last.year, _last.month - page)
      : DateTime(_last.year, _last.month, _last.day - 7 * page);

  List<String> _weekDays(DateTime week) => trailingDates(
    isoDateOf(DateTime(week.year, week.month, week.day + 6)),
    7,
  );

  List<String> _daysFrom(DateTime start) {
    if (!_monthOpen) return _weekDays(start);
    final last = DateTime(start.year, start.month + 1, 0);
    return trailingDates(isoDateOf(last), last.day);
  }

  /// The day that stands for what is on screen: the selected one when it is
  /// there, else one from the middle.
  String get _shownDay {
    final days = _daysFrom(_shown);
    return days.contains(widget.selected)
        ? widget.selected
        : days[days.length ~/ 2];
  }

  @override
  void initState() {
    super.initState();
    _openAt(widget.selected);
  }

  @override
  void didUpdateWidget(NutritionDayPicker old) {
    super.didUpdateWidget(old);
    final day = widget.selected != old.selected ? widget.selected : _shownDay;
    if (_startOf(_latestIso) != _last) {
      _openAt(day);
    } else if (_startOf(day) != _shown) {
      _slideTo(_startOf(day));
    }
  }

  @override
  void dispose() {
    _pages?.dispose();
    _titleFocus.dispose();
    super.dispose();
  }

  void _openAt(String iso) {
    _last = _startOf(_latestIso);
    final page = _pageOf(_startOf(iso));
    _shown = _startAt(page);
    final old = _pages;
    _pages = PageController(initialPage: page);
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    _report();
  }

  void _slideTo(DateTime start) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pages = _pages;
      if (!mounted || pages == null || !pages.hasClients) return;
      final page = _pageOf(start);
      // A long way back jumps: sliding there would show, and have the host
      // load, every page in between.
      if (reduceMotion(context) || (page - _pageOf(_shown)).abs() > 1) {
        pages.jumpToPage(page);
      } else {
        pages.animateToPage(
          page,
          duration: AppMotion.standard,
          curve: AppMotion.curveStandard,
        );
      }
    });
  }

  void _report() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final days = _daysFrom(_shown);
      widget.onRangeShown?.call((from: days.first, to: days.last));
    });
  }

  /// Opening keeps to the days on screen; closing goes back to the selected
  /// day.
  void _toggleMonth() {
    final day = _monthOpen ? widget.selected : _shownDay;
    setState(() => _monthOpen = !_monthOpen);
    _openAt(day);
  }

  void _pick(String iso) {
    if (_monthOpen) {
      setState(() => _monthOpen = false);
      _openAt(iso);
      _returnToTitle(iso);
    }
    if (iso != widget.selected) widget.onSelect(iso);
  }

  void _goToday() {
    final week = _weekOf(_todayIso);
    if (!_monthOpen) {
      if (week != _shown) _slideTo(week);
      _returnToTitle(_todayIso);
    }
    _pick(_todayIso);
  }

  /// The control just used is about to leave the screen, so its focus goes to
  /// the title, which stays and names the day.
  void _returnToTitle(String iso) {
    final tag = localeToTag(Localizations.localeOf(context));
    announceForAccessibility(
      context,
      _dayName(iso, AppLocalizations.of(context), tag),
    );
    _titleFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _titleKey.currentContext?.findRenderObject()?.sendSemanticsEvent(
        const FocusSemanticEvent(),
      );
    });
  }

  void _stepMonth(int page) {
    _pages!.jumpToPage(page);
    final tag = localeToTag(Localizations.localeOf(context));
    announceForAccessibility(context, formatMonthYear(_startAt(page), tag));
  }

  void _startDrag(DragStartDetails details) {
    final pages = _pages!;
    if (!pages.hasClients) return;
    _drag = pages.position.drag(details, () => _drag = null);
  }

  /// The days on screen, named while the selected day is not one of them. The
  /// month names itself.
  String? _browsing(String tag) {
    final days = _daysFrom(_shown);
    if (_monthOpen || days.contains(widget.selected)) return null;
    final from = _dayOf(days.first);
    final to = _dayOf(days.last);
    final year = _dayOf(_todayIso).year;
    return formatDateRange(
      from,
      to,
      tag,
      withYear: from.year != year || to.year != year,
    );
  }

  String _dayName(String iso, AppLocalizations l10n, String tag) {
    final day = _dayOf(iso);
    if (isDiaryToday(iso, widget.now)) {
      return l10n.nutritionDayTodayDate(formatDateShort(day, tag));
    }
    return day.year == _dayOf(_todayIso).year
        ? formatDowDateShort(day, tag)
        : formatDowDateMed(day, tag);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    final browsing = _browsing(tag);
    final awayFromToday =
        !isDiaryToday(widget.selected, widget.now) ||
        !_daysFrom(_shown).contains(_todayIso);

    return ListCard.flush(
      margin: EdgeInsets.zero,
      // A sideways drag anywhere on the card moves its pages, never the tab
      // view the card sits in.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onHorizontalDragStart: _startDrag,
        onHorizontalDragUpdate: (details) => _drag?.update(details),
        onHorizontalDragEnd: (details) => _drag?.end(details),
        onHorizontalDragCancel: () => _drag?.cancel(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.xs,
            AppSpace.xs,
            AppSpace.xs,
            AppSpace.sm,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  MergeSemantics(
                    key: _titleKey,
                    child: Semantics(
                      expanded: _monthOpen,
                      child: Tooltip(
                        message: _monthOpen
                            ? l10n.nutritionCalendarClose
                            : l10n.nutritionCalendarOpen,
                        child: TextButton(
                          focusNode: _titleFocus,
                          style: TextButton.styleFrom(
                            foregroundColor: theme.colorScheme.onSurface,
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpace.sm,
                            ),
                          ),
                          onPressed: _toggleMonth,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _dayName(widget.selected, l10n, tag),
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    if (browsing != null)
                                      Text(
                                        browsing,
                                        style: theme.textTheme.labelLarge
                                            ?.copyWith(
                                              color: theme
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                            ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: AppSpace.xs),
                              Icon(
                                _monthOpen
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                                size: AppIconSize.leading,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (awayFromToday)
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: _goToday,
                      child: Text(l10n.nutritionDayToday),
                    ),
                ],
              ),
              LayoutBuilder(
                builder: (context, constraints) {
                  final type = _DayType.fit(
                    context,
                    constraints.maxWidth / 7,
                    _weekOf(_todayIso),
                    tag,
                  );
                  return _monthOpen
                      ? _month(type, theme, l10n, tag)
                      : _pager(
                          _DayFace.blank(type: type, weekday: true),
                          (week) => _dayRow(_weekDays(week), type, l10n, tag),
                        );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// A page view takes its height from outside, so [blank], a page with no
  /// days in the same type, gives it one that grows with the reader's text.
  Widget _pager(Widget blank, Widget Function(DateTime start) page) {
    return Stack(
      children: [
        ExcludeSemantics(child: blank),
        Positioned.fill(
          child: PageView.builder(
            key: ObjectKey(_pages),
            controller: _pages,
            reverse: true,
            onPageChanged: (index) {
              setState(() => _shown = _startAt(index));
              _report();
            },
            itemBuilder: (context, index) => page(_startAt(index)),
          ),
        ),
      ],
    );
  }

  Widget _dayRow(
    List<String?> days,
    _DayType type,
    AppLocalizations l10n,
    String tag,
  ) => Row(
    children: [
      for (final iso in days)
        Expanded(
          child: iso == null
              ? const SizedBox.shrink()
              : _day(iso, type, l10n, tag),
        ),
    ],
  );

  Widget _month(
    _DayType type,
    ThemeData theme,
    AppLocalizations l10n,
    String tag,
  ) {
    final page = _pageOf(_shown);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              icon: const Icon(Icons.chevron_left),
              tooltip: l10n.planCalendarPrevMonth,
              onPressed: () => _stepMonth(page + 1),
            ),
            Expanded(
              child: Semantics(
                container: true,
                child: Text(
                  formatMonthYear(_shown, tag),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.chevron_right),
              tooltip: l10n.planCalendarNextMonth,
              onPressed: page > 0 ? () => _stepMonth(page - 1) : null,
            ),
          ],
        ),
        ExcludeSemantics(
          child: Row(
            children: [
              for (final iso in _weekDays(_weekOf(_todayIso)))
                Expanded(
                  child: Text(
                    type.weekdayOf(_dayOf(iso), tag),
                    maxLines: 1,
                    softWrap: false,
                    textAlign: TextAlign.center,
                    style: type.weekday,
                  ),
                ),
            ],
          ),
        ),
        // Six rows, the most a month needs, so nothing below moves while
        // months slide.
        _pager(
          Column(
            children: [
              for (var row = 0; row < 6; row++) _DayFace.blank(type: type),
            ],
          ),
          (month) => _monthDays(month, type, l10n, tag),
        ),
        if (_daysFrom(_shown).any((iso) => (widget.goals[iso] ?? 0) > 0))
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.sm,
              AppSpace.sm,
              AppSpace.sm,
              0,
            ),
            child: Semantics(
              container: true,
              child: Text(
                l10n.nutritionCalendarKey,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _monthDays(
    DateTime month,
    _DayType type,
    AppLocalizations l10n,
    String tag,
  ) {
    final days = _daysFrom(month);
    final lead = _weekDays(_weekOf(days.first)).indexOf(days.first);
    final cells = <String?>[
      for (var i = 0; i < lead; i++) null,
      ...days,
      for (var i = lead + days.length; i % 7 != 0; i++) null,
    ];
    return Column(
      children: [
        for (var row = 0; row < cells.length; row += 7)
          _dayRow(cells.sublist(row, row + 7), type, l10n, tag),
      ],
    );
  }

  Widget _day(String iso, _DayType type, AppLocalizations l10n, String tag) {
    final day = _dayOf(iso);
    final known =
        iso.compareTo(_todayIso) > 0 || widget.knownDays.contains(iso);
    final calories = known ? widget.caloriesByDay[iso] : null;
    final name = _dayName(iso, l10n, tag);
    final enabled = iso.compareTo(_latestIso) <= 0;
    final selected = iso == widget.selected;
    final onTap = enabled ? () => _pick(iso) : null;
    final goal = widget.goals[iso] ?? 0;
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      selected: selected,
      label: !known
          ? name
          : calories == null
          ? l10n.nutritionCalendarDayEmpty(name)
          : l10n.nutritionCalendarDayLogged(
              name,
              formatInteger(calories.toDouble(), tag),
            ),
      value: goal > 0
          ? l10n.commonLabelValue(
              l10n.nutritionGoalLine,
              '${formatInteger(goal.toDouble(), tag)} kcal',
            )
          : null,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected
            ? Theme.of(context).colorScheme.primary
            : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: _DayFace(
            type: type,
            weekday: _monthOpen ? null : type.weekdayOf(day, tag),
            number: '${day.day}',
            logged: calories != null,
            fill: ringFraction(calories ?? 0, widget.goals[iso]),
            selected: selected,
            enabled: enabled,
          ),
        ),
      ),
    );
  }
}

/// How a day is written in a column of a given width: the short weekday when
/// all seven fit, else one letter, and a number that never leaves its column.
class _DayType {
  final bool narrowWeekday;
  final TextStyle weekday;
  final TextStyle number;

  const _DayType._(this.narrowWeekday, this.weekday, this.number);

  factory _DayType.fit(
    BuildContext context,
    double column,
    DateTime week,
    String tag,
  ) {
    final text = Theme.of(context).textTheme;
    final lane = column - AppSpace.xs;
    final weekday = text.labelMedium!;
    final number = text.titleMedium!.copyWith(fontWeight: FontWeight.w700);
    final short = widestLabel(context, [
      for (var i = 0; i < 7; i++)
        formatDow(DateTime(week.year, week.month, week.day + i), tag),
    ], weekday);
    final digits = widestLabel(context, [
      for (var d = 20; d < 30; d++) '$d',
    ], number);
    return _DayType._(
      short > lane,
      weekday,
      digits <= lane
          ? number
          : number.copyWith(fontSize: number.fontSize! * lane / digits),
    );
  }

  String weekdayOf(DateTime day, String tag) =>
      narrowWeekday ? formatDowNarrow(day, tag) : formatDow(day, tag);
}

class _DayFace extends StatelessWidget {
  final _DayType type;

  /// Null in the month, whose weekdays head the columns.
  final String? weekday;
  final String number;

  final bool logged;

  /// How much of its goal the day reached, null when it has none.
  final double? fill;
  final bool selected;
  final bool enabled;

  const _DayFace({
    required this.type,
    required this.weekday,
    required this.number,
    required this.logged,
    required this.fill,
    required this.selected,
    required this.enabled,
  });

  const _DayFace.blank({required this.type, bool weekday = false})
    : weekday = weekday ? _blank : null,
      number = _blank,
      logged = false,
      fill = null,
      selected = false,
      enabled = true;

  static const _blank = '\u00a0';

  /// A bar against the day's goal, or a dot when there is none to measure by.
  Widget _mark(ThemeData theme) {
    final scheme = theme.colorScheme;
    if (fill == null) {
      return SizedBox.square(
        dimension: ProgressBar.height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: selected ? scheme.onPrimary : scheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
      child: selected
          ? _onSelected(theme, ProgressBar(value: fill, fill: scheme.onPrimary))
          : ProgressBar(value: fill, fill: scheme.secondary),
    );
  }

  /// The bar's own track and fill are close to the selected day's colour, so
  /// there it is drawn in the ink the day's text uses.
  Widget _onSelected(ThemeData theme, Widget bar) => Theme(
    data: theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(
        surfaceContainerHighest: theme.colorScheme.primary,
        outlineVariant: theme.colorScheme.onPrimary,
      ),
    ),
    child: bar,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = selected
        ? scheme.onPrimary
        : enabled
        ? scheme.onSurface
        : scheme.onSurfaceVariant;

    // The strut makes every script's line one height, the blank day's too.
    Widget line(String text, TextStyle style) => Text(
      text,
      maxLines: 1,
      softWrap: false,
      textAlign: TextAlign.center,
      style: style.copyWith(color: ink),
      strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
    );

    final face = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (weekday case final weekday?) line(weekday, type.weekday),
            line(
              number,
              enabled
                  ? type.number
                  : type.number.copyWith(fontWeight: FontWeight.w400),
            ),
            const SizedBox(height: AppSpace.xxs),
            SizedBox(
              height: ProgressBar.height,
              child: logged ? _mark(theme) : null,
            ),
          ],
        ),
      ),
    );
    return enabled
        ? face
        : Opacity(opacity: AppTheme.dimmedSubtreeOpacity, child: face);
  }
}
