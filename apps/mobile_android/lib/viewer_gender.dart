import 'package:api_client/api_client.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

/// The signed-in runner's stored gender, for the calorie estimate's
/// calibration (decisions § 77), or null when signed out, unset or unread.
/// Best-effort (L4): an unread gender leaves the uncalibrated estimate.
Future<String?> fetchViewerGender(ApiClient? api) async {
  try {
    final uid = api?.userId;
    if (uid == null) return null;
    final row = await Supabase.instance.client
        .from('user_profiles')
        .select('gender')
        .eq('id', uid)
        .maybeSingle();
    final g = row?['gender'] as String?;
    return g == 'male' || g == 'female' || g == 'prefer_not_to_say' ? g : null;
  } catch (e) {
    debugPrint('viewer gender read failed: $e');
    return null;
  }
}
