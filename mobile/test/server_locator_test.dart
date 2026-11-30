import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:genai/src/meshy_proxy_client.dart';
import 'package:genai/src/server_locator.dart';

class _FakeInterface implements NetworkInterface {
  _FakeInterface(this.name, List<String> addresses)
    : addresses = addresses.map(InternetAddress.new).toList();

  @override
  final String name;

  @override
  final List<InternetAddress> addresses;

  @override
  int get index => 0;
}

class _MemoryStore implements ServerUrlStore {
  _MemoryStore([this.url]);

  Uri? url;
  int writes = 0;

  @override
  Future<Uri?> read() async => url;

  @override
  Future<void> write(Uri url) async {
    this.url = url;
    writes++;
  }
}

/// A local HTTP server answering /healthz with [healthBody] and
/// /api/models with an empty library.
Future<HttpServer> _startServer({
  Object? healthBody = const <String, Object?>{'ok': true, 'generator': 'x'},
  int healthStatus = HttpStatus.ok,
  Duration healthDelay = Duration.zero,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final response = request.response;
    if (request.uri.path == '/healthz') {
      await Future<void>.delayed(healthDelay);
      response.statusCode = healthStatus;
      response.write(
        healthBody is String ? healthBody : jsonEncode(healthBody),
      );
    } else if (request.uri.path == '/api/models') {
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(<String, Object?>{'models': <Object?>[]}));
    } else {
      response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  });
  return server;
}

Uri _urlOf(HttpServer server) => Uri.parse('http://127.0.0.1:${server.port}');

/// A locator that only knows the candidates it is given: no beacon socket,
/// no network scan, no saved URL unless [store] has one.
ServerLocator _locator({
  List<Uri> candidates = const <Uri>[],
  ServerUrlStore? store,
  Future<bool> Function(Uri, Duration)? healthCheck,
  Duration searchInterval = const Duration(milliseconds: 50),
}) {
  return ServerLocator(
    store: store ?? _MemoryStore(),
    defaultCandidates: candidates,
    listenForBeacons: false,
    listInterfaces: () async => const <NetworkInterface>[],
    healthCheck: healthCheck,
    searchInterval: searchInterval,
    heartbeatInterval: const Duration(hours: 1),
    probeTimeout: const Duration(milliseconds: 500),
  );
}

void main() {
  group('interface filtering', () {
    test('keeps Wi-Fi, hotspot and Ethernet interfaces', () {
      for (final name in ['wlan0', 'wlan1', 'ap0', 'swlan0', 'eth0']) {
        expect(isScannableInterface(name), isTrue, reason: name);
      }
    });

    test('skips loopback, cellular and virtual interfaces', () {
      for (final name in [
        'lo',
        'rmnet_data0',
        'rmnet0',
        'ccmni1',
        'v4-rmnet_data0',
        'dummy0',
        'tun0',
        'clat4',
      ]) {
        expect(isScannableInterface(name), isFalse, reason: name);
      }
    });
  });

  group('scan addresses', () {
    test('cover the /24 of the hotspot address, gateway first', () {
      final targets = scanAddressesFor(<NetworkInterface>[
        _FakeInterface('wlan1', ['10.19.34.60']),
        _FakeInterface('rmnet_data0', ['10.120.5.7']),
        _FakeInterface('lo', ['127.0.0.1']),
      ]).map((a) => a.address).toList();

      expect(targets.first, '10.19.34.1');
      expect(targets, hasLength(253)); // .1 to .254 without the phone.
      expect(targets, contains('10.19.34.86'));
      expect(targets, contains('10.19.34.254'));
      expect(targets, isNot(contains('10.19.34.60')));
      expect(targets, isNot(contains('10.19.34.0')));
      expect(targets, isNot(contains('10.19.34.255')));
      expect(targets.where((a) => !a.startsWith('10.19.34.')), isEmpty);
      expect(targets.toSet(), hasLength(targets.length));
    });

    test('scan each network once and ignore IPv6 and link local', () {
      final targets = scanAddressesFor(<NetworkInterface>[
        _FakeInterface('wlan0', ['192.168.137.20', 'fe80::1']),
        _FakeInterface('eth0', ['192.168.137.21', '169.254.3.4']),
        _FakeInterface('wlan1', ['10.0.0.5']),
      ]).map((a) => a.address).toList();

      expect(targets, hasLength(252 + 253));
      expect(targets.first, '192.168.137.1');
      expect(targets, isNot(contains('192.168.137.20')));
      expect(targets, isNot(contains('192.168.137.21')));
      expect(targets.where((a) => a.startsWith('169.254.')), isEmpty);
      expect(targets, contains('10.0.0.1'));
    });

    test('no usable interface means nothing to scan', () {
      expect(
        scanAddressesFor(<NetworkInterface>[
          _FakeInterface('rmnet_data0', ['10.120.5.7']),
        ]),
        isEmpty,
      );
    });
  });

  group('beacon parsing', () {
    final sender = InternetAddress('10.19.34.86');

    test('reads the server URL from the sender and advertised port', () {
      final data = utf8.encode('{"service":"voxel","port":8080,"version":1}');
      expect(
        serverUrlFromBeacon(data, sender),
        Uri.parse('http://10.19.34.86:8080'),
      );
      expect(
        serverUrlFromBeacon(
          utf8.encode('{"service":"voxel","port":9000}'),
          sender,
        ),
        Uri.parse('http://10.19.34.86:9000'),
      );
    });

    test('ignores other datagrams', () {
      for (final text in [
        '{"service":"other","port":8080}',
        '{"service":"voxel","port":0}',
        '{"service":"voxel","port":70000}',
        '{"service":"voxel","port":"8080"}',
        '{"service":"voxel"}',
        '[1,2,3]',
        'not json',
      ]) {
        expect(serverUrlFromBeacon(utf8.encode(text), sender), isNull);
      }
      expect(serverUrlFromBeacon(<int>[0xff, 0xfe, 0x00], sender), isNull);
    });
  });

  group('healthz validation', () {
    test('accepts {"ok": true}', () async {
      final server = await _startServer();
      addTearDown(() => server.close(force: true));
      expect(await isVoxelServer(_urlOf(server)), isTrue);
    });

    test('rejects other answers', () async {
      final answers = <HttpServer>[
        await _startServer(healthBody: <String, Object?>{'ok': false}),
        await _startServer(healthBody: <String, Object?>{'status': 'up'}),
        await _startServer(healthBody: 'ok'),
        await _startServer(healthBody: '<html></html>'),
        await _startServer(healthStatus: HttpStatus.notFound),
      ];
      for (final server in answers) {
        addTearDown(() => server.close(force: true));
        expect(await isVoxelServer(_urlOf(server)), isFalse);
      }
    });

    test('rejects a closed port quickly', () async {
      final server = await _startServer();
      final url = _urlOf(server);
      await server.close(force: true);
      final watch = Stopwatch()..start();
      expect(await isVoxelServer(url), isFalse);
      expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
    });

    test('gives up on a slow server after the timeout', () async {
      final server = await _startServer(
        healthDelay: const Duration(seconds: 3),
      );
      addTearDown(() => server.close(force: true));
      final watch = Stopwatch()..start();
      expect(
        await isVoxelServer(
          _urlOf(server),
          timeout: const Duration(milliseconds: 300),
        ),
        isFalse,
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });

  group('candidate order', () {
    test('last URL, then localhost, then beacon senders', () async {
      final store = _MemoryStore(Uri.parse('http://10.19.34.86:8080'));
      final locator = _locator(
        store: store,
        candidates: <Uri>[Uri.parse('http://localhost:8080')],
        healthCheck: (_, _) async => false,
        searchInterval: const Duration(hours: 1),
      );
      addTearDown(locator.dispose);
      locator.start();
      await locator.searchNow();
      locator.handleBeacon(Uri.parse('http://192.168.137.1:8080'));
      locator.handleBeacon(Uri.parse('http://10.19.34.86:8080'));

      expect(locator.priorityCandidates(), <Uri>[
        Uri.parse('http://10.19.34.86:8080'),
        Uri.parse('http://localhost:8080'),
        Uri.parse('http://192.168.137.1:8080'),
      ]);
    });

    test(
      'earlier candidates win even when a later one answers first',
      () async {
        final a = Uri.parse('http://a:8080');
        final b = Uri.parse('http://b:8080');
        final locator = _locator(
          healthCheck: (uri, _) async {
            if (uri == a) {
              await Future<void>.delayed(const Duration(milliseconds: 150));
            }
            return true;
          },
        );
        addTearDown(locator.dispose);
        expect(await locator.firstHealthy(<Uri>[a, b]), a);
      },
    );

    test('a failing candidate falls through to the next', () async {
      final a = Uri.parse('http://a:8080');
      final b = Uri.parse('http://b:8080');
      final checked = <Uri>[];
      final locator = _locator(
        healthCheck: (uri, _) async {
          checked.add(uri);
          return uri == b;
        },
      );
      addTearDown(locator.dispose);
      expect(await locator.firstHealthy(<Uri>[a, b]), b);
      // Both were probed at once, not one after the other.
      expect(checked, <Uri>[a, b]);
      expect(await locator.firstHealthy(<Uri>[a]), isNull);
    });
  });

  group('locator', () {
    test('connects to a real server and saves its URL', () async {
      final server = await _startServer();
      addTearDown(() => server.close(force: true));
      final store = _MemoryStore();
      final dead = Uri.parse('http://127.0.0.1:1');
      final locator = _locator(
        store: store,
        candidates: <Uri>[dead, _urlOf(server)],
      );
      addTearDown(locator.dispose);
      expect(locator.statusText, 'Looking for the Voxel server...');

      locator.start();
      final url = await locator.waitForConnection(
        timeout: const Duration(seconds: 10),
      );
      expect(url, _urlOf(server));
      expect(locator.server.value, _urlOf(server));
      expect(store.url, _urlOf(server));
      expect(locator.statusText, 'Connected to 127.0.0.1:${server.port}');

      final models = await locator.client!.listSavedModels();
      expect(models, isEmpty);
    });

    test('tries the saved URL first on the next start', () async {
      final server = await _startServer();
      addTearDown(() => server.close(force: true));
      final checked = <Uri>[];
      final locator = _locator(
        store: _MemoryStore(_urlOf(server)),
        candidates: <Uri>[Uri.parse('http://localhost:8080')],
        healthCheck: (uri, timeout) {
          checked.add(uri);
          return isVoxelServer(uri, timeout: timeout);
        },
      );
      addTearDown(locator.dispose);
      locator.start();
      expect(await locator.waitForConnection(), _urlOf(server));
      expect(checked.first, _urlOf(server));
    });

    test('keeps searching until the server starts', () async {
      var serverUp = false;
      final url = Uri.parse('http://laptop:8080');
      final locator = _locator(
        candidates: <Uri>[url],
        healthCheck: (_, _) async => serverUp,
      );
      addTearDown(locator.dispose);
      locator.start();
      expect(
        await locator.waitForConnection(
          timeout: const Duration(milliseconds: 300),
        ),
        isNull,
      );
      serverUp = true;
      expect(
        await locator.waitForConnection(timeout: const Duration(seconds: 5)),
        url,
      );
    });

    test('rediscovers after the server stops answering', () async {
      final a = Uri.parse('http://10.19.34.86:8080');
      final b = Uri.parse('http://192.168.137.1:8080');
      var healthy = <Uri>{a};
      final locator = _locator(
        candidates: <Uri>[a, b],
        healthCheck: (uri, _) async => healthy.contains(uri),
      );
      addTearDown(locator.dispose);
      locator.start();
      expect(await locator.waitForConnection(), a);

      // A failure for another URL is ignored.
      await locator.reportFailure(b);
      expect(locator.server.value, a);

      healthy = <Uri>{b};
      final seen = <Uri?>[];
      locator.server.addListener(() => seen.add(locator.server.value));
      await locator.reportFailure(a);
      expect(
        await locator.waitForConnection(timeout: const Duration(seconds: 5)),
        b,
      );
      expect(seen, <Uri?>[null, b]);
    });

    test('one dropped health check does not disconnect', () async {
      final url = Uri.parse('http://laptop:8080');
      var failNext = false;
      final locator = _locator(
        candidates: <Uri>[url],
        healthCheck: (_, _) async {
          if (failNext) {
            failNext = false;
            return false;
          }
          return true;
        },
      );
      addTearDown(locator.dispose);
      locator.start();
      expect(await locator.waitForConnection(), url);
      failNext = true;
      await locator.reportFailure(url);
      expect(locator.server.value, url);
    });

    test('a failed request makes the client find the server again', () async {
      final server = await _startServer();
      final url = _urlOf(server);
      final locator = _locator(candidates: <Uri>[url]);
      addTearDown(locator.dispose);
      locator.start();
      expect(await locator.waitForConnection(), url);

      await server.close(force: true);
      await expectLater(
        locator.client!.listSavedModels(),
        throwsA(isA<SocketException>()),
      );
      // The locator checks the server, finds it gone and searches again.
      final lost = Completer<void>();
      void listener() {
        if (locator.server.value == null && !lost.isCompleted) {
          lost.complete();
        }
      }

      locator.server.addListener(listener);
      listener();
      await lost.future.timeout(const Duration(seconds: 10));
      locator.server.removeListener(listener);
      expect(locator.statusText, 'Looking for the Voxel server...');
    });

    test(
      'requests while no server is found fail with a clear message',
      () async {
        final locator = _locator(healthCheck: (_, _) async => false);
        addTearDown(locator.dispose);
        locator.start();
        await expectLater(
          locator.client!.listSavedModels(),
          throwsA(isA<ServerNotFoundException>()),
        );
      },
    );

    test('finds a server through its beacon', () async {
      final server = await _startServer();
      addTearDown(() => server.close(force: true));
      // A free UDP port for the beacon.
      final probe = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      final beaconPort = probe.port;
      probe.close();

      final locator = ServerLocator(
        store: _MemoryStore(),
        defaultCandidates: const <Uri>[],
        beaconPort: beaconPort,
        listInterfaces: () async => const <NetworkInterface>[],
        searchInterval: const Duration(milliseconds: 100),
        heartbeatInterval: const Duration(hours: 1),
      );
      addTearDown(locator.dispose);
      locator.start();

      final sender = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(sender.close);
      final payload = utf8.encode(
        jsonEncode(<String, Object?>{
          'service': 'voxel',
          'port': server.port,
          'version': 1,
        }),
      );
      final timer = Timer.periodic(
        const Duration(milliseconds: 100),
        (_) => sender.send(payload, InternetAddress.loopbackIPv4, beaconPort),
      );
      addTearDown(timer.cancel);

      expect(
        await locator.waitForConnection(timeout: const Duration(seconds: 5)),
        _urlOf(server),
      );
    });

    test('a build time URL is used as is', () async {
      final fixed = Uri.parse('http://10.0.0.9:8080');
      final locator = ServerLocator(
        fixedUrl: fixed,
        store: _MemoryStore(),
        listenForBeacons: false,
        healthCheck: (_, _) async => fail('no discovery with a fixed URL'),
      );
      addTearDown(locator.dispose);
      locator.start();
      expect(locator.server.value, fixed);
      expect(locator.isFixed, isTrue);
      expect(locator.client!.baseUri, fixed);
      expect(await locator.searchNow(), fixed);
      await locator.reportFailure(fixed);
      expect(locator.server.value, fixed);
    });
  });

  group('network scan', () {
    test('finds the server among the scanned hosts', () async {
      final server = await _startServer();
      addTearDown(() => server.close(force: true));
      final locator = ServerLocator(
        store: _MemoryStore(),
        listenForBeacons: false,
        serverPort: server.port,
      );
      addTearDown(locator.dispose);
      expect(
        await locator.scanAddresses(<InternetAddress>[
          InternetAddress('127.0.0.2'),
          InternetAddress('127.0.0.1'),
          InternetAddress('127.0.0.3'),
        ]),
        _urlOf(server),
      );
    });

    test('skips an open port that is not a Voxel server', () async {
      final server = await _startServer(healthStatus: HttpStatus.notFound);
      addTearDown(() => server.close(force: true));
      final locator = ServerLocator(
        store: _MemoryStore(),
        listenForBeacons: false,
        serverPort: server.port,
      );
      addTearDown(locator.dispose);
      expect(
        await locator.scanAddresses(<InternetAddress>[
          InternetAddress('127.0.0.1'),
        ]),
        isNull,
      );
    });

    test('a full /24 of dead hosts finishes in a few seconds', () async {
      // A port with nothing listening.
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close();
      final locator = ServerLocator(
        store: _MemoryStore(),
        listenForBeacons: false,
        serverPort: port,
      );
      addTearDown(locator.dispose);
      final targets = <InternetAddress>[
        for (var host = 1; host < 255; host++) InternetAddress('127.0.0.$host'),
      ];
      final watch = Stopwatch()..start();
      expect(await locator.scanAddresses(targets), isNull);
      expect(watch.elapsed, lessThan(const Duration(seconds: 8)));
    });
  });

  group('FileServerUrlStore', () {
    late Directory directory;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('voxel_locator');
    });

    tearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    test('remembers the last working URL', () async {
      final store = FileServerUrlStore(directory: () async => directory);
      expect(await store.read(), isNull);
      await store.write(Uri.parse('http://10.19.34.86:8080'));
      expect(
        await FileServerUrlStore(directory: () async => directory).read(),
        Uri.parse('http://10.19.34.86:8080'),
      );
    });

    test('ignores a damaged file', () async {
      await File(
        '${directory.path}${Platform.pathSeparator}'
        '${FileServerUrlStore.fileName}',
      ).writeAsString('not a url');
      final store = FileServerUrlStore(directory: () async => directory);
      expect(await store.read(), isNull);
    });
  });

  test('connection errors are told apart from server answers', () {
    expect(isConnectionError(const SocketException('refused')), isTrue);
    expect(isConnectionError(TimeoutException('slow')), isTrue);
    expect(isConnectionError(const HttpException('closed')), isTrue);
    expect(isConnectionError(const MeshyProxyException('bad')), isFalse);
    expect(isConnectionError(const ServerNotFoundException()), isFalse);
  });
}
