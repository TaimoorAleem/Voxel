import 'package:flutter/material.dart';

import '../ar_diagram_page.dart';
import '../ar_meshy_page.dart';
import '../ar_rocket_page.dart';
import '../voxel_ui.dart';
import 'home_content.dart';
import 'pipeline_diagram.dart';

/// Landing screen: the three modes, what Voxel is, and the IBM technology
/// behind it.
class HomePage extends StatelessWidget {
  const HomePage({super.key, this.onOpenMode});

  /// Overrides navigation (used by tests). By default each mode opens its
  /// AR page with a Back button in the top right corner.
  final void Function(BuildContext context, VoxelMode mode)? onOpenMode;

  void _open(BuildContext context, VoxelMode mode) {
    final override = onOpenMode;
    if (override != null) {
      override(context, mode);
      return;
    }
    final Widget page = switch (mode) {
      VoxelMode.generator => const ARMeshyPage(),
      VoxelMode.explorer => const ARRocketPage(),
      VoxelMode.diagram => const ARDiagramPage(),
    };
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => ModeShell(child: page)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: _Backdrop()),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                const pad = EdgeInsets.fromLTRB(16, 8, 16, 8);
                final modes = _ModeCards(onOpen: (m) => _open(context, m));
                return SingleChildScrollView(
                  padding: pad,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: (constraints.maxHeight - pad.vertical).clamp(
                        0,
                        double.infinity,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const _Intro(),
                        const SizedBox(height: 10),
                        modes,
                        const SizedBox(height: 10),
                        const PipelineDiagram(),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Intro: wordmark and general description
// ---------------------------------------------------------------------------

class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 2,
          children: [
            Text(
              'VOXEL',
              style: TextStyle(
                color: kVoxelPrimary,
                fontSize: 26,
                height: 1.0,
                fontWeight: FontWeight.w900,
                letterSpacing: 5,
                shadows: [
                  Shadow(
                    color: kVoxelPrimary.withValues(alpha: 0.55),
                    blurRadius: 16,
                  ),
                ],
              ),
            ),
            if (kVoxelTagline.isNotEmpty)
              const Text(
                kVoxelTagline,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          kVoxelDescription,
          style: TextStyle(
            color: kVoxelLight.withValues(alpha: 0.92),
            fontSize: 12,
            height: 1.3,
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Mode cards
// ---------------------------------------------------------------------------

class _ModeCards extends StatelessWidget {
  const _ModeCards({required this.onOpen});

  final ValueChanged<VoxelMode> onOpen;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < kModes.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: _ModeCard(
                    info: kModes[i],
                    highlighted: i == 0,
                    onTap: () => onOpen(kModes[i].mode),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({
    required this.info,
    required this.onTap,
    this.highlighted = false,
  });

  final ModeInfo info;
  final VoidCallback onTap;
  final bool highlighted;

  static const _shape = BeveledRectangleBorder(
    borderRadius: BorderRadius.only(
      topLeft: Radius.circular(12),
      bottomRight: Radius.circular(12),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Material(
      color: kVoxelPanel,
      shape: _shape.copyWith(
        side: BorderSide(
          color: kVoxelPrimary.withValues(alpha: highlighted ? 0.9 : 0.5),
          width: highlighted ? 1.4 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        splashColor: kVoxelPrimary.withValues(alpha: 0.18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 9, 10, 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: kVoxelPrimary.withValues(alpha: 0.12),
                            border: Border.all(
                              color: kVoxelPrimary.withValues(alpha: 0.6),
                            ),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Icon(
                            info.icon,
                            color: kVoxelPrimary,
                            size: 16,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            info.title,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              height: 1.15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (info.tag.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        info.tag,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: kVoxelPrimary.withValues(alpha: 0.85),
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      info.subtitle,
                      style: TextStyle(
                        color: kVoxelLight.withValues(alpha: 0.85),
                        fontSize: 11,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              color: highlighted ? const Color(0xFF0353E9) : kIbmBlue,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: const Row(
                children: [
                  Expanded(
                    child: Text(
                      'START',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.6,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.arrow_forward_rounded,
                    color: Colors.white,
                    size: 15,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// IBM technology panel
// ---------------------------------------------------------------------------

/// Small IBM blue tag with the letters IBM.
// ---------------------------------------------------------------------------
// Background and navigation shell
// ---------------------------------------------------------------------------

class _Backdrop extends StatelessWidget {
  const _Backdrop();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(-0.7, -0.9),
          radius: 1.4,
          colors: [Color(0xFF001141), kVoxelBackground],
        ),
      ),
      child: CustomPaint(painter: _GridPainter()),
    );
  }
}

class _GridPainter extends CustomPainter {
  const _GridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = kVoxelPrimary.withValues(alpha: 0.045)
      ..strokeWidth = 1;
    const step = 32.0;
    for (var x = 0.0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = 0.0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter oldDelegate) => false;
}

/// Wraps an AR page with a Back button in the top right corner.
class ModeShell extends StatelessWidget {
  const ModeShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        SafeArea(
          child: Align(
            alignment: Alignment.topRight,
            child: SizedBox(
              height: 50,
              width: 108,
              child: FilledButton.icon(
                onPressed: () => Navigator.of(context).maybePop(),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  backgroundColor: kIbmBlue,
                  foregroundColor: Colors.white,
                  alignment: Alignment.centerLeft,
                  shape: const BeveledRectangleBorder(
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(8),
                      bottomRight: Radius.circular(8),
                    ),
                  ),
                ),
                icon: const Icon(Icons.arrow_back_rounded, size: 18),
                label: const Text(
                  'Back',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
