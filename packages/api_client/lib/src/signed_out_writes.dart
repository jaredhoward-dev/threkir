import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthSessionMissingException;

final _table = RegExp('/rest/v1/(?!rpc/)');
final _storage = RegExp('/storage/v1/');

/// Refuses a change to rows that would go out with nobody signed in. When the
/// server refuses to renew an expired sign-in, the SDK signs the runner out
/// and sends the request it was renewing for with the anon key. No table takes
/// a write from a visitor: the database refuses it (decisions § 3760), which a
/// store would take for an answer about the runner's own change, and Storage
/// drops a delete without saying so (decisions § 3535). Web's
/// `core/visitor_fetch.ts`.
///
/// It throws, as the SDK does when it cannot reach the server to renew: the
/// offline stores keep what was not sent, and drop a change only on an answer
/// from the database. An RPC, an upload and a request to sign files are
/// answered with an error, or are reads a visitor may make, so they pass.
class SignedOutWriteGuard extends http.BaseClient {
  SignedOutWriteGuard(this._anonKey, [http.Client? inner])
      : _inner = inner ?? http.Client();

  final String _anonKey;
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.headers['Authorization'] == 'Bearer $_anonKey' &&
        _changesRows(request.method.toUpperCase(), request.url.path)) {
      // The words `friendlyError` turns into "sign in".
      throw AuthSessionMissingException('Not authenticated');
    }
    return _inner.send(request);
  }

  static bool _changesRows(String method, String path) {
    if (method == 'GET' || method == 'HEAD') return false;
    return _table.hasMatch(path) ||
        (method == 'DELETE' && _storage.hasMatch(path));
  }

  @override
  void close() => _inner.close();
}
