// Measures what a browser downloads before the app's first screen and fails if
// a part of it is over budget.
//
// Usage (from frontend/): dart run tool/check_bundle.dart <web build>
// tool/bundle.sh makes the build and runs this.
//
// Sizes are gzipped, as served by CloudFront (`compress` in infra/cloudfront.tf).
// The list of files comes from watching Chrome load a release build. Not
// counted, because they aren't in the build: the text fonts that google_fonts
// fetches from Google.

import 'dart:io';

typedef _Part = ({
  String name,
  String hint,
  int limitKb,
  bool Function(String path) holds,
});

/// Limits are a few percent above the size when they were set (December 2026:
/// 993, 2203, 678 and 11 kB). Lower one when its part shrinks. pubspec.lock
/// isn't committed, so new package versions can move the first one a little.
final List<_Part> _parts = [
  (
    name: 'App code',
    hint:
        'Usually a new package. If it is not needed at once, load it later '
        'with a deferred import.',
    limitKb: 1040,
    holds: (path) => path == 'main.dart.js',
  ),
  (
    name: 'Flutter engine',
    hint: 'Only changes with the Flutter version (.fvmrc).',
    limitKb: 2250,
    // What Chrome gets. Other browsers get canvaskit/canvaskit.*, 20% larger.
    holds: (path) =>
        path == 'canvaskit/chromium/canvaskit.js' ||
        path == 'canvaskit/chromium/canvaskit.wasm',
  ),
  (
    name: 'Fonts and other assets',
    hint:
        'Every bundled font is downloaded at startup. Shrink images, or fetch '
        'them when they are needed.',
    limitKb: 700,
    // NOTICES is only fetched by the licenses page.
    holds: (path) => path.startsWith('assets/') && path != 'assets/NOTICES',
  ),
  (
    name: 'Page and icons',
    hint: 'web/index.html, the loader and the icons.',
    limitKb: 20,
    holds: (path) => const {
      'index.html',
      'flutter_bootstrap.js',
      'manifest.json',
      'favicon.png',
      'icons/Icon-192.png',
    }.contains(path),
  ),
];

final _gzip = GZipCodec(level: 9);

String _kb(int bytes) => '${(bytes / 1000).toStringAsFixed(0)} kB';

void main(List<String> args) {
  if (args.length != 1 || !File('${args.single}/main.dart.js').existsSync()) {
    stderr.writeln('Usage: dart run tool/check_bundle.dart <web build>');
    exit(2);
  }
  final root = args.single;
  final sizes = {
    for (final file in Directory(root).listSync(recursive: true))
      if (file is File)
        file.path.substring(root.length + 1).replaceAll(r'\', '/'): _gzip
            .encode(file.readAsBytesSync())
            .length,
  };

  final failures = <String>[];
  var total = 0;
  for (final part in _parts) {
    final files = sizes.entries.where((f) => part.holds(f.key)).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final size = files.fold(0, (sum, f) => sum + f.value);
    total += size;
    stdout.writeln(
      '${part.name.padRight(24)}${_kb(size).padLeft(8)} '
      'of ${_kb(part.limitKb * 1000)}',
    );
    for (final file in files.where((f) => f.value >= 1000)) {
      stdout.writeln('${_kb(file.value).padLeft(12)}  ${file.key}');
    }
    if (files.isEmpty) {
      // Renamed by a new Flutter version, say. Don't pass for lack of files.
      failures.add('${part.name}: none of its files are in the build.');
    } else if (size > part.limitKb * 1000) {
      failures.add(
        '${part.name} is ${_kb(size)}, over its ${_kb(part.limitKb * 1000)} '
        'budget. ${part.hint}',
      );
    }
  }
  stdout.writeln('TOTAL: ${_kb(total)}, compressed, before the first screen.');

  if (failures.isNotEmpty) {
    failures.forEach(stderr.writeln);
    stderr.writeln(
      'FAIL: if the size is worth it, raise the limit in '
      'tool/check_bundle.dart and say why.',
    );
    exit(1);
  }
  stdout.writeln('OK: bundle budget passed.');
}
