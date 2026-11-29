import 'dart:math' as math;

import 'package:ar_flutter_plugin_2/models/hand_gesture_frame.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genai/src/hand_gesture_interpreter.dart';

HandGestureFrame frame(int ts, List<TrackedHand> hands) =>
    HandGestureFrame(timestampMs: ts, hands: hands);

TrackedHand hand(double x, double y,
        {double pinch = 1.0, double confidence = 1.0}) =>
    TrackedHand(pinchRatio: pinch, cx: x, cy: y, confidence: confidence);

/// Interpreter with no smoothing so tests can reason about exact values.
HandGestureInterpreter makeInterpreter() => HandGestureInterpreter(
      smoothingAlpha: 1.0,
      viewAspect: 1.0,
    );

void main() {
  group('pinch hysteresis', () {
    test('pinch starts below pinchOn and holds until above pinchOff', () {
      final interp = makeInterpreter();

      // Ratio between thresholds: not pinching yet.
      var cmds = interp.ingest(frame(0, [hand(0.5, 0.5, pinch: 0.45)]));
      expect(cmds, isEmpty);

      // Below pinchOn: drag starts.
      cmds = interp.ingest(frame(33, [hand(0.5, 0.5, pinch: 0.30)]));
      expect(cmds.single, isA<DragStart>());

      // Back into the hysteresis band: still dragging.
      cmds = interp.ingest(frame(66, [hand(0.55, 0.5, pinch: 0.45)]));
      expect(cmds.single, isA<DragUpdate>());

      // Above pinchOff: released.
      cmds = interp.ingest(frame(99, [hand(0.55, 0.5, pinch: 0.60)]));
      expect(cmds.single, isA<DragEnd>());
    });
  });

  group('drag', () {
    test('cumulative drag deltas equal the synthetic path', () {
      final interp = makeInterpreter();
      interp.ingest(frame(0, [hand(0.2, 0.2, pinch: 0.2)]));

      var total = Offset.zero;
      final path = [
        const Offset(0.25, 0.2),
        const Offset(0.3, 0.25),
        const Offset(0.4, 0.4),
      ];
      var ts = 33;
      for (final p in path) {
        final cmds = interp.ingest(frame(ts, [hand(p.dx, p.dy, pinch: 0.2)]));
        for (final c in cmds) {
          if (c is DragUpdate) total += c.delta;
        }
        ts += 33;
      }
      expect(total.dx, closeTo(0.4 - 0.2, 1e-9));
      expect(total.dy, closeTo(0.4 - 0.2, 1e-9));
    });

    test('survives a short dropout but ends after the grace period', () {
      final interp = makeInterpreter();
      interp.ingest(frame(0, [hand(0.5, 0.5, pinch: 0.2)]));

      // Two dropped ticks within 180 ms: gesture held, no commands.
      expect(interp.ingest(frame(66, [])), isEmpty);
      expect(interp.ingest(frame(132, [])), isEmpty);

      // Hand returns: drag continues without a restart.
      final resumed = interp.ingest(frame(165, [hand(0.55, 0.5, pinch: 0.2)]));
      expect(resumed.whereType<DragStart>(), isEmpty);
      expect(resumed.whereType<DragUpdate>(), isNotEmpty);

      // Long dropout: drag ends.
      expect(interp.ingest(frame(200, [])), isEmpty); // within grace
      final ended = interp.ingest(frame(500, []));
      expect(ended.single, isA<DragEnd>());
    });

    test('low-confidence hands are ignored', () {
      final interp = makeInterpreter();
      final cmds = interp
          .ingest(frame(0, [hand(0.5, 0.5, pinch: 0.2, confidence: 0.3)]));
      expect(cmds, isEmpty);
    });
  });

  group('zoom', () {
    test('two-hand spread emits increasing span ratios', () {
      final interp = makeInterpreter();
      var cmds = interp.ingest(frame(0, [
        hand(0.4, 0.5, pinch: 0.2),
        hand(0.6, 0.5, pinch: 0.2),
      ]));
      expect(cmds.whereType<ZoomStart>(), isNotEmpty);

      final ratios = <double>[];
      var ts = 33;
      for (final spread in [0.25, 0.3, 0.35]) {
        cmds = interp.ingest(frame(ts, [
          hand(0.5 - spread, 0.5, pinch: 0.2),
          hand(0.5 + spread, 0.5, pinch: 0.2),
        ]));
        ratios.addAll(cmds.whereType<ZoomUpdate>().map((z) => z.spanRatio));
        ts += 33;
      }
      expect(ratios.length, 3);
      expect(ratios[0], closeTo(2.5, 1e-6));
      expect(ratios[1], closeTo(3.0, 1e-6));
      expect(ratios[2], closeTo(3.5, 1e-6));
    });

    test('releasing one hand transitions zoom -> drag with a fresh baseline',
        () {
      final interp = makeInterpreter();
      interp.ingest(frame(0, [
        hand(0.4, 0.5, pinch: 0.2),
        hand(0.6, 0.5, pinch: 0.2),
      ]));
      // One hand releases its pinch while both stay visible.
      final cmds = interp.ingest(frame(33, [
        hand(0.4, 0.5, pinch: 0.2),
        hand(0.6, 0.5, pinch: 0.7),
      ]));
      expect(cmds[0], isA<ZoomEnd>());
      expect(cmds[1], isA<DragStart>());

      // Next movement produces a delta relative to the re-anchored point.
      final next = interp.ingest(frame(66, [
        hand(0.45, 0.5, pinch: 0.2),
        hand(0.6, 0.5, pinch: 0.7),
      ]));
      final update = next.whereType<DragUpdate>().single;
      expect(update.delta.dx, closeTo(0.05, 1e-9));
    });

    test('hand identity is stable when hands cross', () {
      final interp = makeInterpreter();
      interp.ingest(frame(0, [
        hand(0.3, 0.5, pinch: 0.2),
        hand(0.7, 0.5, pinch: 0.2),
      ]));
      // Hands move toward each other and pass; span shrinks then grows.
      final r1 = interp
          .ingest(frame(33, [
            hand(0.45, 0.5, pinch: 0.2),
            hand(0.55, 0.5, pinch: 0.2),
          ]))
          .whereType<ZoomUpdate>()
          .single;
      expect(r1.spanRatio, closeTo(0.25, 1e-6));

      final r2 = interp
          .ingest(frame(66, [
            hand(0.55, 0.5, pinch: 0.2),
            hand(0.45, 0.5, pinch: 0.2),
          ]))
          .whereType<ZoomUpdate>()
          .single;
      // Same physical spread; still zooming, no spurious restart.
      expect(r2.spanRatio, closeTo(0.25, 1e-6));
    });
  });

  group('rotation', () {
    test('turning the two hands reports rotation past the dead band', () {
      final interp = HandGestureInterpreter(
        smoothingAlpha: 1.0,
        viewAspect: 1.0,
        rotationDeadband: 0.0,
      );
      interp.ingest(frame(0, [
        hand(0.4, 0.5, pinch: 0.2),
        hand(0.6, 0.5, pinch: 0.2),
      ]));
      // Rotate the pair 90 degrees clockwise on screen around the center.
      final update = interp
          .ingest(frame(33, [
            hand(0.5, 0.4, pinch: 0.2),
            hand(0.5, 0.6, pinch: 0.2),
          ]))
          .whereType<ZoomUpdate>()
          .single;
      expect(update.spanRatio, closeTo(1.0, 1e-6));
      expect(update.rotation, closeTo(math.pi / 2, 1e-6));
    });

    test('small wobble inside the dead band does not rotate', () {
      final interp = HandGestureInterpreter(
        smoothingAlpha: 1.0,
        viewAspect: 1.0,
        rotationDeadband: 0.2,
      );
      interp.ingest(frame(0, [
        hand(0.4, 0.5, pinch: 0.2),
        hand(0.6, 0.5, pinch: 0.2),
      ]));
      final update = interp
          .ingest(frame(33, [
            hand(0.4, 0.51, pinch: 0.2),
            hand(0.6, 0.49, pinch: 0.2),
          ]))
          .whereType<ZoomUpdate>()
          .single;
      expect(update.rotation, 0);
    });
  });

  test('reset ends a gesture immediately instead of riding the grace', () {
    final interp = makeInterpreter();
    interp.ingest(frame(0, [hand(0.5, 0.5, pinch: 0.2)]));
    expect(interp.isActive, isTrue);
    interp.reset();
    expect(interp.isActive, isFalse);
    expect(interp.indicators, isEmpty);
    // A fresh pinch starts a new drag rather than resuming the old one.
    final cmds = interp.ingest(frame(33, [hand(0.8, 0.8, pinch: 0.2)]));
    expect(cmds.single, isA<DragStart>());
  });
}
