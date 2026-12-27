/// What an RSVP and a host's cancel do at the wire when the answer is slow or
/// is not what was asked (decisions § 3456).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/backend_timeout.dart' show kBackendLoadTimeout;
import '../lib/event_host_cancel.dart';
import '../lib/social_service.dart';

class _FakeHttp extends http.BaseClient {
  final asked = <String>[];

  /// Answers by table or function; one with no entry never answers.
  final answers = <String, (int, Object)>{};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final name = request.url.pathSegments.last;
    asked.add(name);
    final answer = answers[name];
    if (answer == null) return Completer<http.StreamedResponse>().future;
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(answer.$2))),
      answer.$1,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

void main() {
  late _FakeHttp fake;
  late SocialService social;
  final at = DateTime.utc(2027, 1, 2, 8);

  setUp(() async {
    fake = _FakeHttp();
    final client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
    await client.auth.setInitialSession(jsonEncode({
      'access_token': 'fake-token',
      'token_type': 'bearer',
      'user': {
        'id': 'u1',
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }));
    social = SocialService.withClient(client);
    addTearDown(client.dispose);
  });

  test('an RSVP answers the status the server stored', () async {
    fake.answers['event_attendees'] = (201, {'status': 'waitlisted'});
    expect(await social.rsvpEvent('e1', 'going', at), 'waitlisted');
  });

  testWidgets('calling a date off gives up on an insert nobody answers',
      (tester) async {
    Object? thrown;
    unawaited(social
        .cancelEventOccurrence('e1', at)
        .then<void>((_) {}, onError: (Object e) => thrown = e));
    await tester.pump(kBackendLoadTimeout);
    await tester.pump();
    expect(thrown, isA<TimeoutException>());
    expect(fake.asked, ['event_exceptions']);
  });

  test('a refunding cancel carries the status the function failed with',
      () async {
    fake.answers['events-cancel'] = (504, {'message': 'upstream'});
    await expectLater(
        social.cancelEventSeries('e1'),
        throwsA(isA<EventCancelRefused>()
            .having((e) => e.status, 'status', 504)
            .having((e) => e.mayHaveLanded, 'mayHaveLanded', isTrue)));
  });
}
