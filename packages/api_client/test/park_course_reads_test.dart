import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// The recap's park read answers empty for a signed-out client before any
/// wire call; the run course times read surfaces a failed read as a throw, so
/// the share editor leaves the course sticker unoffered rather than printing a
/// course that was never confirmed.
void main() {
  late SupabaseClient signedOut;

  setUp(() {
    // Port 9 (discard) is never listening, so a wire call fails loudly.
    signedOut = SupabaseClient('http://127.0.0.1:9', 'eyJ.local.test');
  });

  tearDown(() {
    signedOut.dispose();
  });

  test('fetchRecapParkCourses is empty when signed out', () async {
    final api = ApiClient.withClient(signedOut);
    expect(await api.fetchRecapParkCourses(DateTime(2027), DateTime(2028)), isEmpty);
  });

  test('fetchRecapParkCourses counts only ok efforts', () {
    // The owner's RLS shows their own excluded and under-review efforts, so
    // the filter has to be in the read (decisions § 2626).
    final src = File('lib/src/api_client.dart').readAsStringSync();
    final start = src.indexOf('fetchRecapParkCourses(DateTime start');
    expect(start, greaterThan(0));
    final body = src.substring(start, src.indexOf('readChunked(', start));
    expect(body, contains(".eq(GlobalSegmentEffortRow.colState, 'ok')"));
  });

  test('fetchParkCourseBySlugs throws on a failed read', () async {
    final api = ApiClient.withClient(signedOut);
    await expectLater(api.fetchParkCourseBySlugs('pocahontas', 'beaver-lake-trail'), throwsA(anything));
  });

  test('fetchRunParkCourseTimes throws on a failed read', () async {
    final api = ApiClient.withClient(signedOut);
    await expectLater(api.fetchRunParkCourseTimes('run-1'), throwsA(anything));
  });

  test('fetchParkCourseAttempts throws on a failed read', () async {
    final api = ApiClient.withClient(signedOut);
    await expectLater(api.fetchParkCourseAttempts('run-1'), throwsA(anything));
  });

  test('claimParkCourseEffort throws on a failed call', () async {
    final api = ApiClient.withClient(signedOut);
    await expectLater(api.claimParkCourseEffort('effort-1'), throwsA(anything));
  });

  test('claimParkCourseEffort posts the effort id and nothing else', () {
    // A write: never the GET transport the reads beside it use.
    final src = File('lib/src/api_client.dart').readAsStringSync();
    final start = src.indexOf('claimParkCourseEffort(String effortId)');
    expect(start, greaterThan(0));
    final body = src.substring(start, src.indexOf('fetchParkCourseAttempts(', start));
    expect(body, contains("'claim_park_course_effort'"));
    expect(body, contains("params: {'p_effort_id': effortId}"));
    expect(body, isNot(contains('get: true')));
  });
}
