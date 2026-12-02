import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/race_service.dart';

/// A failed race search throws rather than answering with no races: Races &
/// courses reads the throw as "Couldn't search races" with a retry, and an
/// empty list as "No races match these filters", so swallowing the failure
/// told an offline runner their filters matched nothing.
void main() {
  late SupabaseClient unreachable;

  setUp(() {
    // Port 9 (discard) is never listening, so the read fails on the wire.
    unreachable = SupabaseClient('http://127.0.0.1:9', 'eyJ.local.test');
  });

  tearDown(() {
    unreachable.dispose();
  });

  test('searchRaceListings throws when the read fails', () async {
    final service = RaceService.withClient(unreachable);
    await expectLater(service.searchRaceListings(query: '10K'), throwsA(anything));
  });
}
