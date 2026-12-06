/// What the app version policy asks of the installed build (decisions
/// § 2874).
enum AppUpdateRequirement {
  /// Nothing: the build is current, or the policy could not be read or
  /// understood. A failed or malformed read always lands here.
  none,

  /// Below the recommended version: a dismissible prompt.
  recommended,

  /// Below the minimum version: the blocking update page.
  required,
}

final _version = RegExp(r'^[0-9]{1,6}(\.[0-9]{1,6}){0,2}$');

/// The three numeric parts of a store version (`1.37.0`, `1.37`, `2`), a
/// missing part reading 0. A build number (`+45`) or pre-release tag
/// (`-beta.1`) is ignored, since the policy names store versions only. Null
/// for anything else, so malformed input can never block.
List<int>? parseAppVersion(String? raw) {
  if (raw == null) return null;
  var v = raw.trim();
  final plus = v.indexOf('+');
  if (plus >= 0) v = v.substring(0, plus);
  final dash = v.indexOf('-');
  if (dash >= 0) v = v.substring(0, dash);
  if (!_version.hasMatch(v)) return null;
  final parts = v.split('.').map(int.parse).toList();
  while (parts.length < 3) {
    parts.add(0);
  }
  return parts;
}

/// Negative when [a] is older than [b], zero when equal, positive when newer;
/// null when either is not a version [parseAppVersion] reads.
int? compareAppVersions(String? a, String? b) {
  final pa = parseAppVersion(a);
  final pb = parseAppVersion(b);
  if (pa == null || pb == null) return null;
  for (var i = 0; i < 3; i++) {
    final d = pa[i].compareTo(pb[i]);
    if (d != 0) return d;
  }
  return 0;
}

/// The decision for [installed] against the policy's [minimum] and
/// [recommended] versions. Only a readable minimum above a readable installed
/// version blocks; an unreadable installed version, or an unreadable policy
/// value, asks for nothing.
AppUpdateRequirement appUpdateRequirement({
  required String? installed,
  String? minimum,
  String? recommended,
}) {
  final belowMinimum = compareAppVersions(installed, minimum);
  if (belowMinimum != null && belowMinimum < 0) {
    return AppUpdateRequirement.required;
  }
  final belowRecommended = compareAppVersions(installed, recommended);
  if (belowRecommended != null && belowRecommended < 0) {
    return AppUpdateRequirement.recommended;
  }
  return AppUpdateRequirement.none;
}
