import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genai/src/hand_gesture_interpreter.dart';
import 'package:genai/src/model_gestures.dart';

void main() {
  group('HandSkeletonPainter', () {
    test('bones join valid landmarks and cover all 21 joints', () {
      final used = <int>{};
      for (final (a, b) in kHandConnections) {
        expect(a, inInclusiveRange(0, 20));
        expect(b, inInclusiveRange(0, 20));
        used..add(a)..add(b);
      }
      expect(used.length, 21);
    });

    testWidgets('paints hands, skipping unresolved joints', (tester) async {
      final hand = List<Offset>.generate(
        21,
        (i) => Offset(0.3 + 0.01 * i, 0.4 + 0.01 * i),
      );
      hand[12] = const Offset(-1, -1);
      await tester.pumpWidget(
        CustomPaint(
          painter: HandSkeletonPainter(<List<Offset>>[hand, const <Offset>[]]),
          size: const Size(400, 200),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('ModelManipulator', () {
    late List<(Offset, Offset)> drags;
    late List<double> scales;
    late List<double> rotations;
    late Completer<bool> gate;

    ModelManipulator make({bool blockDrags = false}) {
      drags = [];
      scales = [];
      rotations = [];
      gate = Completer<bool>();
      return ModelManipulator(
        drag: (from, to) {
          drags.add((from, to));
          return blockDrags ? gate.future : Future.value(true);
        },
        scale: (s) async {
          scales.add(s);
          return true;
        },
        rotate: (d) async {
          rotations.add(d);
          return true;
        },
      );
    }

    test('hand drag updates move the model from the previous point', () async {
      final m = make();
      m.applyHandCommands([
        DragStart(const Offset(0.5, 0.5)),
        DragUpdate(const Offset(0.1, 0.0), const Offset(0.6, 0.5)),
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(drags.single.$1.dx, closeTo(0.5, 1e-9));
      expect(drags.single.$2.dx, closeTo(0.6, 1e-9));
    });

    test('drags arriving while one is in flight are merged into one', () async {
      final m = make(blockDrags: true);
      m.moveBy(const Offset(0.1, 0.1), const Offset(0.2, 0.1));
      m.moveBy(const Offset(0.2, 0.1), const Offset(0.3, 0.1));
      m.moveBy(const Offset(0.3, 0.1), const Offset(0.4, 0.1));
      expect(drags, hasLength(1));
      gate.complete(true);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(drags, hasLength(2));
      expect(drags[1].$1.dx, closeTo(0.2, 1e-9));
      expect(drags[1].$2.dx, closeTo(0.4, 1e-9));
    });

    test('two hand zoom scales from the size at zoom start, clamped', () async {
      final m = make();
      m.applyHandCommands([ZoomStart(0.2), ZoomUpdate(2.0)]);
      await Future<void>.delayed(Duration.zero);
      expect(m.currentScale, closeTo(2.0, 1e-9));
      m.applyHandCommands([ZoomEnd(), ZoomStart(0.2), ZoomUpdate(10.0)]);
      await Future<void>.delayed(Duration.zero);
      expect(m.currentScale, m.maxScale);
      expect(scales.last, m.maxScale);
    });

    test('two hand rotation turns by the change since the last tick', () async {
      final m = make();
      m.applyHandCommands([
        ZoomStart(0.2),
        ZoomUpdate(1.0, rotation: 0.1),
      ]);
      await Future<void>.delayed(Duration.zero);
      m.applyHandCommands([ZoomUpdate(1.0, rotation: 0.3)]);
      await Future<void>.delayed(Duration.zero);
      final total = rotations.fold<double>(0, (a, b) => a + b);
      // Clockwise on screen is a negative turn around the up axis.
      expect(total, closeTo(-0.3 * 180 / 3.141592653589793, 1e-6));
    });

    test('touch pinch scales relative to the scale when it started', () {
      final m = make();
      m.setScale(1.5);
      m.touchScaleStart();
      m.touchScaleUpdate(2.0);
      expect(m.currentScale, closeTo(3.0, 1e-9));
      m.touchScaleUpdate(0.01);
      expect(m.currentScale, m.minScale);
    });
  });
}
