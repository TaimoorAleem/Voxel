import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'meshy_proxy_client.dart';

/// HTTP port the Voxel server listens on by default.
const int kVoxelServerPort = 8080;

/// UDP port of the server's discovery beacon. Must match
/// `kDefaultBeaconPort` in server/lib/src/discovery_beacon.dart.
const int kVoxelBeaconPort = 48080;

/// Interface name prefixes that are never the laptop's network: cellular
/// data, its IPv4 translation (clat), VPN tunnels and virtual devices.
const List<String> kSkippedInterfacePrefixes = <String>[
  'rmnet',
  'r_rmnet',
  'ccmni',
  'v4-',
  'clat',
  'dummy',
  'tun',
  'ifb',
  'ip6tnl',
  'sit',
  'pdp',
  'wwan',
  'seth',
];

/// True if [name] may be a Wi-Fi, hotspot, USB or Ethernet interface worth
/// scanning for the server.
bool isScannableInterface(String name) {
  final lower = name.toLowerCase();
  if (lower == 'lo' || lower.startsWith('lo:')) return false;
  return !kSkippedInterfacePrefixes.any(lower.startsWith);
}

/// The addresses to scan for the server: every host of the /24 network of
/// each usable IPv4 address of this phone (Dart does not expose the prefix
/// length), without the phone's own addresses. The .1 host of each network
/// comes first since it is the usual gateway or hotspot laptop
/// (Windows Mobile Hotspot is 192.168.137.1).
List<InternetAddress> scanAddressesFor(
  List<NetworkInterface> interfaces, {
  int maxNetworks = 4,
}) {
  final own = <String>{};
  final networks = <String>[];
  for (final interface in interfaces) {
    if (!isScannableInterface(interface.name)) continue;
    for (final address in interface.addresses) {
      if (address.type != InternetAddressType.IPv4) continue;
      if (address.isLoopback || address.isLinkLocal) continue;
      final bytes = address.rawAddress;
      own.add(address.address);
      final prefix = '${bytes[0]}.${bytes[1]}.${bytes[2]}';
      if (!networks.contains(prefix)) networks.add(prefix);
    }
  }
  final result = <InternetAddress>[];
  for (final prefix in networks.take(maxNetworks)) {
    for (final host in <int>[1, for (var h = 2; h < 255; h++) h]) {
      final address = '$prefix.$host';
      if (own.contains(address)) continue;
      result.add(InternetAddress(address));
    }
  }
  return result;
}

/// The server URL a beacon datagram advertises, or null if it is not a
/// Voxel beacon: `{"service":"voxel","port":8080,"version":1}` from
/// [sender].
Uri? serverUrlFromBeacon(List<int> data, InternetAddress sender) {
  if (data.length > 2048) return null;
  try {
    final json = jsonDecode(utf8.decode(data));
    if (json is! Map || json['service'] != 'voxel') return null;
    final port = json['port'];
    if (port is! int || port <= 0 || port > 65535) return null;
    if (sender.type != InternetAddressType.IPv4) return null;
    return Uri(scheme: 'http', host: sender.address, port: port);
  } catch (_) {
    return null;
  }
}

/// True if [baseUri] answers `GET /healthz` with JSON `{"ok": true, ...}`
/// within [timeout]. Never throws.
Future<bool> isVoxelServer(
  Uri baseUri, {
  Duration timeout = const Duration(milliseconds: 1500),
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final uri = baseUri.replace(
      pathSegments: <String>[
        ...baseUri.pathSegments.where((segment) => segment.isNotEmpty),
        'healthz',
      ],
    );
    final ok = await () async {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) return false;
      final json = jsonDecode(body);
      return json is Map && json['ok'] == true;
    }().timeout(timeout);
    return ok;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

/// No Voxel server was found in time for a request.
class ServerNotFoundException extends MeshyProxyException {
  const ServerNotFoundException()
    : super(
        "Can't find the Voxel server on this network. Start it on the "
        'laptop and keep both devices on the same Wi-Fi or hotspot.',
      );
}

/// Where the last working server URL is kept between app runs.
abstract class ServerUrlStore {
  Future<Uri?> read();
  Future<void> write(Uri url);
}

/// Keeps the last working server URL in a small file in the app documents
/// folder.
class FileServerUrlStore implements ServerUrlStore {
  FileServerUrlStore({Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationDocumentsDirectory;

  static const fileName = 'voxel_server_url.txt';

  final Future<Directory> Function() _directory;

  Future<File> _file() async =>
      File('${(await _directory()).path}${Platform.pathSeparator}$fileName');

  @override
  Future<Uri?> read() async {
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      final uri = Uri.tryParse((await file.readAsString()).trim());
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        return null;
      }
      return uri;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(Uri url) async {
    try {
      await (await _file()).writeAsString(url.toString(), flush: true);
    } catch (_) {
      // Only a speed up for the next start; ignore.
    }
  }
}

/// Finds the Voxel server on the local network and owns its URL for the
/// whole app.
///
/// With `--dart-define=MESHY_PROXY_BASE_URL=...` that URL is used as is.
/// Otherwise each search round probes, all at once, the last working URL,
/// `http://localhost:8080` (adb reverse) and servers heard through the UDP
/// beacon, and takes the first in that order whose `/healthz` answers
/// `{"ok": true}`. If none does, it scans the /24 network of each of the
/// phone's Wi-Fi or hotspot addresses on port 8080. Beacons are also
/// handled as they arrive, so a server that starts is found within a few
/// seconds. Rounds repeat every [searchInterval] until a server is found.
/// Once connected, the server is checked every [heartbeatInterval] and on
/// request failures, and searched for again if it stopped answering.
class ServerLocator {
  ServerLocator({
    Uri? fixedUrl,
    this.configurationError,
    ServerUrlStore? store,
    this.serverPort = kVoxelServerPort,
    this.beaconPort = kVoxelBeaconPort,
    List<Uri>? defaultCandidates,
    this.searchInterval = const Duration(seconds: 3),
    this.heartbeatInterval = const Duration(seconds: 15),
    this.probeTimeout = const Duration(milliseconds: 1500),
    this.scanConnectTimeout = const Duration(milliseconds: 400),
    this.scanConcurrency = 32,
    this.listenForBeacons = true,
    Future<List<NetworkInterface>> Function()? listInterfaces,
    Future<bool> Function(Uri baseUri, Duration timeout)? healthCheck,
  }) : _fixedUrl = fixedUrl,
       _store = store ?? FileServerUrlStore(),
       _defaultCandidates =
           defaultCandidates ??
           <Uri>[Uri.parse('http://localhost:$kVoxelServerPort')],
       _listInterfaces = listInterfaces ?? _listIPv4Interfaces,
       _healthCheck =
           healthCheck ??
           ((uri, timeout) => isVoxelServer(uri, timeout: timeout)),
       _server = ValueNotifier<Uri?>(fixedUrl);

  /// Uses MESHY_PROXY_BASE_URL when it was given at build time, otherwise
  /// discovers the server.
  factory ServerLocator.fromEnvironment() {
    const rawValue = String.fromEnvironment('MESHY_PROXY_BASE_URL');
    if (rawValue.trim().isEmpty) return ServerLocator();
    final configuration = MeshyProxyConfiguration.fromRawValue(rawValue);
    return ServerLocator(
      fixedUrl: configuration.client?.baseUri,
      configurationError: configuration.error,
    );
  }

  /// The app wide locator. [start] is called from main().
  static final ServerLocator instance = ServerLocator.fromEnvironment();

  final Uri? _fixedUrl;

  /// Set when MESHY_PROXY_BASE_URL was given but is not a valid URL.
  final String? configurationError;
  final ServerUrlStore _store;
  final int serverPort;
  final int beaconPort;
  final List<Uri> _defaultCandidates;
  final Duration searchInterval;
  final Duration heartbeatInterval;
  final Duration probeTimeout;
  final Duration scanConnectTimeout;
  final int scanConcurrency;
  final bool listenForBeacons;
  final Future<List<NetworkInterface>> Function() _listInterfaces;
  final Future<bool> Function(Uri baseUri, Duration timeout) _healthCheck;
  final ValueNotifier<Uri?> _server;

  /// Beacon URLs heard recently, with when.
  final Map<Uri, DateTime> _beaconUrls = <Uri, DateTime>{};
  final Set<Uri> _beaconProbes = <Uri>{};

  RawDatagramSocket? _beaconSocket;
  bool _bindingBeacon = false;
  Uri? _lastUrl;
  Future<void>? _lastUrlLoaded;
  Future<Uri?>? _round;
  Future<void>? _verifying;
  Timer? _searchTimer;
  Timer? _heartbeat;
  bool _started = false;
  bool _disposed = false;
  MeshyProxyClient? _client;

  /// The server in use, or null while searching.
  ValueListenable<Uri?> get server => _server;

  /// True when the URL came from MESHY_PROXY_BASE_URL.
  bool get isFixed => _fixedUrl != null;

  bool get isConnected => _server.value != null;

  /// One client for the whole app that always talks to the current server
  /// (waiting briefly for one while searching). Null only when
  /// MESHY_PROXY_BASE_URL is invalid.
  MeshyProxyClient? get client {
    if (configurationError != null) return null;
    final fixed = _fixedUrl;
    if (fixed != null) return _client ??= MeshyProxyClient(baseUri: fixed);
    return _client ??= MeshyProxyClient(
      baseUri:
          _server.value ??
          _lastUrl ??
          (_defaultCandidates.isEmpty
              ? Uri.parse(kDefaultProxyBaseUrl)
              : _defaultCandidates.first),
      resolveBaseUri: _resolveForRequest,
      onConnectionError: (baseUri, _) => unawaited(reportFailure(baseUri)),
    );
  }

  /// Short status for the UI.
  String get statusText {
    final url = _server.value;
    if (url == null) return 'Looking for the Voxel server...';
    final host = url.hasPort && url.port != kVoxelServerPort
        ? '${url.host}:${url.port}'
        : url.host;
    return isFixed ? 'Server: $host' : 'Connected to $host';
  }

  Future<Uri> _resolveForRequest() async {
    final url = await waitForConnection(timeout: const Duration(seconds: 4));
    if (url == null) throw const ServerNotFoundException();
    return url;
  }

  /// Starts searching in the background. Safe to call more than once.
  void start() {
    if (_started || _disposed || isFixed || configurationError != null) {
      return;
    }
    _started = true;
    _lastUrlLoaded = _store.read().then((url) => _lastUrl = url);
    if (listenForBeacons) unawaited(_bindBeacon());
    unawaited(searchNow());
  }

  /// Runs a search round now, or joins the one already running. Returns the
  /// server found, if any.
  Future<Uri?> searchNow() {
    if (_disposed || isFixed) return Future<Uri?>.value(_server.value);
    if (_server.value != null) return Future<Uri?>.value(_server.value);
    final running = _round;
    if (running != null) return running;
    _searchTimer?.cancel();
    final round = _runRound();
    _round = round;
    return round.whenComplete(() {
      _round = null;
      _scheduleSearch();
    });
  }

  /// The server, waiting up to [timeout] for one to be found.
  Future<Uri?> waitForConnection({
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final current = _server.value;
    if (current != null || _disposed) return current;
    if (_started) unawaited(searchNow());
    final completer = Completer<Uri?>();
    void listener() {
      final url = _server.value;
      if (url != null && !completer.isCompleted) completer.complete(url);
    }

    _server.addListener(listener);
    try {
      return await completer.future.timeout(timeout, onTimeout: () => null);
    } finally {
      _server.removeListener(listener);
    }
  }

  /// A request to [baseUri] could not reach it. Checks the server and, if
  /// it is gone, starts searching again.
  Future<void> reportFailure(Uri baseUri) {
    if (isFixed || _disposed || _server.value != baseUri) {
      return Future<void>.value();
    }
    return _verifying ??= _verifyCurrent().whenComplete(
      () => _verifying = null,
    );
  }

  Future<void> _verifyCurrent() async {
    final url = _server.value;
    if (url == null) return;
    // Two tries, so one dropped packet does not disconnect.
    for (var attempt = 0; attempt < 2; attempt++) {
      if (await _healthCheck(url, probeTimeout)) return;
      if (_disposed || _server.value != url) return;
    }
    debugPrint('[locator] lost the Voxel server at $url');
    _heartbeat?.cancel();
    _heartbeat = null;
    _server.value = null;
    if (_started) unawaited(searchNow());
  }

  /// The URLs probed first in each round, in priority order.
  @visibleForTesting
  List<Uri> priorityCandidates() {
    final now = DateTime.now();
    _beaconUrls.removeWhere(
      (_, seen) => now.difference(seen) > const Duration(seconds: 15),
    );
    final candidates = <Uri>[
      ?_lastUrl,
      ..._defaultCandidates,
      ..._beaconUrls.keys,
    ];
    final seen = <String>{};
    return <Uri>[
      for (final uri in candidates)
        if (seen.add(uri.toString())) uri,
    ];
  }

  /// Probes [candidates] concurrently and returns the first one, in list
  /// order, that is a healthy Voxel server.
  @visibleForTesting
  Future<Uri?> firstHealthy(List<Uri> candidates) async {
    final checks = <Future<bool>>[
      for (final uri in candidates) _healthCheck(uri, probeTimeout),
    ];
    for (var i = 0; i < candidates.length; i++) {
      if (await checks[i]) return candidates[i];
    }
    return null;
  }

  Future<Uri?> _runRound() async {
    try {
      await _lastUrlLoaded;
      if (listenForBeacons && _beaconSocket == null) {
        unawaited(_bindBeacon());
      }
      final found = await firstHealthy(priorityCandidates());
      if (found != null) return _connect(found);
      if (_server.value != null || _disposed) return _server.value;
      final scanned = await scanNetwork();
      if (scanned != null) return _connect(scanned);
      return _server.value;
    } catch (error) {
      debugPrint('[locator] search failed: $error');
      return _server.value;
    }
  }

  /// Scans the phone's /24 networks for an open [serverPort] with a
  /// healthy `/healthz`. Stops early once anything connects.
  @visibleForTesting
  Future<Uri?> scanNetwork() async {
    List<NetworkInterface> interfaces;
    try {
      interfaces = await _listInterfaces();
    } catch (_) {
      return null;
    }
    return scanAddresses(scanAddressesFor(interfaces));
  }

  /// Tries [targets] on [serverPort], [scanConcurrency] at a time, and
  /// returns the first with a healthy `/healthz`.
  @visibleForTesting
  Future<Uri?> scanAddresses(List<InternetAddress> targets) async {
    if (targets.isEmpty) return null;
    var next = 0;
    Uri? found;
    bool done() => found != null || _disposed || _server.value != null;

    Future<void> worker() async {
      while (!done() && next < targets.length) {
        final address = targets[next++];
        Socket? socket;
        try {
          socket = await Socket.connect(
            address,
            serverPort,
            timeout: scanConnectTimeout,
          );
        } catch (_) {
          continue;
        } finally {
          socket?.destroy();
        }
        final uri = Uri(
          scheme: 'http',
          host: address.address,
          port: serverPort,
        );
        if (!done() && await _healthCheck(uri, probeTimeout)) found ??= uri;
      }
    }

    await Future.wait(<Future<void>>[
      for (var i = 0; i < scanConcurrency; i++) worker(),
    ]);
    return found;
  }

  Uri _connect(Uri url) {
    if (_disposed) return url;
    final current = _server.value;
    if (current != null) return current;
    debugPrint('[locator] connected to the Voxel server at $url');
    _searchTimer?.cancel();
    _searchTimer = null;
    _lastUrl = url;
    _server.value = url;
    unawaited(_store.write(url));
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(heartbeatInterval, (_) {
      final url = _server.value;
      if (url != null) unawaited(reportFailure(url));
    });
    return url;
  }

  void _scheduleSearch() {
    if (!_started || _disposed || _server.value != null) return;
    _searchTimer?.cancel();
    _searchTimer = Timer(searchInterval, () => unawaited(searchNow()));
  }

  Future<void> _bindBeacon() async {
    if (_beaconSocket != null || _bindingBeacon || _disposed) return;
    _bindingBeacon = true;
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        beaconPort,
        reuseAddress: true,
      );
      if (_disposed) {
        socket.close();
        return;
      }
      _beaconSocket = socket;
      socket.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          final datagram = socket.receive();
          if (datagram == null) return;
          final url = serverUrlFromBeacon(datagram.data, datagram.address);
          if (url != null) handleBeacon(url);
        },
        onError: (Object error) {
          debugPrint('[locator] beacon socket error: $error');
        },
        onDone: () {
          if (identical(_beaconSocket, socket)) _beaconSocket = null;
        },
      );
    } catch (error) {
      debugPrint(
        '[locator] cannot listen for beacons on UDP $beaconPort: '
        '$error',
      );
    } finally {
      _bindingBeacon = false;
    }
  }

  /// A beacon advertised [url]: remember it and, while searching, check it
  /// right away.
  @visibleForTesting
  void handleBeacon(Uri url) {
    _beaconUrls[url] = DateTime.now();
    if (_disposed || _server.value != null || !_beaconProbes.add(url)) return;
    unawaited(
      _healthCheck(url, probeTimeout)
          .then((ok) {
            if (ok) _connect(url);
          })
          .whenComplete(() => _beaconProbes.remove(url)),
    );
  }

  void dispose() {
    _disposed = true;
    _searchTimer?.cancel();
    _heartbeat?.cancel();
    _beaconSocket?.close();
    _beaconSocket = null;
    _server.dispose();
  }

  static Future<List<NetworkInterface>> _listIPv4Interfaces() =>
      NetworkInterface.list(type: InternetAddressType.IPv4);
}
