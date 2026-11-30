import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../voxel_ui.dart';

/// Carbon Cyan 30: the neon highlight on the title screen.
const _kNeonCyan = Color(0xFF82CFFF);

/// Opening screen shown before the home page: a neon "voxel" wordmark over a
/// slowly turning cluster of wireframe voxels. Everything is driven by one
/// looping controller, so the animation repeats seamlessly. Tap anywhere to
/// continue to [next].
class TitleScreen extends StatefulWidget {
  const TitleScreen({super.key, required this.next});

  /// The page to open on tap (the home page).
  final Widget next;

  /// One full loop of the background animation.
  static const loopDuration = Duration(seconds: 24);

  @override
  State<TitleScreen> createState() => _TitleScreenState();
}

class _TitleScreenState extends State<TitleScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: TitleScreen.loopDuration,
  )..repeat();
  Timer? _hintTimer;
  bool _showHint = false;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    // Full screen for the projector: no status or navigation bar.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _hintTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _showHint = true);
    });
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _loop.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _continue() {
    if (_leaving) return;
    _leaving = true;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 700),
        pageBuilder: (_, _, _) => widget.next,
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _continue,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = constraints.biggest;
            final titleSize = math.min(size.width * 0.15, size.height * 0.3);
            return AnimatedBuilder(
              animation: _loop,
              builder: (context, _) {
                final t = _loop.value;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    CustomPaint(painter: VoxelFieldPainter(t)),
                    Center(
                      child: _NeonTitle(size: titleSize, t: t),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: size.height * 0.08,
                      child: AnimatedOpacity(
                        opacity: _showHint ? 0.45 : 0,
                        duration: const Duration(seconds: 2),
                        child: const Text(
                          'TAP TO BEGIN',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: kVoxelLight,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 4,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

/// "voxel" drawn as a neon sign: a glowing outline over a soft white core,
/// with a slow breathing glow.
class _NeonTitle extends StatelessWidget {
  const _NeonTitle({required this.size, required this.t});

  final double size;
  final double t;

  @override
  Widget build(BuildContext context) {
    // Two breaths per loop keeps the glow seamless.
    final breath = 0.5 + 0.5 * math.sin(t * 2 * math.pi * 2);
    final glow = <Shadow>[
      Shadow(color: _kNeonCyan.withValues(alpha: 0.9), blurRadius: 8),
      Shadow(
        color: kVoxelPrimary.withValues(alpha: 0.7 + 0.3 * breath),
        blurRadius: 22 + 14 * breath,
      ),
      Shadow(
        color: kIbmBlue.withValues(alpha: 0.6),
        blurRadius: 60 + 20 * breath,
      ),
    ];
    final base = TextStyle(
      fontSize: size,
      height: 1,
      fontWeight: FontWeight.w800,
      letterSpacing: size * 0.08,
    );
    return Stack(
      alignment: Alignment.center,
      children: [
        Text(
          'voxel',
          style: base.copyWith(
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = size * 0.05
              ..color = _kNeonCyan.withValues(alpha: 0.55 + 0.25 * breath),
            shadows: glow,
          ),
        ),
        Text(
          'voxel',
          style: base.copyWith(
            color: Colors.white.withValues(alpha: 0.92),
            shadows: [
              Shadow(color: _kNeonCyan.withValues(alpha: 0.8), blurRadius: 6),
            ],
          ),
        ),
      ],
    );
  }
}

/// Animated background: a deep blue glow, drifting wireframe voxels and a
/// central voxel cluster turning slowly in 3D with twinkling corner nodes.
/// [t] is the loop phase in 0..1; every motion completes a whole number of
/// cycles per loop so t = 1 looks exactly like t = 0.
class VoxelFieldPainter extends CustomPainter {
  VoxelFieldPainter(this.t);

  final double t;

  static final List<_Voxel> _cluster = _buildCluster();
  static final List<_Drifter> _drifters = _buildDrifters();

  /// Cells of the central cluster: a diamond of voxels two layers deep, with
  /// a few loose voxels around it, like a voxel heart.
  static List<_Voxel> _buildCluster() {
    final random = math.Random(7);
    final cells = <_Voxel>[];
    for (var y = -3; y <= 3; y++) {
      final half = 3 - y.abs();
      for (var x = -half; x <= half; x++) {
        for (var z = 0; z <= 1; z++) {
          if (z == 1 && random.nextDouble() < 0.35) continue;
          cells.add(_Voxel(x.toDouble(), y.toDouble(), z - 0.5, random));
        }
      }
    }
    for (final (x, y, z) in const [
      (-3.0, 1.0, 1.5),
      (3.0, 1.0, -1.5),
      (-2.0, -2.0, -1.5),
      (2.0, -2.0, 1.5),
      (0.0, 4.0, 0.5),
    ]) {
      cells.add(_Voxel(x, y, z, random));
    }
    return cells;
  }

  static List<_Drifter> _buildDrifters() {
    final random = math.Random(11);
    return List<_Drifter>.generate(
      34,
      (_) => _Drifter(
        x: random.nextDouble(),
        y: random.nextDouble(),
        size: 6 + random.nextDouble() * 16,
        cycles: 1 + random.nextInt(2),
        spinCycles: random.nextBool() ? 1 : -1,
        alpha: 0.08 + random.nextDouble() * 0.18,
        phase: random.nextDouble(),
      ),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final center = rect.center;
    final twoPi = 2 * math.pi;

    // Background: black with a deep IBM blue glow behind the cluster.
    canvas.drawRect(rect, Paint()..color = const Color(0xFF03060D));
    final pulse = 0.5 + 0.5 * math.sin(t * twoPi);
    canvas.drawRect(
      rect,
      Paint()
        ..shader =
            RadialGradient(
              colors: [
                Color.lerp(
                  const Color(0xFF002D9C),
                  const Color(0xFF0043CE),
                  pulse,
                )!.withValues(alpha: 0.55),
                const Color(0xFF001141).withValues(alpha: 0.35),
                Colors.transparent,
              ],
              stops: const [0, 0.45, 1],
            ).createShader(
              Rect.fromCircle(center: center, radius: size.longestSide * 0.6),
            ),
    );

    _paintDrifters(canvas, size);
    _paintCluster(canvas, size, center);
  }

  void _paintDrifters(Canvas canvas, Size size) {
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final d in _drifters) {
      // Rise a whole number of screen heights per loop, wrapping around.
      final y = ((d.y - t * d.cycles) % 1.0) * (size.height + 60) - 30;
      final x = d.x * size.width;
      final angle = (t * d.spinCycles + d.phase) * 2 * math.pi;
      final twinkle = 0.6 + 0.4 * math.sin((t * 3 + d.phase) * 2 * math.pi);
      stroke.color = kVoxelPrimary.withValues(alpha: d.alpha * twinkle);
      _drawIsoCube(canvas, Offset(x, y), d.size, angle, stroke);
    }
  }

  /// A small flat isometric cube outline (a hexagon with three inner edges).
  void _drawIsoCube(
    Canvas canvas,
    Offset c,
    double r,
    double angle,
    Paint paint,
  ) {
    final points = List<Offset>.generate(6, (i) {
      final a = angle + i * math.pi / 3 + math.pi / 6;
      return c + Offset(math.cos(a), math.sin(a)) * r;
    });
    final path = Path()..addPolygon(points, true);
    canvas.drawPath(path, paint);
    for (final i in const [1, 3, 5]) {
      canvas.drawLine(c, points[i], paint);
    }
  }

  void _paintCluster(Canvas canvas, Size size, Offset center) {
    final twoPi = 2 * math.pi;
    // One full turn per loop, a gentle bob and a fixed downward tilt.
    final yaw = t * twoPi;
    final pitch = -0.38 + 0.06 * math.sin(t * twoPi);
    final scale = math.min(size.width, size.height) * 0.075;
    const cameraDistance = 16.0;

    final cy = math.cos(yaw), sy = math.sin(yaw);
    final cp = math.cos(pitch), sp = math.sin(pitch);

    ({Offset p, double depth}) project(double x, double y, double z) {
      // Rotate around y, then x.
      final x1 = x * cy + z * sy;
      final z1 = -x * sy + z * cy;
      final y2 = y * cp - z1 * sp;
      final z2 = y * sp + z1 * cp;
      final persp = cameraDistance / (cameraDistance + z2);
      return (
        p: center + Offset(x1 * scale * persp, -y2 * scale * persp),
        depth: z2,
      );
    }

    // Draw far voxels first so near ones sit on top.
    final ordered = [
      for (final v in _cluster) (voxel: v, depth: project(v.x, v.y, v.z).depth),
    ]..sort((a, b) => b.depth.compareTo(a.depth));

    final glowEdge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 4;
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.2;
    final face = Paint();
    final node = Paint();

    for (final (:voxel, :depth) in ordered) {
      // Nearer voxels are brighter.
      final nearness = (1 - (depth + 6) / 12).clamp(0.15, 1.0);
      final corners = [
        for (final dx in const [-0.5, 0.5])
          for (final dy in const [-0.5, 0.5])
            for (final dz in const [-0.5, 0.5])
              project(voxel.x + dx, voxel.y + dy, voxel.z + dz).p,
      ];
      // A faint glassy fill on the front face.
      face.color = kIbmBlue.withValues(alpha: 0.05 * nearness);
      canvas.drawPath(
        Path()
          ..addPolygon([corners[1], corners[3], corners[7], corners[5]], true),
        face,
      );
      glowEdge.color = _kNeonCyan.withValues(alpha: 0.07 * nearness);
      edge.color = kVoxelPrimary.withValues(alpha: 0.55 * nearness);
      for (final (a, b) in _cubeEdges) {
        canvas.drawLine(corners[a], corners[b], glowEdge);
        canvas.drawLine(corners[a], corners[b], edge);
      }
      // Twinkling nodes on a couple of corners per voxel.
      for (final (index, phase, cycles) in voxel.nodes) {
        final twinkle = 0.5 + 0.5 * math.sin((t * cycles + phase) * twoPi);
        final p = corners[index];
        node.color = _kNeonCyan.withValues(alpha: 0.18 * twinkle * nearness);
        canvas.drawCircle(p, 6 + 4 * twinkle, node);
        node.color = Colors.white.withValues(
          alpha: (0.35 + 0.6 * twinkle) * nearness,
        );
        canvas.drawCircle(p, 1.4 + 1.2 * twinkle, node);
      }
    }
  }

  /// Corner index pairs (corners ordered by x, then y, then z bits).
  static const _cubeEdges = <(int, int)>[
    (0, 1), (2, 3), (4, 5), (6, 7), // along z
    (0, 2), (1, 3), (4, 6), (5, 7), // along y
    (0, 4), (1, 5), (2, 6), (3, 7), // along x
  ];

  @override
  bool shouldRepaint(VoxelFieldPainter oldDelegate) => oldDelegate.t != t;
}

class _Voxel {
  _Voxel(this.x, this.y, this.z, math.Random random)
    : nodes = [
        for (var i = 0; i < 2; i++)
          (random.nextInt(8), random.nextDouble(), 1 + random.nextInt(3)),
      ];

  final double x, y, z;

  /// (corner index, phase, twinkle cycles per loop).
  final List<(int, double, int)> nodes;
}

class _Drifter {
  const _Drifter({
    required this.x,
    required this.y,
    required this.size,
    required this.cycles,
    required this.spinCycles,
    required this.alpha,
    required this.phase,
  });

  final double x, y, size, alpha, phase;
  final int cycles, spinCycles;
}
