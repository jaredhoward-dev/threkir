import 'package:api_client/api_client.dart';
import 'package:flutter/foundation.dart' show debugPrint;

/// The signed-in runner's stored gender, for the calorie estimate's
/// calibration (decisions § 77) and the run page's age grade. [gender] is null
/// when signed out, unset or unread; [failed] tells the last of those apart.
///
/// Read through `get_my_profile()`: the column is not granted to a direct
/// select, which the server refuses outright.
Future<({String? gender, bool failed})> fetchViewerGender(ApiClient? api) async {
  if (api?.userId == null) return (gender: null, failed: false);
  try {
    final g = (await api!.fetchMyProfile())?.gender;
    return (
      gender:
          g == 'male' || g == 'female' || g == 'prefer_not_to_say' ? g : null,
      failed: false,
    );
  } catch (e) {
    debugPrint('viewer gender read failed: $e');
    return (gender: null, failed: true);
  }
}
