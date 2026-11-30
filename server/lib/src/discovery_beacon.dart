import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// UDP port the beacon is sent to. The Voxel app listens on it to find the
/// server on the local network. Unassigned by IANA (47808 is BACnet).
/// Override with the VOXEL_BEACON_PORT environment variable (0 disables).
const int kDefaultBeaconPort = 48080;

/// Value of the `service` field, so the app ignores other datagrams.
const String kBeaconService = 'voxel';

/// The datagram the server broadcasts: `{"service":"voxel","port":8080,
/// "version":1}` as UTF-8 JSON.
List<int> beaconPayload({required int httpPort}) => utf8.encode(
  jsonEncode(<String, Object?>{
    'service': kBeaconService,
    'port': httpPort,
    'version': 1,
  }),
);

/// The directed broadcast address of [address], assuming a /24 network
/// (Dart does not expose the prefix length). Null for non IPv4 addresses.
InternetAddress? directedBroadcastFor(InternetAddress address) {
  if (address.type != InternetAddressType.IPv4) return null;
  final bytes = address.rawAddress;
  return InternetAddress('${bytes[0]}.${bytes[1]}.${bytes[2]}.255');
}

/// Where to send the beacon: the limited broadcast plus the /24 directed
/// broadcast of every non loopback, non link local IPv4 interface address.
Future<List<InternetAddress>> beaconTargets() async {
  final targets = <String, InternetAddress>{
    '255.255.255.255': InternetAddress('255.255.255.255'),
  };
  List<NetworkInterface> interfaces;
  try {
    interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
  } catch (_) {
    interfaces = const <NetworkInterface>[];
  }
  for (final interface in interfaces) {
    for (final address in interface.addresses) {
      if (address.isLoopback || address.isLinkLocal) continue;
      final broadcast = directedBroadcastFor(address);
      if (broadcast != null) targets[broadcast.address] = broadcast;
    }
  }
  return targets.values.toList(growable: false);
}

/// Broadcasts [beaconPayload] every [interval] so the app can find the
/// server without typing an IP address. Sending errors never stop the
/// server; the first one is logged.
class DiscoveryBeacon {
  DiscoveryBeacon({
    required this.httpPort,
    this.beaconPort = kDefaultBeaconPort,
    this.interval = const Duration(seconds: 2),
    Future<List<InternetAddress>> Function()? targets,
    void Function(String message)? log,
  }) : _targets = targets ?? beaconTargets,
       _log = log ?? stdout.writeln;

  final int httpPort;
  final int beaconPort;
  final Duration interval;
  final Future<List<InternetAddress>> Function() _targets;
  final void Function(String message) _log;

  RawDatagramSocket? _socket;
  Timer? _timer;
  bool _loggedError = false;
  bool _sending = false;

  /// Opens the sending socket and starts broadcasting. Returns false (and
  /// logs why) if the socket could not be opened.
  Future<bool> start() async {
    if (_socket != null) return true;
    try {
      final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      // Nothing is expected back; drain anything that arrives and ignore
      // socket errors (for example ICMP port unreachable on Windows).
      socket.listen((event) {
        if (event == RawSocketEvent.read) socket.receive();
      }, onError: (Object _) {});
      _socket = socket;
    } catch (error) {
      _log('Discovery beacon disabled: $error');
      return false;
    }
    unawaited(sendOnce());
    _timer = Timer.periodic(interval, (_) => unawaited(sendOnce()));
    return true;
  }

  /// Sends one beacon to every target. Never throws.
  Future<void> sendOnce() async {
    final socket = _socket;
    if (socket == null || _sending) return;
    _sending = true;
    try {
      final payload = beaconPayload(httpPort: httpPort);
      for (final target in await _targets()) {
        try {
          socket.send(payload, target, beaconPort);
        } catch (error) {
          _logOnce(
            'Discovery beacon could not send to ${target.address}: '
            '$error',
          );
        }
      }
    } catch (error) {
      _logOnce('Discovery beacon error: $error');
    } finally {
      _sending = false;
    }
  }

  void _logOnce(String message) {
    if (_loggedError) return;
    _loggedError = true;
    _log('$message (further beacon errors are not logged)');
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _socket?.close();
    _socket = null;
  }
}
