import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'goldens.dart';

const _size = 100;
const _name = 'features/card.phone-light.png';

/// A gray square, with the first [pixels] pixels lighter by [delta].
Future<Uint8List> _picture({
  int pixels = 0,
  int delta = 0,
  int height = _size,
}) {
  final bytes = Uint8List(_size * height * 4);
  for (var i = 0; i < bytes.length; i += 4) {
    final value = i ~/ 4 < pixels ? 128 + delta : 128;
    bytes.setAll(i, [value, value, value, 255]);
  }
  return encodePng(bytes, _size, height);
}

void main() {
  late Directory temp;
  late CatalogGoldenComparator comparator;
  late File golden;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('goldens_test');
    addTearDown(() => temp.deleteSync(recursive: true));
    comparator = CatalogGoldenComparator(
      '${temp.path}/goldens',
      failures: '${temp.path}/failures',
    );
    golden = File('${temp.path}/goldens/$_name');
  });

  Future<bool> compare(Uint8List png) =>
      comparator.compare(png, Uri.parse(_name));

  Future<void> save(Uint8List png) => comparator.update(Uri.parse(_name), png);

  List<String> failures() => [
    for (final file in Directory('${temp.path}/failures').listSync())
      file.uri.pathSegments.last,
  ];

  Matcher failsWith(String message) => throwsA(
    isA<TestFailure>().having((e) => e.message, 'message', contains(message)),
  );

  test('an identical picture passes', () async {
    await save(await _picture());
    expect(await compare(await _picture()), isTrue);
  });

  test('rounding noise passes', () async {
    await save(await _picture());
    expect(await compare(await _picture(pixels: 100, delta: 1)), isTrue);
    expect(await compare(await _picture(pixels: 10, delta: 20)), isTrue);
  });

  test('a color that is off by 1 over a small area fails', () async {
    await save(await _picture());
    await expectLater(
      compare(await _picture(pixels: 101, delta: 1)),
      failsWith('101 pixels differ, by up to 1 of 255'),
    );
  });

  test('a few clearly different pixels fail, with pictures', () async {
    await save(await _picture());
    await expectLater(
      compare(await _picture(pixels: 11, delta: 2)),
      failsWith('between (0, 0) and (10, 0)'),
    );
    expect(
      failures(),
      unorderedEquals([
        'features.card.phone-light.actual.png',
        'features.card.phone-light.expected.png',
        'features.card.phone-light.diff.png',
      ]),
    );
  });

  test('another size fails', () async {
    await save(await _picture());
    await expectLater(
      compare(await _picture(height: 90)),
      failsWith('it was 100x100 and is now 100x90'),
    );
  });

  test('a missing golden fails, and says how to add it', () async {
    await expectLater(
      compare(await _picture()),
      failsWith('Run `make goldens-update`'),
    );
    expect(failures(), ['features.card.phone-light.actual.png']);
  });

  test('an update leaves a golden that still matches alone', () async {
    final original = await _picture();
    await save(original);
    await save(await _picture(pixels: 5, delta: 1));
    expect(golden.readAsBytesSync(), original);

    final changed = await _picture(pixels: 500, delta: 9);
    await save(changed);
    expect(golden.readAsBytesSync(), changed);
  });

  test('finds missing and orphaned goldens', () async {
    await save(await _picture());
    expect(comparator.missing({_name}), isEmpty);
    expect(comparator.orphans({_name}), isEmpty);
    expect(comparator.missing({_name, 'new.png'}), ['new.png']);
    expect(comparator.orphans({'new.png'}).single.path, golden.path);
  });
}
