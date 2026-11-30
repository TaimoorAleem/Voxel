import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'hand_gesture_interpreter.dart';
import 'voxel_ui.dart';

/// Moves a placed model by a screen space drag (view normalized points).
typedef ModelDragCall = Future<bool> Function(Offset from, Offset to);

/// Sets the model scale as a multiple of its placed size.
typedef ModelScaleCall = Future<bool> Function(double relativeScale);

/// Turns the model around the vertical axis by some degrees.
typedef ModelRotateCall = Future<bool> Function(double degrees);

/// Turns hand and touch gestures into drag, scale and rotate calls on one
/// placed model.
///
/// Platform calls are coalesced: while one call of a kind is in flight,
/// newer input is merged into a single pending call, so a slow platform
/// channel never queues up a backlog (keeps AR rendering smooth).
///
/// Reusable by any AR page: give it the three calls, feed it
/// [HandGestureInterpreter] commands and/or touch scale updates.
class ModelManipulator {
  ModelManipulator({
    required this.drag,
    required this.scale,
    required this.rotate,
    this.minScale = 0.3,
    this.maxScale = 4.0,
  });

  final ModelDragCall drag;
  final ModelScaleCall scale;
  final ModelRotateCall rotate;
  final double minScale;
  final double maxScale;

  double _scale = 1.0;
  double _handZoomStartScale = 1.0;
  double _lastHandRotation = 0;
  double _touchStartScale = 1.0;

  bool _dragBusy = false;
  Offset? _pendingDragFrom;
  Offset? _pendingDragTo;

  bool _scaleBusy = false;
  double? _pendingScale;

  bool _rotateBusy = false;
  double _pendingDegrees = 0;

  /// Current scale relative to the placed size.
  double get currentScale => _scale;

  /// Applies commands from [HandGestureInterpreter.ingest].
  void applyHandCommands(List<GestureCommand> commands) {
    for (final command in commands) {
      switch (command) {
        case DragStart():
        case DragEnd():
        case ZoomEnd():
          break;
        case DragUpdate(:final delta, :final at):
          moveBy(at - delta, at);
        case ZoomStart():
          _handZoomStartScale = _scale;
          _lastHandRotation = 0;
        case ZoomUpdate(:final spanRatio, :final rotation):
          setScale(_handZoomStartScale * spanRatio);
          final turned = rotation - _lastHandRotation;
          _lastHandRotation = rotation;
          // Clockwise on screen turns the model clockwise seen from above,
          // which is a negative rotation around the up axis.
          if (turned != 0) rotateBy(-turned * 180 / math.pi);
      }
    }
  }

  /// Call when a two finger touch pinch starts.
  void touchScaleStart() => _touchStartScale = _scale;

  /// Call with the current finger span divided by the span at start.
  void touchScaleUpdate(double spanRatio) =>
      setScale(_touchStartScale * spanRatio);

  void moveBy(Offset from, Offset to) {
    _pendingDragFrom ??= from;
    _pendingDragTo = to;
    if (!_dragBusy) unawaited(_flushDrag());
  }

  void setScale(double value) {
    final clamped = value.clamp(minScale, maxScale).toDouble();
    if (clamped == _scale && _pendingScale == null) return;
    _scale = clamped;
    _pendingScale = clamped;
    if (!_scaleBusy) unawaited(_flushScale());
  }

  void rotateBy(double degrees) {
    _pendingDegrees += degrees;
    if (!_rotateBusy) unawaited(_flushRotate());
  }

  Future<void> _flushDrag() async {
    _dragBusy = true;
    try {
      while (_pendingDragFrom != null && _pendingDragTo != null) {
        final from = _pendingDragFrom!;
        final to = _pendingDragTo!;
        _pendingDragFrom = null;
        _pendingDragTo = null;
        await drag(from, to);
      }
    } catch (_) {
      // A failed move is dropped; the next gesture tick tries again.
    } finally {
      _dragBusy = false;
    }
  }

  Future<void> _flushScale() async {
    _scaleBusy = true;
    try {
      while (_pendingScale != null) {
        final value = _pendingScale!;
        _pendingScale = null;
        await scale(value);
      }
    } catch (_) {
    } finally {
      _scaleBusy = false;
    }
  }

  Future<void> _flushRotate() async {
    _rotateBusy = true;
    try {
      while (_pendingDegrees != 0) {
        final degrees = _pendingDegrees;
        _pendingDegrees = 0;
        await rotate(degrees);
      }
    } catch (_) {
    } finally {
      _rotateBusy = false;
    }
  }
}

/// Tracks touch pointers and reports a two finger pinch as a span ratio.
///
/// Fed from a [Listener] around the AR view, so it never competes with the
/// platform view's own gestures (tap to place, drag, twist).
class TwoFingerPinchTracker {
  TwoFingerPinchTracker({required this.onStart, required this.onUpdate});

  final VoidCallback onStart;
  final ValueChanged<double> onUpdate;

  final Map<int, Offset> _pointers = <int, Offset>{};
  double? _startSpan;

  bool get isPinching => _startSpan != null;

  void handleDown(PointerEvent event) {
    _pointers[event.pointer] = event.localPosition;
    _restart();
  }

  void handleMove(PointerEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.localPosition;
    final start = _startSpan;
    if (start == null) return;
    final span = _span();
    if (span != null) onUpdate(span / start);
  }

  void handleUp(PointerEvent event) {
    _pointers.remove(event.pointer);
    _restart();
  }

  void _restart() {
    final span = _span();
    if (_pointers.length == 2 && span != null && span > 24) {
      _startSpan = span;
      onStart();
    } else {
      _startSpan = null;
    }
  }

  double? _span() {
    if (_pointers.length != 2) return null;
    final points = _pointers.values.toList(growable: false);
    return (points[0] - points[1]).distance;
  }
}

/// Draws where the tracked hands are: a ring per hand, filled while pinching.
class HandOverlayPainter extends CustomPainter {
  HandOverlayPainter(this.hands);

  final List<HandIndicator> hands;

  @override
  void paint(Canvas canvas, Size size) {
    for (final hand in hands) {
      final center = Offset(
        hand.position.dx * size.width,
        hand.position.dy * size.height,
      );
      // The ring closes in as the fingers come together.
      final closeness = ((1.0 - hand.pinchRatio) / 0.8).clamp(0.0, 1.0);
      final radius = 18.0 - 8.0 * closeness;
      final ring = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = (hand.isPinching ? kVoxelLight : kVoxelPrimary).withValues(
          alpha: 0.9,
        );
      canvas.drawCircle(center, radius, ring);
      if (hand.isPinching) {
        canvas.drawCircle(
          center,
          radius - 4,
          Paint()..color = kVoxelLight.withValues(alpha: 0.55),
        );
      }
    }
  }

  @override
  bool shouldRepaint(HandOverlayPainter oldDelegate) =>
      !identical(oldDelegate.hands, hands);
}

/// Bones between MediaPipe's 21 hand landmarks (wrist 0, thumb 1 to 4, index
/// 5 to 8, middle 9 to 12, ring 13 to 16, pinky 17 to 20).
const List<(int, int)> kHandConnections = <(int, int)>[
  (0, 1), (1, 2), (2, 3), (3, 4), // thumb
  (0, 5), (5, 6), (6, 7), (7, 8), // index
  (5, 9), (9, 10), (10, 11), (11, 12), // middle
  (9, 13), (13, 14), (14, 15), (15, 16), // ring
  (13, 17), (0, 17), (17, 18), (18, 19), (19, 20), // pinky and palm
];

/// Draws a skeleton over each tracked hand: bones between the 21 landmarks
/// and a dot on every joint, with the thumb and index tips highlighted
/// because they make the pinch. Landmarks are view normalized (0..1); joints
/// the detector could not place are negative and skipped.
class HandSkeletonPainter extends CustomPainter {
  HandSkeletonPainter(this.hands);

  /// One list of 21 landmarks per hand.
  final List<List<Offset>> hands;

  @override
  void paint(Canvas canvas, Size size) {
    final bone = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = kVoxelPrimary.withValues(alpha: 0.85);
    final joint = Paint()..color = Colors.white.withValues(alpha: 0.95);
    final tip = Paint()..color = kVoxelLight;

    for (final landmarks in hands) {
      if (landmarks.length < 21) continue;
      Offset? at(int i) {
        final p = landmarks[i];
        if (p.dx < 0 || p.dy < 0) return null;
        return Offset(p.dx * size.width, p.dy * size.height);
      }

      for (final (a, b) in kHandConnections) {
        final pa = at(a);
        final pb = at(b);
        if (pa != null && pb != null) canvas.drawLine(pa, pb, bone);
      }
      for (var i = 0; i < 21; i++) {
        final p = at(i);
        if (p == null) continue;
        final isPinchTip = i == 4 || i == 8;
        canvas.drawCircle(p, isPinchTip ? 5 : 3.5, isPinchTip ? tip : joint);
      }
    }
  }

  @override
  bool shouldRepaint(HandSkeletonPainter oldDelegate) =>
      !identical(oldDelegate.hands, hands);
}

/// Where camera hand tracking is for a page.
enum HandTrackingStatus { off, starting, on, unavailable }
