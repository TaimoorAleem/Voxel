import 'dart:convert';
import 'dart:io';

import 'package:genai_server/src/meshy_proxy_app.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

void main() {
  group('fal.ai in the proxy', () {
    test('runs a fal request to a completed job with the GLB', () async {
      final fal = _FakeFalApi(<FalQueueStatus>[
        const FalQueueStatus(status: 'IN_QUEUE', queuePosition: 1),
        const FalQueueStatus(status: 'IN_PROGRESS'),
        const FalQueueStatus(status: 'COMPLETED'),
      ]);
      final app = MeshyProxyApp(falApi: fal, pollInterval: Duration.zero);

      final job = await _generate(app, 'a red panda');

      expect(job['status'], 'completed');
      expect(job['glbUrl'], 'https://fal.media/model.glb');
      expect(job['thumbnailUrl'], 'https://fal.media/preview.png');
      expect(job['progress'], 100.0);
      expect(job['meshyStatus'], 'COMPLETED');
      expect(job['error'], isNull);
      expect(fal.prompts, <String>['a red panda']);
    });

    test('a failed fal request becomes a job error', () async {
      final fal = _FakeFalApi(<FalQueueStatus>[
        const FalQueueStatus(
          status: 'COMPLETED',
          error: 'Content flagged by the safety checker.',
        ),
      ]);
      final app = MeshyProxyApp(falApi: fal, pollInterval: Duration.zero);

      final job = await _generate(app, 'something');

      expect(job['status'], 'error');
      expect(job['error'], 'Content flagged by the safety checker.');
      expect(fal.resultCalls, 0);
    });

    test('healthz names the fal model', () async {
      final app = MeshyProxyApp(falApi: _FakeFalApi(const <FalQueueStatus>[]));
      final response = await app.handler(
        Request('GET', Uri.parse('http://localhost/healthz')),
      );
      final body = jsonDecode(await response.readAsString());
      expect(body['generator'], 'fal:meshy/v7.1/text-to-3d');
    });

    test('estimated progress eases up and never reaches 100%', () {
      const typical = Duration(seconds: 150);
      expect(falProgressFraction(Duration.zero, typical), 0);
      final early = falProgressFraction(const Duration(seconds: 20), typical);
      final atTypical = falProgressFraction(typical, typical);
      final late = falProgressFraction(const Duration(minutes: 30), typical);
      expect(early, greaterThan(0));
      expect(atTypical, greaterThan(early));
      expect(atTypical, closeTo(0.9, 0.02));
      expect(late, 0.97);
    });
  });

  group('fal.ai results', () {
    test('reads Meshy on fal model_glb and thumbnail', () {
      final result = FalModelResult.fromJson(<String, dynamic>{
        'model_glb': <String, dynamic>{'url': 'https://fal.media/a.glb'},
        'thumbnail': <String, dynamic>{'url': 'https://fal.media/a.png'},
        'model_urls': <String, dynamic>{
          'glb': <String, dynamic>{'url': 'https://fal.media/other.glb'},
        },
      });
      expect(result.glbUrl, 'https://fal.media/a.glb');
      expect(result.thumbnailUrl, 'https://fal.media/a.png');
    });

    test('falls back to model_urls.glb and then any .glb URL', () {
      expect(
        FalModelResult.fromJson(<String, dynamic>{
          'model_urls': <String, dynamic>{
            'glb': <String, dynamic>{'url': 'https://fal.media/b.glb'},
          },
        }).glbUrl,
        'https://fal.media/b.glb',
      );
      expect(
        FalModelResult.fromJson(<String, dynamic>{
          'outputs': <Object?>[
            <String, dynamic>{'url': 'https://fal.media/c.obj'},
            <String, dynamic>{'url': 'https://fal.media/c.glb'},
          ],
        }).glbUrl,
        'https://fal.media/c.glb',
      );
    });

    test('a result without a GLB is a clear error', () {
      expect(
        () => FalModelResult.fromJson(<String, dynamic>{
          'model_obj': <String, dynamic>{'url': 'https://fal.media/d.obj'},
        }),
        throwsA(isA<FalException>()),
      );
    });

    test('reads fal validation errors', () {
      expect(
        FalHttpApi.errorMessageFrom(<String, dynamic>{
          'detail': <Object?>[
            <String, dynamic>{'msg': 'prompt is too long'},
          ],
        }),
        'prompt is too long',
      );
      expect(
        FalHttpApi.errorMessageFrom(<String, dynamic>{'detail': 'No credit'}),
        'No credit',
      );
    });
  });

  group('FalHttpApi over HTTP', () {
    late HttpServer server;
    late List<String> seen;
    late Map<String, dynamic> submittedBody;
    late String base;

    setUp(() async {
      seen = <String>[];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((request) async {
        seen.add(
          '${request.method} ${request.uri.path} '
          '${request.headers.value(HttpHeaders.authorizationHeader)}',
        );
        final body = await utf8.decoder.bind(request).join();
        Object reply;
        if (request.method == 'POST') {
          submittedBody = jsonDecode(body) as Map<String, dynamic>;
          reply = <String, Object?>{
            'request_id': 'req-1',
            'status_url': '$base/meshy/requests/req-1/status',
            'response_url': '$base/meshy/requests/req-1',
            'queue_position': 0,
          };
        } else if (request.uri.path.endsWith('/status')) {
          reply = <String, Object?>{'status': 'COMPLETED'};
        } else {
          reply = <String, Object?>{
            'model_glb': <String, Object?>{'url': 'https://fal.media/m.glb'},
          };
        }
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(reply));
        await request.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    test('submits to the model path and follows the returned URLs', () async {
      final api = FalHttpApi(
        apiKey: 'test-key',
        queueBaseUri: Uri.parse('$base/'),
      );

      final queued = await api.submit('a stone fox');
      final status = await api.status(queued);
      final result = await api.result(queued);

      expect(seen, <String>[
        'POST /meshy/v7.1/text-to-3d Key test-key',
        'GET /meshy/requests/req-1/status Key test-key',
        'GET /meshy/requests/req-1 Key test-key',
      ]);
      expect(submittedBody['prompt'], 'a stone fox');
      expect(submittedBody['mode'], 'full');
      expect(submittedBody['enable_pbr'], isTrue);
      expect(status.isCompleted, isTrue);
      expect(result.glbUrl, 'https://fal.media/m.glb');
    });

    test('Tripo gets a face limit and its result parses', () {
      final api = FalHttpApi(apiKey: 'k', model: 'tripo3d/h3.1/text-to-3d');
      expect(api.inputFor('a heart'), <String, Object?>{
        'prompt': 'a heart',
        'face_limit': 30000,
      });
      // Shape of a real tripo3d/h3.1 result.
      final result = FalModelResult.fromJson(<String, dynamic>{
        'model_mesh': <String, dynamic>{'url': 'https://fal.media/t.glb'},
        'model_urls': <String, dynamic>{
          'glb': <String, dynamic>{'url': 'https://fal.media/t.glb'},
          'pbr_model': <String, dynamic>{'url': 'https://fal.media/t.glb'},
        },
        'rendered_image': <String, dynamic>{'url': 'https://fal.media/p.png'},
        'task_id': 'x',
      });
      expect(result.glbUrl, 'https://fal.media/t.glb');
      expect(result.thumbnailUrl, 'https://fal.media/p.png');
    });

    test('other fal models get only the prompt', () {
      final api = FalHttpApi(
        apiKey: 'k',
        model: 'fal-ai/hunyuan-3d/v3.1/pro/text-to-3d',
      );
      expect(api.inputFor('a fox'), <String, Object?>{'prompt': 'a fox'});
    });
  });
}

Future<Map<String, dynamic>> _generate(MeshyProxyApp app, String prompt) async {
  final created = await app.handler(
    Request(
      'POST',
      Uri.parse('http://localhost/api/meshy/generate'),
      body: jsonEncode(<String, Object?>{'prompt': prompt}),
    ),
  );
  expect(created.statusCode, 202);
  final jobId =
      (jsonDecode(await created.readAsString()) as Map<String, dynamic>)['jobId']
          as String;
  await app.waitForJob(jobId);
  final response = await app.handler(
    Request('GET', Uri.parse('http://localhost/api/meshy/generate/$jobId')),
  );
  return jsonDecode(await response.readAsString()) as Map<String, dynamic>;
}

class _FakeFalApi implements FalApi {
  _FakeFalApi(this._statuses);

  final List<FalQueueStatus> _statuses;
  final List<String> prompts = <String>[];
  int resultCalls = 0;
  int _next = 0;

  @override
  String get model => kDefaultFalModel;

  @override
  Future<FalQueuedRequest> submit(String prompt) async {
    prompts.add(prompt);
    return FalQueuedRequest(
      requestId: 'req-1',
      statusUrl: Uri.parse('https://queue.fal.run/meshy/requests/req-1/status'),
      responseUrl: Uri.parse('https://queue.fal.run/meshy/requests/req-1'),
    );
  }

  @override
  Future<FalQueueStatus> status(FalQueuedRequest request) async {
    final status = _statuses[_next];
    if (_next < _statuses.length - 1) _next++;
    return status;
  }

  @override
  Future<FalModelResult> result(FalQueuedRequest request) async {
    resultCalls++;
    return const FalModelResult(
      glbUrl: 'https://fal.media/model.glb',
      thumbnailUrl: 'https://fal.media/preview.png',
    );
  }
}
