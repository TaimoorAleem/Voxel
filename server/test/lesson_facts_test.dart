import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:genai_server/src/lesson_facts.dart';
import 'package:genai_server/src/meshy_proxy_app.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

void main() {
  group('parseLessonFacts', () {
    test('reads the fact1..fact6 schema in order', () {
      final facts = parseLessonFacts(
        '{"topic":"Saturn V","fact2":"B","fact1":"A","fact3":"C"}',
        fallbackTopic: 'x',
        source: 'test',
      );
      expect(facts.topic, 'Saturn V');
      expect(facts.facts, <String>['A', 'B', 'C']);
    });

    test('tolerates code fences and chatter', () {
      final facts = parseLessonFacts(
        'Sure!\n```json\n{"topic":"Fox","facts":["one","two"]}\n```',
        fallbackTopic: 'x',
        source: 'test',
      );
      expect(facts.facts, <String>['one', 'two']);
    });

    test('falls back to the requested topic', () {
      final facts = parseLessonFacts(
        '{"fact1":"A"}',
        fallbackTopic: 'jade fox',
        source: 'test',
      );
      expect(facts.topic, 'jade fox');
    });

    test('throws when there is no JSON', () {
      expect(
        () => parseLessonFacts('no json', fallbackTopic: 'x', source: 's'),
        throwsA(isA<FactsException>()),
      );
    });
  });

  group('facts in the proxy', () {
    test('job keeps both the model URL and the facts', () async {
      final factsGate = Completer<void>();
      final app = MeshyProxyApp(
        meshyApi: _InstantMeshyApi(),
        factsProvider: _FakeFactsProvider(gate: factsGate),
        pollInterval: Duration.zero,
      );

      final created = await _json(
        await app.handler(_post('/api/meshy/generate', {'prompt': 'fox'})),
      );
      expect(created['factsStatus'], 'pending');
      final jobId = created['jobId'] as String;

      // Let Meshy finish first, then release the facts, so a late facts
      // update must not wipe the finished model URL.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      factsGate.complete();
      await app.waitForJob(jobId);

      final job = await _json(
        await app.handler(
          Request('GET', Uri.parse('http://localhost/api/meshy/generate/$jobId')),
        ),
      );
      expect(job['status'], 'completed');
      expect(job['glbUrl'], 'https://example.com/fox.glb');
      expect(job['factsStatus'], 'ready');
      expect(job['facts'], hasLength(6));
      expect(job['factsSource'], 'fake watsonx');
    });

    test('facts failure does not fail the model', () async {
      final app = MeshyProxyApp(
        meshyApi: _InstantMeshyApi(),
        factsProvider: _FakeFactsProvider(fail: true),
        pollInterval: Duration.zero,
      );
      final created = await _json(
        await app.handler(_post('/api/meshy/generate', {'prompt': 'fox'})),
      );
      final jobId = created['jobId'] as String;
      await app.waitForJob(jobId);
      final job = await _json(
        await app.handler(
          Request('GET', Uri.parse('http://localhost/api/meshy/generate/$jobId')),
        ),
      );
      expect(job['status'], 'completed');
      expect(job['factsStatus'], 'error');
      expect(job['factsError'], contains('quota'));
    });

    test('POST /api/facts returns facts for a topic', () async {
      final app = MeshyProxyApp(
        meshyApi: _InstantMeshyApi(),
        factsProvider: _FakeFactsProvider(),
      );
      final response = await app.handler(
        _post('/api/facts', {'topic': 'Saturn V Instrument Unit'}),
      );
      expect(response.statusCode, 200);
      final body = await _json(response);
      expect(body['topic'], 'Saturn V Instrument Unit');
      expect(body['facts'], hasLength(6));
    });

    test('POST /api/facts without a provider is a clear 503', () async {
      final app = MeshyProxyApp(meshyApi: _InstantMeshyApi());
      final response = await app.handler(_post('/api/facts', {'topic': 'x'}));
      expect(response.statusCode, 503);
    });

    test('caching provider reuses answers per topic', () async {
      final inner = _FakeFactsProvider();
      final cached = CachingFactsProvider(inner);
      await cached.factsFor('Fox');
      await cached.factsFor(' fox ');
      expect(inner.calls, 1);
    });
  });

  group('Gemini', () {
    Future<(GeminiFactsProvider, List<HttpRequest>, List<Object?>)> serve(
      Object reply, {
      int status = 200,
      int busyFirst = 0,
    }) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <HttpRequest>[];
      final bodies = <Object?>[];
      server.listen((request) async {
        requests.add(request);
        bodies.add(jsonDecode(await utf8.decodeStream(request)));
        final busy = requests.length <= busyFirst;
        request.response
          ..statusCode = busy ? 503 : status
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(busy ? <String, Object?>{} : reply));
        await request.response.close();
      });
      final provider = GeminiFactsProvider(
        apiKey: 'test-key',
        baseUri: Uri.parse('http://127.0.0.1:${server.port}'),
        retryPause: const Duration(milliseconds: 5),
      );
      return (provider, requests, bodies);
    }

    test('sends the shared prompt and reads the answer', () async {
      final (provider, requests, bodies) = await serve(<String, Object?>{
        'candidates': <Object?>[
          <String, Object?>{
            'content': <String, Object?>{
              'parts': <Object?>[
                <String, Object?>{'text': 'Thinking {', 'thought': true},
                <String, Object?>{'text': '{"topic":"fox",'},
                <String, Object?>{'text': '"fact1":"One","fact2":"Two"}'},
              ],
            },
          },
        ],
      });
      final facts = await provider.factsFor('fox');

      expect(
        requests.single.uri.path,
        '/v1beta/models/gemini-helium:generateContent',
      );
      expect(requests.single.uri.hasQuery, isFalse);
      expect(requests.single.headers.value('x-goog-api-key'), 'test-key');
      final sent = jsonEncode(bodies.single);
      expect(sent, contains('Write exactly six facts'));
      expect(sent, contains('Topic: fox'));
      expect(facts.facts, <String>['One', 'Two']);
      expect(facts.source, 'Google Gemini (gemini-helium)');
    });

    const answer = <String, Object?>{
      'candidates': <Object?>[
        <String, Object?>{
          'content': <String, Object?>{
            'parts': <Object?>[
              <String, Object?>{'text': '{"topic":"fox","fact1":"One"}'},
            ],
          },
        },
      ],
    };

    test('asks again when Google is busy', () async {
      final (provider, requests, _) = await serve(answer, busyFirst: 2);
      final facts = await provider.factsFor('fox');
      expect(facts.source, 'Google Gemini (gemini-helium)');
      expect(requests, hasLength(3));
    });

    test('gives up after three busy replies', () async {
      final (provider, requests, _) = await serve(answer, busyFirst: 9);
      await expectLater(
        provider.factsFor('fox'),
        throwsA(isA<FactsException>()),
      );
      expect(requests, hasLength(3));
    });

    test('does not ask again when the key is refused', () async {
      for (final status in <int>[400, 402, 403, 429]) {
        final (provider, requests, _) = await serve(answer, status: status);
        await expectLater(
          provider.factsFor('fox'),
          throwsA(isA<FactsException>()),
        );
        expect(requests, hasLength(1), reason: '$status');
      }
    });

    test('falls back when Gemini refuses or answers nothing', () async {
      for (final (reply, status) in <(Object, int)>[
        (<String, Object?>{'error': <String, Object?>{'code': 429}}, 429),
        (<String, Object?>{'candidates': <Object?>[]}, 200),
      ]) {
        final (gemini, _, _) = await serve(reply, status: status);
        final provider = FallbackFactsProvider(<FactsProvider>[
          gemini,
          _FakeFactsProvider(),
        ], log: (_) {});
        expect(provider.name, startsWith('gemini>'));
        expect((await provider.factsFor('fox')).source, 'fake watsonx');
      }
    });
  });

  group('Langflow and fallback', () {
    test('reads facts from a Langflow run response', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      String? seenKey;
      String? seenPath;
      server.listen((request) async {
        seenKey = request.headers.value('x-api-key');
        seenPath = request.uri.path;
        final body = jsonDecode(await utf8.decodeStream(request));
        final topic = (body as Map)['input_value'];
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode(<String, Object?>{
            'session_id': 's1',
            'outputs': <Object?>[
              <String, Object?>{
                'inputs': <String, Object?>{'input_value': topic},
                'outputs': <Object?>[
                  <String, Object?>{
                    'results': <String, Object?>{
                      'message': <String, Object?>{
                        'text':
                            '{"topic":"$topic","fact1":"One","fact2":"Two"}',
                      },
                    },
                  },
                ],
              },
            ],
          }),
        );
        await request.response.close();
      });

      final provider = LangflowFactsProvider(
        baseUri: Uri.parse('http://127.0.0.1:${server.port}'),
        flowId: 'voxel-facts',
        apiKey: 'sk-test',
        sourceLabel: 'Langflow + IBM watsonx.ai (ibm/granite-4-h-small)',
      );
      final facts = await provider.factsFor('red panda');

      expect(seenPath, '/api/v1/run/voxel-facts');
      expect(seenKey, 'sk-test');
      expect(facts.topic, 'red panda');
      expect(facts.facts, <String>['One', 'Two']);
      expect(facts.source, startsWith('Langflow'));
    });

    test('falls back to the next provider when the first fails', () async {
      final provider = FallbackFactsProvider(<FactsProvider>[
        _FakeFactsProvider(fail: true),
        _FakeFactsProvider(),
      ], log: (_) {});
      final facts = await provider.factsFor('fox');
      expect(facts.source, 'fake watsonx');
    });

    test('closed Langflow falls back quickly', () async {
      // Nothing listens on this port.
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = socket.port;
      await socket.close();

      final provider = FallbackFactsProvider(<FactsProvider>[
        LangflowFactsProvider(
          baseUri: Uri.parse('http://127.0.0.1:$port'),
          flowId: 'voxel-facts',
        ),
        _FakeFactsProvider(),
      ], log: (_) {});
      final facts = await provider.factsFor('fox');
      expect(facts.source, 'fake watsonx');
    });
  });
}

Request _post(String path, Map<String, Object?> body) => Request(
  'POST',
  Uri.parse('http://localhost$path'),
  body: jsonEncode(body),
);

Future<Map<String, dynamic>> _json(Response response) async =>
    jsonDecode(await response.readAsString()) as Map<String, dynamic>;

class _FakeFactsProvider implements FactsProvider {
  _FakeFactsProvider({this.gate, this.fail = false});

  final Completer<void>? gate;
  final bool fail;
  int calls = 0;

  @override
  String get name => 'fake';

  @override
  Future<LessonFacts> factsFor(String topic) async {
    calls++;
    await gate?.future;
    if (fail) throw const FactsException('watsonx quota exceeded');
    return LessonFacts(
      topic: topic,
      facts: List<String>.generate(6, (i) => 'Fact ${i + 1} about $topic'),
      source: 'fake watsonx',
    );
  }
}

class _InstantMeshyApi implements MeshyApi {
  @override
  Future<MeshyCreatedTask> createPreviewTask(String prompt) async =>
      const MeshyCreatedTask(taskId: 'preview-1');

  @override
  Future<MeshyCreatedTask> createRefineTask({
    required String previewTaskId,
    required String prompt,
  }) async => const MeshyCreatedTask(taskId: 'refine-1');

  @override
  Future<MeshyTask> getTask(String taskId) async => MeshyTask(
    id: taskId,
    status: 'SUCCEEDED',
    progress: 100,
    glbUrl: taskId == 'refine-1' ? 'https://example.com/fox.glb' : null,
  );
}
