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
                const pad = EdgeInsets.fromLTRB(18, 12, 18, 12);
                final wide = constraints.maxWidth >= 760;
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
                      children: wide
                          ? [
                              IntrinsicHeight(
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      flex: 11,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          const _Intro(),
                                          const SizedBox(height: 12),
                                          Expanded(child: modes),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    const Expanded(flex: 8, child: _IbmPanel()),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              const PipelineDiagram(),
                            ]
                          : [
                              const _Intro(),
                              const SizedBox(height: 12),
                              modes,
                              const SizedBox(height: 12),
                              const _IbmPanel(),
                              const SizedBox(height: 12),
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
          spacing: 14,
          runSpacing: 4,
          children: [
            Text(
              'VOXEL',
              style: TextStyle(
                color: kVoxelPrimary,
                fontSize: 34,
                height: 1.0,
                fontWeight: FontWeight.w900,
                letterSpacing: 6,
                shadows: [
                  Shadow(
                    color: kVoxelPrimary.withValues(alpha: 0.55),
                    blurRadius: 18,
                  ),
                ],
              ),
            ),
            Text(
              kVoxelTagline,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          kVoxelDescription,
          style: TextStyle(
            color: kVoxelLight.withValues(alpha: 0.92),
            fontSize: 13,
            height: 1.4,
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
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < kModes.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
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
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: kVoxelPrimary.withValues(alpha: 0.12),
                            border: Border.all(
                              color: kVoxelPrimary.withValues(alpha: 0.6),
                            ),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Icon(info.icon, color: kVoxelPrimary, size: 18),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            info.tag,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: kVoxelPrimary.withValues(alpha: 0.85),
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.2,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      info.title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        height: 1.2,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      info.subtitle,
                      style: TextStyle(
                        color: kVoxelLight.withValues(alpha: 0.85),
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              color: kVoxelPrimary.withValues(alpha: highlighted ? 0.95 : 0.85),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: const Row(
                children: [
                  Expanded(
                    child: Text(
                      'START',
                      style: TextStyle(
                        color: Colors.black,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.6,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.arrow_forward_rounded,
                    color: Colors.black,
                    size: 16,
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

class _IbmPanel extends StatelessWidget {
  const _IbmPanel();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xE6060B1A),
        border: Border.all(color: kIbmBlue.withValues(alpha: 0.85)),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(18),
          bottomRight: Radius.circular(18),
          topRight: Radius.circular(4),
          bottomLeft: Radius.circular(4),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const IbmMark(),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    kIbmHeading,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (var i = 0; i < kIbmFacts.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              _IbmFactRow(fact: kIbmFacts[i]),
            ],
          ],
        ),
      ),
    );
  }
}

/// Small IBM blue tag with the letters IBM.
class IbmMark extends StatelessWidget {
  const IbmMark({super.key, this.fontSize = 13});

  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: kIbmBlue,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        child: Text(
          'IBM',
          style: TextStyle(
            color: Colors.white,
            fontSize: fontSize,
            fontWeight: FontWeight.w900,
            letterSpacing: 2,
          ),
        ),
      ),
    );
  }
}

class _IbmFactRow extends StatelessWidget {
  const _IbmFactRow({required this.fact});

  final IbmFact fact;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: kIbmBlue.withValues(alpha: 0.22),
            border: Border.all(color: kIbmBlue),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(fact.icon, color: Colors.white, size: 16),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                fact.title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                fact.body,
                style: TextStyle(
                  color: kVoxelLight.withValues(alpha: 0.88),
                  fontSize: 11.5,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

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
          colors: [Color(0xFF07202A), kVoxelBackground],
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
                  backgroundColor: kVoxelPrimary.withValues(alpha: 0.92),
                  foregroundColor: Colors.black,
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
