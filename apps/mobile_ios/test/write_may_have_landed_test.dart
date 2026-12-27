import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show ClientException;
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/backend_timeout.dart';

void main() {
  test('no answer, or a connection lost part-way, leaves a write in doubt '
      '(decisions § 3456)', () {
    for (final e in [
      TimeoutException('no answer'),
      const SocketException('Connection reset by peer'),
      const SocketException('Software caused connection abort'),
      const HttpException('Connection closed before full header was received'),
      ClientException('Connection closed while receiving data'),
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
}
