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
    final service = viaLangflow ? 'Langflow + IBM watsonx.ai' : 'IBM watsonx.ai';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: kIbmBlue,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.auto_awesome, size: 10, color: Colors.white),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                model == null ? service : '$service · $model',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 9.5,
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
    this.factFooter,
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

  /// Optional line under the fact at this index.
  final Widget Function(int index)? factFooter;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: voxelPanelDecoration(radius: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 2, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.school_rounded, color: kVoxelPrimary, size: 14),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    topic.toUpperCase(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.9,
                    ),
                  ),
                ),
                if (onClose != null)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 30,
                      minHeight: 30,
                    ),
                    icon: const Icon(
                      Icons.close_rounded,
                      color: Colors.white54,
                      size: 16,
                    ),
                    onPressed: onClose,
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8, bottom: 6),
              child: WatsonxBadge(source: source),
            ),
            if (action != null)
              Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 6),
                child: action,
              ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(right: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (header != null) ...[header!, const SizedBox(height: 6)],
                    if (loading && facts.isEmpty)
                      const _FactsLoading()
                    else if (error != null && facts.isEmpty)
                      _FactsError(message: error!, onRetry: onRetry)
                    else
                      for (var i = 0; i < facts.length; i++)
                        _FactTile(
                          index: i + 1,
                          text: facts[i],
                          footer: factFooter?.call(i),
                        ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FactTile extends StatelessWidget {
  const _FactTile({required this.index, required this.text, this.footer});

  final int index;
  final String text;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 16,
            height: 16,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border.all(color: kVoxelPrimary.withValues(alpha: 0.6)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              '$index',
              style: const TextStyle(
                color: kVoxelPrimary,
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: TextStyle(
                    color: kVoxelLight.withValues(alpha: 0.95),
                    fontSize: 11.5,
                    height: 1.3,
                  ),
                ),
                ?footer,
              ],
            ),
          ),
        ],
      ),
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
          child: CircularProgressIndicator(strokeWidth: 1.8, color: kVoxelPrimary),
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
