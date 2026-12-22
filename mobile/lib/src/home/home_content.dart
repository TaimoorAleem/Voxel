import 'package:flutter/material.dart';

/// Copy shown on the home page. Written for a school audience; kept in one
/// place so the wording is easy to review.

const kVoxelDescription =
    'Turn any lesson topic into a 3D model and place it into your classroom '
    'using augmented reality.';

enum VoxelMode { generator, explorer, diagram }

class ModeInfo {
  const ModeInfo({required this.mode, required this.icon, required this.title});

  final VoxelMode mode;
  final IconData icon;
  final String title;
}

const kModes = <ModeInfo>[
  ModeInfo(
    mode: VoxelMode.generator,
    icon: Icons.auto_awesome_rounded,
    title: 'AI Model Generator',
  ),
  ModeInfo(
    mode: VoxelMode.diagram,
    icon: Icons.schema_rounded,
    title: 'Saturn V Diagram',
  ),
  ModeInfo(
    mode: VoxelMode.explorer,
    icon: Icons.rocket_launch_rounded,
    title: 'Saturn V Launch',
  ),
];
