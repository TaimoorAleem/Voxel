import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genai/src/fact_check.dart';
import 'package:genai/src/meshy_proxy_client.dart';
import 'package:genai/src/voxel_ui.dart';

const _facts = <String>['Fact one.', 'Fact two.', 'A disputed claim.'];

const _longFacts = <String>[
  'Fact 1 is a sentence of a usual length.',
  'Fact 2 is a sentence of a usual length.',
  'Fact 3 is a sentence of a usual length.',
  'Fact 4 is a sentence of a usual length.',
  'Fact 5 is a sentence of a usual length.',
  'A disputed claim.',
];

Map<String, dynamic> _reply({
  Object? dummy = true,
  double score = 0.1,
  Object? review,
}) => <String, dynamic>{
  'dummy': ?dummy,
  'service': 'IBM watsonx.governance (us-south)',
  'pass_mark': 0.7,
  'facts': <Map<String, Object?>>[
    <String, Object?>{
      'fact': 'A disputed claim.',
      'score': score,
      'source_title': 'Sample curriculum, Unit 1',
      'review': ?review,
    },
  ],
};

Map<String, dynamic> _planReply({Object? dummy = true, String? savedRunAt}) =>
    <String, dynamic>{
      'dummy': ?dummy,
      'service': 'IBM watsonx.governance',
      'pass_mark': 0.7,
      'saved_run_at': savedRunAt,
      'facts': <Map<String, Object?>>[
        <String, Object?>{
          'fact': 'A disputed claim.',
          'source_title': 'Sample curriculum, Unit 1',
        },
      ],
    };

Widget _app({
  bool hasServer = true,
  Future<FactCheckPlan> Function()? plan,
  Future<FactCheckResult> Function()? check,
  double width = 300,
  List<String> facts = _facts,
  double height = 400,
}) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      width: width,
      height: height,
      child: Align(
        alignment: Alignment.topLeft,
        child: CheckableFactsPanel(
          topic: 'door lock',
          facts: facts,
          source: 'IBM watsonx.ai (ibm/granite-4-h-small)',
          onPlan: hasServer
              ? plan ?? () async => FactCheckPlan.fromJson(_planReply())
              : null,
          onCheck: hasServer
              ? check ?? () async => FactCheckResult.fromJson(_reply())
              : null,
        ),
      ),
    ),
  ),
);

/// Waits for the steps, the still pause after them, and the facts to return.
Future<void> _finishCheck(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.pump(CheckableFactsPanel.doneTime);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('no button without a Voxel server', (tester) async {
    await tester.pumpWidget(_app(hasServer: false));
    expect(find.text('CHECK FACTS'), findsNothing);
    expect(find.textContaining('Fact one.'), findsOneWidget);
  });

  test('scores are shown out of 100', () {
    expect(scoreOutOf100(0.1009, passMark: 0.7), 10);
    expect(scoreOutOf100(0.29, passMark: 0.7), 29);
    expect(scoreOutOf100(0.7, passMark: 0.7), 70);
    expect(scoreOutOf100(1, passMark: 0.7), 100);
    // A fact below the pass mark never shows the pass mark itself.
    expect(scoreOutOf100(0.698, passMark: 0.7), 69);
  });

  testWidgets('dummy scores are always labelled', (tester) async {
    await tester.pumpWidget(_app());
    expect(find.textContaining('/100'), findsNothing);
    await tester.tap(find.text('CHECK FACTS'));
    await _finishCheck(tester);
    expect(find.text('DUMMY SCORES, not real'), findsOneWidget);
    expect(find.text('10/100'), findsOneWidget);
    expect(find.text('Needs review'), findsOneWidget);
    expect(find.text('dummy score'), findsOneWidget);
    expect(find.text('Not in curriculum'), findsNWidgets(2));
  });

  testWidgets('a new topic is not scored and shows no dummy label', (
    tester,
  ) async {
    var checks = 0;
    await tester.pumpWidget(
      _app(
        facts: const <String>['A new fact.', 'Another new fact.'],
        width: 700,
        check: () async {
          checks++;
          return FactCheckResult.fromJson(_reply());
        },
      ),
    );
    await tester.tap(find.text('CHECK FACTS'));
    await tester.pumpAndSettle();
    expect(find.text('NOT SCORED'), findsOneWidget);
    expect(
      find.text('This topic is not in the curriculum yet'),
      findsOneWidget,
    );
    expect(find.textContaining('Skipped.'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(2));
    expect(find.textContaining('DUMMY'), findsNothing);

    await tester.pump(CheckableFactsPanel.doneTime);
    await tester.pumpAndSettle();
    expect(checks, 0);
    expect(find.text('NOT SCORED, not in curriculum'), findsOneWidget);
    expect(find.text('Not in curriculum'), findsNWidgets(2));
    expect(find.textContaining('DUMMY'), findsNothing);
  });

  testWidgets('a flagged fact says why and what the curriculum says', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        width: 690,
        check: () async => FactCheckResult.fromJson(
          _reply(
            review: <String, Object?>{
              'why': 'The date is unfounded.',
              'curriculum_says': 'It is about 2,000 years old.',
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('CHECK FACTS'));
    await tester.pump();
    expect(find.text('Why it needs review'), findsNothing);
    await _finishCheck(tester);
    expect(find.text('Why it needs review'), findsOneWidget);
    expect(find.text('What the curriculum says'), findsOneWidget);

    // Both parts fit on screen together at the end of the row.
    await tester.drag(find.textContaining('Fact one.'), const Offset(-3000, 0));
    await tester.pumpAndSettle();
    final panel = tester.getRect(find.byType(FactsPanel));
    final why = tester.getRect(find.text('The date is unfounded.'));
    final says = tester.getRect(find.text('It is about 2,000 years old.'));
    expect(why.left, greaterThan(panel.left));
    expect(why.right, lessThan(says.left));
    expect(says.right, lessThan(panel.right));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a flagged fact without a written review still shows', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        check: () async => FactCheckResult.fromJson(
          _reply(review: <String, Object?>{'why': 'Only half of it.'}),
        ),
      ),
    );
    await tester.tap(find.text('CHECK FACTS'));
    await _finishCheck(tester);
    expect(find.text('Needs review'), findsOneWidget);
    expect(find.text('Why it needs review'), findsNothing);
  });

  testWidgets('a reply that does not say it is real counts as dummy', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(check: () async => FactCheckResult.fromJson(_reply(dummy: null))),
    );
    await tester.tap(find.text('CHECK FACTS'));
    await _finishCheck(tester);
    expect(find.textContaining('DUMMY SCORES'), findsOneWidget);
  });

  testWidgets('real scores name the service and have no dummy label', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        check: () async =>
            FactCheckResult.fromJson(_reply(dummy: false, score: 0.7)),
      ),
    );
    await tester.tap(find.text('CHECK FACTS'));
    await _finishCheck(tester);
    expect(
      find.text('Scored by IBM watsonx.governance (us-south)'),
      findsOneWidget,
    );
    expect(find.text('70/100'), findsOneWidget);
    expect(
      find.textContaining(RegExp('dummy', caseSensitive: false)),
      findsNothing,
    );
  });

  testWidgets('an error shows no score and can be tried again', (tester) async {
    await tester.pumpWidget(
      _app(check: () async => throw const MeshyProxyException('Not ready.')),
    );
    await tester.tap(find.text('CHECK FACTS'));
    await _finishCheck(tester);
    expect(find.text('Not checked. Not ready.'), findsOneWidget);
    expect(find.text('CHECK FACTS'), findsOneWidget);
    expect(find.textContaining('Needs review'), findsNothing);
  });

  testWidgets('a lost connection is explained', (tester) async {
    await tester.pumpWidget(
      _app(check: () async => throw const SocketException('refused')),
    );
    await tester.tap(find.text('CHECK FACTS'));
    await _finishCheck(tester);
    expect(
      find.text('Not checked. The Voxel server cannot be reached.'),
      findsOneWidget,
    );
  });

  testWidgets('the facts are one short row that is swiped', (tester) async {
    await tester.pumpWidget(_app(width: 690, facts: _longFacts));
    final panel = tester.getRect(find.byType(FactsPanel));
    final first = tester.getRect(find.textContaining('Fact 1'));
    final second = tester.getRect(find.textContaining('Fact 2'));
    expect(second.top, first.top);
    expect(second.left, greaterThan(first.right));
    expect(second.right, lessThan(panel.right));

    final last = find.textContaining('A disputed claim.');
    expect(tester.getRect(last).left, greaterThan(panel.right));
    await tester.drag(find.textContaining('Fact 1'), const Offset(-3000, 0));
    await tester.pumpAndSettle();
    expect(tester.getRect(last).right, lessThan(panel.right));
  });

  testWidgets('results keep the order of the facts and do not scroll', (
    tester,
  ) async {
    await tester.pumpWidget(_app(width: 690, facts: _longFacts));
    await tester.tap(find.text('CHECK FACTS'));
    await _finishCheck(tester);
    final panel = tester.getRect(find.byType(FactsPanel));
    for (var i = 1; i < 5; i++) {
      expect(
        tester.getRect(find.textContaining('Fact $i')).right,
        lessThan(tester.getRect(find.textContaining('Fact ${i + 1}')).left),
      );
    }
    final claim = find.textContaining('A disputed claim.');
    expect(tester.getRect(find.textContaining('Fact 1')).left, greaterThan(0));
    expect(tester.getRect(claim).left, greaterThan(panel.right));

    // The user finds the result by swiping.
    await tester.drag(find.textContaining('Fact 1'), const Offset(-3000, 0));
    await tester.pumpAndSettle();
    expect(tester.getRect(claim).right, lessThan(panel.right));
    expect(
      tester.getRect(find.text('10/100')).right,
      lessThanOrEqualTo(tester.getRect(claim).left),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a wide panel puts the button on the title row', (tester) async {
    await tester.pumpWidget(_app(width: 690));
    final title = tester.getRect(find.text('Door lock'));
    final button = tester.getRect(find.text('CHECK FACTS'));
    expect(button.top, lessThan(title.bottom));
    expect(button.left, greaterThan(title.right));
  });

  testWidgets('shrinks to the title bar and expands again', (tester) async {
    await tester.pumpWidget(_app(width: 690));
    double height() => tester.getSize(find.byType(FactsPanel)).height;
    final full = height();

    await tester.tap(find.byTooltip('Shrink facts'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Fact one.'), findsNothing);
    expect(find.text('Door lock'), findsOneWidget);
    expect(height(), lessThan(full / 2));

    await tester.tap(find.byTooltip('Expand facts'));
    await tester.pumpAndSettle();
    expect(height(), full);
  });

  testWidgets('checking a shrunk panel expands it to show the result', (
    tester,
  ) async {
    await tester.pumpWidget(_app(width: 690));
    await tester.tap(find.byTooltip('Shrink facts'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CHECK FACTS'));
    await _finishCheck(tester);
    expect(find.text('10/100'), findsOneWidget);
  });

  testWidgets('shows each step while it happens', (tester) async {
    final scoring = Completer<FactCheckResult>();
    await tester.pumpWidget(_app(width: 690, check: () => scoring.future));
    await tester.tap(find.text('CHECK FACTS'));
    await tester.pump();
    expect(
      find.text('3 facts written by IBM Granite, not checked yet'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Fact one.'), findsNothing);
    expect(find.textContaining('Sample curriculum, Unit 1'), findsNothing);

    await tester.pump(CheckableFactsPanel.stepTime);
    await tester.pump();
    expect(
      find.text('Sample curriculum, Unit 1, for 1 of 3 facts'),
      findsOneWidget,
    );
    expect(find.textContaining('DUMMY'), findsNothing);

    await tester.pump(CheckableFactsPanel.stepTime);
    await tester.pump();
    expect(find.textContaining('DUMMY scores, standing in'), findsOneWidget);

    // Scoring takes as long as it takes.
    await tester.pump(const Duration(seconds: 30));
    expect(find.textContaining('Below 70'), findsNothing);
    scoring.complete(FactCheckResult.fromJson(_reply()));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Below 70'), findsOneWidget);
    expect(find.text('CHECKING...'), findsOneWidget);

    // Every finished step stays a while before the facts come back.
    await tester.pump(CheckableFactsPanel.stepTime);
    await tester.pump();
    expect(find.text('CHECKED'), findsOneWidget);
    expect(find.textContaining('not checked yet'), findsNothing);
    expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(4));
    await tester.pump(
      CheckableFactsPanel.doneTime - const Duration(milliseconds: 100),
    );
    expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(4));
    expect(find.text('10/100'), findsNothing);

    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.text('10/100'), findsOneWidget);
    expect(find.text('1. Read facts'), findsNothing);
  });

  testWidgets('real scoring is described as real, and a saved run as saved', (
    tester,
  ) async {
    Future<void> toScoring(String? savedRunAt) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _app(
          width: 690,
          plan: () async => FactCheckPlan.fromJson(
            _planReply(dummy: false, savedRunAt: savedRunAt),
          ),
          check: () async => FactCheckResult.fromJson(_reply(dummy: false)),
        ),
      );
      await tester.tap(find.text('CHECK FACTS'));
      await tester.pump();
      for (var i = 0; i < 2; i++) {
        await tester.pump(CheckableFactsPanel.stepTime);
        await tester.pump();
      }
    }

    await toScoring(null);
    expect(
      find.text(
        'IBM watsonx.governance compares each fact with the curriculum',
      ),
      findsOneWidget,
    );
    await _finishCheck(tester);

    await toScoring('2026-12-22T21:14:00');
    expect(
      find.text('Saved result from IBM watsonx.governance, December 22'),
      findsOneWidget,
    );
    await _finishCheck(tester);
  });

  testWidgets('stops when the curriculum cannot be opened', (tester) async {
    var checks = 0;
    await tester.pumpWidget(
      _app(
        plan: () async => throw const MeshyProxyException('No source file.'),
        check: () async {
          checks++;
          return FactCheckResult.fromJson(_reply());
        },
      ),
    );
    await tester.tap(find.text('CHECK FACTS'));
    await _finishCheck(tester);
    expect(find.text('Not checked. No source file.'), findsOneWidget);
    expect(checks, 0);
  });

  group('checkFacts', () {
    late HttpServer server;
    late int status;
    var method = 'POST';
    late Map<String, dynamic> body;

    setUp(() async {
      HttpOverrides.global = null;
      method = 'POST';
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        expect(request.method, method);
        expect(request.uri.path, '/api/fact-check');
        request.response.statusCode = status;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(body));
        await request.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    MeshyProxyClient client() =>
        MeshyProxyClient(baseUri: Uri.parse('http://127.0.0.1:${server.port}'));

    test('reads scores', () async {
      status = 200;
      body = _reply();
      final result = await client().checkFacts();
      expect(result.isDummy, isTrue);
      expect(result.scores['A disputed claim.']!.score, 0.1);
    });

    test('reads the plan', () async {
      method = 'GET';
      status = 200;
      body = _planReply(dummy: null);
      final plan = await client().planFactCheck();
      expect(plan.isDummy, isTrue);
      expect(plan.passMark, 0.7);
      expect(plan.savedRunAt, isNull);
      expect(plan.sources, {'A disputed claim.': 'Sample curriculum, Unit 1'});
    });

    test('passes on the server error', () async {
      status = 502;
      body = <String, dynamic>{'error': 'Not ready yet.'};
      await expectLater(
        client().checkFacts(),
        throwsA(
          isA<MeshyProxyException>().having(
            (e) => e.message,
            'message',
            'Not ready yet.',
          ),
        ),
      );
    });

    test('rejects a reply without scores', () async {
      status = 200;
      body = <String, dynamic>{'ok': true};
      await expectLater(
        client().checkFacts(),
        throwsA(isA<MeshyProxyException>()),
      );
    });
  });
}
