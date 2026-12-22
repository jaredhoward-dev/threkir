import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../diary_day.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../l10n/number_format.dart';
import '../nutrition_totals.dart' show ringFraction;
import 'text_measure.dart';

/// The Nutrition tab's day picker: a week that slides, opening into a month.
///
/// A day in [caloriesByDay] is a day with food on it, 0 kcal included; a day
/// that is absent has nothing logged. The bar stops at the goal: how far over
/// a day went is the summary's to say.
class NutritionDayPicker extends StatefulWidget {
  /// The `YYYY-MM-DD` day the diary shows.
  final String selected;
  final DateTime now;

  /// The furthest day that can be picked, today when null.
  final String? latest;
  final Map<String, int> caloriesByDay;
  final int? goal;
  final ValueChanged<String> onSelect;

  /// Called after the frame with the days a week or month shows, when it
  /// comes into view.
  final ValueChanged<({String from, String to})>? onRangeShown;

  const NutritionDayPicker({
    super.key,
    required this.selected,
    required this.now,
    this.latest,
    required this.caloriesByDay,
    required this.goal,
    required this.onSelect,
    this.onRangeShown,
  });

  @override
  State<NutritionDayPicker> createState() => _NutritionDayPickerState();
}

class _NutritionDayPickerState extends State<NutritionDayPicker> {
  int? _firstDow;

  /// The week holding the furthest day: page 0, with older weeks after it.
  late DateTime _lastWeek;
  late DateTime _shownWeek;
  PageController? _pages;

  /// The first of the open month, null while the week shows.
  DateTime? _month;

  String get _todayIso => isoDateOf(widget.now);
  String get _latestIso => widget.latest ?? _todayIso;

  DateTime _dayOf(String iso) =>
      diaryWindow(iso)?.start ?? diaryWindow(_todayIso)!.start;

  DateTime _weekOf(String iso) {
    final day = _dayOf(iso);
    final back = (day.weekday - _firstDow!) % 7;
    return DateTime(day.year, day.month, day.day - back);
  }

  DateTime _monthOf(String iso) {
    final day = _dayOf(iso);
    return DateTime(day.year, day.month);
  }

  /// UTC midnights, so a clock change inside the span cannot lose a week.
  int _pageOf(DateTime week) {
    final days = DateTime.utc(_lastWeek.year, _lastWeek.month, _lastWeek.day)
        .difference(DateTime.utc(week.year, week.month, week.day))
        .inDays;
    return days < 0 ? 0 : days ~/ 7;
  }

  DateTime _weekAt(int page) =>
      DateTime(_lastWeek.year, _lastWeek.month, _lastWeek.day - 7 * page);

  List<String> _weekDays(DateTime week) => trailingDates(
      isoDateOf(DateTime(week.year, week.month, week.day + 6)), 7);

  List<String> _monthDays(DateTime month) {
    final last = DateTime(month.year, month.month + 1, 0);
    return trailingDates(isoDateOf(last), last.day);
  }

  List<String> get _shownDays =>
      _month == null ? _weekDays(_shownWeek) : _monthDays(_month!);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final firstDow = MaterialLocalizations.of(context).firstDayOfWeekIndex;
    if (firstDow == _firstDow) return;
    _firstDow = firstDow;
    _openAt(_weekOf(widget.selected));
  }

  @override
  void didUpdateWidget(NutritionDayPicker old) {
    super.didUpdateWidget(old);
    final moved = widget.selected != old.selected;
    final target = moved ? _weekOf(widget.selected) : _shownWeek;
    if (_month != null) {
      if (moved && _month != _monthOf(widget.selected)) {
        _month = _monthOf(widget.selected);
        _report();
      }
      if (moved || _weekOf(_latestIso) != _lastWeek) {
        _openAt(target, report: false);
      }
    } else if (_weekOf(_latestIso) != _lastWeek) {
      _openAt(target);
    } else if (target != _shownWeek) {
      _slideTo(_pageOf(target));
    }
  }

  @override
  void dispose() {
    _pages?.dispose();
    super.dispose();
  }

  void _openAt(DateTime week, {bool report = true}) {
    _lastWeek = _weekOf(_latestIso);
    final page = _pageOf(week);
    _shownWeek = _weekAt(page);
    final old = _pages;
    _pages = PageController(initialPage: page);
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    if (report) _report();
  }

  void _slideTo(int page) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pages = _pages;
      if (!mounted || pages == null || !pages.hasClients) return;
      // A long way back jumps: sliding there would show, and have the host
      // load, every week in between.
      if (reduceMotion(context) || (page - _pageOf(_shownWeek)).abs() > 1) {
        pages.jumpToPage(page);
      } else {
        pages.animateToPage(page,
            duration: AppMotion.standard, curve: AppMotion.curveStandard);
      }
    });
  }

  void _report() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final days = _shownDays;
      widget.onRangeShown?.call((from: days.first, to: days.last));
    });
  }

  void _showMonth(DateTime? month) {
    setState(() => _month = month);
    if (month == null) {
      _openAt(_weekOf(widget.selected));
    } else {
      _report();
    }
  }

  void _pick(String iso) {
    if (_month != null) {
      setState(() => _month = null);
      _openAt(_weekOf(iso));
    }
    if (iso != widget.selected) widget.onSelect(iso);
  }

  void _goToday() {
    final week = _weekOf(_todayIso);
    if (_month == null && week != _shownWeek) _slideTo(_pageOf(week));
    _pick(_todayIso);
  }

  String _dayName(String iso, AppLocalizations l10n, String tag) {
    final day = _dayOf(iso);
    if (isDiaryToday(iso, widget.now)) {
      return '${l10n.nutritionDayToday}, ${formatDateShort(day, tag)}';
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
    final month = _month;
    final awayFromToday = !isDiaryToday(widget.selected, widget.now) ||
        !_shownDays.contains(_todayIso);

    return ListCard.flush(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            AppSpace.xs, AppSpace.xs, AppSpace.xs, AppSpace.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Tooltip(
                  message: month == null
                      ? l10n.nutritionCalendarOpen
                      : l10n.nutritionCalendarClose,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: theme.colorScheme.onSurface,
                      minimumSize: const Size(48, 48),
                      padding:
                          const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                    ),
                    onPressed: () => _showMonth(
                        month == null ? _monthOf(widget.selected) : null),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            _dayName(widget.selected, l10n, tag),
                            style: theme.textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: AppSpace.xs),
                        Icon(
                          month == null ? Icons.expand_more : Icons.expand_less,
                          size: AppIconSize.leading,
                        ),
                      ],
                    ),
                  ),
                ),
                if (awayFromToday)
                  TextButton(
                    style:
                        TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: _goToday,
                    child: Text(l10n.nutritionDayToday),
                  ),
              ],
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                final type = _DayType.fit(
                    context, constraints.maxWidth / 7, _shownWeek, tag);
                return month == null
                    ? _week(type, l10n, tag)
                    : _monthGrid(month, type, theme, l10n, tag);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _week(_DayType type, AppLocalizations l10n, String tag) {
    return Stack(
      children: [
        // A page view takes its height from outside, so a blank day in the
        // same type gives the row one that grows with the reader's text.
        ExcludeSemantics(child: _DayFace.blank(type: type)),
        Positioned.fill(
          child: PageView.builder(
            key: ObjectKey(_pages),
            controller: _pages,
            reverse: true,
            onPageChanged: (page) {
              setState(() => _shownWeek = _weekAt(page));
              _report();
            },
            itemBuilder: (context, page) => Row(
              children: [
                for (final iso in _weekDays(_weekAt(page)))
                  Expanded(child: _day(iso, type, l10n, tag, weekday: true)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _monthGrid(DateTime month, _DayType type, ThemeData theme,
      AppLocalizations l10n, String tag) {
    final days = _monthDays(month);
    final lead = (month.weekday - _firstDow!) % 7;
    final cells = <String?>[
      for (var i = 0; i < lead; i++) null,
      ...days,
      for (var i = lead + days.length; i % 7 != 0; i++) null,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              icon: const Icon(Icons.chevron_left),
              tooltip: l10n.planCalendarPrevMonth,
              onPressed: () =>
                  _showMonth(DateTime(month.year, month.month - 1)),
            ),
            Expanded(
              child: Text(
                formatMonthYear(month, tag),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleSmall,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.chevron_right),
              tooltip: l10n.planCalendarNextMonth,
              onPressed: canStepForward(days.last, widget.now, widget.latest)
                  ? () => _showMonth(DateTime(month.year, month.month + 1))
                  : null,
            ),
          ],
        ),
        ExcludeSemantics(
          child: Row(
            children: [
              for (final iso in _weekDays(_shownWeek))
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
        for (var row = 0; row < cells.length; row += 7)
          Row(
            children: [
              for (final iso in cells.sublist(row, row + 7))
                Expanded(
                  child: iso == null
                      ? const SizedBox.shrink()
                      : _day(iso, type, l10n, tag, weekday: false),
                ),
            ],
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.sm, AppSpace.sm, AppSpace.sm, 0),
          child: Text(
            l10n.nutritionCalendarKey,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }

  Widget _day(String iso, _DayType type, AppLocalizations l10n, String tag,
      {required bool weekday}) {
    final day = _dayOf(iso);
    final calories = widget.caloriesByDay[iso];
    final name = _dayName(iso, l10n, tag);
    final enabled = iso.compareTo(_latestIso) <= 0;
    final selected = iso == widget.selected;
    final onTap = enabled ? () => _pick(iso) : null;
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      selected: selected,
      label: calories == null
          ? l10n.nutritionCalendarDayEmpty(name)
          : l10n.nutritionCalendarDayLogged(
              name, formatInteger(calories.toDouble(), tag)),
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
            weekday: weekday ? type.weekdayOf(day, tag) : null,
            number: '${day.day}',
            fill: calories == null
                ? null
                : ringFraction(calories, widget.goal) ?? 1,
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
      BuildContext context, double column, DateTime week, String tag) {
    final text = Theme.of(context).textTheme;
    final lane = column - AppSpace.xs;
    final weekday = text.labelMedium!;
    final number = text.titleMedium!.copyWith(fontWeight: FontWeight.w700);
    final short = widestLabel(
        context,
        [
          for (var i = 0; i < 7; i++)
            formatDow(DateTime(week.year, week.month, week.day + i), tag),
        ],
        weekday);
    final digits =
        widestLabel(context, [for (var d = 20; d < 30; d++) '$d'], number);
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

  /// How much of the goal the day reached, null with nothing logged.
  final double? fill;
  final bool selected;
  final bool enabled;

  const _DayFace({
    required this.type,
    required this.weekday,
    required this.number,
    required this.fill,
    required this.selected,
    required this.enabled,
  });

  const _DayFace.blank({required this.type})
      : weekday = _blank,
        number = _blank,
        fill = null,
        selected = false,
        enabled = true;

  static const _blank = '\u00a0';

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
              child: fill == null
                  ? null
                  : Padding(
                      padding:
                          const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                      child: selected
                          ? _onSelected(
                              theme,
                              ProgressBar(
                                  value: fill, fill: scheme.onPrimary))
                          : ProgressBar(value: fill, fill: scheme.secondary),
                    ),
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
