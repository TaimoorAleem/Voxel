import 'package:flutter/material.dart';

import '../voxel_ui.dart';

/// "How it works": the topic goes to fal.ai, which makes the 3D model, and to
/// the IBM row under it, which writes and checks the facts. Both rows end in
/// the classroom. IBM technology is drawn in IBM blue.
class PipelineDiagram extends StatelessWidget {
  const PipelineDiagram({super.key, this.roomy = true});

  final bool roomy;

  @override
  Widget build(BuildContext context) {
    final arrow = roomy ? 22.0 : 18.0;
    final rowGap = roomy ? 12.0 : 8.0;
    // The boxes grow with the phone's text size setting.
    final height = MediaQuery.textScalerOf(context).scale(roomy ? 40 : 30);

    Widget box(String title, {String? job, bool ibm = false}) =>
        PipelineBox(title, job: job, ibm: ibm, roomy: roomy);
    final line = SizedBox(
      width: arrow,
      height: height,
      child: const CustomPaint(painter: _ArrowPainter()),
    );
    // One arrow for each row, side by side with the tall end boxes.
    final lines = Column(
      children: [
        line,
        SizedBox(height: rowGap),
        line,
      ],
    );

    return SizedBox(
      height: 2 * height + rowGap,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // The end boxes are two thirds as wide as the IBM boxes.
          final part = (constraints.maxWidth - 4 * arrow) / 13;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: 2 * part, child: box('Your topic')),
              lines,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: height,
                      child: box('fal.ai', job: 'Makes the 3D model'),
                    ),
                    SizedBox(height: rowGap),
                    SizedBox(
                      height: height,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: box(
                              'Langflow',
                              job: 'Runs the facts flow',
                              ibm: true,
                            ),
                          ),
                          line,
                          Expanded(
                            child: box(
                              'IBM watsonx.ai',
                              job: 'Granite model',
                              ibm: true,
                            ),
                          ),
                          line,
                          Expanded(
                            child: box(
                              'IBM watsonx.governance',
                              job: 'Checks the facts',
                              ibm: true,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              lines,
              SizedBox(
                width: 2 * part,
                child: box('Your classroom', job: 'In augmented\nreality'),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// One box in the diagram: a name, and usually the job it does.
class PipelineBox extends StatelessWidget {
  const PipelineBox(
    this.title, {
    super.key,
    this.job,
    this.ibm = false,
    this.roomy = true,
  });

  final String title;
  final String? job;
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
            _Fitted(
              title,
              TextStyle(
                color: kVoxelText,
                fontSize: roomy ? 12 : 10,
                height: 1.25,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (job case final job?)
              _Fitted(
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
class _Fitted extends StatelessWidget {
  const _Fitted(this.text, this.style);

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(
      text,
      softWrap: false,
      textAlign: TextAlign.center,
      style: style,
    ),
  );
}

class _ArrowPainter extends CustomPainter {
  const _ArrowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final tip = size.width - 3;
    canvas
      ..drawLine(
        Offset(3, y),
        Offset(tip - 5, y),
        Paint()
          ..color = kVoxelTextQuiet
          ..strokeWidth = 1.2,
      )
      ..drawPath(
        Path()
          ..moveTo(tip, y)
          ..lineTo(tip - 6, y - 4)
          ..lineTo(tip - 6, y + 4)
          ..close(),
        Paint()..color = kVoxelTextQuiet,
      );
  }

  @override
  bool shouldRepaint(_ArrowPainter oldDelegate) => false;
}
