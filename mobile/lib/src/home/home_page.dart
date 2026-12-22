import 'package:flutter/material.dart';

import '../ar_diagram_page.dart';
import '../ar_meshy_page.dart';
import '../ar_rocket_page.dart';
import '../voxel_ui.dart';
import 'home_content.dart';
import 'pipeline_diagram.dart';

/// Landing screen: what Voxel is, its three modes and how it works.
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
                // Small phones get smaller type so the modes stay on screen.
                final roomy =
                    constraints.maxHeight >= 340 && constraints.maxWidth >= 760;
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
                        _Intro(roomy: roomy),
                        SizedBox(height: roomy ? 32 : 14),
                        _ModeCards(
                          roomy: roomy,
                          onOpen: (m) => _open(context, m),
                        ),
                        SizedBox(height: roomy ? 32 : 14),
                        PipelineDiagram(roomy: roomy),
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
  const _Intro({required this.roomy});

  final bool roomy;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'VOXEL',
          style: TextStyle(
            color: kVoxelPrimary,
            fontSize: roomy ? 52 : 36,
            height: 1.0,
            fontWeight: FontWeight.w900,
            letterSpacing: 8,
            shadows: [
              Shadow(
                color: kVoxelPrimary.withValues(alpha: 0.55),
                blurRadius: 16,
              ),
            ],
          ),
        ),
        SizedBox(height: roomy ? 10 : 4),
        Text(
          kVoxelDescription,
          style: TextStyle(
            color: kVoxelText,
            fontSize: roomy ? 15 : 12,
            height: 1.35,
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
  const _ModeCards({required this.roomy, required this.onOpen});

  final bool roomy;
  final ValueChanged<VoxelMode> onOpen;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < kModes.length; i++) ...[
            if (i > 0) SizedBox(width: roomy ? 16 : 8),
            Expanded(
              child: _ModeCard(
                info: kModes[i],
                roomy: roomy,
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
    required this.roomy,
    required this.onTap,
  });

  final ModeInfo info;
  final bool roomy;
  final VoidCallback onTap;

  static const _shape = BeveledRectangleBorder(
    borderRadius: BorderRadius.only(
      topLeft: Radius.circular(12),
      bottomRight: Radius.circular(12),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Material(
      color: kIbmBlue,
      shape: _shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: roomy ? 16 : 10,
            vertical: roomy ? 20 : 12,
          ),
          child: Row(
            children: [
              Icon(info.icon, color: Colors.white, size: roomy ? 24 : 18),
              SizedBox(width: roomy ? 12 : 8),
              Expanded(
                child: Text(
                  info.title,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: roomy ? 16 : 13,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              SizedBox(width: roomy ? 12 : 6),
              Icon(
                Icons.arrow_forward_rounded,
                color: Colors.white,
                size: roomy ? 20 : 16,
              ),
            ],
          ),
        ),
      ),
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
          colors: [kIbmBlue100, kVoxelBackground],
        ),
      ),
    );
  }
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
