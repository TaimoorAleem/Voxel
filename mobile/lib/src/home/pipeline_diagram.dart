import 'package:flutter/material.dart';

import '../voxel_ui.dart';

const _nodeHeight = 42.0;
const _rowGap = 8.0;
const _arrowWidth = 22.0;
const _forkWidth = 26.0;

/// "How it works" strip: phone to Voxel server, which forks into the facts
/// path (Langflow, watsonx.ai Granite) and the model path (fal.ai).
class PipelineDiagram extends StatelessWidget {
  const PipelineDiagram({super.key});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: voxelPanelDecoration(radius: 14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.hub_rounded, color: kVoxelPrimary, size: 14),
                const SizedBox(width: 6),
                const Text(
                  'HOW IT WORKS',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'If Langflow is unavailable, the server calls watsonx.ai directly.',
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: kVoxelLight.withValues(alpha: 0.6),
                      fontSize: 10,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Expanded(
                    flex: 2,
                    child: Center(
                      child: PipelineNode(
                        icon: Icons.phone_android_rounded,
                        title: 'Phone',
                        subtitle: 'Topic in, AR out',
                      ),
                    ),
                  ),
                  const Center(child: _Arrow()),
                  const Expanded(
                    flex: 2,
                    child: Center(
                      child: PipelineNode(
                        icon: Icons.dns_rounded,
                        title: 'Voxel server',
                        subtitle: 'Runs both jobs',
                      ),
                    ),
                  ),
                  const SizedBox(
                    width: _forkWidth,
                    child: CustomPaint(painter: _ForkPainter()),
                  ),
                  Expanded(
                    flex: 9,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _branch(
                          left: const Row(
                            children: [
                              Expanded(
                                child: PipelineNode(
                                  icon: Icons.account_tree_rounded,
                                  title: 'Langflow',
                                  subtitle: 'Voxel Facts flow',
                                ),
                              ),
                              _Arrow(),
                              Expanded(
                                child: PipelineNode(
                                  icon: Icons.auto_awesome,
                                  title: 'IBM watsonx.ai',
                                  subtitle: 'Granite model',
                                  ibm: true,
                                ),
                              ),
                            ],
                          ),
                          output: const _Output(
                            icon: Icons.school_rounded,
                            label: 'Six lesson facts',
                          ),
                        ),
                        const SizedBox(height: _rowGap),
                        _branch(
                          left: const PipelineNode(
                            icon: Icons.cloud_rounded,
                            title: 'fal.ai',
                            subtitle: 'Meshy 7.1',
                          ),
                          output: const _Output(
                            icon: Icons.view_in_ar_rounded,
                            label: '3D model',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _branch({required Widget left, required Widget output}) {
    return Row(
      children: [
        Expanded(flex: 4, child: left),
        const _Arrow(),
        Expanded(flex: 2, child: output),
      ],
    );
  }
}

/// One box in the pipeline diagram.
class PipelineNode extends StatelessWidget {
  const PipelineNode({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.ibm = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  /// IBM technology is drawn in IBM blue.
  final bool ibm;

  @override
  Widget build(BuildContext context) {
    final accent = ibm ? Colors.white : kVoxelPrimary;
    return Container(
      height: _nodeHeight,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: ibm ? kIbmBlue : kVoxelPrimary.withValues(alpha: 0.07),
        border: Border.all(
          color: ibm ? kIbmBlue : kVoxelPrimary.withValues(alpha: 0.55),
        ),
        borderRadius: BorderRadius.circular(6),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showIcon = constraints.maxWidth >= 90;
          return Row(
            children: [
              if (showIcon) ...[
                Icon(icon, size: 16, color: accent),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _ScaledText(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 1),
                    _ScaledText(
                      subtitle,
                      style: TextStyle(
                        color: ibm
                            ? Colors.white.withValues(alpha: 0.85)
                            : kVoxelLight.withValues(alpha: 0.8),
                        fontSize: 10,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ScaledText extends StatelessWidget {
  const _ScaledText(this.text, {required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(text, maxLines: 1, softWrap: false, style: style),
    );
  }
}

class _Output extends StatelessWidget {
  const _Output({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _nodeHeight,
      child: Row(
        children: [
          Icon(icon, size: 16, color: kVoxelLight),
          const SizedBox(width: 6),
          Expanded(
            child: _ScaledText(
              label,
              style: const TextStyle(
                color: kVoxelLight,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Arrow extends StatelessWidget {
  const _Arrow();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: _arrowWidth,
      height: _nodeHeight,
      child: CustomPaint(painter: _ArrowPainter()),
    );
  }
}

Paint _linePaint() => Paint()
  ..color = kVoxelPrimary.withValues(alpha: 0.75)
  ..strokeWidth = 1.4
  ..style = PaintingStyle.stroke;

void _drawHead(Canvas canvas, Offset tip) {
  final path = Path()
    ..moveTo(tip.dx, tip.dy)
    ..lineTo(tip.dx - 5, tip.dy - 3.5)
    ..lineTo(tip.dx - 5, tip.dy + 3.5)
    ..close();
  canvas.drawPath(
    path,
    Paint()..color = kVoxelPrimary.withValues(alpha: 0.9),
  );
}

class _ArrowPainter extends CustomPainter {
  const _ArrowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    canvas.drawLine(Offset(3, y), Offset(size.width - 4, y), _linePaint());
    _drawHead(canvas, Offset(size.width - 2, y));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Splits the server output into the two branch rows.
class _ForkPainter extends CustomPainter {
  const _ForkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = _linePaint();
    final mid = size.height / 2;
    final top = _nodeHeight / 2;
    final bottom = size.height - _nodeHeight / 2;
    final x = size.width * 0.4;
    canvas
      ..drawLine(Offset(3, mid), Offset(x, mid), paint)
      ..drawLine(Offset(x, top), Offset(x, bottom), paint)
      ..drawLine(Offset(x, top), Offset(size.width - 4, top), paint)
      ..drawLine(Offset(x, bottom), Offset(size.width - 4, bottom), paint);
    _drawHead(canvas, Offset(size.width - 2, top));
    _drawHead(canvas, Offset(size.width - 2, bottom));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
