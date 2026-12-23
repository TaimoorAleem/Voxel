import 'package:flutter/material.dart';

import '../voxel_ui.dart';

/// "How it works": the topic goes in, then the top row makes the 3D model and
/// the bottom row writes and checks the facts. Every box is on one even grid,
/// and IBM technology is drawn in IBM blue.
class PipelineDiagram extends StatelessWidget {
  const PipelineDiagram({super.key, this.roomy = true});

  final bool roomy;

  @override
  Widget build(BuildContext context) {
    final arrow = roomy ? 28.0 : 18.0;
    final rowGap = roomy ? 12.0 : 8.0;
    // The boxes grow with the phone's text size setting.
    final height = MediaQuery.textScalerOf(context).scale(roomy ? 40 : 30);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - 3 * arrow) / 4;
        Widget box(String title, String job, {bool ibm = false, int span = 1}) {
          return SizedBox(
            width: span * width + (span - 1) * arrow,
            height: height,
            child: PipelineBox(title, job, ibm: ibm, roomy: roomy),
          );
        }

        Widget line(CustomPainter painter, double height) => SizedBox(
          width: arrow,
          height: height,
          child: CustomPaint(painter: painter),
        );

        return Row(
          children: [
            box('Your topic', 'In your own words'),
            line(_ForkPainter(rowHeight: height), 2 * height + rowGap),
            Column(
              children: [
                Row(
                  children: [
                    box('fal.ai', 'Makes the 3D model', span: 2),
                    line(const _ArrowPainter(), height),
                    box('Your classroom', 'In augmented reality'),
                  ],
                ),
                SizedBox(height: rowGap),
                Row(
                  children: [
                    box('Langflow', 'Runs the facts flow', ibm: true),
                    line(const _ArrowPainter(), height),
                    box('IBM watsonx.ai', 'Granite model', ibm: true),
                    line(const _ArrowPainter(), height),
                    box(
                      'IBM watsonx.governance',
                      'Checks the facts',
                      ibm: true,
                    ),
                  ],
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// One box in the diagram: a name, and the job it does.
class PipelineBox extends StatelessWidget {
  const PipelineBox(
    this.title,
    this.job, {
    super.key,
    this.ibm = false,
    this.roomy = true,
  });

  final String title;
  final String job;
  final bool ibm;
  final bool roomy;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: ibm ? kIbmBlue80 : const Color(0xFF262626),
        border: Border.all(color: ibm ? kVoxelPrimary : kVoxelBorder),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _OneLine(
              title,
              TextStyle(
                color: kVoxelText,
                fontSize: roomy ? 12 : 10,
                height: 1.25,
                fontWeight: FontWeight.w600,
              ),
            ),
            _OneLine(
              job,
              TextStyle(
                color: ibm ? kVoxelLight : kVoxelTextSoft,
                fontSize: roomy ? 11 : 9,
                height: 1.25,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Text that shrinks a little instead of wrapping on small phones.
class _OneLine extends StatelessWidget {
  const _OneLine(this.text, this.style);

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(text, maxLines: 1, softWrap: false, style: style),
  );
}

final _line = Paint()
  ..color = kVoxelTextQuiet
  ..strokeWidth = 1.2
  ..style = PaintingStyle.stroke;

void _drawArrow(Canvas canvas, double fromX, double toX, double y) {
  canvas
    ..drawLine(Offset(fromX, y), Offset(toX - 5, y), _line)
    ..drawPath(
      Path()
        ..moveTo(toX, y)
        ..lineTo(toX - 6, y - 4)
        ..lineTo(toX - 6, y + 4)
        ..close(),
      Paint()..color = kVoxelTextQuiet,
    );
}

class _ArrowPainter extends CustomPainter {
  const _ArrowPainter();

  @override
  void paint(Canvas canvas, Size size) =>
      _drawArrow(canvas, 4, size.width - 4, size.height / 2);

  @override
  bool shouldRepaint(_ArrowPainter oldDelegate) => false;
}

/// Splits the topic into the two rows.
class _ForkPainter extends CustomPainter {
  const _ForkPainter({required this.rowHeight});

  final double rowHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final top = rowHeight / 2;
    final bottom = size.height - rowHeight / 2;
    final x = size.width * 0.4;
    canvas
      ..drawLine(Offset(4, size.height / 2), Offset(x, size.height / 2), _line)
      ..drawLine(Offset(x, top), Offset(x, bottom), _line);
    _drawArrow(canvas, x, size.width - 4, top);
    _drawArrow(canvas, x, size.width - 4, bottom);
  }

  @override
  bool shouldRepaint(_ForkPainter oldDelegate) =>
      oldDelegate.rowHeight != rowHeight;
}
