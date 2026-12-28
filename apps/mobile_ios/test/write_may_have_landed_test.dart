import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show ClientException;
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/backend_timeout.dart';
import '../lib/event_host_cancel.dart';

void main() {
  test('no answer, or a connection lost part-way, leaves a write in doubt '
      '(decisions § 3456)', () {
    for (final e in [
      TimeoutException('no answer'),
      const SocketException('Connection reset by peer'),
      const SocketException('Software caused connection abort'),
      const HttpException('Connection closed before full header was received'),
      ClientException('Connection closed while receiving data'),
      const PostgrestException(message: '<html>', code: '504'),
    ]) {
      expect(writeMayHaveLanded(e), isTrue, reason: '$e');
    }
  });

  test('a connection never made, and any answer, do not', () {
    for (final e in [
      const SocketException('Failed host lookup: \'api.example.test\''),
      ClientException('SocketException: Network is unreachable'),
      const SocketException('Connection refused'),
      const HandshakeException('Handshake error in client'),
      const PostgrestException(message: 'connection reset', code: '42501'),
      Exception('Not authenticated'),
    ]) {
      expect(writeMayHaveLanded(e), isFalse, reason: '$e');
    }
  });

  test('a refunding cancel is in doubt on a server failure, not on a refusal',
      () {
    for (final (code, status) in [
      ('cancel_failed', 500),
      ('cancel_failed', 504),
      ('internal_error', 500),
      ('cancel_failed', null),
    ]) {
      expect(EventCancelRefused(code, status: status).mayHaveLanded, isTrue,
          reason: '$code $status');
    }
    for (final (code, status) in [
      ('stripe_not_configured', 503),
      ('rate_limit_unavailable', 503),
      ('refund_failed', 500),
      ('rate_limit_exceeded', 429),
      ('not_event_organiser', 403),
      ('not_a_series', 400),
      ('cancel_failed', 401),
    ]) {
      expect(EventCancelRefused(code, status: status).mayHaveLanded, isFalse,
          reason: '$code $status');
    }
  });
}
