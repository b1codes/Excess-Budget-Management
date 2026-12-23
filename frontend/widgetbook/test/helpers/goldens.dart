import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where a failed comparison saves its pictures. CI uploads this folder.
const failureDirectory = 'build/goldens';

/// Compares against the PNGs in [directory], and explains what to do when one
/// is missing or different.
class CatalogGoldenComparator extends GoldenFileComparator {
  CatalogGoldenComparator(this.directory, {this.failures = failureDirectory});

  final String directory;
  final String failures;

  /// ARM and Intel round the last digit of a color differently now and then.
  /// The most that measured, in any of the 180 pictures: 41 pixels that differ
  /// at all, 5 of them by more than 1 of 255. Two runs on the same kind of
  /// processor are identical.
  static const maxDifferentPixels = 100;
  static const maxClearlyDifferentPixels = 10;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final file = _file(golden);
    if (!file.existsSync()) {
      _save(golden, 'actual', imageBytes);
      throw TestFailure(
        'There is no golden for this use case yet: ${file.path}\n'
        'Run `make goldens-update`, look at the new picture and commit it.',
      );
    }
    final difference = await _compare(imageBytes, file.readAsBytesSync());
    if (difference == null) return true;
    _save(golden, 'actual', imageBytes);
    _save(golden, 'expected', file.readAsBytesSync());
    if (difference.picture case final picture?) _save(golden, 'diff', picture);
    throw TestFailure(
      '${file.path} no longer matches: ${difference.summary}\n'
      'Compare the pictures in $failures/ (in CI: the "goldens" artifact).\n'
      'If the change is intended, run `make goldens-update` and commit it.',
    );
  }

  /// Leaves a golden that still matches alone, so that an update only touches
  /// what changed.
  @override
  Future<void> update(Uri golden, Uint8List imageBytes) async {
    final file = _file(golden);
    if (file.existsSync() &&
        await _compare(imageBytes, file.readAsBytesSync()) == null) {
      return;
    }
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(imageBytes);
  }

  /// Those of [names] that have no PNG yet.
  List<String> missing(Set<String> names) => [
    for (final name in names)
      if (!_file(Uri.parse(name)).existsSync()) name,
  ];

  /// The PNGs that none of [names] refers to: their use case is gone.
  List<File> orphans(Set<String> names) {
    final folder = Directory(directory);
    if (!folder.existsSync()) return [];
    final expected = {for (final name in names) _file(Uri.parse(name)).path};
    return [
      for (final file in folder.listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.png') && !expected.contains(file.path)) file,
    ];
  }

  File _file(Uri golden) => File('$directory/${golden.path}');

  void _save(Uri golden, String kind, Uint8List png) {
    final name = golden.path.replaceAll('/', '.').replaceAll('.png', '');
    File('$failures/$name.$kind.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(png);
  }
}

typedef _Difference = ({String summary, Uint8List? picture});

/// What differs between two PNGs, or null if nothing worth mentioning does.
Future<_Difference?> _compare(Uint8List actual, Uint8List expected) async {
  if (listEquals(actual, expected)) return null;
  final a = await _decode(actual);
  final b = await _decode(expected);
  if (a.width != b.width || a.height != b.height) {
    return (
      summary:
          'it was ${b.width}x${b.height} and is now ${a.width}x${a.height}',
      picture: null,
    );
  }

  // The new picture, faded, with every pixel that differs in magenta.
  final picture = Uint8List(a.pixels.length);
  var different = 0;
  var clearlyDifferent = 0;
  var largest = 0;
  var (left, top, right, bottom) = (a.width, a.height, 0, 0);
  for (var i = 0; i < a.pixels.length; i += 4) {
    var delta = 0;
    for (var c = 0; c < 4; c++) {
      delta = math.max(delta, (a.pixels[i + c] - b.pixels[i + c]).abs());
    }
    largest = math.max(largest, delta);
    if (delta > 1) clearlyDifferent++;
    if (delta > 0) {
      different++;
      final (x, y) = (i ~/ 4 % a.width, i ~/ 4 ~/ a.width);
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
      picture.setAll(i, const [255, 0, 255, 255]);
    } else {
      for (var c = 0; c < 3; c++) {
        picture[i + c] = 170 + a.pixels[i + c] ~/ 3;
      }
      picture[i + 3] = 255;
    }
  }
  if (different <= CatalogGoldenComparator.maxDifferentPixels &&
      clearlyDifferent <= CatalogGoldenComparator.maxClearlyDifferentPixels) {
    return null;
  }
  return (
    summary:
        '$different pixels differ, by up to $largest of 255, '
        'between ($left, $top) and ($right, $bottom)',
    picture: await encodePng(picture, a.width, a.height),
  );
}

Future<({int width, int height, Uint8List pixels})> _decode(
  Uint8List png,
) async {
  final codec = await ui.instantiateImageCodec(png);
  final image = (await codec.getNextFrame()).image;
  final pixels = (await image.toByteData())!.buffer.asUint8List();
  final result = (width: image.width, height: image.height, pixels: pixels);
  image.dispose();
  codec.dispose();
  return result;
}

Future<Uint8List> encodePng(Uint8List pixels, int width, int height) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: width,
    height: height,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  final codec = await descriptor.instantiateCodec();
  final image = (await codec.getNextFrame()).image;
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  codec.dispose();
  descriptor.dispose();
  buffer.dispose();
  return png!.buffer.asUint8List();
}
