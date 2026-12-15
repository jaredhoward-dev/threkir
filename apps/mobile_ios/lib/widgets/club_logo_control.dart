import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:ui_kit/ui_kit.dart' show AppBarAction;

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
///
/// The actions sit in the club page's overflow menu beside Edit club rather
/// than in its header: they are actions about the page (decisions § 2989,
/// rule 5), and two text buttons in the header pushed the tab bar off a
/// 320 dp screen at 2x text.
class ClubLogoActions {
  ClubLogoActions({
    required this.social,
    required this.clubId,
    required this.onChanged,
    required this.onBusy,
    this.pickOverride,
    this.cropOverride,
  });

  final SocialService social;
  final String clubId;

  /// The new `clubs.avatar_url`, or null once the logo is removed.
  final ValueChanged<String?> onChanged;

  /// True while an upload or a removal is in flight; the page disables both
  /// actions and shows progress meanwhile.
  final ValueChanged<bool> onBusy;

  /// Test seams: stand in for the image_picker platform channel and the crop
  /// screen, which decodes on an isolate.
  final Future<XFile?> Function()? pickOverride;
  final Future<Uint8List?> Function(BuildContext, Uint8List)? cropOverride;

  final _picker = ImagePicker();

  /// The menu rows: Add (or Change) always, Remove once there is a logo.
  List<AppBarAction> menu(
    BuildContext context, {
    required bool hasLogo,
    required bool busy,
  }) {
    final l10n = AppLocalizations.of(context);
    return [
      AppBarAction(
        key: const ValueKey('club-logo-change'),
        icon: const Icon(Icons.photo_camera),
        label: hasLogo ? l10n.clubLogoChange : l10n.clubLogoAdd,
        menuOnly: true,
        onPressed: busy ? null : () => pick(context),
      ),
      if (hasLogo)
        AppBarAction(
          key: const ValueKey('club-logo-remove'),
          icon: const Icon(Icons.delete_outline),
          label: l10n.clubLogoRemove,
          destructive: true,
          onPressed: busy ? null : () => remove(context),
        ),
    ];
  }

  void _failed(BuildContext context, Object e) {
    if (!context.mounted) return;
    final l10n = AppLocalizations.of(context);
    showTopBanner(context, l10n.clubLogoFailed(friendlyError(l10n, e)));
  }

  Future<void> pick(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final Uint8List picked;
    try {
      final f = await (pickOverride ??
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
      if (context.mounted) _failed(context, e);
      return;
    }
    if (!context.mounted) return;
    if (detectImageMime(picked) == null) {
      showTopBanner(context, l10n.settingsAccountAvatarUnsupported);
      return;
    }
    final cropped = await (cropOverride ??
        (ctx, bytes) =>
            showAvatarCropScreen(ctx, bytes, title: l10n.clubLogoCropTitle))(
      context,
      picked,
    );
    if (cropped == null || !context.mounted) return;
    onBusy(true);
    try {
      // The crop re-encodes from decoded pixels, so no EXIF survives it; the
      // strip stays because the avatars bucket is public with no server-side
      // strip worker, and this is the last rail before it.
      final clean = stripImageExif(cropped, 'image/jpeg');
      final url = await social.uploadClubLogo(
        clubId,
        bytes: clean,
        contentType: 'image/jpeg',
      );
      if (!context.mounted) return;
      onChanged(url);
      showTopBanner(context, l10n.clubLogoSaved);
    } catch (e) {
      debugPrint('club logo: upload failed: $e');
      if (context.mounted) _failed(context, e);
    } finally {
      onBusy(false);
    }
  }

  // The delete hits Storage and cannot be undone, so it confirms first.
  Future<void> remove(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirmDestructive(
      context,
      title: l10n.clubLogoRemoveTitle,
      body: l10n.clubLogoRemoveConfirm,
      confirmLabel: l10n.clubLogoRemove,
    );
    if (!ok || !context.mounted) return;
    onBusy(true);
    try {
      await social.removeClubLogo(clubId);
      if (!context.mounted) return;
      onChanged(null);
      showTopBanner(context, l10n.clubLogoRemoved);
    } catch (e) {
      debugPrint('club logo: remove failed: $e');
      if (context.mounted) _failed(context, e);
    } finally {
      onBusy(false);
    }
  }
}
