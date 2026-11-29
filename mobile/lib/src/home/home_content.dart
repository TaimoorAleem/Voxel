import 'package:flutter/material.dart';

/// Copy shown on the home page. Written for a school audience; kept in one
/// place so the wording is easy to review.

const kVoxelTagline = 'Any lesson topic, in 3D, in your classroom.';

const kVoxelDescription =
    'Type any lesson topic and Voxel turns it into a 3D model you can place '
    'in your classroom with augmented reality, together with six facts about '
    'it. Two Saturn V lessons are built in: an Explorer with a launch, and a '
    'Diagram with labelled parts.';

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
    subtitle: 'Type a topic. Get a 3D model and six lesson facts.',
  ),
  ModeInfo(
    mode: VoxelMode.explorer,
    icon: Icons.rocket_launch_rounded,
    tag: 'SATURN V LESSON',
    title: 'Saturn V Explorer',
    subtitle: 'Place the rocket, explore its parts, then launch it.',
  ),
  ModeInfo(
    mode: VoxelMode.diagram,
    icon: Icons.schema_rounded,
    tag: 'SATURN V LESSON',
    title: 'Saturn V Diagram',
    subtitle: 'Every stage labelled, including the IBM Instrument Unit.',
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
    title: 'IBM watsonx.ai + Granite',
    body:
        'Lesson facts are written by the IBM Granite model '
        '(granite-4-h-small) running on IBM watsonx.ai.',
  ),
  IbmFact(
    icon: Icons.account_tree_rounded,
    title: 'Langflow pipeline',
    body:
        'Our Voxel Facts flow in Langflow calls watsonx.ai. If Langflow is '
        'unavailable, Voxel calls watsonx.ai directly.',
  ),
  IbmFact(
    icon: Icons.memory_rounded,
    title: 'IBM Instrument Unit',
    body:
        'Both Saturn V lessons feature the Instrument Unit, the guidance ring '
        'of the Saturn V, built by IBM.',
  ),
];
