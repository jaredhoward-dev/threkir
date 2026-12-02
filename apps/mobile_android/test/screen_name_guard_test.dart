import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Route name guard (decisions § 2723).
///
/// Error reporting's screen trail names a pushed page by its
/// `RouteSettings.name` (decisions § 2700). A route without one falls back to
/// the type name of the `...Screen` widget it builds, which an obfuscated
/// build would turn into nonsense. So every page route `lib/` pushes carries
/// a [ScreenName]: `settings: ScreenName.x.settings`, or a `ScreenName`
/// parameter a helper was handed (`settings: name.settings`). A
/// `ScreenName` can only be one of the constants `lib/screen_names.dart`
/// declares, so no name can hold an id or anything a runner typed.

final _routeCall = RegExp(
    r'(?<![\w.])(MaterialPageRoute|CupertinoPageRoute|PageRouteBuilder)'
    r'(?:<[^>()]*>)?\(');

final _routeSubclass = RegExp(
    r'\bextends\s+(MaterialPageRoute|CupertinoPageRoute|PageRouteBuilder|'
    r'PageRoute|ModalRoute)\b');

final _settingsArg = RegExp(r'^(?:ScreenName\.[a-z]\w*|([a-z]\w*)|'
    r'\([\w.!]+\?ScreenName\.[a-z]\w*:ScreenName\.[a-z]\w*\))\.settings$');

bool _opens(String c) => c == '(' || c == '[' || c == '{';
bool _closes(String c) => c == ')' || c == ']' || c == '}';

/// The index just past the `)` that closes the call whose `(` is at [open].
/// Like the repo's other source guards it counts brackets without reading
/// strings, so a lone bracket inside a string literal would misplace it.
int _closeOf(String src, int open) {
  var depth = 0;
  for (var i = open; i < src.length; i++) {
    if (_opens(src[i])) depth++;
    if (_closes(src[i]) && --depth == 0) return i + 1;
  }
  return src.length;
}

/// The `settings:` argument of the call whose argument list is [args]
/// (without its parens), or null when it has none at its own level.
String? _settingsOf(String args) {
  final word = RegExp(r'\w');
  var depth = 0;
  for (var i = 0; i < args.length; i++) {
    if (_opens(args[i])) depth++;
    if (_closes(args[i])) depth--;
    if (depth != 0 || !args.startsWith('settings:', i)) continue;
    if (i > 0 && word.hasMatch(args[i - 1])) continue;
    final from = i + 'settings:'.length;
    var d = 0;
    var j = from;
    for (; j < args.length; j++) {
      if (_opens(args[j])) d++;
      if (_closes(args[j])) d--;
      if (d == 0 && args[j] == ',') break;
    }
    return args.substring(from, j).replaceAll(RegExp(r'\s'), '');
  }
  return null;
}

/// Each unnamed page route in [src], as a reason.
List<String> routeOffenders(String src) {
  final out = <String>[];
  for (final m in _routeCall.allMatches(src)) {
    final lineStart = src.lastIndexOf('\n', m.start) + 1;
    if (src.substring(lineStart, m.start).contains('//')) continue;
    final close = _closeOf(src, m.end - 1);
    final line = '\n'.allMatches(src.substring(0, m.start)).length + 1;
    final settings = _settingsOf(src.substring(m.end, close - 1));
    if (settings == null) {
      out.add('$line: ${m.group(1)} has no settings: ScreenName');
      continue;
    }
    final ok = _settingsArg.firstMatch(settings);
    if (ok == null) {
      out.add('$line: settings: $settings is not a ScreenName');
      continue;
    }
    final param = ok.group(1);
    if (param != null &&
        !RegExp('\\bScreenName\\?? $param\\b').hasMatch(src)) {
      out.add('$line: $param is not a ScreenName this file was handed');
    }
  }
  for (final m in _routeSubclass.allMatches(src)) {
    final line = '\n'.allMatches(src.substring(0, m.start)).length + 1;
    out.add('$line: a ${m.group(1)} subclass names itself out of this '
        'guard\'s sight; push a named MaterialPageRoute instead');
  }
  return out;
}

void main() {
  group('the matcher', () {
    test('passes a route named from the registry or a handed name', () {
      expect(routeOffenders('''
push(MaterialPageRoute<void>(
  settings: ScreenName.runDetail.settings,
  builder: (_) => Foo(label: Text(a)),
));
'''), isEmpty);
      expect(routeOffenders('''
void open(ScreenName name, Widget screen) => push(MaterialPageRoute(
  builder: (_) => screen,
  settings: name.settings,
));
'''), isEmpty);
      expect(routeOffenders('''
push(MaterialPageRoute(
  settings: (signUp ? ScreenName.signUp : ScreenName.signIn).settings,
  builder: (_) => signUp ? Up() : In(),
));
'''), isEmpty);
    });

    test('fails a route with no name, a literal name, or an unknown one', () {
      expect(routeOffenders(
          'push(MaterialPageRoute(builder: (_) => Foo(settings: x.settings)));'),
          hasLength(1));
      expect(routeOffenders('''
push(PageRouteBuilder(
  settings: const RouteSettings(name: 'run/detail'),
  pageBuilder: (_, _, _) => Foo(),
));
'''), hasLength(1));
      expect(routeOffenders('''
push(CupertinoPageRoute(
  settings: someName.settings,
  builder: (_) => Foo(),
));
'''), hasLength(1));
      expect(routeOffenders('class R extends PageRoute<void> {}'),
          hasLength(1));
    });

    test('ignores a route named in a comment', () {
      expect(routeOffenders('// push(MaterialPageRoute(builder: b))'),
          isEmpty);
    });
  });

  test('every page route lib/ pushes carries a ScreenName', () {
    final offenders = <String>[];
    for (final f
        in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      for (final o in routeOffenders(f.readAsStringSync())) {
        offenders.add('${f.path}:$o');
      }
    }
    expect(offenders, isEmpty,
        reason: 'name the route: settings: ScreenName.<role>.settings, '
            'adding the role to lib/screen_names.dart if it is new:\n'
            '${offenders.join('\n')}');
  });

  test('every ScreenName is a short role path, declared once and used', () {
    final registry = File('lib/screen_names.dart').readAsStringSync();
    final declared = RegExp(r"static const (\w+) = ScreenName\._\('([^']*)'\);")
        .allMatches(registry)
        .toList();
    expect(declared.length, greaterThan(50),
        reason: 'the registry stopped parsing; update this guard');
    expect(RegExp(r'ScreenName\._\(').allMatches(registry).length,
        declared.length + 1,
        reason: 'every name is one `static const x = ScreenName._(\'...\');` '
            'line, so this guard can read it');

    final paths = <String, String>{};
    final lib = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .map((f) => f.readAsStringSync())
        .join('\n');
    for (final d in declared) {
      final field = d.group(1)!;
      final path = d.group(2)!;
      expect(path, matches(RegExp(r'^[a-z][a-z0-9_]*(/[a-z][a-z0-9_]*)?$')),
          reason: '$field: a name is one or two lowercase words, no id');
      expect(paths[path], isNull,
          reason: '$field and ${paths[path]} share "$path"');
      paths[path] = field;
      expect(lib, contains(RegExp('ScreenName\\.$field\\b')),
          reason: 'ScreenName.$field names no route; remove it');
    }
  });
}
