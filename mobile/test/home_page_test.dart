import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:genai/main.dart';
import 'package:genai/src/home/home_content.dart';
import 'package:genai/src/home/home_page.dart';
import 'package:genai/src/home/pipeline_diagram.dart';

/// Logical landscape screens. The demo phone (Samsung SM-S938W, 2340x1080)
/// is 915x423 at its stock density and 891x411 at the density it is set to
/// now, with system font scale 1.15.
const _screens = <(String, Size, double)>[
  ('demo phone 915x423', Size(915, 423), 1.0),
  ('demo phone 891x411, font 1.15', Size(891, 411), 1.15),
  ('small phone 640x360', Size(640, 360), 1.0),
  ('tiny phone 568x320, font 1.15', Size(568, 320), 1.15),
];

/// The IBM technology in the diagram, each drawn in IBM blue.
const _ibmTech = [
  'Langflow',
  'IBM watsonx.ai (Granite)',
  'IBM watsonx.governance',
];

Future<void> _pumpHome(
  WidgetTester tester,
  Size size, {
  double textScale = 1.0,
  Widget home = const GenaiApp(showTitle: false),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(home);
  await tester.pumpAndSettle();
}

void main() {
  for (final (name, size, textScale) in _screens) {
    testWidgets('home shows the title, one line, modes and steps at $name', (
      tester,
    ) async {
      await _pumpHome(tester, size, textScale: textScale);

      // Layout overflow would be reported as an exception.
      expect(tester.takeException(), isNull);

      for (final mode in kModes) {
        expect(find.text(mode.title), findsOneWidget);
      }
      expect(find.text('VOXEL'), findsOneWidget);
      expect(
        find.text(
          'Turn any lesson topic into a 3D model and place it into your '
          'classroom using augmented reality.',
        ),
        findsOneWidget,
      );
      // The steps name the technology behind each job.
      expect(find.text('fal.ai'), findsOneWidget);
      for (final name in _ibmTech) {
        expect(find.widgetWithText(IbmTag, name), findsOneWidget);
      }
      expect(find.byType(IbmTag), findsNWidgets(_ibmTech.length));
      expect(find.textContaining('Gemini'), findsNothing);

      // The mode buttons are on screen without scrolling.
      final screen = Offset.zero & size;
      for (final mode in kModes) {
        final rect = tester.getRect(find.text(mode.title));
        expect(screen.contains(rect.center), isTrue, reason: mode.title);
      }
    });
  }

  testWidgets('every part of the page is reachable by scrolling', (
    tester,
  ) async {
    await _pumpHome(tester, const Size(568, 320), textScale: 1.15);
    await tester.scrollUntilVisible(
      find.text('IBM watsonx.governance'),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a mode card opens that mode', (tester) async {
    final opened = <VoxelMode>[];
    await _pumpHome(
      tester,
      const Size(915, 423),
      home: MaterialApp(
        home: HomePage(onOpenMode: (_, mode) => opened.add(mode)),
      ),
    );

    for (final mode in kModes) {
      await tester.tap(find.text(mode.title));
    }
    expect(opened, [for (final m in kModes) m.mode]);
  });

  test('home copy uses no dashes as punctuation', () {
    final copy = <String>[kVoxelDescription, for (final m in kModes) m.title];
    for (final text in copy) {
      expect(text, isNot(contains('—')));
      expect(text, isNot(contains('–')));
      expect(text, isNot(contains(' - ')));
    }
  });
}
