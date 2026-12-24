import 'package:api_client/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/gym_routine_edit_gate.dart';

class _Policy extends ApiClient {
  _Policy(this.minimums) : super();
  final Map<String, String?> minimums;

  @override
  Future<AppVersionPolicy?> fetchAppVersionPolicy(String platform) async {
    if (!minimums.containsKey(platform)) throw StateError('offline');
    return AppVersionPolicy.fromRow({
      'minimum_version': minimums[platform],
      'recommended_version': null,
    });
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('both minimums have to be past the versions that resume by position',
      () {
    bool retired(String? android, String? ios) =>
        positionResumeRetired(android: android, ios: ios);
    expect(retired('1.48.0', '1.0.36'), isTrue);
    expect(retired('1.47.0', '1.0.36'), isFalse);
    expect(retired('1.48.0', '1.0.35'), isFalse);
    expect(retired(null, '1.0.36'), isFalse);
    expect(retired('1.48.0', 'soon'), isFalse);
  });

  test('is off until the server has answered, and with no answer', () async {
    final gate = GymRoutineEditGate();
    addTearDown(gate.dispose);
    expect(gate.value, isFalse);
    await gate.ask(null);
    expect(gate.value, isFalse);
    await gate.ask(_Policy({'android': '1.48.0'}));
    expect(gate.value, isFalse, reason: 'one platform is not an answer');
    await gate.ask(_Policy({'android': '1.48.0', 'ios': '1.0.36'}));
    expect(gate.value, isTrue);
  });

  test('the last answer stands with no signal, and a later no replaces it',
      () async {
    final first = GymRoutineEditGate();
    addTearDown(first.dispose);
    await first.ask(_Policy({'android': '1.48.0', 'ios': '1.0.36'}));
    final offline = GymRoutineEditGate();
    addTearDown(offline.dispose);
    await offline.ask(_Policy({}));
    expect(offline.value, isTrue);
    await offline.ask(_Policy({'android': '1.0.0', 'ios': '1.0.0'}));
    expect(offline.value, isFalse);
    final next = GymRoutineEditGate();
    addTearDown(next.dispose);
    await next.ask(null);
    expect(next.value, isFalse);
  });
}
