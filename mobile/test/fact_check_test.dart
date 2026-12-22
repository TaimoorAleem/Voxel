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

Map<String, dynamic> _reply({Object? dummy = true, double score = 0.1}) =>
    <String, dynamic>{
      'dummy': ?dummy,
      'service': 'IBM watsonx.governance (us-south)',
      'pass_mark': 0.7,
      'facts': <Map<String, Object?>>[
        <String, Object?>{
          'fact': 'A disputed claim.',
          'score': score,
          'source_title': 'A trusted paper',
        },
      ],
    };

Widget _app({
  bool hasServer = true,
  Future<FactCheckResult> Function()? check,
  double width = 300,
  List<String> facts = _facts,
  double height = 400,
}) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      width: width,
      height: height,
      child: CheckableFactsPanel(
        topic: 'door lock',
        facts: facts,
        onCheck: hasServer
            ? check ?? () async => FactCheckResult.fromJson(_reply())
            : null,
      ),
    ),
  ),
);

void main() {
  testWidgets('no button without a Voxel server', (tester) async {
    await tester.pumpWidget(_app(hasServer: false));
    expect(find.text('CHECK FACTS'), findsNothing);
    expect(find.textContaining('Fact one.'), findsOneWidget);
  });

  testWidgets('dummy scores are always labelled', (tester) async {
    await tester.pumpWidget(_app());
    expect(find.textContaining('0.10'), findsNothing);
    await tester.tap(find.text('CHECK FACTS'));
    await tester.pumpAndSettle();
    expect(find.text('DUMMY SCORES, not real'), findsOneWidget);
    expect(find.text('0.10  Needs review  (dummy)'), findsOneWidget);
    expect(find.text('No source yet'), findsNWidgets(2));
  });

  testWidgets('a reply that does not say it is real counts as dummy', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(check: () async => FactCheckResult.fromJson(_reply(dummy: null))),
    );
    await tester.tap(find.text('CHECK FACTS'));
    await tester.pumpAndSettle();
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
    await tester.pumpAndSettle();
    expect(
      find.text('Scored by IBM watsonx.governance (us-south)'),
      findsOneWidget,
    );
    expect(find.text('0.70  Supported'), findsOneWidget);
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
    await tester.pumpAndSettle();
    expect(find.text('Not checked. Not ready.'), findsOneWidget);
    expect(find.text('CHECK FACTS'), findsOneWidget);
    expect(find.textContaining('Needs review'), findsNothing);
  });

  testWidgets('a lost connection is explained', (tester) async {
    await tester.pumpWidget(
      _app(check: () async => throw const SocketException('refused')),
    );
    await tester.tap(find.text('CHECK FACTS'));
    await tester.pumpAndSettle();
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

  testWidgets('jumps to the first fact that needs review', (tester) async {
    await tester.pumpWidget(_app(width: 690, facts: _longFacts));
    await tester.tap(find.text('CHECK FACTS'));
    await tester.pumpAndSettle();
    final panel = tester.getRect(find.byType(FactsPanel));
    final score = tester.getRect(find.text('0.10  Needs review  (dummy)'));
    final claim = tester.getRect(find.textContaining('A disputed claim.'));
    expect(claim.left, greaterThanOrEqualTo(panel.left));
    expect(claim.right, lessThanOrEqualTo(panel.right));
    expect(score.bottom, lessThanOrEqualTo(claim.top));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a wide panel puts the button on the title row', (tester) async {
    await tester.pumpWidget(_app(width: 690));
    final title = tester.getRect(find.text('DOOR LOCK'));
    final button = tester.getRect(find.text('CHECK FACTS'));
    expect(button.top, lessThan(title.bottom));
    expect(button.left, greaterThan(title.right));
  });

  group('checkFacts', () {
    late HttpServer server;
    late int status;
    late Map<String, dynamic> body;

    setUp(() async {
      HttpOverrides.global = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        expect(request.method, 'POST');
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
