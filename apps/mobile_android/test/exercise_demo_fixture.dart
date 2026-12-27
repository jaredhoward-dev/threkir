import 'dart:convert';

const Map<String, double> _standing = {
  'spine_lower': -90,
  'spine_upper': -90,
  'head': -90,
  'upper_arm_l': 90,
  'forearm_l': 90,
  'upper_arm_r': 90,
  'forearm_r': 90,
  'thigh_l': 90,
  'shin_l': 90,
  'foot_l': 0,
  'thigh_r': 90,
  'shin_r': 90,
  'foot_r': 0,
};

/// A pose file: standing at 0 and 1, moved to [midRoot] with the right thigh
/// level at 0.5.
Map<String, dynamic> poseFile(
  String id, {
  String view = 'side',
  String? midEase,
  List<double> midRoot = const [132, 135],
  double? floorY = 180,
  double shoulderHalf = 0,
  double hipHalf = 0,
  List<Map<String, dynamic>> props = const [],
  List<String> accent = const ['thigh_r'],
}) =>
    {
      'id': id,
      'view': view,
      'duration_ms': 4000,
      'still_at': 0.5,
      'floor_y': floorY,
      'shoulder_half': shoulderHalf,
      'hip_half': hipHalf,
      'props': props,
      'accent': accent,
      'keyframes': [
        {'at': 0, 'root': [150, 99], 'angles': _standing},
        {
          'at': 0.5,
          'ease': ?midEase,
          'root': midRoot,
          'angles': {..._standing, 'thigh_r': 0},
        },
        {'at': 1, 'root': [150, 99], 'angles': _standing},
      ],
    };

Map<String, dynamic> howToFile(
  String id, {
  required String demo,
  required List<String> names,
  Object? reviewed,
}) =>
    {
      'id': id,
      'demo': demo,
      'names': names,
      'title': names.first,
      'figure_label': 'A person doing $id',
      'setup': 'Stand with your feet under your hips and your arms long.',
      'steps': [
        'Lower slowly for as long as you can keep your back flat.',
        'Stand up again without locking your knees at the top.',
      ],
      'feel': 'The front of your thighs working the whole way down.',
      'avoid': 'Letting your knees fall inward as you tire.',
      'easier': 'Lower to a chair and stand up from it.',
      'sides': 'No sides.',
      'reviewed': reviewed,
    };

/// A hand-made bundle in the shape `pnpm gen:exercise-demos` writes.
String demoBundle({
  Map<String, dynamic>? movements,
  Map<String, dynamic>? howto,
}) =>
    jsonEncode({
      'movements': movements ?? {'squat': poseFile('squat')},
      'howto': {
        'en': howto ??
            {
              'bird-dog': howToFile('bird-dog',
                  demo: 'squat', names: ['Bird dog', 'Bird-dog']),
            },
      },
    });
