// Loads the app's real fonts into a test, from test/assets/fonts/.
//
// By default flutter_test draws every glyph as a 1em square, so text is far
// wider than in the app: overflow checks and screenshots mean nothing. Call
// this once per test file, before pumping anything:
//
//     setUpAll(loadAppFonts);
//
// Also usable from frontend/widgetbook/test, through a relative import.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/theme/llc_theme.dart';
import 'package:google_fonts/google_fonts.dart';

const _assetsChannel = 'flutter/assets';
const _manifestKey = 'AssetManifest.bin';
const _fontKeyPrefix = 'test_fonts/';

/// Makes every font [LLCTheme] uses, and the Material icons, available to the
/// tests in this file.
///
/// The fonts are presented to google_fonts as if they were bundled with the
/// app, which is its supported way to run offline. A weight that the theme
/// uses but that isn't in test/assets/fonts/ fails here, by name.
Future<void> loadAppFonts() async {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final fonts = {
    for (final file in _fontDirectory().listSync().whereType<File>())
      if (file.path.endsWith('.ttf'))
        '$_fontKeyPrefix${file.uri.pathSegments.last}': file,
  };

  final messenger = binding.defaultBinaryMessenger;
  final defaultAssets = Directory(Platform.environment['UNIT_TEST_ASSETS']!);
  messenger.setMockMessageHandler(_assetsChannel, (message) async {
    final key = utf8.decode(Uint8List.sublistView(message!));
    if (key == _manifestKey) {
      return _manifestWith(fonts.keys, File('${defaultAssets.path}/$key'));
    }
    final file = fonts[key] ?? File('${defaultAssets.path}/$key');
    if (!file.existsSync()) return null;
    return ByteData.sublistView(file.readAsBytesSync());
  });
  rootBundle.clear();

  // Without this, a missing weight would be a silent fallback font.
  GoogleFonts.config.allowRuntimeFetching = false;
  await GoogleFonts.pendingFonts([LLCTheme.light(), LLCTheme.dark()]);

  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
}

/// `flutter test` runs in the package being tested: frontend/ or
/// frontend/widgetbook/.
Directory _fontDirectory() {
  for (final path in ['test/assets/fonts', '../test/assets/fonts']) {
    final directory = Directory(path);
    if (directory.existsSync()) return directory;
  }
  throw StateError(
    'test/assets/fonts not found from ${Directory.current.path}. '
    'Run flutter test from frontend/ or frontend/widgetbook/.',
  );
}

ByteData _manifestWith(Iterable<String> keys, File original) {
  const codec = StandardMessageCodec();
  final manifest =
      codec.decodeMessage(ByteData.sublistView(original.readAsBytesSync()))!
          as Map<Object?, Object?>;
  return codec.encodeMessage({
    ...manifest,
    for (final key in keys)
      key: [
        {'asset': key},
      ],
  })!;
}
