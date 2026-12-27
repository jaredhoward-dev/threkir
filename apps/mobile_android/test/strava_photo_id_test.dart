import 'package:flutter_test/flutter_test.dart';

import '../lib/strava_photo_id.dart';

void main() {
  test('one photo of one run has one id, the same as on web', () {
    expect(stravaPhotoId('7f0c1d2e-0000-4000-8000-000000000001', 'media/a.jpg'),
        '9aa1205f-4b95-80e7-b4e1-94e3aba04642');
  });

  test('another run or another path is another id', () {
    final ids = {
      stravaPhotoId('run-1', 'media/a.jpg'),
      stravaPhotoId('run-1', 'media/b.jpg'),
      stravaPhotoId('run-2', 'media/a.jpg'),
    };
    expect(ids, hasLength(3));
  });
}
