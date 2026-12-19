/// Which of the runner's own shoes an activity's Strava gear name means.
///
/// Strava exports a name and nothing else, so this matches on the shoe's name
/// here, or its brand and model, or its brand and name, ignoring case and
/// spacing. A retired pair counts: it is the one an old run was run in. Two
/// pairs under one name are told apart only by one of them still being in use;
/// otherwise the run is left without a shoe rather than given a guess. Mirrors
/// `apps/web/src/lib/integrations/strava_gear.ts`.
library;

typedef ShoeLike = ({
  String id,
  String kind,
  String name,
  String? brand,
  String? model,
  String? retiredAt,
});

/// A `gear` (or `gear_with_distance`) row as [matchStravaShoe] reads it, or
/// null when it lacks an id or a kind.
ShoeLike? shoeFromRow(Map<String, dynamic> row) {
  final id = row['id'];
  final kind = row['kind'];
  if (id is! String || kind is! String) return null;
  String? text(String key) => row[key] is String ? row[key] as String : null;
  return (
    id: id,
    kind: kind,
    name: text('name') ?? '',
    brand: text('brand'),
    model: text('model'),
    retiredAt: text('retired_at'),
  );
}

/// Web folds with `normalize('NFKC')`, which Dart has no built-in for. Its
/// part a gear name differs by in practice is width: full-width Latin letters,
/// digits and the ideographic space a Japanese keyboard types.
String _foldWidth(String s) => String.fromCharCodes(s.runes.map((c) {
      if (c >= 0xFF01 && c <= 0xFF5E) return c - 0xFEE0;
      if (c == 0x3000) return 0x20;
      return c;
    }));

String _norm(List<String?> parts) => _foldWidth(parts.whereType<String>().join(' '))
    .toLowerCase()
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String? matchStravaShoe(String? gearName, List<ShoeLike> gear) {
  final wanted = _norm([gearName ?? '']);
  if (wanted.isEmpty) return null;
  final named = [
    for (final g in gear)
      if (g.kind == 'shoe' &&
          [
            _norm([g.name]),
            _norm([g.brand, g.model]),
            _norm([g.brand, g.name]),
          ].contains(wanted))
        g,
  ];
  if (named.length == 1) return named.single.id;
  final inUse = [
    for (final g in named)
      if (g.retiredAt == null) g,
  ];
  return inUse.length == 1 ? inUse.single.id : null;
}
