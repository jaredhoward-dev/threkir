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
  final sent = <String>[];
  final queries = <Map<String, String>>[];

  /// Answers by table or function; one with no entry never answers.
  final answers = <String, (int, Object)>{};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final name = request.url.pathSegments.last;
    asked.add(name);
    queries.add(request.url.queryParameters);
    if (request is http.Request) sent.add(request.body);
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

  test('an order counts while it holds money or may yet take it', () async {
    fake.answers['event_orders'] = (200, <Object>[]);
    expect(await social.holdsEventOrder('e1', at), isFalse);
    expect(fake.queries.single, containsPair('buyer_user_id', 'eq.u1'));
    expect(fake.queries.single['status'], contains('pending'));
    expect(fake.queries.single['status'], contains('paid'));
    expect(fake.queries.single['status'], contains('partially_refunded'));
    fake.answers['event_orders'] = (200, [
      {'id': 'o1'}
    ]);
    expect(await social.holdsEventOrder('e1', at), isTrue);
    fake.answers['event_orders'] = (400, {'message': 'boom'});
    await expectLater(social.holdsEventOrder('e1', at),
        throwsA(isA<PostgrestException>()));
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

  test('Refund now asks for refunds only, and sends nothing before it',
      () async {
    fake.answers['events-cancel'] = (
      200,
      {
        'refunds': {
          'outcome': 'complete',
          'initiated': 1,
          'already_refunded': 1,
          'released': 0,
          'failed': 0,
          'failed_order_ids': <String>[],
        },
      },
    );
    final refunds = await social.retryOccurrenceRefunds('e1', at);
    expect(refunds.refunded, 2);
    expect(fake.asked, ['events-cancel']);
    expect(jsonDecode(fake.sent.single), {
      'event_id': 'e1',
      'instance_start': '2027-01-02T08:00:00.000Z',
      'scope': 'refund',
    });
  });

  for (final (status, code) in [(400, 'invalid_scope'), (409, 'date_still_on')]) {
    test('a Refund now refused with $code is never sent as a cancel', () async {
      fake.answers['events-cancel'] = (status, {'error': code});
      await expectLater(
          social.retryOccurrenceRefunds('e1', at),
          throwsA(isA<EventCancelRefused>()
              .having((e) => e.code, 'code', code)
              .having((e) => e.mayHaveLanded, 'mayHaveLanded', isFalse)));
      expect(fake.asked, ['events-cancel']);
    });
  }

  test('a paid cancel still calls the date off, with its reason', () async {
    fake.answers['event_exceptions'] =
        (400, {'code': 'P0001', 'message': paidOccurrenceRefusal});
    fake.answers['events-cancel'] = (400, {'error': 'x'});
    await expectLater(social.cancelEventOccurrence('e1', at, reason: ' ill '),
        throwsA(isA<EventCancelRefused>()));
    expect(jsonDecode(fake.sent.last), {
      'event_id': 'e1',
      'instance_start': '2027-01-02T08:00:00.000Z',
      'scope': 'occurrence',
      'reason': 'ill',
    });
  });

  test('a Refund now answer that cannot be read is not taken for success',
      () async {
    fake.answers['events-cancel'] = (200, {'ok': true});
    await expectLater(
        social.retryOccurrenceRefunds('e1', at),
        throwsA(isA<EventCancelRefused>()
            .having((e) => e.mayHaveLanded, 'mayHaveLanded', isTrue)));
  });

  test("the refunds read asks for web's rows, and a failed one throws",
      () async {
    fake.answers['event_orders'] = (
      200,
      [
        {
          'id': 'o1',
          'instance_start': '2027-01-02T08:00:00+00:00',
          'status': 'paid',
          'refund_owed_at': null,
          'refund_initiated_at': null,
          'date_dropped_at': null,
        },
      ],
    );
    fake.answers['event_refund_marks'] = (
      200,
      [
        {
          'instance_start': '2027-01-02T08:00:00+00:00',
          'settled_order_ids': ['o1'],
          'erased_dropped': 0,
          'erased_owed': 0,
          'second_owed': 0,
          'other_returned': 0,
        },
      ],
    );
    final orders = await social.fetchRefundOrders('e1');
    expect((orders.single.instanceStart, orders.single.settled), (at, true));
    final q = fake.queries.first;
    expect(q['event_id'], 'eq.e1');
    for (final status in refundOrderStatuses) {
      expect(q['status'], contains(status));
    }
    fake.answers['event_refund_marks'] =
        (500, {'message': 'boom', 'code': 'XX000'});
    await expectLater(social.fetchRefundOrders('e1'), throwsA(anything));
    fake.answers['event_orders'] = (500, {'message': 'boom', 'code': 'XX000'});
    await expectLater(social.fetchRefundOrders('e1'), throwsA(anything));
  });
}
