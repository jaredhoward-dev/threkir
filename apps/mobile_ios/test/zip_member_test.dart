import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../lib/import_failures.dart';
import '../lib/import_refusal.dart';
import '../lib/local_route_store.dart';
import '../lib/shared_file_import.dart';
import '../lib/zip_member.dart';
import 'strava_archive_helper.dart';

const _limit = 200000;

final _tooLarge = throwsA(isA<ZipMemberTooLarge>()
    .having((e) => e.kind, 'kind', ImportRefusalKind.fileTooLarge)
    .having((e) => classifyImportFailure(e).reason, 'reason',
        ImportFailureReason.tooLarge));

/// [zip] with every member declared to hold [size] bytes.
Uint8List _declaring(List<int> zip, int size) {
  final out = Uint8List.fromList(zip);
  final view = ByteData.sublistView(out);
  for (var i = 0; i + 28 <= out.length; i++) {
    final sig = view.getUint32(i, Endian.little);
    if (sig == 0x04034b50) view.setUint32(i + 22, size, Endian.little);
    if (sig == 0x02014b50) view.setUint32(i + 24, size, Endian.little);
  }
  return out;
}

Uint8List _zip(Map<String, List<int>> files, CompressionType how) {
  final archive = Archive();
  files.forEach((name, body) =>
      archive.addFile(ArchiveFile.bytes(name, body)..compression = how));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// [zip] as made on Unix, with the member [link] marked as a symbolic link.
Uint8List _linking(List<int> zip, String link) {
  final out = Uint8List.fromList(zip);
  final view = ByteData.sublistView(out);
  for (var i = 0; i + 46 <= out.length; i++) {
    if (view.getUint32(i, Endian.little) != 0x02014b50) continue;
    final name = utf8.decode(
        out.sublist(i + 46, i + 46 + view.getUint16(i + 28, Endian.little)));
    view.setUint16(i + 4, 3 << 8 | 20, Endian.little);
    view.setUint32(
        i + 38, (name == link ? 0xa1ff : 0x81a4) << 16, Endian.little);
  }
  return out;
}

void main() {
  final fits = Uint8List(_limit)..[7] = 7;
  final big = Uint8List(_limit + 1);

  for (final how in [CompressionType.none, CompressionType.deflate]) {
    test('a ${how.name} member past the limit is refused, and the next is read',
        () {
      final zip = _zip({'big': big, 'fits': fits, 'empty': const []}, how);
      final archive = ZipDecoder().decodeBytes(zip);
      Uint8List? read(String name) =>
          readZipMember(archive.find(name)!, maxBytes: _limit);
      expect(() => read('big'), _tooLarge);
      expect(read('fits'), fits);
      expect(read('fits'), fits, reason: 'a second read starts at the start');
      expect(read('empty'), isEmpty);
    });

    test('a ${how.name} member that declares less than it holds is refused',
        () {
      final file =
          ZipDecoder().decodeBytes(_declaring(_zip({'big': big}, how), 1));
      expect(file.files.single.size, 1);
      expect(() => readZipMember(file.files.single, maxBytes: _limit),
          _tooLarge);
    });
  }

  test('a member marked as a symbolic link is left out, and never unpacked',
      () {
    // No text, so reading it as the link's target throws: the package does,
    // once it has unpacked the whole member.
    final notText = Uint8List(_limit)..fillRange(0, _limit, 0xff);
    final zip = _linking(
        _zip({'link': notText, 'fits': fits, 'dir/a': const [1]},
            CompressionType.deflate),
        'link');
    expect(() => ZipDecoder().decodeBytes(zip), throwsFormatException);
    final archive = openZipArchive(InputMemoryStream(zip));
    expect(archive.files.map((f) => f.name), ['fits', 'dir/a']);
    expect(readZipMember(archive.find('fits')!), fits);
  });

  test('a mark that means a link only on Unix leaves another zip\'s file in',
      () {
    final zip = _linking(_zip({'a': fits}, CompressionType.deflate), 'a');
    final view = ByteData.sublistView(zip);
    for (var i = 0; i + 46 <= zip.length; i++) {
      if (view.getUint32(i, Endian.little) == 0x02014b50) {
        view.setUint16(i + 4, 20, Endian.little);
      }
    }
    final archive = openZipArchive(InputMemoryStream(zip));
    expect(readZipMember(archive.files.single), fits);
  });

  test('no importer lists a zip with the package\'s own decoder', () {
    final using = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            f.readAsStringSync().contains('ZipDecoder()'))
          f.path,
    ];
    expect(using, isEmpty, reason: 'use openZipArchive');
  });

  test('members read from a file on disk do not disturb each other', () async {
    final dir = Directory.systemTemp.createTempSync('zip_member_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/a.zip';
    File(path).writeAsBytesSync(
        _zip({'big': big, 'fits': fits}, CompressionType.deflate));
    final input = InputFileStream(path);
    addTearDown(input.closeSync);
    final archive = ZipDecoder().decodeStream(input);
    expect(() => readZipMember(archive.find('big')!, maxBytes: _limit),
        _tooLarge);
    expect(readZipMember(archive.find('fits')!, maxBytes: _limit), fits);
  });

  test('a bzip2 member past the limit is refused', () {
    final packed = BZip2Encoder().encodeBytes(big);
    final stored = _zip({'big': packed}, CompressionType.none);
    final view = ByteData.sublistView(stored);
    for (var i = 0; i + 12 <= stored.length; i++) {
      final sig = view.getUint32(i, Endian.little);
      if (sig == 0x04034b50) view.setUint16(i + 8, 12, Endian.little);
      if (sig == 0x02014b50) view.setUint16(i + 10, 12, Endian.little);
    }
    final file = ZipDecoder().decodeBytes(stored).files.single;
    expect(() => readZipMember(file, maxBytes: _limit), _tooLarge);
    expect(readZipMember(file, maxBytes: _limit + 1), big);
  });

  test('a gzipped track is held to the limit, and one cut short is not', () {
    expect(() => gunzipCapped(gzip.encode(big), maxBytes: _limit), _tooLarge);
    expect(gunzipCapped(gzip.encode(fits), maxBytes: _limit), fits);
    final cut = gzip.encode(utf8.encode('x' * 1000));
    expect(gunzipCapped(cut.sublist(0, cut.length - 4)),
        gzip.decode(cut.sublist(0, cut.length - 4)));
  });

  test('a KMZ whose KML is too large says so, not that it holds no route', () {
    final kmz = _declaring(
        _zip({'doc.kml': utf8.encode('<kml/>')}, CompressionType.deflate),
        kMaxZipMemberBytes + 1);
    expect(() => routeTextFromImportedBytes(extension: 'kmz', bytes: kmz),
        _tooLarge);
  });

  testWidgets('a KMZ too large to open, shared from another app, says so',
      (tester) async {
    await tester.runAsync(() async {
      final dir = Directory.systemTemp.createTempSync('zip_member_');
      addTearDown(() => dir.deleteSync(recursive: true));
      addTearDown(() => incomingRouteImport.value = null);
      final store = LocalRouteStore();
      await store.init(overrideDirectory: dir);
      final kmz = File('${dir.path}/big.kmz')
        ..writeAsBytesSync(_declaring(
            _zip({'doc.kml': utf8.encode('<kml/>')}, CompressionType.deflate),
            kMaxZipMemberBytes + 1));
      final text = File('${dir.path}/note.txt')..writeAsStringSync('hello');
      SharedMediaFile shared(File f) =>
          SharedMediaFile(path: f.path, type: SharedMediaType.file);
      await SharedFileImportService(
        routeStore: store,
        mediaStream: const Stream.empty(),
        initialMedia: () async => [shared(text), shared(kmz)],
        reset: () {},
      ).processInitial();
      final outcome = incomingRouteImport.value!;
      expect(outcome.ok, isFalse);
      expect(outcome.refusal?.kind, ImportRefusalKind.fileTooLarge);
    });
  });

  test('a Strava track too large to open leaves its run without a map', () async {
    final dir = Directory.systemTemp.createTempSync('zip_member_');
    addTearDown(() => dir.deleteSync(recursive: true));
    const csv = 'Activity ID,Activity Date,Activity Name,Activity Type,'
        'Elapsed Time,Distance,Filename\n'
        '1,"Mar 10, 2019, 1:15:00 AM",Big,Run,1800,5.0,activities/1.gpx\n'
        '2,"Mar 11, 2019, 1:15:00 AM",Fits,Run,1800,5.0,\n';
    final zip = _zip({
      'activities.csv': utf8.encode(csv),
      'activities/1.gpx': utf8.encode('<gpx/>'),
    }, CompressionType.deflate);
    final view = ByteData.sublistView(zip);
    var seen = 0;
    for (var i = 0; i + 28 <= zip.length; i++) {
      if (view.getUint32(i, Endian.little) != 0x02014b50) continue;
      if (seen++ == 1) {
        view.setUint32(i + 24, kMaxZipMemberBytes + 1, Endian.little);
      }
    }
    final file = File('${dir.path}/strava.zip')..writeAsBytesSync(zip);
    final r = await readWholeArchive(file);
    expect(r.runs.map((x) => x.metadata!['title']), ['Big', 'Fits']);
    expect(r.failures.items, isEmpty);
    expect(r.unreadableMaps.items.map((f) => (f.name, f.reason)),
        [('Big', ImportFailureReason.tooLarge)]);
  });
}
