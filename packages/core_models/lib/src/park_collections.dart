/// A park collection (`park_collections`, migration 20280128100000,
/// decisions § 2890): a named rule over the parks catalogue a runner ticks
/// off one park unit at a time. Mirrors the web `ParkCollection` type.
class ParkCollection {
  final String id;
  final String slug;
  final String title;
  final String? description;
  final int sortOrder;

  const ParkCollection({
    required this.id,
    required this.slug,
    required this.title,
    this.description,
    this.sortOrder = 0,
  });

  factory ParkCollection.fromJson(Map<String, dynamic> json) => ParkCollection(
        id: json['id'] as String,
        slug: json['slug'] as String,
        title: json['title'] as String,
        description: json['description'] as String?,
        sortOrder: (json['sort_order'] as num?)?.toInt() ?? 0,
      );
}

/// One row of the membership view `park_collection_units`: a park in a
/// collection, the unit it belongs to and whether the unit still has an open
/// course. Mirrors the web `CollectionUnitRow`.
class ParkCollectionUnitRow {
  final String? collectionId;
  final String? collectionSlug;
  final String? unitKey;
  final String? parkId;
  final bool? hasOpenCourse;

  const ParkCollectionUnitRow({
    required this.collectionId,
    required this.collectionSlug,
    required this.unitKey,
    required this.parkId,
    required this.hasOpenCourse,
  });

  factory ParkCollectionUnitRow.fromJson(Map<String, dynamic> json) =>
      ParkCollectionUnitRow(
        collectionId: json['collection_id'] as String?,
        collectionSlug: json['collection_slug'] as String?,
        unitKey: json['unit_key'] as String?,
        parkId: json['park_id'] as String?,
        hasOpenCourse: json['has_open_course'] as bool?,
      );
}

/// One row of `park_collection_ticks()`: a unit the signed-in reader has done,
/// with the park the tick was earned in. Mirrors the web `CollectionTickRow`.
class ParkCollectionTickRow {
  final String collectionId;
  final String unitKey;
  final String doneAt;
  final String parkId;

  const ParkCollectionTickRow({
    required this.collectionId,
    required this.unitKey,
    required this.doneAt,
    required this.parkId,
  });

  factory ParkCollectionTickRow.fromJson(Map<String, dynamic> json) =>
      ParkCollectionTickRow(
        collectionId: json['collection_id'] as String,
        unitKey: json['unit_key'] as String,
        doneAt: json['done_at'] as String,
        parkId: json['park_id'] as String,
      );
}

/// One row of `park_ticks()`: a park the signed-in reader has done, by a
/// course time that counts on the boards, in a collection or not (decisions
/// § 2986). The tick on a park card, list row and map pin.
class ParkTickRow {
  final String parkId;
  final String doneAt;

  const ParkTickRow({required this.parkId, required this.doneAt});

  factory ParkTickRow.fromJson(Map<String, dynamic> json) => ParkTickRow(
        parkId: json['park_id'] as String,
        doneAt: json['done_at'] as String,
      );
}
