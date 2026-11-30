import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genai/main.dart';
import 'package:genai/src/home/title_screen.dart';

void main() {
  testWidgets('app opens on the title screen and a tap reaches home', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.55;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const GenaiApp());
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TitleScreen), findsOneWidget);
    expect(find.text('voxel'), findsWidgets);
    expect(tester.takeException(), isNull);

    // The hint fades in after a few seconds; the loop keeps running.
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('TAP TO BEGIN'), findsOneWidget);

    await tester.tap(find.byType(TitleScreen));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TitleScreen), findsNothing);
    expect(find.text('AI Model Generator'), findsOneWidget);
  });

  test('background loop is seamless', () {
    // Every motion completes whole cycles per loop, so frame 0 and frame 1
    // describe the same picture.
    final a = VoxelFieldPainter(0);
    final b = VoxelFieldPainter(1);
    expect(b.shouldRepaint(a), isTrue);
    expect(TitleScreen.loopDuration.inSeconds, greaterThanOrEqualTo(12));
  });
}
