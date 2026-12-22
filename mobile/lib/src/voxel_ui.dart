import 'dart:async';

import 'package:flutter/material.dart';

// ---------------------------------------------------------------------------
// Shared Voxel look: IBM Carbon dark theme (Gray 100) with IBM blue accents.
// ---------------------------------------------------------------------------

/// Carbon Gray 100, the page background.
const kVoxelBackground = Color(0xFF161616);

/// Carbon Blue 40: accents, borders, icons and highlighted text on dark.
const kVoxelPrimary = Color(0xFF78A9FF);

/// Carbon Blue 30: lighter accent for secondary highlights.
const kVoxelLight = Color(0xFFA6C8FF);

/// Carbon Gray 90 (layer 01), slightly translucent over the camera feed.
const kVoxelPanel = Color(0xE6262626);

/// IBM Blue 60: buttons and IBM marks.
const kIbmBlue = Color(0xFF0F62FE);

/// Carbon Red 40 for errors on dark.
const kVoxelError = Color(0xFFFF8389);

BoxDecoration voxelPanelDecoration({double radius = 14}) => BoxDecoration(
  color: kVoxelPanel,
  border: Border.all(color: kVoxelPrimary.withValues(alpha: 0.45)),
  borderRadius: BorderRadius.only(
    topLeft: Radius.circular(radius),
    bottomRight: Radius.circular(radius),
    topRight: const Radius.circular(4),
    bottomLeft: const Radius.circular(4),
  ),
);

ButtonStyle voxelButtonStyle({bool compact = false}) => FilledButton.styleFrom(
  backgroundColor: kIbmBlue,
  foregroundColor: Colors.white,
  disabledBackgroundColor: const Color(0xFF393939),
  disabledForegroundColor: const Color(0xFF8D8D8D),
  padding: compact
      ? const EdgeInsets.symmetric(horizontal: 10, vertical: 6)
      : const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
  // Keeps buttons small over the camera feed (the Material default minimum
  // is 64x40 inside a 48 tap target).
  minimumSize: compact ? const Size(0, 30) : const Size(0, 36),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  visualDensity: VisualDensity.compact,
  textStyle: TextStyle(
    fontSize: compact ? 11 : 12.5,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.8,
  ),
  shape: const BeveledRectangleBorder(
    borderRadius: BorderRadius.only(
      topLeft: Radius.circular(8),
      bottomRight: Radius.circular(8),
    ),
  ),
);

/// Small status pill shown at the top left of every AR screen.
class VoxelStatusPill extends StatelessWidget {
  const VoxelStatusPill({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.busy = false,
  });

  final IconData icon;
  final String title;
  final String? message;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 300),
      child: DecoratedBox(
        decoration: voxelPanelDecoration(radius: 10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: kVoxelPrimary,
                  ),
                )
              else
                Icon(icon, color: kVoxelPrimary, size: 16),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.9,
                      ),
                    ),
                    if (message != null && message!.isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        message!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: kVoxelLight.withValues(alpha: 0.9),
                          fontSize: 10.5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Powered by IBM watsonx.ai" badge; mentions Langflow when the facts
/// came through the Langflow flow.
class WatsonxBadge extends StatelessWidget {
  const WatsonxBadge({super.key, this.source});

  /// Full source label from the server, for example
  /// "Langflow + IBM watsonx.ai (ibm/granite-4-h-small)".
  final String? source;

  @override
  Widget build(BuildContext context) {
    final model = _modelName(source);
    final viaLangflow = source?.startsWith('Langflow') ?? false;
    final service = viaLangflow
        ? 'Langflow + IBM watsonx.ai'
        : 'IBM watsonx.ai';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: kIbmBlue,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.auto_awesome, size: 12, color: Colors.white),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                model == null ? service : '$service · $model',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String? _modelName(String? source) {
    if (source == null) return null;
    final match = RegExp(r'\(([^)]+)\)').firstMatch(source);
    final raw = match?.group(1);
    if (raw == null) return null;
    // "ibm/granite-4-h-small" -> "granite-4-h-small"
    return raw.contains('/') ? raw.split('/').last : raw;
  }
}

/// Side panel of AI generated lesson facts.
class FactsPanel extends StatelessWidget {
  const FactsPanel({
    super.key,
    required this.topic,
    required this.facts,
    this.source,
    this.loading = false,
    this.error,
    this.onRetry,
    this.onClose,
    this.header,
    this.action,
    this.factHeader,
    this.factFooter,
    this.sideways = false,
    this.focusedFact,
  });

  final String topic;
  final List<String> facts;
  final String? source;
  final bool loading;
  final String? error;
  final VoidCallback? onRetry;
  final VoidCallback? onClose;

  /// Optional content above the AI facts (for example curated text).
  final Widget? header;

  /// Optional control between the source badge and the facts.
  final Widget? action;

  /// Optional line above the fact at this index.
  final Widget Function(int index)? factHeader;

  /// Optional line under the fact at this index.
  final Widget Function(int index)? factFooter;

  /// Shows the facts as one short row that is swiped left and right.
  final bool sideways;

  /// Scrolls to the fact at this index when it is set.
  final int? focusedFact;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: voxelPanelDecoration(radius: 12),
      child: Padding(
        padding: sideways
            ? const EdgeInsets.fromLTRB(12, 4, 4, 4)
            : const EdgeInsets.fromLTRB(14, 6, 4, 10),
        child: LayoutBuilder(
          builder: (context, constraints) =>
              _buildContent(wide: constraints.maxWidth >= 480),
        ),
      ),
    );
  }

  Widget _buildCard(int i) => _FactCard(
    index: i + 1,
    text: facts[i],
    header: factHeader?.call(i),
    footer: factFooter?.call(i),
  );

  /// A [wide] panel keeps the badge and the action on the title row, which
  /// leaves more height for the facts.
  Widget _buildContent({required bool wide}) {
    final badge = WatsonxBadge(source: source);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            // A sideways panel gives this room to the title.
            if (!sideways) ...const [
              Icon(Icons.school_rounded, color: kVoxelPrimary, size: 18),
              SizedBox(width: 8),
            ],
            Expanded(
              child: Text(
                topic.toUpperCase(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: sideways ? 12 : 13,
                  height: sideways ? 1.15 : null,
                  fontWeight: FontWeight.w700,
                  letterSpacing: sideways ? 0.2 : 0.6,
                ),
              ),
            ),
            if (wide) ...[
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 290),
                child: badge,
              ),
              if (action != null) ...[
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 230),
                  child: action,
                ),
              ],
              const SizedBox(width: 4),
            ],
            if (onClose != null)
              IconButton(
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: BoxConstraints(
                  minWidth: 36,
                  minHeight: sideways ? 30 : 36,
                ),
                icon: const Icon(
                  Icons.close_rounded,
                  color: Colors.white70,
                  size: 20,
                ),
                onPressed: onClose,
              ),
          ],
        ),
        if (wide)
          SizedBox(height: sideways ? 2 : 4)
        else ...[
          Padding(
            padding: const EdgeInsets.only(right: 10, bottom: 8),
            child: badge,
          ),
          if (action != null)
            Padding(
              padding: const EdgeInsets.only(right: 10, bottom: 10),
              child: action,
            ),
        ],
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(right: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (header != null) ...[header!, const SizedBox(height: 10)],
                if (loading && facts.isEmpty)
                  const _FactsLoading()
                else if (error != null && facts.isEmpty)
                  _FactsError(message: error!, onRetry: onRetry)
                else if (sideways)
                  // A new topic starts at its first fact.
                  _FactRow(
                    key: ValueKey(topic),
                    children: [
                      for (var i = 0; i < facts.length; i++)
                        if (i == focusedFact)
                          _Reveal(child: _buildCard(i))
                        else
                          _buildCard(i),
                    ],
                  )
                else
                  for (var i = 0; i < facts.length; i++) ...[
                    if (i > 0) const SizedBox(height: 14),
                    _FactTile(
                      index: i + 1,
                      text: facts[i],
                      header: factHeader?.call(i),
                      footer: factFooter?.call(i),
                    ),
                  ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Fact cards side by side, with a scroll bar that shows there are more.
class _FactRow extends StatefulWidget {
  const _FactRow({super.key, required this.children});

  final List<Widget> children;

  @override
  State<_FactRow> createState() => _FactRowState();
}

class _FactRowState extends State<_FactRow> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawScrollbar(
      controller: _controller,
      thumbVisibility: true,
      thickness: 3,
      radius: const Radius.circular(2),
      thumbColor: kVoxelPrimary,
      child: SingleChildScrollView(
        controller: _controller,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.only(bottom: 7),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: widget.children,
          ),
        ),
      ),
    );
  }
}

/// Scrolls its child into view once, when it first appears.
class _Reveal extends StatefulWidget {
  const _Reveal({required this.child});

  final Widget child;

  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          context,
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// One fact in a sideways row. It is as wide as its text needs to keep every
/// card about the same height.
class _FactCard extends StatelessWidget {
  const _FactCard({
    required this.index,
    required this.text,
    this.header,
    this.footer,
  });

  final int index;
  final String text;
  final Widget? header;
  final Widget? footer;

  static const double _minWidth = 150;

  /// Fits a score such as "0.90  Supported  (dummy)" on one line.
  static const double _minWidthWithHeader = 190;
  static const double _maxWidth = 440;

  @override
  Widget build(BuildContext context) {
    final span = TextSpan(
      style: DefaultTextStyle.of(context).style.merge(
        const TextStyle(color: Color(0xFFF4F4F4), fontSize: 14, height: 1.3),
      ),
      children: [
        TextSpan(
          text: '$index  ',
          style: const TextStyle(
            color: kVoxelPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
        TextSpan(text: text),
      ],
    );
    final scaler = MediaQuery.textScalerOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(6),
      ),
      child: SizedBox(
        width: header == null
            ? _textWidth(span, scaler, lines: 4, from: _minWidth)
            : _textWidth(span, scaler, lines: 3, from: _minWidthWithHeader),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [?header, Text.rich(span), ?footer],
        ),
      ),
    );
  }

  /// The narrowest width that fits [span] on [lines] lines.
  static double _textWidth(
    TextSpan span,
    TextScaler scaler, {
    required int lines,
    required double from,
  }) {
    final painter = TextPainter(
      text: span,
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    );
    var width = from;
    painter.layout(maxWidth: width);
    while (width < _maxWidth && painter.computeLineMetrics().length > lines) {
      width += 10;
      painter.layout(maxWidth: width);
    }
    painter.dispose();
    return width;
  }
}

class _FactTile extends StatelessWidget {
  const _FactTile({
    required this.index,
    required this.text,
    this.header,
    this.footer,
  });

  final int index;
  final String text;
  final Widget? header;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(color: kVoxelPrimary.withValues(alpha: 0.6)),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            '$index',
            style: const TextStyle(
              color: kVoxelPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ?header,
              Text(
                text,
                style: const TextStyle(
                  color: Color(0xFFF4F4F4),
                  fontSize: 14,
                  height: 1.4,
                ),
              ),
              ?footer,
            ],
          ),
        ),
      ],
    );
  }
}

class _FactsLoading extends StatelessWidget {
  const _FactsLoading();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const SizedBox(
          width: 13,
          height: 13,
          child: CircularProgressIndicator(
            strokeWidth: 1.8,
            color: kVoxelPrimary,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'Granite is writing lesson facts...',
            style: TextStyle(
              color: kVoxelLight.withValues(alpha: 0.9),
              fontSize: 11.5,
            ),
          ),
        ),
      ],
    );
  }
}

class _FactsError extends StatelessWidget {
  const _FactsError({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Lesson facts are unavailable right now.',
          style: TextStyle(
            color: kVoxelLight.withValues(alpha: 0.9),
            fontSize: 11.5,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          message,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white38, fontSize: 10),
        ),
        if (onRetry != null) ...[
          const SizedBox(height: 6),
          FilledButton.icon(
            style: voxelButtonStyle(compact: true),
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 14),
            label: const Text('TRY AGAIN'),
          ),
        ],
      ],
    );
  }
}
