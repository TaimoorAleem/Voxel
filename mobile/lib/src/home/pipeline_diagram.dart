import 'package:flutter/material.dart';

import '../voxel_ui.dart';

const _steps = <(IconData, String, List<_Maker>)>[
  (Icons.edit_rounded, 'Type a topic', [_Maker('In your own words')]),
  (
    Icons.auto_awesome,
    'AI creates it',
    [
      _Maker('fal.ai', label: '3D model'),
      _Maker('Langflow', label: 'Facts', ibm: true),
      _Maker('IBM watsonx.ai (Granite)', ibm: true),
    ],
  ),
  (
    Icons.verified_rounded,
    'Facts are checked',
    [_Maker('IBM watsonx.governance', ibm: true)],
  ),
];

/// One line under a step: who does the job, and what it makes.
class _Maker {
  const _Maker(this.by, {this.label, this.ibm = false});

  final String by;
  final String? label;
  final bool ibm;
}

/// "How it works" in three steps, lined up under the three mode buttons.
/// IBM technology is drawn in IBM blue.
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

  final (IconData, String, List<_Maker>) step;
  final bool isLast;
  final bool roomy;

  @override
  Widget build(BuildContext context) {
    final (icon, title, makers) = step;
    final size = roomy ? 36.0 : 26.0;
    const gap = 10.0;
    const arrow = 18.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => Row(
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
              const SizedBox(width: gap),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth:
                      constraints.maxWidth -
                      size -
                      gap -
                      (isLast ? 0 : gap + arrow),
                ),
                child: Text(
                  title,
                  style: TextStyle(
                    color: kVoxelText,
                    fontSize: roomy ? 14 : 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              // The line runs on to the next step.
              if (!isLast) ...[
                const SizedBox(width: gap),
                const Expanded(child: Divider(color: kVoxelBorder, height: 1)),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: arrow,
                  color: kVoxelTextSoft,
                ),
              ],
            ],
          ),
        ),
        SizedBox(height: roomy ? 6 : 4),
        _Makers(makers: makers, roomy: roomy),
      ],
    );
  }
}

/// What the step makes on the left, and who makes it on the right.
class _Makers extends StatelessWidget {
  const _Makers({required this.makers, required this.roomy});

  final List<_Maker> makers;
  final bool roomy;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: kVoxelTextSoft, fontSize: roomy ? 12 : 10);
    return Table(
      columnWidths: const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth()},
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        for (final maker in makers)
          TableRow(
            children: [
              if (maker.label case final label?)
                Padding(
                  padding: EdgeInsets.only(right: roomy ? 8 : 5),
                  child: Text(label, style: style),
                )
              else
                const SizedBox.shrink(),
              Padding(
                padding: EdgeInsets.symmetric(vertical: roomy ? 2 : 1.5),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: maker.ibm
                      ? IbmTag(maker.by, roomy: roomy)
                      : Text(maker.by, style: style),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// The name of an IBM technology, in IBM blue.
class IbmTag extends StatelessWidget {
  const IbmTag(this.name, {super.key, this.roomy = true});

  final String name;
  final bool roomy;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: kIbmBlue,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: roomy ? 6 : 4, vertical: 1),
        child: Text(
          name,
          style: TextStyle(
            color: Colors.white,
            fontSize: roomy ? 12 : 9,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
