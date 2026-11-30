import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:genai/main.dart';
import 'package:genai/src/home/home_content.dart';
import 'package:genai/src/home/home_page.dart';

/// Logical landscape screens. The demo phone (Samsung SM-S938W, 2340x1080)
/// is 915x423 at its stock density and 891x411 at the density it is set to
/// now, with system font scale 1.15.
const _screens = <(String, Size, double)>[
  ('demo phone 915x423', Size(915, 423), 1.0),
  ('demo phone 891x411, font 1.15', Size(891, 411), 1.15),
  ('small phone 640x360', Size(640, 360), 1.0),
  ('tiny phone 568x320, font 1.15', Size(568, 320), 1.15),
];

final _howItWorks = find.textContaining('WORKS');

Future<void> _pumpHome(
  WidgetTester tester,
  Size size, {
  double textScale = 1.0,
  Widget home = const GenaiApp(),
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
    testWidgets('home renders modes and IBM section at $name', (tester) async {
      await _pumpHome(tester, size, textScale: textScale);

      // Layout overflow would be reported as an exception.
      expect(tester.takeException(), isNull);

      for (final mode in kModes) {
        expect(find.text(mode.title), findsOneWidget);
      }
      expect(find.text('VOXEL'), findsOneWidget);
      expect(find.text(kVoxelDescription), findsOneWidget);
      expect(find.text('IBM'), findsOneWidget);
      expect(find.text(kIbmHeading), findsOneWidget);
      for (final fact in kIbmFacts) {
        expect(find.text(fact.title), findsOneWidget);
      }
      expect(_howItWorks, findsOneWidget);
      expect(find.text('IBM watsonx.ai'), findsOneWidget);
      expect(find.text('Langflow'), findsOneWidget);
      expect(find.text('fal.ai'), findsOneWidget);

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
      _howItWorks,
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
    expect(opened, VoxelMode.values);
  });

  test('home copy uses no dashes as punctuation', () {
    final copy = <String>[
      kVoxelTagline,
      kVoxelDescription,
      kModesHeading,
      kIbmHeading,
      for (final m in kModes) ...[m.tag, m.title, m.subtitle],
      for (final f in kIbmFacts) ...[f.title, f.body],
    ];
    for (final text in copy) {
      expect(text, isNot(contains('—')));
      expect(text, isNot(contains('–')));
      expect(text, isNot(contains(' - ')));
    }
  });
}
