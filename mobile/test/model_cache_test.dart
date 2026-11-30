import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:genai/src/meshy_proxy_client.dart';
import 'package:genai/src/model_cache.dart';

/// Smallest byte string that starts like a GLB.
List<int> _glbBytes(int extra) => <int>[
  ...ascii.encode('glTF'),
  ...List<int>.filled(extra, 7),
];

SavedModel _saved(
  String id, {
  required String baseUrl,
  String? prompt,
  List<String> facts = const <String>[],
  String? createdAt,
}) => SavedModel(
  id: id,
  prompt: prompt ?? 'model $id',
  glbUrl: '$baseUrl/models/$id.glb',
  facts: facts,
  factsSource: facts.isEmpty ? null : 'IBM watsonx.ai',
  createdAt: createdAt,
);

void main() {
  late Directory root;
  late ModelCache cache;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('voxel_cache_test');
    cache = ModelCache(
      directory: () async => Directory('${root.path}/voxel_models'),
      connectTimeout: const Duration(seconds: 2),
      responseTimeout: const Duration(seconds: 2),
      idleTimeout: const Duration(seconds: 1),
    );
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  File inCache(String name) => File('${root.path}/voxel_models/$name');

  test('index round trips through index.json', () async {
    const entries = <CachedModel>[
      CachedModel(
        id: 'a1',
        prompt: 'a red panda',
        fileName: 'a1.glb',
        facts: <String>['One.', 'Two.'],
        factsSource: 'Langflow + IBM watsonx.ai',
        createdAt: '2026-11-30T01:15:56.668381Z',
        sourceUrl: 'http://localhost:8080/models/a1.glb',
      ),
      CachedModel(id: 'b2', prompt: 'a mainframe', fileName: 'b2.glb'),
    ];
    await cache.writeIndex(entries);

    expect(await inCache('index.json').exists(), isTrue);
    expect(await inCache('index.json.tmp').exists(), isFalse);
    final read = await cache.readIndex();
    expect(read, hasLength(2));
    expect(read[0].sameAs(entries[0]), isTrue);
    expect(read[1].sameAs(entries[1]), isTrue);
    expect(read[0].facts, <String>['One.', 'Two.']);

    // Overwriting an existing index works too.
    await cache.writeIndex(entries.sublist(1));
    expect((await cache.readIndex()).single.id, 'b2');
  });

  test('a corrupt index reads as empty', () async {
    await cache.writeIndex(const <CachedModel>[]);
    await inCache('index.json').writeAsString('{not json');
    expect(await cache.readIndex(), isEmpty);
    expect(await cache.offlineModels(), isEmpty);
  });

  test('index entries cannot point outside the cache folder', () {
    expect(
      CachedModel.fromJson(<String, Object?>{
        'id': 'x',
        'prompt': 'x',
        'fileName': '../../evil.glb',
      }),
      isNull,
    );
    expect(CachedModel.fileNameFor('a/b\\c..d'), 'a_b_c__d.glb');
  });

  test('merge updates cached facts and keeps models the server dropped', () {
    const cached = <CachedModel>[
      CachedModel(
        id: 'a',
        prompt: 'old prompt',
        fileName: 'a.glb',
        facts: <String>['Old fact.'],
      ),
      CachedModel(
        id: 'gone',
        prompt: 'removed on server',
        fileName: 'gone.glb',
        facts: <String>['Kept.'],
      ),
      CachedModel(
        id: 'b',
        prompt: 'b',
        fileName: 'b.glb',
        facts: <String>['Cached fact.'],
      ),
    ];
    final server = <SavedModel>[
      _saved(
        'a',
        baseUrl: 'http://s',
        prompt: 'new prompt',
        facts: const <String>['New fact.'],
      ),
      // No facts on the server: keep the cached ones.
      _saved('b', baseUrl: 'http://s'),
      // Not cached yet: not added until its GLB is downloaded.
      _saved('new', baseUrl: 'http://s'),
    ];

    final merged = mergeServerMetadata(cached, server);
    expect(merged.map((e) => e.id), <String>['a', 'gone', 'b']);
    expect(merged[0].prompt, 'new prompt');
    expect(merged[0].facts, <String>['New fact.']);
    expect(merged[0].sourceUrl, 'http://s/models/a.glb');
    expect(merged[1].facts, <String>['Kept.']);
    expect(merged[2].facts, <String>['Cached fact.']);
  });

  group('with a local server', () {
    late HttpServer server;
    late String baseUrl;
    final served = <String, List<int>>{};
    final requests = <String>[];

    setUp(() async {
      served.clear();
      requests.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://${server.address.address}:${server.port}';
      server.listen((request) async {
        requests.add(request.uri.path);
        final id = request.uri.pathSegments.last.replaceAll('.glb', '');
        final bytes = served[id];
        if (bytes == null) {
          request.response.statusCode = HttpStatus.notFound;
        } else if (id == 'truncated') {
          // Promise more bytes than are sent, then hang up.
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          socket.add(
            ascii.encode(
              'HTTP/1.1 200 OK\r\n'
              'Content-Length: ${bytes.length + 100}\r\n\r\n',
            ),
          );
          socket.add(bytes);
          await socket.flush();
          socket.destroy();
          return;
        } else {
          request.response.contentLength = bytes.length;
          request.response.add(bytes);
        }
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('download writes a temp file and renames it when complete', () async {
      served['m1'] = _glbBytes(5000);
      final target = inCache('m1.glb');
      await target.parent.create(recursive: true);

      await cache.download(Uri.parse('$baseUrl/models/m1.glb'), target);

      expect(await target.readAsBytes(), served['m1']);
      expect(await File('${target.path}.part').exists(), isFalse);
    });

    test('partial or invalid downloads never count as cached', () async {
      await inCache('x').parent.create(recursive: true);

      served['truncated'] = _glbBytes(5000);
      final truncated = inCache('truncated.glb');
      await expectLater(
        cache.download(Uri.parse('$baseUrl/models/truncated.glb'), truncated),
        throwsA(anything),
      );
      expect(await truncated.exists(), isFalse);
      expect(await File('${truncated.path}.part').exists(), isFalse);

      served['html'] = utf8.encode('<html>not a model</html>');
      final html = inCache('html.glb');
      await expectLater(
        cache.download(Uri.parse('$baseUrl/models/html.glb'), html),
        throwsA(isA<FormatException>()),
      );
      expect(await html.exists(), isFalse);

      final missing = inCache('missing.glb');
      await expectLater(
        cache.download(Uri.parse('$baseUrl/models/missing.glb'), missing),
        throwsA(isA<HttpException>()),
      );
      expect(await missing.exists(), isFalse);
    });

    test('sync downloads missing models and lists them offline', () async {
      served['old'] = _glbBytes(10);
      served['new'] = _glbBytes(20);
      final models = <SavedModel>[
        _saved(
          'new',
          baseUrl: baseUrl,
          facts: const <String>['F1', 'F2', 'F3', 'F4', 'F5', 'F6'],
          createdAt: '2026-11-30T01:00:00Z',
        ),
        _saved('old', baseUrl: baseUrl, createdAt: '2026-11-29T01:00:00Z'),
        // Fails to download: skipped, the others still cache.
        _saved('broken', baseUrl: baseUrl),
      ];
      final cachedIds = <String>[];

      await cache.sync(models, onCached: (m) => cachedIds.add(m.id));

      expect(cachedIds, <String>['new', 'old']);
      expect(await inCache('new.glb').readAsBytes(), served['new']);
      final offline = await cache.offlineModels();
      expect(offline.map((m) => m.id), <String>['new', 'old']);
      expect(offline.first.facts, hasLength(6));
      expect(offline.first.factsSource, 'IBM watsonx.ai');
      expect(offline.first.glbUrl, '$baseUrl/models/new.glb');
      final localUri = Uri.parse(offline.first.localFileUri!);
      expect(localUri.scheme, 'file');
      expect(await File.fromUri(localUri).readAsBytes(), served['new']);
      expect(offline.first.placementUrl, offline.first.localFileUri);

      // A second sync only refreshes facts; nothing is downloaded again.
      requests.clear();
      await cache.sync(<SavedModel>[
        _saved(
          'new',
          baseUrl: baseUrl,
          facts: const <String>['Updated fact.'],
          createdAt: '2026-11-30T01:00:00Z',
        ),
      ]);
      expect(requests, isEmpty);
      final updated = await cache.offlineModels();
      // 'old' is kept although the server no longer lists it.
      expect(updated.map((m) => m.id), <String>['new', 'old']);
      expect(updated.first.facts, <String>['Updated fact.']);

      // The server list gets the phone copies attached.
      final withCopies = await cache.withLocalCopies(<SavedModel>[
        _saved('new', baseUrl: baseUrl),
        _saved('other', baseUrl: baseUrl),
      ]);
      expect(withCopies[0].localFileUri, offline.first.localFileUri);
      expect(withCopies[1].localFileUri, isNull);
      expect(withCopies[1].placementUrl, '$baseUrl/models/other.glb');
      expect(await cache.localFileUriFor('old'), isNotNull);
      expect(await cache.localFileUriFor('other'), isNull);
    });

    test(
      'a deleted GLB drops out of the offline list and downloads again',
      () async {
        served['m'] = _glbBytes(10);
        final models = <SavedModel>[_saved('m', baseUrl: baseUrl)];
        await cache.sync(models);
        await inCache('m.glb').delete();
        expect(await cache.offlineModels(), isEmpty);

        await cache.sync(models);
        expect((await cache.offlineModels()).single.id, 'm');
      },
    );
  });

  test('an unavailable cache folder never throws', () async {
    final broken = ModelCache(
      directory: () async => throw const FileSystemException('no folder'),
    );
    expect(await broken.offlineModels(), isEmpty);
    expect(await broken.localFileUriFor('a'), isNull);
    final models = <SavedModel>[_saved('a', baseUrl: 'http://x')];
    expect(await broken.withLocalCopies(models), same(models));
    await broken.sync(models);
  });
}
