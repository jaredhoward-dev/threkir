import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../auth_error.dart';
import '../exif_strip.dart';
import '../l10n/gen/app_localizations.dart';
import '../screens/avatar_crop_screen.dart';
import '../social_service.dart';
import 'confirm_destructive.dart';
import 'top_banner.dart';

/// Add / change / remove a club's logo, for the club's owners and admins.
/// The mobile twin of web's `ClubLogoControl.svelte`: the picked image goes
/// through the profile photo's crop step, and only the cropped, re-encoded
/// square is uploaded.
class ClubLogoControl extends StatefulWidget {
  const ClubLogoControl({
    super.key,
    required this.social,
    required this.clubId,
    required this.hasLogo,
    required this.onChanged,
    this.pickOverride,
    this.cropOverride,
  });

  final SocialService social;
  final String clubId;
  final bool hasLogo;

  /// The new `clubs.avatar_url`, or null once the logo is removed.
  final ValueChanged<String?> onChanged;

  /// Test seams: stand in for the image_picker platform channel and the crop
  /// screen, which decodes on an isolate.
  final Future<XFile?> Function()? pickOverride;
  final Future<Uint8List?> Function(BuildContext, Uint8List)? cropOverride;

  @override
  State<ClubLogoControl> createState() => _ClubLogoControlState();
}

class _ClubLogoControlState extends State<ClubLogoControl> {
  final _picker = ImagePicker();
  bool _busy = false;

  void _failed(Object e) {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    showTopBanner(context, l10n.clubLogoFailed(friendlyError(l10n, e)));
  }

  Future<void> _pick() async {
    final l10n = AppLocalizations.of(context);
    final Uint8List picked;
    try {
      final f = await (widget.pickOverride ??
          () => _picker.pickImage(
                source: ImageSource.gallery,
                imageQuality: 90,
                maxWidth: 1024,
                maxHeight: 1024,
              ))();
      if (f == null) return;
      picked = Uint8List.fromList(await f.readAsBytes());
    } catch (e) {
      debugPrint('club logo: pick failed: $e');
      _failed(e);
      return;
    }
    if (!mounted) return;
    if (detectImageMime(picked) == null) {
      showTopBanner(context, l10n.settingsAccountAvatarUnsupported);
      return;
    }
    final cropped = await (widget.cropOverride ??
        (ctx, bytes) =>
            showAvatarCropScreen(ctx, bytes, title: l10n.clubLogoCropTitle))(
      context,
      picked,
    );
    if (cropped == null || !mounted) return;
    setState(() => _busy = true);
    try {
      // The crop re-encodes from decoded pixels, so no EXIF survives it; the
      // strip stays because the avatars bucket is public with no server-side
      // strip worker, and this is the last rail before it.
      final clean = stripImageExif(cropped, 'image/jpeg');
      final url = await widget.social.uploadClubLogo(
        widget.clubId,
        bytes: clean,
        contentType: 'image/jpeg',
      );
      if (!mounted) return;
      widget.onChanged(url);
      showTopBanner(context, l10n.clubLogoSaved);
    } catch (e) {
      debugPrint('club logo: upload failed: $e');
      _failed(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // The delete hits Storage and cannot be undone, so it confirms first.
  Future<void> _remove() async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirmDestructive(
      context,
      title: l10n.clubLogoRemoveTitle,
      body: l10n.clubLogoRemoveConfirm,
      confirmLabel: l10n.clubLogoRemove,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.social.removeClubLogo(widget.clubId);
      if (!mounted) return;
      widget.onChanged(null);
      showTopBanner(context, l10n.clubLogoRemoved);
    } catch (e) {
      debugPrint('club logo: remove failed: $e');
      _failed(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (_busy) {
      return const Padding(
        key: ValueKey('club-logo-busy'),
        padding: EdgeInsets.symmetric(vertical: 8),
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    return Wrap(
      key: const ValueKey('club-logo-control'),
      spacing: 8,
      children: [
        TextButton.icon(
          key: const ValueKey('club-logo-change'),
          onPressed: _pick,
          icon: const Icon(Icons.photo_camera_outlined),
          label: Text(widget.hasLogo ? l10n.clubLogoChange : l10n.clubLogoAdd),
        ),
        if (widget.hasLogo)
          TextButton(
            key: const ValueKey('club-logo-remove'),
            onPressed: _remove,
            child: Text(l10n.clubLogoRemove),
          ),
      ],
    );
  }
}
