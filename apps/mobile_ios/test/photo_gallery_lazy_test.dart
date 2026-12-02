// A photo gallery holds up to fifty network photos (a hundred for an event),
// and a gallery laid out as one box inside its page's scroll view built and
// decoded every one of them as soon as the section came near the screen
// (decisions § 2697). These count the photo tiles a gallery builds in a
// phone-sized viewport: a lazy gallery builds the rows near the viewport and
// reaches the last photo only when scrolled to it. Each tile decodes its
// photo at the tile's size in device pixels, not the file's: where the 512 px
// thumbnail is not generated yet the file is the full upload.

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/club_photos.dart';
import '../lib/widgets/display_sized_image.dart';
import '../lib/widgets/event_photos.dart';
import '../lib/widgets/route_photos.dart';
import '../lib/widgets/run_photos.dart';
import '../lib/widgets/section_scroll_view.dart';

const _count = 50;

/// An event gallery reads up to 100 photos.
const _eventCount = 100;

RunPhotoRow _runPhoto(int i) => RunPhotoRow.fromJson({
      'id': 'p$i',
      'run_id': 'r1',
      'owner_id': 'owner-1',
      'storage_path': 'owner-1/r1/p$i.jpg',
      'thumb_512_path': 'owner-1/r1/p$i.512.jpg',
      'position_idx': i,
      'created_at': '2026-10-01T09:00:00Z',
    });

RoutePhotoRow _routePhoto(int i) => RoutePhotoRow.fromJson({
      'id': 'p$i',
      'route_id': 'rt1',
      'owner_id': 'owner-1',
      'storage_path': 'owner-1/rt1/p$i.jpg',
      'thumb_512_path': 'owner-1/rt1/p$i.512.jpg',
      'position_idx': i,
      'created_at': '2026-10-01T09:00:00Z',
    });

ClubPhotoRow _clubPhoto(int i) => ClubPhotoRow.fromJson({
      'id': 'p$i',
      'club_id': 'c1',
      'owner_id': 'owner-1',
      'storage_path': 'c1/owner-1/p$i.jpg',
      'thumb_512_path': 'c1/owner-1/p$i.512.jpg',
      'position_idx': i,
      'created_at': '2026-10-01T09:00:00Z',
    });

EventPhotoView _eventPhoto(int i) => EventPhotoView(
      id: 'p$i',
      ownerId: 'owner-1',
      storagePath: 'owner-1/p$i.jpg',
      positionIdx: i,
      createdAt: DateTime.utc(2026, 6, 1),
      uploaderName: 'Dana',
    );

class _GalleryApi extends ApiClient {
  @override
  String? get userId => 'viewer-1';

  @override
  Future<List<RunPhotoRow>> fetchRunPhotos(String runId,
          {int limit = 50}) async =>
      [for (var i = 0; i < _count; i++) _runPhoto(i)];

  @override
  Future<List<RoutePhotoRow>> fetchRoutePhotos(String routeId,
          {int limit = 50}) async =>
      [for (var i = 0; i < _count; i++) _routePhoto(i)];

  @override
  Future<List<ClubPhotoRow>> fetchClubPhotos(String clubId,
          {int limit = 50}) async =>
      [for (var i = 0; i < _count; i++) _clubPhoto(i)];

  @override
  Future<List<EventPhotoView>> fetchEventPhotos(
          String eventId, DateTime instanceStart,
          {int limit = 100}) async =>
      [for (var i = 0; i < _eventCount; i++) _eventPhoto(i)];

  @override
  Future<bool> canStewardEventPhotos(String eventId) async => false;
}

/// Pumps [gallery] below a page-sized section, the way the detail screens
/// host it, in a 400 x 800 dp phone viewport at [dpr] pixels per dp.
Future<void> _pumpInPage(
  WidgetTester tester,
  Widget gallery, {
  double dpr = 1,
}) async {
  tester.view.physicalSize = Size(400 * dpr, 800 * dpr);
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: SectionScrollView(
        children: [
          const SizedBox(height: 200),
          gallery,
          const SizedBox(height: 32),
        ],
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

/// Every gallery tile names itself to a screen reader as an image, whether
/// its photo has loaded or not.
int _builtPhotos() => find
    .byWidgetPredicate((w) => w is Semantics && w.properties.image == true)
    .evaluate()
    .length;

Future<void> _scrollToEnd(WidgetTester tester) async {
  final position = tester.state<ScrollableState>(find.byType(Scrollable)).position;
  position.jumpTo(position.maxScrollExtent);
  await tester.pumpAndSettle();
}

/// The gallery has loaded all [total] photos, built only some of them, and
/// still builds a viewport's worth once scrolled to its end.
Future<void> _expectLazy(WidgetTester tester, {int total = _count}) async {
  final built = _builtPhotos();
  expect(built, greaterThan(0));
  expect(built, lessThan(total ~/ 2),
      reason: 'the gallery built $built of $total photos at once');

  await _scrollToEnd(tester);
  final atEnd = _builtPhotos();
  expect(atEnd, greaterThan(0));
  expect(atEnd, lessThan(total ~/ 2));
}

/// Every built tile asks for its photo at the tile's laid-out size times
/// the screen's [dpr], so a 3x screen gets a sharp tile and no tile decodes
/// the whole file.
void _expectDisplaySized(WidgetTester tester, {required double dpr}) {
  final images = find.descendant(
    of: find.byWidgetPredicate((w) => w is Semantics && w.properties.image == true),
    matching: find.byType(Image),
  );
  expect(images, findsWidgets);
  for (final e in images.evaluate()) {
    final image = (e.widget as Image).image;
    expect(image, isA<CoverResizeImage>(),
        reason: 'a tile decoded ${image.runtimeType} at the file size');
    final cover = image as CoverResizeImage;
    final box = tester.getSize(find.byWidget(e.widget));
    expect(cover.width, (box.width * dpr).ceil());
    expect(cover.height, (box.height * dpr).ceil());
    expect(cover.width, lessThan(2048));
  }
}

void main() {
  testWidgets('run photos build only the rows near the viewport',
      (tester) async {
    await _pumpInPage(
      tester,
      RunPhotos(api: _GalleryApi(), runId: 'r1', runOwnerId: 'owner-1'),
    );

    expect(find.text('Photos ($_count)'), findsOneWidget);
    await _expectLazy(tester);
  });

  testWidgets('route photos build only the rows near the viewport',
      (tester) async {
    await _pumpInPage(
      tester,
      RoutePhotos(api: _GalleryApi(), routeId: 'rt1', routeOwnerId: 'owner-1'),
    );

    expect(find.textContaining('($_count)'), findsOneWidget);
    await _expectLazy(tester);
  });

  testWidgets('club photos build only the rows near the viewport',
      (tester) async {
    await _pumpInPage(tester, ClubPhotos(api: _GalleryApi(), clubId: 'c1'));

    expect(find.textContaining('($_count)'), findsOneWidget);
    await _expectLazy(tester);
  });

  testWidgets('event photos build only the rows near the viewport',
      (tester) async {
    await _pumpInPage(
      tester,
      EventPhotos(
        api: _GalleryApi(),
        eventId: 'e1',
        instanceStart: DateTime.utc(2026, 6, 10, 8),
        canAdd: false,
        fetchWindowRuns: () async => const [],
      ),
    );

    expect(find.text('Photos ($_eventCount)'), findsOneWidget);
    await _expectLazy(tester, total: _eventCount);
  });

  group('tiles decode at their display size on a 3x screen', () {
    const dpr = 3.0;

    testWidgets('run photos', (tester) async {
      await _pumpInPage(
        tester,
        RunPhotos(api: _GalleryApi(), runId: 'r1', runOwnerId: 'owner-1'),
        dpr: dpr,
      );
      _expectDisplaySized(tester, dpr: dpr);
    });

    testWidgets('route photos', (tester) async {
      await _pumpInPage(
        tester,
        RoutePhotos(
            api: _GalleryApi(), routeId: 'rt1', routeOwnerId: 'owner-1'),
        dpr: dpr,
      );
      _expectDisplaySized(tester, dpr: dpr);
    });

    testWidgets('club photos', (tester) async {
      await _pumpInPage(tester, ClubPhotos(api: _GalleryApi(), clubId: 'c1'),
          dpr: dpr);
      _expectDisplaySized(tester, dpr: dpr);
    });

    // The event gallery draws a tile only once its URL is signed, which
    // needs a live storage client, so this pumps the tile itself.
    testWidgets('event photos', (tester) async {
      await _pumpInPage(
        tester,
        Align(
          alignment: Alignment.topLeft,
          child: EventPhotoTile(
            url: 'https://example.test/owner-1/p0.jpg',
            caption: null,
            uploader: 'Dana',
            onTap: () {},
          ),
        ),
        dpr: dpr,
      );
      _expectDisplaySized(tester, dpr: dpr);
      expect(
        (tester.widget<Image>(find.byType(Image)).image as CoverResizeImage)
            .width,
        450,
      );
    });
  });
}
