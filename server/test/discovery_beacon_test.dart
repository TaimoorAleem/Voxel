import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:genai_server/src/discovery_beacon.dart';
import 'package:test/test.dart';

void main() {
  group('beaconPayload', () {
    test('is the voxel service JSON with the HTTP port', () {
      final bytes = beaconPayload(httpPort: 8080);
      expect(utf8.decode(bytes), '{"service":"voxel","port":8080,"version":1}');
      final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      expect(json['service'], kBeaconService);
      expect(json['port'], 8080);
      expect(json['version'], 1);
    });

    test('fits in one small datagram', () {
      expect(beaconPayload(httpPort: 65535).length, lessThan(512));
    });
  });

  group('directedBroadcastFor', () {
    test('assumes a /24 network', () {
      expect(
        directedBroadcastFor(InternetAddress('10.19.34.86'))!.address,
        '10.19.34.255',
      );
      expect(
        directedBroadcastFor(InternetAddress('192.168.137.1'))!.address,
        '192.168.137.255',
      );
    });

    test('ignores IPv6 addresses', () {
      expect(directedBroadcastFor(InternetAddress('fe80::1')), isNull);
    });
  });

  test('beaconTargets always includes the limited broadcast', () async {
    final targets = await beaconTargets();
    final addresses = targets.map((t) => t.address).toList();
    expect(addresses, contains('255.255.255.255'));
    expect(addresses.toSet().length, addresses.length);
    expect(addresses.where((a) => a.startsWith('127.')), isEmpty);
  });

  test('DiscoveryBeacon sends the payload repeatedly', () async {
    final receiver = await RawDatagramSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(receiver.close);
    final received = StreamController<Datagram>();
    receiver.listen((event) {
      if (event != RawSocketEvent.read) return;
      final datagram = receiver.receive();
      if (datagram != null) received.add(datagram);
    });

    final beacon = DiscoveryBeacon(
      httpPort: 9123,
      beaconPort: receiver.port,
      interval: const Duration(milliseconds: 50),
      targets: () async => <InternetAddress>[InternetAddress.loopbackIPv4],
      log: (_) {},
    );
    addTearDown(beacon.stop);
    expect(await beacon.start(), isTrue);

    final datagrams = await received.stream
        .take(2)
        .toList()
        .timeout(const Duration(seconds: 5));
    for (final datagram in datagrams) {
      final json =
          jsonDecode(utf8.decode(datagram.data)) as Map<String, dynamic>;
      expect(json, <String, Object?>{
        'service': 'voxel',
        'port': 9123,
        'version': 1,
      });
    }
  });

  test('DiscoveryBeacon survives send errors and logs once', () async {
    final logs = <String>[];
    final beacon = DiscoveryBeacon(
      httpPort: 8080,
      beaconPort: 9,
      interval: const Duration(hours: 1),
      targets: () async => throw const SocketException('no network'),
      log: logs.add,
    );
    addTearDown(beacon.stop);
    expect(await beacon.start(), isTrue);
    await beacon.sendOnce();
    await beacon.sendOnce();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(logs, hasLength(1));
    expect(logs.single, contains('no network'));
  });
}
