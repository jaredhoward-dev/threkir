import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/club_photos.dart';
import '../lib/widgets/route_photos.dart';
import '../lib/widgets/run_photos.dart';
import '../lib/widgets/top_banner.dart';
import 'app_font.dart';
import 'worst_case_layout.dart' show l10nFor;

const _long = 'Sunrise over the ridge after the long climb from the car park, '
    'with the whole valley still under cloud and nobody else up there yet';

class _Api extends ApiClient {
  _Api({this.fail = false});

  final bool fail;
  final List<(String, String?)> saved = [];

  Map<String, dynamic> _row(String id, String parent) => {
        'id': id,
        parent: 'p1',
        'owner_id': 'me',
        'storage_path': 'me/p1/$id.jpg',
        'caption': 'Old caption',
        'position_idx': 0,
        'race_gallery': false,
        'created_at': '2026-10-01T09:00:00Z',
      };

  Future<void> _save(String id, String? caption) async {
    if (fail) throw Exception('network down');
    saved.add((id, caption));
  }

  @override
  String? get userId => 'me';

  @override
  Future<List<RunPhotoRow>> fetchRunPhotos(String runId,
          {int limit = 50}) async =>
      [for (final id in ['a', 'b', 'c']) RunPhotoRow.fromJson(_row(id, 'run_id'))];

  @override
  Future<({bool isPublic, String? raceListingId})?> fetchRunRaceGalleryContext(
          String runId) async =>
      null;

  @override
  Future<List<RoutePhotoRow>> fetchRoutePhotos(String routeId,
          {int limit = 50}) async =>
      [
        for (final id in ['a', 'b', 'c'])
          RoutePhotoRow.fromJson(_row(id, 'route_id')),
      ];

  @override
  Future<List<ClubPhotoRow>> fetchClubPhotos(String clubId,
          {int limit = 50}) async =>
      [
        for (final id in ['a', 'b', 'c'])
          ClubPhotoRow.fromJson(_row(id, 'club_id')),
      ];

  @override
  Future<void> updateRunPhotoCaption(
          {required String photoId, String? caption}) =>
      _save(photoId, caption);

  @override
  Future<void> updateRoutePhotoCaption(
          {required String photoId, String? caption}) =>
      _save(photoId, caption);

  @override
  Future<void> updateClubPhotoCaption(
          {required String photoId, String? caption}) =>
      _save(photoId, caption);
}

/// The run, route and club galleries, as their pages build them.
final _galleries = <String,
    (Widget Function(ApiClient), String Function(AppLocalizations))>{
  'run': (
    (api) => RunPhotos(api: api, runId: 'p1', runOwnerId: 'me'),
    (l) => l.runPhotosEditCaption,
  ),
  'route': (
    (api) => RoutePhotos(api: api, routeId: 'p1', routeOwnerId: 'me'),
    (l) => l.routePhotosEditCaption,
  ),
  'club': (
    (api) => ClubPhotos(api: api, clubId: 'p1', canUpload: true),
    (l) => l.clubPhotosEditCaption,
  ),
};

Future<void> _pump(WidgetTester tester, Widget gallery,
    {Locale locale = const Locale('en'), double scale = 1}) async {
  await loadAppFont();
  tester.view.physicalSize = const Size(360, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(
      body: SafeArea(
        child: CustomScrollView(slivers: [
          SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: gallery),
        ]),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

/// A caption saved from the gallery a runner opens, at each size that used to
/// push the editor below its fixed-size tile, where no tap reached Save
/// (decisions § 3379).
void main() {
  for (final MapEntry(key: name, value: (build, edit)) in _galleries.entries) {
    for (final locale in const [Locale('en'), Locale('de')]) {
      for (final scale in [1.0, 1.5, 2.0]) {
        testWidgets('$name gallery, $locale at ${scale}x: a caption is edited '
            'and saved', (tester) async {
          final api = _Api();
          final l10n = l10nFor(locale);
          await _pump(tester, build(api), locale: locale, scale: scale);
          expect(tester.takeException(), isNull, reason: 'the gallery at rest');

          await tester.ensureVisible(find.byTooltip(edit(l10n)).first);
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip(edit(l10n)).first);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'the editor open');
          // The keyboard is up from the start: the field opens focused.
          tester.view.viewInsets = const FakeViewPadding(bottom: 280);
          await tester.enterText(find.byType(TextField), _long);
          await tester.pumpAndSettle();
          expect(find.text('${_long.length}/280'), findsOneWidget);
          expect(
              tester.getRect(find.widgetWithText(
                  FilledButton, l10n.runPhotosSave)).bottom,
              lessThanOrEqualTo(640 - 280),
              reason: 'Save sits above the keyboard');
          expect(tester.takeException(), isNull, reason: 'over the keyboard');
          await tester.tap(find.text(l10n.runPhotosSave));
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          expect(api.saved, [('a', _long)]);
          expect(find.byType(TextField), findsNothing);
          expect(find.text(_long), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'the saved caption');
        });
      }
    }

    testWidgets('$name gallery: a caption the server refuses is kept to retry',
        (tester) async {
      final api = _Api(fail: true);
      final l10n = l10nFor(const Locale('en'));
      await _pump(tester, build(api));
      await tester.tap(find.byTooltip(edit(l10n)).first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Kept');
      await tester.tap(find.text(l10n.runPhotosSave));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Could not update caption'), findsOneWidget);
      expect(find.text('Kept'), findsOneWidget);
      hideTopBanner();
      await tester.pumpAndSettle();
    });
  }
}
