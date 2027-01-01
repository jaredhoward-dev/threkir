import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import '../lib/route_generate_client.dart';

const _square = [
  [-0.10, 51.50],
  [-0.09, 51.50],
  [-0.09, 51.51],
  [-0.10, 51.50],
];

void main() {
  test('the request body carries the preference by its wire value', () {
    expect(
      routeGenerateBody(const LatLng(51.5, -0.1), 5000, LoopPreference.quietStrict),
      {
        'start': {'lat': 51.5, 'lng': -0.1},
        'targetDistanceM': 5000.0,
        'preference': 'quiet_strict',
      },
    );
    expect(
      routeGenerateBody(const LatLng(51.5, -0.1), 5000, null)
          .containsKey('preference'),
      isFalse,
    );
  });

  test('a served strict loop keeps its crossings in running order', () {
    final reply = parseRouteGenerateReply(
      200,
      jsonEncode({
        'coordinates': _square,
        'distanceM': 4800,
        'preferenceApplied': 'quiet_strict',
        'crossings': [
          {'point': [-0.09, 51.50], 'roadName': 'High Street', 'control': 'signal'},
          {'point': [-0.09, 51.51], 'control': 'none_mapped'},
          {'point': [-0.10, 51.50], 'roadName': ' ', 'control': 'roundabout'},
        ],
      }),
      asked: LoopPreference.quietStrict,
    )!;
    expect(reply.preferenceApplied, isTrue);
    expect(reply.strictFallbackReason, isNull);
    final loop = reply.loop!;
    expect(loop.distanceM, 4800);
    expect(loop.coordinates.first, const LatLng(51.50, -0.10));
    expect(loop.crossings!.map((c) => c.roadName), ['High Street', null, null]);
    expect(loop.crossings!.map((c) => c.control), [
      CrossingControl.signal,
      CrossingControl.noneMapped,
      CrossingControl.noneMapped,
    ]);
  });

  test('absent crossings stay unknown and are not an empty list', () {
    final reply = parseRouteGenerateReply(
      200,
      jsonEncode({
        'coordinates': _square,
        'distanceM': 4800,
        'preferenceApplied': 'quiet_strict',
      }),
      asked: LoopPreference.quietStrict,
    )!;
    expect(reply.loop!.crossings, isNull);
  });

  test('an unserved strict ask carries the reason and the shorter loop', () {
    final reply = parseRouteGenerateReply(
      200,
      jsonEncode({
        'coordinates': _square,
        'distanceM': 5100,
        'strictFallbackReason': 'distance',
        'crossings': [
          {'point': [-0.09, 51.50], 'control': 'stop'},
        ],
        'largestQuietLoop': {
          'coordinates': _square,
          'distanceM': 2300,
          'shortfallM': 2700,
          'crossings': <Object>[],
        },
      }),
      asked: LoopPreference.quietStrict,
    )!;
    expect(reply.preferenceApplied, isFalse);
    expect(reply.strictFallbackReason, StrictFallbackReason.distance);
    expect(reply.loop!.crossings, isNull);
    expect(reply.shorterQuietLoop!.distanceM, 2300);
    expect(reply.shorterQuietLoop!.crossings, isEmpty);
  });

  test('a strict loop the server does not vouch for reads as unavailable', () {
    final reply = parseRouteGenerateReply(
      200,
      jsonEncode({'coordinates': _square, 'distanceM': 5100}),
      asked: LoopPreference.quietStrict,
    )!;
    expect(reply.preferenceApplied, isFalse);
    expect(reply.strictFallbackReason, StrictFallbackReason.unavailable);
  });

  test('a reason this build does not know reads as unavailable', () {
    final reply = parseRouteGenerateReply(
      422,
      jsonEncode({'error': 'no usable route', 'strictFallbackReason': 'new_rule'}),
      asked: LoopPreference.quietStrict,
    )!;
    expect(reply.loop, isNull);
    expect(reply.strictFallbackReason, StrictFallbackReason.unavailable);
  });

  test('a soft preference counts only when the server echoes it', () {
    String body(Object? applied) => jsonEncode({
          'coordinates': _square,
          'distanceM': 5000,
          if (applied != null) 'preferenceApplied': applied,
        });
    expect(
      parseRouteGenerateReply(200, body('scenic'), asked: LoopPreference.scenic)!
          .preferenceApplied,
      isTrue,
    );
    expect(
      parseRouteGenerateReply(200, body('quiet'), asked: LoopPreference.scenic)!
          .preferenceApplied,
      isFalse,
    );
    expect(
      parseRouteGenerateReply(200, body(null), asked: LoopPreference.scenic)!
          .preferenceApplied,
      isFalse,
    );
    expect(parseRouteGenerateReply(200, body('scenic'))!.preferenceApplied,
        isFalse);
  });

  test('only a 403 that says pro_required is the not-Pro refusal', () {
    final refusal = jsonEncode({'error': 'pro_required', 'upgrade': true});
    expect(isProRequiredRefusal(403, refusal), isTrue);
    for (final status in [200, 401, 422, 429, 500, 501]) {
      expect(isProRequiredRefusal(status, refusal), isFalse,
          reason: '$status');
    }
    expect(isProRequiredRefusal(403, jsonEncode({'error': 'forbidden'})),
        isFalse);
    expect(isProRequiredRefusal(403, jsonEncode({'upgrade': true})), isFalse);
    expect(isProRequiredRefusal(403, '[]'), isFalse);
    expect(isProRequiredRefusal(403, '<html>403</html>'), isFalse);
  });

  group('requestGeneratedLoop', () {
    Future<RouteGenerateReply> ask(
      int status,
      Object? body, {
      List<Uri>? urls,
      List<Map<String, String>>? headers,
      String? Function()? currentToken,
    }) =>
        requestGeneratedLoop(
          start: const LatLng(51.5, -0.1),
          targetDistanceM: 5000,
          preference: LoopPreference.quiet,
          post: (url, h, b) async {
            urls?.add(url);
            headers?.add(h);
            return (status, body is String ? body : jsonEncode(body));
          },
          currentToken: currentToken ?? () => 'tok',
          baseUrl: 'https://e.test',
        );

    test('a 403 that says pro_required throws the not-Pro refusal', () async {
      await expectLater(
        ask(403, {'error': 'pro_required', 'upgrade': true}),
        throwsA(isA<RouteGenerateProRequired>()),
      );
    });

    test('any other 403 is an ordinary failure, not the not-Pro refusal',
        () async {
      for (final body in <Object>[
        {'error': 'forbidden'},
        '<html>403</html>',
      ]) {
        await expectLater(
          ask(403, body),
          throwsA(isA<StateError>().having(
            (e) => e.message,
            'message',
            'route_generate_failed_403',
          )),
        );
      }
    });

    test('a served loop comes back, asked for with the session token',
        () async {
      final urls = <Uri>[];
      final headers = <Map<String, String>>[];
      final reply = await ask(
        200,
        {'coordinates': _square, 'distanceM': 5000, 'preferenceApplied': 'quiet'},
        urls: urls,
        headers: headers,
      );
      expect(reply.loop!.distanceM, 5000);
      expect(reply.preferenceApplied, isTrue);
      expect(urls.single.toString(), 'https://e.test/api/routes/generate');
      expect(headers.single['x-supabase-authorization'], 'Bearer tok');
      expect(headers.single['x-amz-content-sha256'], hasLength(64));
    });

    test('cancelling closes the connection at once', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final reached = Completer<void>();
      server.listen((_) => reached.complete());
      final cancelled = Completer<void>();
      final request = requestGeneratedLoop(
        start: const LatLng(51.5, -0.1),
        targetDistanceM: 5000,
        cancelled: cancelled.future,
        currentToken: () => 'token',
        baseUrl: 'http://${server.address.host}:${server.port}',
      );
      final refused = expectLater(
        request.timeout(const Duration(seconds: 5)),
        throwsA(isA<HttpException>()),
      );
      await reached.future;
      cancelled.complete();
      await refused;
    });

    test('signed out throws before anything is sent', () async {
      final urls = <Uri>[];
      await expectLater(
        ask(200, {}, urls: urls, currentToken: () => null),
        throwsA(isA<StateError>().having(
          (e) => e.message,
          'message',
          'not_authenticated',
        )),
      );
      expect(urls, isEmpty);
    });
  });

  test('every reply the builder cannot use is null', () {
    final ok = jsonEncode({'coordinates': _square, 'distanceM': 5000});
    for (final status in [400, 401, 403, 429, 500, 501, 502]) {
      expect(parseRouteGenerateReply(status, ok), isNull, reason: '$status');
    }
    expect(parseRouteGenerateReply(200, 'not json'), isNull);
    expect(parseRouteGenerateReply(200, '[]'), isNull);
    expect(parseRouteGenerateReply(200, jsonEncode({'distanceM': 5000})), isNull);
    expect(
      parseRouteGenerateReply(
          200, jsonEncode({'coordinates': _square, 'distanceM': 0})),
      isNull,
    );
    expect(
      parseRouteGenerateReply(
        200,
        jsonEncode({
          'coordinates': [
            [-0.1, 51.5],
            [-0.1, 123.0],
          ],
          'distanceM': 5000,
        }),
      ),
      isNull,
    );
    expect(
      parseRouteGenerateReply(422, jsonEncode({'error': 'no usable route'}),
          asked: LoopPreference.scenic),
      isNull,
    );
  });

  test('padding marks a vouched strict loop and the shorter loop on offer', () {
    Map<String, Object?> strict(Map<String, Object?> extra) => {
          'coordinates': _square,
          'distanceM': 4800,
          'preferenceApplied': 'quiet_strict',
          ...extra,
        };
    RouteGenerateReply read(Map<String, Object?> body) =>
        parseRouteGenerateReply(200, jsonEncode(body),
            asked: LoopPreference.quietStrict)!;

    expect(read(strict({})).loop!.padded, isFalse);
    expect(
      read(strict({
        'padding': {'spurs': 2, 'runTwiceM': 300},
      })).loop!.padded,
      isTrue,
    );
    expect(read(strict({'padding': null})).loop!.padded, isTrue);

    final unserved = read({
      'coordinates': _square,
      'distanceM': 5100,
      'padding': {'spurs': 1, 'runTwiceM': 100},
      'strictFallbackReason': 'distance',
      'largestQuietLoop': {
        'coordinates': _square,
        'distanceM': 2300,
        'shortfallM': 2700,
        'padding': {'spurs': 1, 'runTwiceM': 120},
      },
    });
    expect(unserved.loop!.padded, isFalse);
    expect(unserved.shorterQuietLoop!.padded, isTrue);
  });

  group('allowed streets', () {
    test('leave the phone with a quiet-streets ask only, and only when named',
        () {
      Map<String, dynamic> body(LoopPreference? p, List<String> s) =>
          routeGenerateBody(const LatLng(51.5, -0.1), 5000, p, s);
      expect(body(LoopPreference.quietStrict, ['Mill Road'])['allowedStreets'],
          ['Mill Road']);
      expect(body(LoopPreference.quietStrict, []).containsKey('allowedStreets'),
          isFalse);
      expect(body(LoopPreference.quiet, ['Mill Road'])
          .containsKey('allowedStreets'), isFalse);
    });

    test('are trimmed, cut to length, unrepeated and three at most', () {
      expect(addAllowedStreet(const [], '  '), isEmpty);
      expect(addAllowedStreet(const ['Mill Road'], ' mill road '),
          ['Mill Road']);
      expect(addAllowedStreet(const [], 'x' * 100).single.length,
          kMaxAllowedStreetChars);
      expect(addAllowedStreet(const ['A', 'B', 'C'], 'D'), ['A', 'B', 'C']);
    });

    test('absent lists stay unknown, and an unreadable one is dropped', () {
      RouteGenerateReply read(Map<String, Object?> extra) =>
          parseRouteGenerateReply(
            200,
            jsonEncode({
              'coordinates': _square,
              'distanceM': 5000,
              'preferenceApplied': 'quiet_strict',
              ...extra,
            }),
            asked: LoopPreference.quietStrict,
          )!;
      final told = read({
        'allowedStreetsUsed': ['Mill Road'],
        'allowedStreetsNotFound': <String>[],
      });
      expect(told.allowedStreetsUsed, ['Mill Road']);
      expect(told.allowedStreetsNotFound, isEmpty);
      expect(read({}).allowedStreetsUsed, isNull);
      expect(read({'allowedStreetsUsed': [1]}).allowedStreetsUsed, isNull);
    });
  });

  test('a strict loop carries its dead ends and the street run twice', () {
    ServedLoop read(Map<String, Object?> extra, String applied) =>
        parseRouteGenerateReply(
          200,
          jsonEncode({
            'coordinates': _square,
            'distanceM': 5000,
            'preferenceApplied': applied,
            ...extra,
          }),
          asked: LoopPreference.quietStrict,
        )!
            .loop!;
    const figures = {'turnArounds': 2, 'runOnceShare': 0.8};
    final loop = read(figures, 'quiet_strict');
    expect(loop.deadEnds, 2);
    expect(loop.runTwiceM, closeTo(500, 1e-6));
    expect(read(figures, 'quiet').deadEnds, isNull);
    final odd =
        read({'turnArounds': -1, 'runOnceShare': 1.2}, 'quiet_strict');
    expect(odd.deadEnds, isNull);
    expect(odd.runTwiceM, isNull);
  });

  test('the longest loop and the quiet network are read when usable', () {
    RouteGenerateReply read(Map<String, Object?> extra) =>
        parseRouteGenerateReply(
          200,
          jsonEncode({'coordinates': _square, 'distanceM': 2600, ...extra}),
          asked: LoopPreference.quietStrict,
        )!;
    final reply = read({
      'largestLoopM': 3900,
      'strictFallbackReason': 'distance',
      'quietNetworkM': 2100,
      'quietNetworkCapped': true,
    });
    expect(reply.largestLoopM, 3900);
    expect(reply.quietNetworkM, 2100);
    expect(reply.quietNetworkCapped, isTrue);
    final bad = read({
      'largestLoopM': 'far',
      'strictFallbackReason': 'distance',
      'quietNetworkM': 0,
      'quietNetworkCapped': true,
    });
    expect(bad.largestLoopM, isNull);
    expect(bad.quietNetworkM, isNull);
    expect(bad.quietNetworkCapped, isFalse);
  });
}
