import 'package:flutter_test/flutter_test.dart';

import '../lib/explore_viewport.dart';
import '../lib/map_browse.dart';

const _labels = {
  MapLayerId.routes: 'Routes',
  MapLayerId.parks: 'Park courses',
  MapLayerId.races: 'Races',
  MapLayerId.events: 'Club events',
  MapLayerId.segments: 'Segments',
  MapLayerId.heat: 'Heat',
};
String _label(MapLayerId id) => _labels[id]!;

class _Item implements BrowseItem {
  const _Item(this.id, this.name, this.lat, this.lng, [this.runCount]);
  @override
  final String id;
  @override
  final String name;
  @override
  final double lat;
  @override
  final double lng;
  @override
  final int? runCount;
}

List<String> _ids(List<BrowseItem> xs) => [for (final x in xs) x.id];

void main() {
  test(
      'the Events layer is off by default and rides in ?show= after Races (issue #1596)',
      () {
    expect(parseLayers(null), isNot(contains(MapLayerId.events)));
    expect(parseLayers('events,races'), [MapLayerId.races, MapLayerId.events]);
    expect(layersParam([MapLayerId.routes, MapLayerId.parks, MapLayerId.events]),
        'routes,parks,events');
  });

  test('parseLayers: absent is the defaults, none is empty, unknown names drop',
      () {
    expect(parseLayers(null), defaultLayers);
    expect(parseLayers('none'), isEmpty);
    expect(parseLayers('heat,routes,bogus,heat'),
        [MapLayerId.routes, MapLayerId.heat]);
    expect(parseLayers('bogus'), defaultLayers);
    expect(parseLayers(''), defaultLayers);
    expect(parseLayers(null, fallback: [MapLayerId.parks]), [MapLayerId.parks]);
  });

  test('layersParam round-trips and leaves the defaults out of the link', () {
    expect(layersParam([MapLayerId.parks, MapLayerId.routes]), isNull);
    expect(layersParam([]), 'none');
    expect(layersParam([MapLayerId.races, MapLayerId.parks]), 'parks,races');
    for (final on in [
      <MapLayerId>[],
      [MapLayerId.heat],
      MapLayerId.values,
    ]) {
      expect(parseLayers(layersParam(on)), canonicalLayers(on));
    }
  });

  test('withLayer keeps the canonical order', () {
    expect(withLayer([MapLayerId.heat], MapLayerId.routes, true),
        [MapLayerId.routes, MapLayerId.heat]);
    expect(
        withLayer([MapLayerId.routes, MapLayerId.heat], MapLayerId.routes, false),
        [MapLayerId.heat]);
    expect(withLayer([MapLayerId.routes], MapLayerId.routes, true),
        [MapLayerId.routes]);
  });

  test('layerSummary names the layers on, in order, or says nothing is shown',
      () {
    expect(
        layerSummary(
            [MapLayerId.parks, MapLayerId.routes], _label, 'Nothing shown'),
        'Routes · Park courses');
    expect(layerSummary([], _label, 'Nothing shown'), 'Nothing shown');
    expect(layerSummary([MapLayerId.heat], _label, 'x', separator: '・'),
        'Heat');
    expect(
        layerSummary([MapLayerId.races, MapLayerId.heat], _label, 'x',
            separator: '・'),
        'Races・Heat');
  });

  test(
      'filtersBadgeCount counts the narrowing facets, never the layers, the '
      'heat source or club pins', () {
    expect(filtersBadgeCount(anyFacets), 0);
    expect(filtersBadgeCount(anyFacets.copyWith(distance: DistanceBucket.short)),
        1);
    expect(
        filtersBadgeCount(anyFacets.copyWith(
            distance: DistanceBucket.long, surface: () => 'trail')),
        2);
    expect(filtersBadgeCount(anyFacets.copyWith(lens: 'featured')), 1);
    expect(
        filtersBadgeCount(
            anyFacets.copyWith(heat: HeatSource.mine, clubs: true)),
        0);
  });

  test('parseFacets reads every facet and ignores unknown values', () {
    expect(
        parseFacets(Uri.splitQueryString(
            'distance=medium&surface=trail&route_lens=hidden_gems&heat=mine&clubs=1')),
        const MapFacets(
          distance: DistanceBucket.medium,
          surface: 'trail',
          lens: 'hidden_gems',
          heat: HeatSource.mine,
          clubs: true,
        ));
    expect(
        parseFacets(Uri.splitQueryString(
            'distance=far&surface=lava&route_lens=secret&heat=all&clubs=yes')),
        anyFacets);
  });

  test('browseHref writes only what differs from the defaults and keeps other '
      'params', () {
    expect(
        browseHref('/explore', const {},
            layers: defaultLayers,
            facets: anyFacets,
            query: '',
            list: false),
        '/explore');
    expect(
        browseHref('/explore', Uri.splitQueryString('ref=x&show=heat'),
            layers: [MapLayerId.parks, MapLayerId.races],
            facets: anyFacets.copyWith(
                distance: DistanceBucket.short, surface: () => 'road'),
            query: '  oak ',
            list: true),
        '/explore?ref=x&show=parks%2Craces&distance=short&surface=road&q=oak&view=list');
    expect(
        browseHref('/explore', Uri.splitQueryString('view=list'),
            layers: [], facets: anyFacets, query: '', list: false),
        '/explore?show=none');
    expect(
        browseHref('/explore',
            Uri.splitQueryString('route_lens=official&sort=name'),
            layers: [MapLayerId.routes, MapLayerId.heat],
            facets: anyFacets.copyWith(
                lens: 'featured', heat: HeatSource.mine, clubs: true),
            query: '',
            list: false,
            sort: ExploreSort.mostRun),
        '/explore?route_lens=featured&sort=most_run&show=routes%2Cheat&heat=mine&clubs=1');
    expect(
        browseHref('/explore',
            Uri.splitQueryString('sort=name&route_lens=friends'),
            layers: defaultLayers,
            facets: anyFacets,
            query: '',
            list: false,
            sort: ExploreSort.nearest),
        '/explore');
  });

  test('parseSort: the three orders, nearest by default', () {
    expect(parseSort(null), ExploreSort.nearest);
    expect(parseSort('most_run'), ExploreSort.mostRun);
    expect(parseSort('name'), ExploreSort.name);
    expect(parseSort('newest'), ExploreSort.nearest);
  });

  test(
      'sortBrowseItems: nearest to the centre, most run with other layers '
      'after, name; ties by name then id', () {
    const items = [
      _Item('r1', 'Oak', 0, 0.2, 3),
      _Item('p1', 'Birch Park', 0, 0.1),
      _Item('r2', 'Ash', 0, 0.3, 9),
      _Item('r3', 'ash', 0, 0.3, 9),
    ];
    expect(
        _ids(sortBrowseItems(
            items, ExploreSort.nearest, const LatLngPoint(0, 0))),
        ['p1', 'r1', 'r2', 'r3']);
    expect(_ids(sortBrowseItems(items, ExploreSort.mostRun, null)),
        ['r2', 'r3', 'r1', 'p1']);
    expect(_ids(sortBrowseItems(items, ExploreSort.name, null)),
        ['r2', 'r3', 'p1', 'r1']);
    expect(_ids(sortBrowseItems(items, ExploreSort.nearest, null)),
        ['r2', 'r3', 'p1', 'r1']);
  });

  test('routesCapped: a read that came back full may have left some out', () {
    expect(routesCapped(routesCap - 1), isFalse);
    expect(routesCapped(routesCap), isTrue);
  });

  test(
      'parseMapAt and buildRouteHref round-trip a view; anything not a place '
      'is null', () {
    final href = buildRouteHref(
        const MapAt(lat: 36.4512345678, lng: -79.65, zoom: 12.3456));
    expect(href, '/routes/new?at=36.45123%2C-79.65%2C12.35');
    expect(parseMapAt(Uri.parse(href).queryParameters['at']),
        const MapAt(lat: 36.45123, lng: -79.65, zoom: 12.35));
    for (final bad in [
      null,
      '',
      '1,2',
      'a,b,c',
      '91,0,3',
      '0,181,3',
      '0,0,30'
    ]) {
      expect(parseMapAt(bad), isNull, reason: '$bad');
    }
  });

  test('openCamera: remembered, then here when granted, else fit', () {
    expect(openCamera(remembered: true, locationGranted: true),
        OpenCamera.remembered);
    expect(openCamera(remembered: false, locationGranted: true),
        OpenCamera.here);
    expect(openCamera(remembered: false, locationGranted: false),
        OpenCamera.fit);
  });

  test(
      'searchOpening: a handed search frames its matches or picks the one, '
      'once, and never after a typed search or a moved map', () {
    SearchOpening opening({
      String handed = ' pocahontas ',
      String query = 'pocahontas',
      int matches = 3,
      bool touched = false,
      bool answered = false,
    }) =>
        searchOpening(
          handed: handed,
          query: query,
          matches: matches,
          touched: touched,
          answered: answered,
        );
    expect(opening(), SearchOpening.frame);
    expect(opening(matches: 1), SearchOpening.pick);
    expect(opening(matches: 0), SearchOpening.none);
    expect(opening(handed: '  ', query: ''), SearchOpening.none);
    expect(opening(query: 'swift creek'), SearchOpening.none);
    expect(opening(touched: true), SearchOpening.none);
    expect(opening(answered: true), SearchOpening.none);
  });

  test('locateAction: a refusal or no location says how, anything else '
      'locates', () {
    expect(locateAction(LocatePermission.granted), LocateAction.locate);
    expect(locateAction(LocatePermission.prompt), LocateAction.locate);
    expect(locateAction(LocatePermission.denied), LocateAction.refused);
    expect(
        locateAction(LocatePermission.unsupported), LocateAction.unsupported);
  });

  test('sheetState: selected wins, then every-layer-off, then error, then '
      'empty', () {
    SheetState state({
      bool selected = false,
      int layersOn = 2,
      bool failed = false,
      bool loading = false,
      int inView = 3,
    }) =>
        sheetState(
            selected: selected,
            layersOn: layersOn,
            failed: failed,
            loading: loading,
            inView: inView);
    expect(state(selected: true, layersOn: 0), SheetState.selected);
    expect(state(layersOn: 0, failed: true), SheetState.nothing);
    expect(state(failed: true), SheetState.error);
    expect(state(inView: 0), SheetState.empty);
    expect(state(inView: 0, loading: true), SheetState.peek);
    expect(state(), SheetState.peek);
  });

  test('parseMapAt: an empty field is not a place', () {
    expect(parseMapAt(',,'), isNull);
    expect(parseMapAt('1,2,'), isNull);
    expect(parseMapAt(' 1 , 2 , 3 '), equals(parseMapAt('1,2,3')));
  });

  test('mapAtParam: a coordinate that rounds to zero prints 0, never -0', () {
    expect(mapAtParam(const MapAt(lat: -0.000001, lng: 0.000004, zoom: 12.004)),
        '0,0,12');
    expect(mapAtParam(const MapAt(lat: -0.0, lng: 0, zoom: 0)), '0,0,0');
  });
}
