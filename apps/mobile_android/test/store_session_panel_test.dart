import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme;

import '../integration_test/store/demo_data.dart';
import '../integration_test/store/store_numbers.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/screens/session_detail_screen.dart';
import 'app_font.dart';

/// The plan store_demo_seed.sql writes.
class _DemoApi extends ApiClient {
  @override
  String? get userId => 'me';

  @override
  Future<({
    SessionPlanRow plan,
    List<SessionPlanBlockRow> blocks,
    List<SessionPlanItemRow> items,
    bool isOfficial,
  })?> fetchSessionPlan(String id) async {
    SessionPlanItemRow item(int n, String block, String name, String kind,
            {int? s, int? reps, bool sides = false, String? cue}) =>
        SessionPlanItemRow(
          id: 'i$n',
          planId: id,
          blockId: block,
          position: n,
          movementName: name,
          kind: kind,
          durationS: s,
          reps: reps,
          perSide: sides,
          repeats: 1,
          restS: 0,
          sideOrder: 'together',
          cue: cue,
        );
    return (
      plan: SessionPlanRow(
        id: id,
        authorId: 'me',
        title: kDemoSessionPlanTitle,
        discipline: 'Yoga',
        equipment: 'Mat',
        isPublic: false,
        waitBetweenSteps: false,
        fromClubTemplate: false,
        createdAt: DateTime.utc(2026, 10, 5),
        updatedAt: DateTime.utc(2026, 10, 5),
      ),
      blocks: [
        for (final (i, name) in ['Warm up', 'Standing', 'Floor'].indexed)
          SessionPlanBlockRow(
            id: 'b$i',
            planId: id,
            position: i,
            name: name,
            rounds: 1,
            restBetweenS: 0,
            restBetweenRoundsS: 0,
          ),
      ],
      items: [
        item(0, 'b0', 'Cat-cow', 'flow', s: 60, cue: 'Move with the breath.'),
        item(1, 'b0', 'Downward dog', 'hold', s: 45, cue: 'Pedal the heels.'),
        item(2, 'b1', 'Low lunge', 'hold',
            s: 45, sides: true, cue: 'Hips square, back knee down.'),
        item(3, 'b1', 'Pyramid', 'hold',
            s: 30, sides: true, cue: 'Long spine over the front leg.'),
        item(4, 'b2', 'Pigeon', 'hold', s: 60, sides: true),
        item(5, 'b2', 'Glute bridge', 'reps', reps: 10, cue: 'Squeeze at the top.'),
        item(6, 'b2', 'Supine twist', 'hold', s: 45, sides: true),
      ],
      isOfficial: false,
    );
  }
}

void main() {
  setUpAll(loadAppFont);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // The three phones the store panels are captured on.
  for (final (phone, size, dpr) in [
    ('Pixel 6', const Size(1080, 2400), 2.625),
    ('6.9 inch iPhone', const Size(1320, 2868), 3.0),
    ('6.3 inch iPhone', const Size(1206, 2622), 3.0),
  ]) {
    testWidgets('the store capture reads the session page on a $phone',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.reset);
      final api = _DemoApi();
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SessionDetailScreen(
          api: api,
          planId: kDemoSessionPlanId,
          gymStore: LocalGymStore(),
        ),
      ));
      await tester.pumpAndSettle();
      final read = await sessionPlanNumbers(tester, api, kDemoSessionPlanId,
          lookupAppLocalizations(const Locale('en')));
      expect(read['movements'], 7);
      expect(read['each_side_in_view'], isTrue);
      // assets/store/store_numbers.py refuses the panel below 4.
      expect(read['movements_in_view'], greaterThanOrEqualTo(4));
    });
  }
}
