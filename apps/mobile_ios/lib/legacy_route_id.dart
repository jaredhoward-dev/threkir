import 'package:uuid/uuid.dart';

/// Route files imported before 2026-12-16 were saved under the clock time of
/// the import (`millisecondsSinceEpoch`). `routes.id` and `runs.route_id` are
/// `uuid`, so neither the route nor a run that followed it could ever be
/// pushed.
///
/// The replacement id is derived from the old one rather than drawn at random,
/// so every store that holds the old id (route files, pins, owner tags, saved
/// runs, the run in progress, tile packs) reaches the same new id on its own:
/// there is no mapping to write first, and a migration that stops half way
/// finishes the same way on the next launch.
const _legacyRouteIdNamespace = '4f1d2c0a-6b7e-4d39-9a58-c3e1f0b7d264';

final _legacyRouteId = RegExp(r'^\d{13}$');

bool isLegacyRouteId(String id) => _legacyRouteId.hasMatch(id);

/// [id], or the uuid that replaces it when it is a clock-time import id.
String canonicalRouteId(String id) =>
    isLegacyRouteId(id) ? const Uuid().v5(_legacyRouteIdNamespace, id) : id;
