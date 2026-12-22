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
    this.onPlan,
    this.onCheck,
  });

  final String topic;
  final List<String> facts;
  final String? source;
  final bool loading;
  final String? error;
  final VoidCallback? onRetry;
  final VoidCallback? onClose;

  /// Reads what a check will do. Both this and [onCheck] are needed to check.
  final Future<FactCheckPlan> Function()? onPlan;
  final Future<FactCheckResult> Function()? onCheck;

  /// Each step stays on screen at least this long, so an audience can read it.
  static const Duration stepTime = Duration(milliseconds: 2200);

  /// How long all the finished steps stay before the facts come back.
  static const Duration doneTime = Duration(milliseconds: 2500);

  @override
  State<CheckableFactsPanel> createState() => _CheckableFactsPanelState();
}

class _CheckableFactsPanelState extends State<CheckableFactsPanel> {
  FactCheckResult? _result;
  String? _checkError;
  bool _checking = false;
  int _step = 0;
  FactCheckPlan? _plan;
  bool _expanded = true;

  @override
  void didUpdateWidget(CheckableFactsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.topic != widget.topic) {
      _result = null;
      _checkError = null;
    }
  }

  /// Runs the check one step at a time. A step moves on when its own work is
  /// done and it has been shown for [CheckableFactsPanel.stepTime].
  Future<void> _check() async {
    final onPlan = widget.onPlan;
    final onCheck = widget.onCheck;
    if (onPlan == null || onCheck == null) return;
    final topic = widget.topic;
    bool stopped() => !mounted || topic != widget.topic;

    Future<T> show<T>(int step, Future<T> work) async {
      if (!stopped()) setState(() => _step = step);
      final (result, _) = await (
        work,
        Future<void>.delayed(CheckableFactsPanel.stepTime),
      ).wait;
      return result;
    }

    setState(() {
      _checking = true;
      _expanded = true;
      _plan = null;
      _checkError = null;
    });
    FactCheckResult? result;
    String? error;
    try {
      final plan = await show(0, onPlan());
      if (!stopped()) setState(() => _plan = plan);
      await show(1, Future<void>.value());
      if (!stopped()) {
        result = await show(
          2,
          plan.covers(widget.facts)
              ? onCheck()
              : Future<FactCheckResult>.value(
                  FactCheckResult(
                    isDummy: plan.isDummy,
                    service: plan.service,
                    passMark: plan.passMark,
                    scores: const <String, FactScore>{},
                  ),
                ),
        );
      }
      await show(3, Future<void>.value());
      if (!stopped()) {
        setState(() => _step = _CheckSteps.count);
        await Future<void>.delayed(CheckableFactsPanel.doneTime);
      }
    } on ParallelWaitError<dynamic, (AsyncError?, AsyncError?)> catch (e) {
      final cause = e.errors.$1?.error;
      error = cause is MeshyProxyException
          ? cause.message
          : 'The Voxel server cannot be reached.';
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      if (topic != widget.topic) return;
      _result = error == null ? result : null;
      _checkError = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final enabled =
        widget.onPlan != null &&
        widget.onCheck != null &&
        widget.facts.isNotEmpty;
    final result = enabled ? _result : null;
    final facts = widget.facts;
    return FactsPanel(
      topic: widget.topic,
      facts: facts,
      source: widget.source,
      loading: widget.loading,
      error: widget.error,
      onRetry: widget.onRetry,
      onClose: widget.onClose,
      action: enabled ? _buildAction(result) : null,
      factLeading: result == null
          ? null
          : (i) => _FactResult(result: result, score: result.scores[facts[i]]),
      factFooter: result == null
          ? null
          : (i) => _FactSource(result.scores[facts[i]]?.sourceTitle),
      factDetail: result == null
          ? null
          : (i) => switch (result.scores[facts[i]]?.review) {
              final FactReview review => _FactReviewText(review),
              null => null,
            },
      isFlagged: result == null ? null : (i) => _needsReview(result, facts[i]),
      body: _checking
          ? _CheckSteps(
              step: _step,
              facts: facts,
              writtenBy: widget.source,
              plan: _plan,
            )
          : null,
      sideways: true,
      expanded: _expanded,
      onToggleExpanded: () => setState(() => _expanded = !_expanded),
    );
  }

  Widget _buildAction(FactCheckResult? result) {
    if (result != null) {
      return _ResultBanner(
        result: result,
        wasScored: widget.facts.any(result.scores.containsKey),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FilledButton.icon(
          style: voxelButtonStyle(compact: true),
          onPressed: _checking ? null : _check,
          icon: const Icon(Icons.fact_check_outlined, size: 16),
          label: Text(
            !_checking
                ? 'CHECK FACTS'
                : _step < _CheckSteps.count
                ? 'CHECKING...'
                : _plan?.covers(widget.facts) ?? true
                ? 'CHECKED'
                : 'NOT SCORED',
          ),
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

/// A 0 to 1 score as a whole number out of 100. A score under [passMark] is
/// never rounded up to it.
int scoreOutOf100(double score, {required double passMark}) {
  final rounded = (score * 100).round();
  final pass = (passMark * 100).round();
  return score < passMark && rounded >= pass ? pass - 1 : rounded;
}

bool _needsReview(FactCheckResult result, String fact) {
  final score = result.scores[fact]?.score;
  return score != null && score < result.passMark;
}

/// The steps of a running check, side by side, with the current one lit.
class _CheckSteps extends StatelessWidget {
  const _CheckSteps({
    required this.step,
    required this.facts,
    required this.writtenBy,
    required this.plan,
  });

  final int step;
  final List<String> facts;
  final String? writtenBy;

  /// Null until the first step is done.
  final FactCheckPlan? plan;

  static const int count = 4;
  static const double _gap = 10;
  static const double _minWidth = 140;

  String get _author {
    final source = (writtenBy ?? '').toLowerCase();
    if (source.contains('gemini')) return 'Google Gemini';
    return source.contains('granite') ? 'IBM Granite' : 'AI';
  }

  String _curriculumText(FactCheckPlan plan) {
    final titles = <String>{for (final fact in facts) ?plan.sources[fact]};
    if (titles.isEmpty) return 'This topic is not in the curriculum yet';
    final covered = facts.where(plan.sources.containsKey).length;
    return '${titles.join(' and ')}, for $covered of ${facts.length} facts';
  }

  String _scoreText(FactCheckPlan plan) {
    if (!plan.covers(facts)) {
      return 'Skipped. There is nothing to compare these facts with';
    }
    if (plan.isDummy) {
      return 'DUMMY scores, standing in for watsonx.governance';
    }
    final savedAt = plan.savedRunAt;
    if (savedAt == null) {
      return '${plan.service} compares each fact with the curriculum';
    }
    return 'Saved result from ${plan.service}, ${_date(savedAt)}';
  }

  static String _date(DateTime day) {
    const months = <String>[
      'January', 'February', 'March', 'April', 'May', 'June', 'July', //
      'August', 'September', 'October', 'November', 'December',
    ];
    return '${months[day.month - 1]} ${day.day}';
  }

  @override
  Widget build(BuildContext context) {
    final plan = this.plan;
    final notCovered = plan != null && !plan.covers(facts);
    final steps = <(String, String, bool)>[
      (
        '1. Read facts',
        '${facts.length} facts written by $_author'
            '${step < 3 ? ', not checked yet' : ''}',
        false,
      ),
      ('2. Curriculum', plan == null ? '' : _curriculumText(plan), false),
      (
        '3. Score facts',
        plan == null ? '' : _scoreText(plan),
        (plan?.isDummy ?? false) && !notCovered,
      ),
      (
        '4. Pass mark',
        plan == null
            ? ''
            : notCovered
            ? 'No scores, so a person should check these facts'
            : 'Below ${(plan.passMark * 100).round()}, a person should '
                  'review the fact',
        false,
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width =
            (constraints.maxWidth - _gap * (steps.length - 1)) / steps.length;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.only(bottom: 9),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: _gap,
              children: [
                for (final (i, (title, detail, dummy)) in steps.indexed)
                  SizedBox(
                    width: width < _minWidth ? _minWidth : width,
                    child: _StepCard(
                      title: title,
                      detail: detail,
                      isDummy: dummy,
                      isDone: i < step,
                      isCurrent: i == step,
                      isSkipped: notCovered && i >= 2,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _StepCard extends StatelessWidget {
  const _StepCard({
    required this.title,
    required this.detail,
    required this.isDummy,
    required this.isDone,
    required this.isCurrent,
    required this.isSkipped,
  });

  final String title;
  final String detail;
  final bool isDummy;
  final bool isDone;
  final bool isCurrent;

  /// Nothing was scored, so this step gets no tick.
  final bool isSkipped;

  static const Duration fade = Duration(milliseconds: 500);

  @override
  Widget build(BuildContext context) {
    final reached = isDone || isCurrent;
    return AnimatedOpacity(
      opacity: reached ? 1 : 0.4,
      duration: fade,
      child: AnimatedContainer(
        duration: fade,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: isCurrent
              ? kIbmBlue.withValues(alpha: 0.35)
              : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isCurrent ? kVoxelPrimary : Colors.transparent,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SizedBox.square(
                  dimension: 18,
                  child: isDone
                      ? Icon(
                          isSkipped
                              ? Icons.remove_circle_outline_rounded
                              : Icons.check_circle_rounded,
                          size: 18,
                          color: isSkipped ? Colors.white60 : _kSupported,
                        )
                      : isCurrent
                      ? const Padding(
                          padding: EdgeInsets.all(2),
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(
                          Icons.circle_outlined,
                          size: 18,
                          color: Colors.white,
                        ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            // Room for three lines, so the panel keeps its height.
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 3 * 12 * 1.35),
              child: _FadeIn(
                visible: reached && detail.isNotEmpty,
                child: Text(
                  detail,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isDummy ? _kDummyYellow : const Color(0xFFE0E0E0),
                    fontSize: 12,
                    height: 1.35,
                    letterSpacing: 0,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Fades its child in when it becomes visible.
class _FadeIn extends StatelessWidget {
  const _FadeIn({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: _StepCard.fade,
    layoutBuilder: (current, previous) =>
        Stack(children: [...previous, ?current]),
    child: visible ? child : const SizedBox.shrink(),
  );
}

class _ResultBanner extends StatelessWidget {
  const _ResultBanner({required this.result, required this.wasScored});

  final FactCheckResult result;

  /// False when the curriculum covers none of the facts.
  final bool wasScored;

  @override
  Widget build(BuildContext context) {
    final isDummy = result.isDummy && wasScored;
    return Container(
      color: isDummy
          ? _kDummyYellow
          : wasScored
          ? kIbmBlue
          : Colors.white24,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Text(
        isDummy
            ? 'DUMMY SCORES, not real'
            : wasScored
            ? 'Scored by ${result.service}'
            : 'NOT SCORED, not in curriculum',
        style: TextStyle(
          color: isDummy ? kVoxelBackground : Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _FactResult extends StatelessWidget {
  const _FactResult({required this.result, required this.score});

  final FactCheckResult result;
  final FactScore? score;

  @override
  Widget build(BuildContext context) {
    final fact = this.score;
    final score = fact?.score;
    final (String text, Color color) = switch ((fact, score)) {
      (null, _) => ('Not in curriculum', Colors.white60),
      (_, null) => ('Could not be scored', Colors.white60),
      (_, final double value) when value < result.passMark => (
        'Needs review',
        kVoxelError,
      ),
      _ => ('Supported', _kSupported),
    };
    return SizedBox(
      width: score == null ? 64 : 76,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (score != null)
            Text.rich(
              TextSpan(
                text: '${scoreOutOf100(score, passMark: result.passMark)}',
                children: const <InlineSpan>[
                  TextSpan(
                    text: '/100',
                    style: TextStyle(fontSize: 12, letterSpacing: 0),
                  ),
                ],
              ),
              style: TextStyle(
                color: color,
                fontSize: 24,
                fontWeight: FontWeight.w500,
                height: 1,
              ),
            ),
          if (score != null) const SizedBox(height: 5),
          Text(
            text,
            style: TextStyle(
              color: color,
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              letterSpacing: 0,
              height: 1.3,
            ),
          ),
          if (score != null && result.isDummy)
            const Text(
              'dummy score',
              style: TextStyle(
                color: _kDummyYellow,
                fontSize: 11.5,
                letterSpacing: 0,
                height: 1.3,
              ),
            ),
        ],
      ),
    );
  }
}

/// Why a fact needs review and what the curriculum says instead, side by side.
class _FactReviewText extends StatelessWidget {
  const _FactReviewText(this.review);

  final FactReview review;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _column('Why it needs review', review.why, kVoxelError),
        _column('What the curriculum says', review.curriculumSays, _kSupported),
      ],
    );
  }

  Widget _column(String title, String text, Color color) {
    return Container(
      width: 268,
      margin: const EdgeInsets.only(left: 16),
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: color, width: 2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              letterSpacing: 0,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13.5,
              letterSpacing: 0.1,
              height: 1.4,
            ),
          ),
        ],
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
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white54,
          fontSize: 11.5,
          letterSpacing: 0,
          height: 1.2,
        ),
      ),
    );
  }
}
