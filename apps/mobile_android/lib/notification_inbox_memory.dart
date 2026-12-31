import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';

/// The notifications list the signed-in runner last loaded, kept for the
/// session so the inbox opens on it while the fresh read runs. Memory only:
/// nothing is written to disk, and sign-out clears it (main.dart's signedOut
/// handler, beside the other per-account session state).
///
/// It answers only the client and the account that stored it, so a list can
/// never be shown to whoever signs in next even if a clear is missed.
class NotificationInboxMemory {
  NotificationInboxMemory();

  static final NotificationInboxMemory instance = NotificationInboxMemory();

  ApiClient? _api;
  String? _userId;
  List<NotificationView>? _views;

  /// The list [api]'s signed-in account last stored, or null.
  List<NotificationView>? of(ApiClient api) {
    final userId = api.userId;
    if (userId == null || userId != _userId || !identical(api, _api)) {
      return null;
    }
    return _views;
  }

  void remember(ApiClient api, List<NotificationView> views) {
    final userId = api.userId;
    if (userId == null) return;
    _api = api;
    _userId = userId;
    _views = List.unmodifiable(views);
  }

  void clear() {
    _api = null;
    _userId = null;
    _views = null;
  }
}
