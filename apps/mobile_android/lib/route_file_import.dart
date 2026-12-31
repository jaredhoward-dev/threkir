import 'dart:io';

import 'package:core_models/core_models.dart' as cm;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'auth_error.dart';
import 'import_refusal.dart';
import 'l10n/gen/app_localizations.dart';
import 'local_route_store.dart';
import 'shared_file_import.dart'
    show
        importedMarkerCount,
        kRouteImportPickerExtensions,
        parseRouteFile,
        saveImportedRoutes;
import 'widgets/top_banner.dart';

/// Lets the user pick a GPX / KML / KMZ / GeoJSON file, parses it off the UI
/// thread, saves every usable route to [routeStore], and says what happened
/// in a banner. Returns the routes it saved — empty on a cancel or a failure —
/// so a caller like the add-run form can select the one it just got.
Future<List<cm.Route>> pickAndImportRouteFile(
  BuildContext context,
  LocalRouteStore routeStore,
) async {
  final account = routeStore.account;
  try {
    // Inside the try: the picker throws a PlatformException when the OS
    // refuses it (no document provider, one already open), and outside it
    // that reached the zone as an unhandled error with nothing shown.
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: kRouteImportPickerExtensions,
    );
    if (result == null || result.files.isEmpty) return const [];
    // path can be null when the picker hands back a content URI it
    // couldn't resolve to a real file (Drive / OneDrive document
    // providers do this). readAsBytes may also throw on permission
    // errors or if the user revokes access mid-read — both stay
    // inside the try so the banner handles them, not an uncaught
    // unhandled-async-error crash.
    final path = result.files.first.path;
    if (path == null) {
      if (context.mounted) {
        showTopBanner(
            context, AppLocalizations.of(context).routesImportFailedLocalOnly);
      }
      return const [];
    }
    final ext = result.files.first.extension?.toLowerCase();
    // BYTES, not text: a KMZ is a zip and `readAsString` throws on one
    // before any dispatch is reached (decisions § 1025).
    final bytes = await File(path).readAsBytes();
    final usable = await parseRouteFile(extension: ext, bytes: bytes);
    if (usable.isEmpty) {
      if (context.mounted) {
        showTopBanner(context, AppLocalizations.of(context).routesImportNoTrack);
      }
      return const [];
    }
    final (:saved, :error) =
        await saveImportedRoutes(routeStore, usable, readFor: account);
    if (saved.isEmpty) throw error!;
    if (context.mounted) {
      final l10n = AppLocalizations.of(context);
      final notSaved = usable.length - saved.length;
      showTopBanner(
          context,
          [
            l10n.routesImported(saved.length, importedMarkerCount(saved),
                saved.first.route.name),
            if (notSaved > 0) l10n.routesImportNotSaved(notSaved),
          ].join('\n'));
    }
    return [for (final i in saved) i.route];
  } catch (e) {
    debugPrint('routes import failed: $e');
    if (context.mounted) {
      final l10n = AppLocalizations.of(context);
      showTopBanner(
          context,
          l10n.routesImportFailed(e is ImportRefused
              ? importErrorText(l10n, e)
              : friendlyError(l10n, e)));
    }
    return const [];
  }
}
