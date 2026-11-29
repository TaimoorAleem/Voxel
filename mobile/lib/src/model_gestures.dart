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

/// Where camera hand tracking is for a page.
enum HandTrackingStatus { off, starting, on, unavailable }
