import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/account_erasure.dart' show eraseAccountPrefs;
import '../lib/gym_discards_owed.dart';

void main() {
  const a = '11111111-2222-4333-8444-555555555555';
  const b = '99999999-2222-4333-8444-555555555555';
  final at = DateTime.utc(2026, 12, 28, 9);

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('each account has its own, and the last one leaves nothing', () async {
    await GymDiscardsOwed.add(a, 'w1', at);
    await GymDiscardsOwed.add(a, 'w2', at);
    await GymDiscardsOwed.add(b, 'w3', at);
    expect(await GymDiscardsOwed.load(a), {'w1': at, 'w2': at});
    expect(await GymDiscardsOwed.load(b), {'w3': at});

    await GymDiscardsOwed.forget(a, 'w1');
    await GymDiscardsOwed.forget(a, 'w2');
    expect((await SharedPreferences.getInstance()).getKeys(),
        {GymDiscardsOwed.keyFor(b)});
  });

  test('two made at once are both kept', () async {
    await Future.wait([
      GymDiscardsOwed.add(a, 'w1', at),
      GymDiscardsOwed.add(a, 'w2', at),
    ]);
    expect(await GymDiscardsOwed.load(a), hasLength(2));
  });

  test('what cannot be read is no discard', () async {
    for (final raw in ['not json', '[]', '{"w1":"soon","w2":3}']) {
      SharedPreferences.setMockInitialValues({GymDiscardsOwed.keyFor(a): raw});
      expect(await GymDiscardsOwed.load(a), isEmpty, reason: raw);
    }
  });

  test('a deleted account takes its own with it', () async {
    await GymDiscardsOwed.add(a, 'w1', at);
    await GymDiscardsOwed.add(b, 'w3', at);
    await eraseAccountPrefs(a);
    expect(await GymDiscardsOwed.load(a), isEmpty);
    expect(await GymDiscardsOwed.load(b), hasLength(1));
  });
}
