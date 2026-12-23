import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:widgetbook/widgetbook.dart';
import 'package:widgetbook_workspace/catalog/catalog_addons.dart';
import 'package:widgetbook_workspace/fakes/fake_backend.dart';
import 'package:widgetbook_workspace/main.directories.g.dart';

/// Every use case in the catalog.
List<WidgetbookUseCase> collectUseCases() {
  final useCases = <WidgetbookUseCase>[];
  void collect(WidgetbookNode node) {
    if (node is WidgetbookUseCase) useCases.add(node);
    node.children?.forEach(collect);
  }

  // Building the root links each node to its parent, which `path` relies on.
  WidgetbookRoot(children: directories).children!.forEach(collect);
  return useCases;
}

/// Shows only the use case at [path], without Widgetbook's own UI, in a test
/// window of [size]. With [settle] false, only its first frame.
Future<void> pumpUseCase(
  WidgetTester tester,
  String path, {
  BackendScenario scenario = BackendScenario.populated,
  Brightness brightness = Brightness.light,
  Size size = const Size(390, 844),
  double textScale = 1,
  bool settle = true,
  bool plainBackdrop = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    Widgetbook.material(
      initialRoute: Uri(
        path: '/',
        queryParameters: {
          'path': path,
          'preview': 'true',
          'theme': brightness == Brightness.dark
              ? '{name:LLC Dark}'
              : '{name:LLC Light}',
          'text-scale': '{factor:${textScale.toStringAsFixed(2)}}',
        },
      ).toString(),
      directories: directories,
      addons: catalogAddons(
        initialScenario: scenario,
        plainBackdrop: plainBackdrop,
        viewports: [Viewports.none],
      ),
    ),
  );
  if (settle) await settleUseCase(tester);
}

/// Lets fake requests resolve and animations finish. Fixed pumps rather than
/// pumpAndSettle: spinners never settle.
Future<void> settleUseCase(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Disposes the use case so blocs close and their polling timers cancel. Call
/// it at the end of every test.
Future<void> unmountUseCase(WidgetTester tester) =>
    tester.pumpWidget(const SizedBox.shrink());
