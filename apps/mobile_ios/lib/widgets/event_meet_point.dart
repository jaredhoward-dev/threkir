import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/gen/app_localizations.dart';
import 'top_banner.dart';

/// An event's meeting point: a static map with its marker and a Directions
/// button that opens the reader's maps app. Shared by a club event's page and
/// a posted group run's page (issue #1623), as web's `EventMeetPoint.svelte`
/// is.
class EventMeetPoint extends StatelessWidget {
  const EventMeetPoint({
    super.key,
    required this.lat,
    required this.lng,
    this.label,
  });

  final double lat;
  final double lng;
  final String? label;

  /// MapTiler static map centred on the meetup point with a marker.
  /// lon,lat order in the path; null when no key configured. Mirrors the
  /// web `buildStaticMarkerMapUrl` shape (persona social-group #10).
  static String? _mapUrl(double lat, double lng) {
    final key = dotenv.env['MAPTILER_KEY'] ?? '';
    if (key.isEmpty) return null;
    final lo = lng.toStringAsFixed(5);
    final la = lat.toStringAsFixed(5);
    return 'https://api.maptiler.com/maps/streets-v2/static/'
        '$lo,$la,14/320x180@2x.png?markers=$lo,$la&key=$key';
  }

  /// Open the meetup point in a maps app. `geo:` is the Android-native
  /// intent (opens the user's chosen map app); the Google Maps universal
  /// URL is the fallback for iOS / when no geo: handler is present.
  Future<void> _navigate(BuildContext context) async {
    final gmaps = Uri.parse(
      'https://www.google.com/maps/search/?api=1&query=$lat,$lng',
    );
    final label = this.label;
    if (Platform.isAndroid) {
      // The label sits inside `(...)`, which `encodeComponent` leaves as is,
      // so a ")" in it closed the label early; parentheses are encoded too
      // (the web `geoUri` in static_map.ts does the same).
      final encodedLabel = label == null
          ? ''
          : Uri.encodeComponent(label)
              .replaceAll('(', '%28')
              .replaceAll(')', '%29');
      final q = label != null ? '?q=$lat,$lng($encodedLabel)' : '';
      final geo = Uri.parse('geo:$lat,$lng$q');
      try {
        if (await canLaunchUrl(geo)) {
          await launchUrl(geo, mode: LaunchMode.externalApplication);
          return;
        }
      } catch (e) {
        debugPrint('geo: launch failed, falling back to maps URL: $e');
      }
    }
    try {
      await launchUrl(gmaps, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('maps URL launch failed: $e');
      if (context.mounted) {
        showTopBanner(
            context, AppLocalizations.of(context).eventCouldNotOpenMaps);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mapUrl = _mapUrl(lat, lng);
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (mapUrl != null)
          // The map is a second, unnamed way to the Directions button below
          // it: a tap for the eye, hidden from a screen reader so the reading
          // order reaches the named button rather than a bare "button" first
          // (#1374 A11Y-12).
          ExcludeSemantics(
            key: const Key('eventMeetPointMap'),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                onTap: () => _navigate(context),
                child: Image.network(
                  mapUrl,
                  height: 160,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  // L4: a tile-fetch failure must not break the card.
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () => _navigate(context),
            icon: const Icon(Icons.directions, size: 18),
            label: Text(label != null
                ? l10n.eventGetDirectionsTo(label!)
                : l10n.eventGetDirections),
          ),
        ),
      ],
    );
  }
}
