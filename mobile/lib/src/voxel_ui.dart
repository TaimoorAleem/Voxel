import 'package:flutter/material.dart';

// ---------------------------------------------------------------------------
// Shared Voxel look: dark "mission control" panels with cyan accents.
// ---------------------------------------------------------------------------

const kVoxelBackground = Color(0xFF02040A);
const kVoxelPrimary = Color(0xFF00FFFF);
const kVoxelLight = Color(0xFF80FFDE);
const kVoxelPanel = Color(0xE6060E15);

/// IBM blue, used for the watsonx badge.
const kIbmBlue = Color(0xFF0F62FE);

BoxDecoration voxelPanelDecoration({double radius = 18}) => BoxDecoration(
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
  backgroundColor: kVoxelPrimary,
  foregroundColor: Colors.black,
  disabledBackgroundColor: kVoxelPrimary.withValues(alpha: 0.25),
  disabledForegroundColor: Colors.black54,
  padding: compact
      ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
      : const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  textStyle: TextStyle(
    fontSize: compact ? 12 : 14,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.8,
  ),
  shape: const BeveledRectangleBorder(
    borderRadius: BorderRadius.only(
      topLeft: Radius.circular(10),
      bottomRight: Radius.circular(10),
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
      constraints: const BoxConstraints(maxWidth: 380),
      child: DecoratedBox(
        decoration: voxelPanelDecoration(radius: 14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: kVoxelPrimary,
                  ),
                )
              else
                Icon(icon, color: kVoxelPrimary, size: 20),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title.toUpperCase(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                      ),
                    ),
                    if (message != null && message!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        message!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: kVoxelLight.withValues(alpha: 0.9),
                          fontSize: 12,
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
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.auto_awesome, size: 12, color: Colors.white),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                model == null ? service : '$service · $model',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.3,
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

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: voxelPanelDecoration(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.school_rounded, color: kVoxelPrimary, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    topic.toUpperCase(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
                if (onClose != null)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(
                      Icons.close_rounded,
                      color: Colors.white54,
                      size: 18,
                    ),
                    onPressed: onClose,
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8, bottom: 8),
              child: WatsonxBadge(source: source),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(right: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (header != null) ...[header!, const SizedBox(height: 10)],
                    if (loading && facts.isEmpty)
                      const _FactsLoading()
                    else if (error != null && facts.isEmpty)
                      _FactsError(message: error!, onRetry: onRetry)
                    else
                      for (var i = 0; i < facts.length; i++)
                        _FactTile(index: i + 1, text: facts[i]),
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
  const _FactTile({required this.index, required this.text});

  final int index;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border.all(color: kVoxelPrimary.withValues(alpha: 0.6)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              '$index',
              style: const TextStyle(
                color: kVoxelPrimary,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: kVoxelLight.withValues(alpha: 0.95),
                fontSize: 13,
                height: 1.35,
              ),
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
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2, color: kVoxelPrimary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'Granite is writing lesson facts...',
            style: TextStyle(color: kVoxelLight.withValues(alpha: 0.9)),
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
          style: TextStyle(color: kVoxelLight.withValues(alpha: 0.9)),
        ),
        const SizedBox(height: 4),
        Text(
          message,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white38, fontSize: 11),
        ),
        if (onRetry != null) ...[
          const SizedBox(height: 8),
          FilledButton.icon(
            style: voxelButtonStyle(compact: true),
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('TRY AGAIN'),
          ),
        ],
      ],
    );
  }
}
