import 'package:flutter/material.dart';

/// Copy shown on the home page. Written for a school audience; kept in one
/// place so the wording is easy to review.

const kVoxelTagline = 'Any lesson, in 3D, in your classroom.';

const kVoxelDescription =
    'Voxel turns any lesson topic into a 3D model you can place in your '
    'classroom with augmented reality, together with six facts about it.';

const kModesHeading = 'ONE GENERATOR AND TWO BUILT IN SATURN V LESSONS';

enum VoxelMode { generator, explorer, diagram }

class ModeInfo {
  const ModeInfo({
    required this.mode,
    required this.icon,
    required this.tag,
    required this.title,
    required this.subtitle,
  });

  final VoxelMode mode;
  final IconData icon;
  final String tag;
  final String title;
  final String subtitle;
}

const kModes = <ModeInfo>[
  ModeInfo(
    mode: VoxelMode.generator,
    icon: Icons.auto_awesome_rounded,
    tag: 'ANY TOPIC',
    title: 'AI Model Generator',
    subtitle: 'Any topic as a 3D model with six facts.',
  ),
  ModeInfo(
    mode: VoxelMode.explorer,
    icon: Icons.rocket_launch_rounded,
    tag: 'SATURN V LESSON',
    title: 'Saturn V Explorer',
    subtitle: 'Explore the rocket, then launch it.',
  ),
  ModeInfo(
    mode: VoxelMode.diagram,
    icon: Icons.schema_rounded,
    tag: 'SATURN V LESSON',
    title: 'Saturn V Diagram',
    subtitle: 'Every stage and part, labelled in 3D.',
  ),
];

const kIbmHeading = 'TECHNOLOGY INSIDE VOXEL';

class IbmFact {
  const IbmFact({required this.icon, required this.title, required this.body});

  final IconData icon;
  final String title;
  final String body;
}

const kIbmFacts = <IbmFact>[
  IbmFact(
    icon: Icons.auto_awesome,
    title: 'watsonx.ai + Granite',
    body:
        'IBM Granite (granite-4-h-small) on IBM watsonx.ai writes every '
        'lesson fact.',
  ),
  IbmFact(
    icon: Icons.account_tree_rounded,
    title: 'Langflow pipeline',
    body:
        'Our Voxel Facts flow calls watsonx.ai, with a direct watsonx.ai '
        'fallback.',
  ),
  IbmFact(
    icon: Icons.memory_rounded,
    title: 'Instrument Unit',
    body: 'The Saturn V guidance ring in both lessons was built by IBM.',
  ),
];
