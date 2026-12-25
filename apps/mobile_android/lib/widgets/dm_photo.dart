import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../dm_image.dart';
import '../l10n/gen/app_localizations.dart';
import 'display_sized_image.dart';
import 'photo_lightbox.dart';

/// A message's photo (migration 20271213121604): "Preparing photo…" while
/// the server re-encodes it, the image from a short-lived signed URL once it
/// is ready (signed again a minute before it expires, and when the app comes
/// back to the front), a note when the server could not process it, and
/// another when it cannot be read. A failed read stays inside this widget;
/// the conversation is untouched. Mirrors web's `DmImage.svelte`.
class DmPhoto extends StatefulWidget {
  const DmPhoto({
    super.key,
    required this.api,
    required this.imageId,
    this.color,
  });

  final ApiClient api;
  final String imageId;
  final Color? color;

  @override
  State<DmPhoto> createState() => _DmPhotoState();
}

class _DmPhotoState extends State<DmPhoto> {
  DmImageView? _view;
  // The URL the thumbnail draws from. Each signing is a new URL, which the
  // image cache would download and decode again, so this one is kept until
  // it fails and only the full-screen viewer takes the renewed URL.
  String? _shownUrl;
  String? _failedUrl;
  bool _retried = false;
  bool _failed = false;
  Timer? _timer;
  int _checks = 0;
  int _gen = 0;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Timers stand still while the app is suspended, so the URL held for
    // the full-screen viewer may have lapsed by the time it is back.
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_view?.status == 'ready') _load();
      },
    );
    _load();
  }

  @override
  void didUpdateWidget(DmPhoto old) {
    super.didUpdateWidget(old);
    if (old.imageId == widget.imageId) return;
    _timer?.cancel();
    _gen++;
    _checks = 0;
    _view = null;
    _shownUrl = null;
    _failedUrl = null;
    _retried = false;
    _failed = false;
    _load();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _timer?.cancel();
    super.dispose();
  }

  void _schedule(Duration after) {
    _timer?.cancel();
    _timer = Timer(after, _load);
  }

  /// Counts this check and says when the next one is due.
  Duration _nextCheck() => dmImageRecheckDelay(++_checks);

  Future<void> _load() async {
    final gen = _gen;
    try {
      final view = await widget.api.fetchDmImage(widget.imageId);
      if (!mounted || gen != _gen) return;
      setState(() {
        _failed = view == null;
        _view = view;
        if (view?.status == 'ready') {
          if (_shownUrl == null || _shownUrl == _failedUrl) {
            _shownUrl = view?.url;
          } else {
            _retried = false;
          }
        }
      });
      if (view?.status == 'pending') {
        _schedule(_nextCheck());
      } else if (view?.status == 'ready') {
        _schedule(
          const Duration(
            seconds:
                kDmImageSignedUrlSeconds - kDmImageSignedUrlRefreshLeadSeconds,
          ),
        );
      }
    } catch (e) {
      debugPrint('message photo read failed: ${safeErrorLabel(e)}');
      if (!mounted || gen != _gen) return;
      final next = _nextCheck();
      // After the fast phase a photo that never loaded says so, and the slow
      // checks carry on in case the read comes back.
      if (_checks >= kDmImageFastChecks && _view?.status != 'ready') {
        setState(() => _failed = true);
      }
      _schedule(next);
    }
  }

  /// The thumbnail could not be read from [url] (it lapsed before the bytes
  /// were fetched, or the network dropped): sign again at once, then on the
  /// recheck cadence if the fresh URL fails too.
  void _imageFailed(String url) {
    if (_failedUrl == url) return;
    _failedUrl = url;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _shownUrl != url) return;
      if (_retried) {
        _schedule(_nextCheck());
        return;
      }
      _retried = true;
      _load();
    });
  }

  Widget _note(String key, IconData icon, String text) {
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: widget.color?.withValues(alpha: 0.8),
      fontStyle: FontStyle.italic,
    );
    return Row(
      key: ValueKey(key),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: AppIconSize.dense,
          color: widget.color?.withValues(alpha: 0.8),
        ),
        const SizedBox(width: 4),
        Flexible(child: Text(text, style: style)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final view = _view;
    final url = view?.url;
    final shown = _shownUrl;
    if (view?.status == 'ready' && url != null && shown != null) {
      final w = view!.width;
      final h = view.height;
      final aspect = w != null && h != null && w > 0 && h > 0 ? w / h : 4 / 3;
      return Semantics(
        image: true,
        label: l10n.messagesPhotoAlt,
        excludeSemantics: true,
        child: GestureDetector(
          key: const ValueKey('dm-photo'),
          onTap: () => showPhotoLightbox(context, url: url),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240, maxHeight: 320),
            child: AspectRatio(
              aspectRatio: aspect,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.md),
                child: DisplaySizedNetworkImage(
                  shown,
                  errorBuilder: (_, _, _) {
                    _imageFailed(shown);
                    return Center(
                      child: _note(
                        'dm-photo-unavailable',
                        Icons.broken_image_outlined,
                        l10n.messagesPhotoUnavailableToView,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (view?.status == 'rejected') {
      return _note(
        'dm-photo-rejected',
        Icons.image_not_supported_outlined,
        l10n.messagesPhotoRejected,
      );
    }
    if (_failed) {
      return _note(
        'dm-photo-unavailable',
        Icons.broken_image_outlined,
        l10n.messagesPhotoUnavailableToView,
      );
    }
    return _note(
      'dm-photo-pending',
      Icons.hourglass_empty,
      l10n.messagesPhotoProcessing,
    );
  }
}
