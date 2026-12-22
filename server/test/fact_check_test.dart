import 'dart:convert';
import 'dart:io';

import 'package:genai_server/src/meshy_proxy_app.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

void main() {
  late HttpServer scorer;
  late Uri scorerUri;
  var status = 200;
  var reply = '';
  var delay = Duration.zero;
  final asked = <String>[];

  setUp(() async {
    status = 200;
    reply = '{}';
    delay = Duration.zero;
    asked.clear();
    scorer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    scorerUri = Uri.parse('http://127.0.0.1:${scorer.port}');
    scorer.listen((request) async {
      asked.add('${request.method} ${request.uri.path}');
      await Future<void>.delayed(delay);
      request.response.statusCode = status;
      request.response.write(reply);
      await request.response.close();
    });
  });
  tearDown(() => scorer.close(force: true));

  Future<(int, Map<String, dynamic>)> check(
    Uri? uri, {
    Duration? timeout,
    String method = 'POST',
  }) async {
    final app = MeshyProxyApp(
      meshyApi: MeshyHttpApi(apiKey: 'unused'),
      factCheckUri: uri,
      factCheckTimeout: timeout ?? const Duration(seconds: 5),
    );
    final response = await app.handler(
      Request(method, Uri.parse('http://localhost/api/fact-check')),
    );
    return (
      response.statusCode,
      jsonDecode(await response.readAsString()) as Map<String, dynamic>,
    );
  }

  test('passes the dummy label through unchanged', () async {
    reply = '{"dummy": true, "pass_mark": 0.7, "facts": []}';
    final (code, body) = await check(scorerUri);
    expect(code, 200);
    expect(body['dummy'], isTrue);
    expect(asked, ['POST /api/score']);
  });

  test('reads the plan before scoring', () async {
    reply = '{"dummy": true, "pass_mark": 0.7, "facts": []}';
    final (code, body) = await check(scorerUri, method: 'GET');
    expect(code, 200);
    expect(body['pass_mark'], 0.7);
    expect(asked, ['GET /api/plan']);
  });

  test('passes on the reason scoring failed', () async {
    status = 502;
    reply = '{"error": "not ready yet"}';
    final (code, body) = await check(scorerUri);
    expect(code, 502);
    expect(body['error'], 'not ready yet');
  });

  test('explains a scoring server that is not running', () async {
    await scorer.close(force: true);
    final (code, body) = await check(scorerUri);
    expect(code, 502);
    expect(body['error'], 'The scoring server is not running.');
  });

  test('explains a slow or broken scoring server', () async {
    delay = const Duration(milliseconds: 400);
    final (_, slow) = await check(
      scorerUri,
      timeout: const Duration(milliseconds: 50),
    );
    expect(slow['error'], 'The scoring server took too long.');
    delay = Duration.zero;
    reply = '<html>';
    final (_, broken) = await check(scorerUri);
    expect(broken['error'], 'The scoring server sent an unknown reply.');
  });

  test('says when fact checking is not set up', () async {
    final (code, body) = await check(null);
    expect(code, 503);
    expect(body['error'], contains('not set up'));
  });
}
