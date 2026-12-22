import 'package:flutter/material.dart';

import '../voxel_ui.dart';

const _steps = <(IconData, String, String)>[
  (Icons.edit_rounded, 'Type a topic', 'In your own words'),
  (Icons.auto_awesome, 'AI creates it', 'fal.ai and Gemini'),
  (Icons.verified_rounded, 'Facts are checked', 'IBM watsonx.governance'),
];

/// "How it works" in three steps, lined up under the three mode buttons.
/// The last step is IBM's, so it carries the IBM blue.
class PipelineDiagram extends StatelessWidget {
  const PipelineDiagram({super.key, this.roomy = true});

  final bool roomy;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < _steps.length; i++) ...[
          if (i > 0) SizedBox(width: roomy ? 16 : 8),
          Expanded(
            child: _Step(
              step: _steps[i],
              isLast: i == _steps.length - 1,
              roomy: roomy,
            ),
          ),
        ],
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.step, required this.isLast, required this.roomy});

  final (IconData, String, String) step;
  final bool isLast;
  final bool roomy;

  @override
  Widget build(BuildContext context) {
    final (icon, title, maker) = step;
    final size = roomy ? 36.0 : 26.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The line runs on to the next step.
        Row(
          children: [
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: isLast ? kIbmBlue : null,
                border: Border.all(color: isLast ? kIbmBlue : kVoxelPrimary),
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: size * 0.5,
                color: isLast ? Colors.white : kVoxelPrimary,
              ),
            ),
            if (!isLast) ...[
              const SizedBox(width: 10),
              const Expanded(child: Divider(color: kVoxelBorder, height: 1)),
              const Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: kVoxelTextSoft,
              ),
            ],
          ],
        ),
        SizedBox(height: roomy ? 10 : 6),
        Text(
          title,
          style: TextStyle(
            color: kVoxelText,
            fontSize: roomy ? 14 : 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          maker,
          style: TextStyle(color: kVoxelTextSoft, fontSize: roomy ? 13 : 10),
        ),
      ],
    );
  }
}
