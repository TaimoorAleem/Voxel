import 'dart:async';

import 'package:flutter/material.dart';

import 'meshy_proxy_client.dart';
import 'voxel_ui.dart';

/// Carbon Yellow 30, for scores that are not real.
const _kDummyYellow = Color(0xFFF1C21B);

/// Carbon Green 40, for facts the source supports.
const _kSupported = Color(0xFF42BE65);

/// A [FactsPanel] with a CHECK FACTS button. Without [onCheck] (no Voxel
/// server set) it is the plain [FactsPanel].
class CheckableFactsPanel extends StatefulWidget {
  const CheckableFactsPanel({
    super.key,
    required this.topic,
    required this.facts,
    this.source,
    this.loading = false,
    this.error,
    this.onRetry,
    this.onClose,
    this.onCheck,
  });

  final String topic;
  final List<String> facts;
  final String? source;
  final bool loading;
  final String? error;
  final VoidCallback? onRetry;
  final VoidCallback? onClose;
  final Future<FactCheckResult> Function()? onCheck;

  @override
  State<CheckableFactsPanel> createState() => _CheckableFactsPanelState();
}

class _CheckableFactsPanelState extends State<CheckableFactsPanel> {
  FactCheckResult? _result;
  String? _checkError;
  bool _checking = false;

  @override
  void didUpdateWidget(CheckableFactsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.topic != widget.topic) {
      _result = null;
      _checkError = null;
    }
  }

  Future<void> _check() async {
    final onCheck = widget.onCheck;
    if (onCheck == null) return;
    final topic = widget.topic;
    setState(() {
      _checking = true;
      _checkError = null;
    });
    FactCheckResult? result;
    String? error;
    try {
      result = await onCheck();
    } on MeshyProxyException catch (e) {
      error = e.message;
    } on Exception {
      error = 'The Voxel server cannot be reached.';
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      if (topic != widget.topic) return;
      _result = result;
      _checkError = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onCheck != null && widget.facts.isNotEmpty;
    final result = _result;
    final firstFlagged = result == null
        ? -1
        : widget.facts.indexWhere((fact) => _needsReview(result, fact));
    return FactsPanel(
      topic: widget.topic,
      facts: widget.facts,
      source: widget.source,
      loading: widget.loading,
      error: widget.error,
      onRetry: widget.onRetry,
      onClose: widget.onClose,
      action: enabled ? _buildAction(result) : null,
      factHeader: enabled && result != null
          ? (index) => _FactResult(
              result: result,
              score: result.scores[widget.facts[index]],
              scrollIntoView: index == firstFlagged,
            )
          : null,
      factFooter: enabled && result != null
          ? (index) =>
                _FactSource(result.scores[widget.facts[index]]?.sourceTitle)
          : null,
    );
  }

  Widget _buildAction(FactCheckResult? result) {
    if (result != null) return _ResultBanner(result: result);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FilledButton.icon(
          style: voxelButtonStyle(),
          onPressed: _checking ? null : _check,
          icon: const Icon(Icons.fact_check_outlined, size: 16),
          label: Text(_checking ? 'CHECKING...' : 'CHECK FACTS'),
        ),
        if (_checkError != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Not checked. $_checkError',
              style: const TextStyle(color: kVoxelError, fontSize: 12.5),
            ),
          ),
      ],
    );
  }
}

bool _needsReview(FactCheckResult result, String fact) {
  final score = result.scores[fact]?.score;
  return score != null && score < result.passMark;
}

class _ResultBanner extends StatelessWidget {
  const _ResultBanner({required this.result});

  final FactCheckResult result;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: result.isDummy ? _kDummyYellow : kIbmBlue,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      child: Text(
        result.isDummy
            ? 'DUMMY SCORES, not real'
            : 'Scored by ${result.service}',
        style: TextStyle(
          color: result.isDummy ? kVoxelBackground : Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _FactResult extends StatefulWidget {
  const _FactResult({
    required this.result,
    required this.score,
    required this.scrollIntoView,
  });

  final FactCheckResult result;
  final FactScore? score;
  final bool scrollIntoView;

  @override
  State<_FactResult> createState() => _FactResultState();
}

class _FactResultState extends State<_FactResult> {
  @override
  void initState() {
    super.initState();
    if (!widget.scrollIntoView) return;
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
  Widget build(BuildContext context) {
    final fact = widget.score;
    final score = fact?.score;
    final (String text, Color color) = switch ((fact, score)) {
      (null, _) => ('No source yet', Colors.white70),
      (_, null) => ('Could not be scored', Colors.white70),
      (_, final double value) when value < widget.result.passMark => (
        '${value.toStringAsFixed(2)}  Needs review',
        kVoxelError,
      ),
      (_, final double value) => (
        '${value.toStringAsFixed(2)}  Supported by source',
        _kSupported,
      ),
    };
    final dummy = widget.result.isDummy && score != null;
    return Padding(
      padding: const EdgeInsets.only(top: 1, bottom: 3),
      child: Text(
        dummy ? '$text  (dummy)' : text,
        style: TextStyle(
          color: color,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _FactSource extends StatelessWidget {
  const _FactSource(this.title);

  final String? title;

  @override
  Widget build(BuildContext context) {
    final title = this.title;
    if (title == null || title.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        'Source: $title',
        style: const TextStyle(
          color: Colors.white70,
          fontSize: 12,
          height: 1.3,
        ),
      ),
    );
  }
}
