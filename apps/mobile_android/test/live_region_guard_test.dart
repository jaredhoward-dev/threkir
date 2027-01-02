import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Live-region guard (#1374 A11Y-2).
///
/// A `Semantics(liveRegion: true)` asks TalkBack / VoiceOver to read the
/// node again every time its label changes. Around text that changes on a
/// timer that is a screen reader talking without pause: the race countdown
/// read "Starts in 4:59 … 4:58 … 4:57" over the whole recorder. A clock
/// announces at coarse marks through `announceForAccessibility`
/// (`lib/a11y_announce.dart`) instead.
///
/// Every live region in `lib/` and `packages/ui_kit/lib` is registered here
/// with what changes it: an event (a save, an error, a selection), never a
/// clock. A new one fails until it is registered with its reason, and one
/// that goes away fails until its entry is removed.
const _registered = <String, (int, String)>{
  'lib/screens/collections_screen.dart': (1, 'the saved-place result after a save or forget'),
  'lib/screens/download_my_data_screen.dart': (3, 'the failure notice when a request is refused, stalls or fails, the line under a ready download when a list or a new request fails, and the line with Try again when a save, a share or the full backup fails'),
  'lib/screens/global_segments_screen.dart': (1, 'the result count after a search or filter change'),
  'lib/screens/import_screen.dart': (1, 'the result when an import ends; off while it counts runs'),
  'lib/screens/live_spectator_screen.dart': (1, 'the quiet note, when positions stop or sharing ends; its times are clock times, not ages'),
  'lib/screens/park_course_board_screen.dart': (1, 'the board month after a previous / next month tap'),
  'lib/screens/privacy_zones_screen.dart': (1, 'the line under Save after an edit, a failed save or a save the phone queued'),
  'lib/screens/plan_new_screen.dart': (6, 'validation errors and the computed preview after an input change'),
  'lib/screens/recently_deleted_screen.dart': (2, 'why an item could not be restored after a Restore tap, and a failed Load more'),
  'lib/screens/run_screen.dart': (1, 'the stopped chip, set once when recording stops'),
  'lib/screens/season_plan_screen.dart': (4, 'the preview and its refusal after an input change'),
  'lib/screens/settings_body_metrics_screen.dart': (2, 'the unsaved / saved line after an edit or a save'),
  'lib/screens/waiting_for_you_screen.dart': (1, 'why a request is still there after an Approve, Refuse or Undo tap'),
  'lib/widgets/audience_sheet.dart': (1, 'the audience summary after a selection'),
  'lib/widgets/challenge_form_sheet.dart': (1, 'the park collections loading, once after a park metric is picked or Retry'),
  'lib/widgets/coach_assist_consent_switch.dart': (1, 'the save error after a toggle'),
  'lib/widgets/coach_share_sheet.dart': (1, 'the share error after a send'),
  'lib/widgets/gym_notice_card.dart': (1, 'what another device did to the workout, once per notice'),
  'lib/widgets/group_people_picker.dart': (1, 'the selected count after a pick'),
  'lib/widgets/locate_problem.dart': (1, 'why a Near me or Use my location tap found nothing'),
  'lib/widgets/import_failure_report.dart': (1, 'the failure summary when an import ends'),
  'lib/widgets/plan_change_requests.dart': (1, 'the load check of a suggested change: once when it is made, and again after Try again'),
  'lib/widgets/plan_trial_offer_sheet.dart': (2, 'the purchase result after a Start free trial tap: started, or why not'),
  'lib/widgets/pre_run_status.dart': (3, 'the nearby course row loading after a Run it tap, for one course and for several, and the indoor run line after Running indoors? is tapped'),
  'lib/widgets/run_park_course_chips.dart': (1, 'the refusal or failure after an Add to board tap'),
  'lib/widgets/run_social_section.dart': (1, 'the line in the mention picker when the people search fails'),
  'lib/widgets/run_segment_efforts.dart': (1, 'the failure line when the segment times fail to load'),
  'lib/widgets/run_any_time_section.dart': (1, 'the failure line when the courses fail to load'),
  'lib/widgets/route_picker_sheet.dart': (1, 'each failed read, once: the routes, the bookmarks, or a chosen bookmark\'s line'),
  'lib/widgets/send_route_sheet.dart': (2, 'the send result and its error'),
  'lib/widgets/streamer_overlay_sheet.dart': (1, 'the copy result after a tap'),
  'lib/widgets/strava_import_status.dart': (1, 'the result when a Strava import ends; its progress is not one'),
  'lib/widgets/top_banner.dart': (1, 'the banner message, once per banner'),
  'lib/widgets/undo_bar.dart': (1, 'the undo message, once per pending action; its countdown is excluded'),
  'lib/widgets/workout_edit_sheet.dart': (2, 'the warning that a save clears the steps, or cuts some of them, after an edit they no longer fit'),
  'lib/widgets/workout_move_sheet.dart': (1, 'the move error after a confirm'),
  '../../packages/ui_kit/lib/src/widgets/error_state.dart': (2, 'the failure message when a load fails, in the full and the inline form'),
  '../../packages/ui_kit/lib/src/widgets/list_skeleton.dart': (2, 'the loading label, once while loading'),
};

Map<String, int> _scan(String root) {
  final found = <String, int>{};
  for (final f in Directory(root).listSync(recursive: true).whereType<File>()) {
    if (!f.path.endsWith('.dart')) continue;
    final src = f.readAsStringSync();
    final n = RegExp(r'^(?!\s*//).*\bliveRegion\s*:', multiLine: true).allMatches(src).length;
    if (n > 0) found[f.path] = n;
  }
  return found;
}

void main() {
  test('every live region is registered with the event that changes it', () {
    final found = {..._scan('lib'), ..._scan('../../packages/ui_kit/lib')};
    final problems = <String>[];
    for (final e in found.entries) {
      final reg = _registered[e.key];
      if (reg == null) {
        problems.add('${e.key}: ${e.value} live region(s) not registered. If its text '
            'changes on a timer, announce at marks with announceForAccessibility instead.');
      } else if (reg.$1 != e.value) {
        problems.add('${e.key}: registered ${reg.$1}, found ${e.value}');
      }
    }
    for (final k in _registered.keys) {
      if (!found.containsKey(k)) problems.add('$k: registered but has no live region; remove the entry');
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('no live region sits beside a sub-second timer in the same file', () {
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final src = f.readAsStringSync();
      if (!RegExp(r'\bliveRegion\s*:').hasMatch(src)) continue;
      final fast = RegExp(r'Timer\.periodic\(\s*const\s+Duration\(\s*milliseconds:\s*(\d+)')
          .allMatches(src)
          .any((m) => int.parse(m.group(1)!) < 1000);
      if (fast) offenders.add(f.path);
    }
    expect(offenders, isEmpty,
        reason: 'a file that ticks faster than once a second must not hold a live region:\n'
            '${offenders.join('\n')}');
  });
}
