import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genai/rocket_parts.dart';
import 'package:genai/src/ar_rocket_page.dart';
import 'package:genai/src/meshy_proxy_client.dart';
import 'package:vector_math/vector_math_64.dart' hide Colors;

/// World space height of a glTF scene: accessor bounds run through every
/// node matrix on the way down from the scene roots.
double _gltfSceneHeight(String path) {
  final gltf =
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  final nodes = (gltf['nodes'] as List).cast<Map<String, dynamic>>();
  final meshes = (gltf['meshes'] as List).cast<Map<String, dynamic>>();
  final accessors = (gltf['accessors'] as List).cast<Map<String, dynamic>>();
  var minY = double.infinity;
  var maxY = double.negativeInfinity;

  void walk(int index, Matrix4 parent) {
    final node = nodes[index];
    final matrix = node['matrix'] == null
        ? Matrix4.identity()
        : Matrix4.fromList(
            (node['matrix'] as List).map((v) => (v as num).toDouble()).toList(),
          );
    final world = parent * matrix as Matrix4;
    final meshIndex = node['mesh'] as int?;
    if (meshIndex != null) {
      for (final primitive in (meshes[meshIndex]['primitives'] as List)) {
        final accessor =
            accessors[(primitive['attributes'] as Map)['POSITION'] as int];
        final lo = (accessor['min'] as List).cast<num>();
        final hi = (accessor['max'] as List).cast<num>();
        for (final x in [lo[0], hi[0]]) {
          for (final y in [lo[1], hi[1]]) {
            for (final z in [lo[2], hi[2]]) {
              final v = world.transformed3(
                Vector3(x.toDouble(), y.toDouble(), z.toDouble()),
              );
              if (v.y < minY) minY = v.y;
              if (v.y > maxY) maxY = v.y;
            }
          }
        }
      }
    }
    for (final child in (node['children'] as List? ?? const [])) {
      walk(child as int, world);
    }
  }

  final scene = (gltf['scenes'] as List)[gltf['scene'] as int? ?? 0] as Map;
  for (final root in scene['nodes'] as List) {
    walk(root as int, Matrix4.identity());
  }
  expect(minY, closeTo(0.069, 0.01), reason: 'rocket base sits on its origin');
  return maxY;
}

void main() {
  test('Saturn V model height constant matches scene.gltf', () {
    final height = _gltfSceneHeight('assets/models/saturn_v_-_nasa/scene.gltf');
    expect(height, closeTo(kSaturnModelHeight, 0.01));
  });

  test('launch effect models load on Android (no data: URI buffers)', () {
    // SceneView's resource loader resolves every buffer uri as a file next
    // to the glTF, so embedded base64 buffers never load and the model is
    // silently missing.
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final name in ['exhaust_plume']) {
      expect(pubspec, contains('assets/models/$name.gltf'), reason: name);
      final gltf =
          jsonDecode(File('assets/models/$name.gltf').readAsStringSync())
              as Map<String, dynamic>;
      for (final buffer in (gltf['buffers'] as List).cast<Map>()) {
        final uri = buffer['uri'] as String;
        expect(uri, isNot(startsWith('data:')), reason: name);
        expect(File('assets/models/$uri').existsSync(), isTrue, reason: uri);
        expect(pubspec, contains('assets/models/$uri'), reason: uri);
      }
    }
  });

  test(
    'exhaust plume model sits on the five F-1 engines of the 1.8 m rocket',
    () {
      final gltf =
          jsonDecode(
                File('assets/models/exhaust_plume.gltf').readAsStringSync(),
              )
              as Map<String, dynamic>;
      final nodes = (gltf['nodes'] as List).cast<Map<String, dynamic>>();
      final accessors = (gltf['accessors'] as List)
          .cast<Map<String, dynamic>>();

      // Five outer and five inner cones, one node each.
      expect(nodes, hasLength(10));
      final d = kEngineOffsetModel * kRocketModelScale;
      final engines = <(double, double)>{
        (0, 0),
        (d, d),
        (-d, d),
        (d, -d),
        (-d, -d),
      };
      for (final mesh in [0, 1]) {
        final placed = nodes.where((n) => n['mesh'] == mesh).map((n) {
          final t = (n['translation'] as List).cast<num>();
          return (t[0].toDouble(), t[2].toDouble());
        });
        for (final (x, z) in placed) {
          expect(
            engines.any(
              (e) => (e.$1 - x).abs() < 1e-6 && (e.$2 - z).abs() < 1e-6,
            ),
            isTrue,
            reason: 'cone of mesh $mesh at ($x, $z) is not on an engine',
          );
        }
        expect(placed, hasLength(5));
      }

      // Every cone hangs below the origin and the longest one is kPlumeLength,
      // the model's largest dimension (what the plugin scales by).
      var minY = 0.0;
      var maxY = double.negativeInfinity;
      var widest = 0.0;
      for (final a in accessors.where(
        (a) => a['type'] == 'VEC3' && a['min'] != null,
      )) {
        final lo = (a['min'] as List).cast<num>();
        final hi = (a['max'] as List).cast<num>();
        if (hi[1] > 0.5) continue; // normals
        minY = math.min(minY, lo[1].toDouble());
        maxY = math.max(maxY, hi[1].toDouble());
        widest = math.max(widest, 2 * d + (hi[0] - lo[0]).toDouble());
      }
      expect(maxY, lessThanOrEqualTo(0.0));
      expect(minY, closeTo(-kPlumeLength, 1e-9));
      expect(widest, lessThan(kPlumeModelExtent));
      expect(
        (gltf['asset'] as Map)['extras']['largestExtentMeters'],
        closeTo(kPlumeModelExtent, 1e-9),
      );
    },
  );

  test('plume follows the engines and never pokes through the pad', () {
    final nozzle = 0.069 * kRocketModelScale;
    // Apexes a little way up inside the engine bells.
    expect(plumeApexHeight(0.0), closeTo(nozzle + 0.3, 1e-9));
    expect(plumeApexHeight(2.5), closeTo(2.5 + nozzle + 0.3, 1e-9));

    // On the pad the plume is clipped to the gap between apex and floor.
    final onPad = plumeLengthFactor(0.0, 1.0, 1.0);
    expect(onPad * kPlumeLength, closeTo(plumeApexHeight(0.0), 1e-9));
    // In the climb it is the ramp with flicker, up to 10% over full length.
    expect(plumeLengthFactor(3.0, 1.0, 0.0), closeTo(0.9, 1e-9));
    expect(plumeLengthFactor(3.0, 1.0, 1.0), closeTo(1.1, 1e-9));
    expect(plumeLengthFactor(3.0, 0.25, 0.5), closeTo(0.25, 1e-9));

    // The node transform: apex plane on the rocket axis. A full plume keeps
    // its width; a short one (growing in, or clipped near the pad) narrows
    // with its length so it stays inside the engine bells.
    final t = plumeTransform(1.0, 1.0);
    expect(t.getTranslation().x, 0.0);
    expect(t.getTranslation().z, 0.0);
    expect(t.getTranslation().y, closeTo(plumeApexHeight(1.0), 1e-9));
    expect(t.entry(0, 0), closeTo(kPlumeModelExtent, 1e-9));
    expect(t.entry(1, 1), closeTo(kPlumeModelExtent, 1e-9));
    final short = plumeTransform(0.0, 0.3);
    expect(short.entry(1, 1), closeTo(0.3 * kPlumeModelExtent, 1e-9));
    expect(
      short.entry(0, 0),
      closeTo(0.3 / kPlumeFullLengthFactor * kPlumeModelExtent, 1e-9),
    );
    expect(short.entry(2, 2), closeTo(short.entry(0, 0), 1e-9));
  });

  test('placed Saturn V is about as tall as a person', () {
    expect(kRocketModelScale * kSaturnModelHeight, closeTo(1.8, 1e-9));
    expect(kRocketHeightMeters, inInclusiveRange(1.6, 2.0));
  });

  test('Saturn V net acceleration starts near 1.6 m/s2 and keeps rising', () {
    expect(saturnNetAcceleration(0), closeTo(1.6, 0.1));
    expect(saturnNetAcceleration(30), greaterThan(saturnNetAcceleration(10)));
    expect(
      saturnNetAcceleration(60),
      greaterThan(2 * saturnNetAcceleration(0)),
    );
  });

  /// Runs the ascent at [fps] and returns (time when it clears its own
  /// height, time when it is gone).
  (double, double) flyAt(double fps) {
    final ascent = SaturnAscent();
    final dt = 1 / fps;
    var t = 0.0;
    double? clearsOwnHeight;
    var previous = 0.0;
    while (!ascent.finished && t < 120) {
      ascent.advance(dt);
      t += dt;
      expect(ascent.height, greaterThanOrEqualTo(previous));
      previous = ascent.height;
      if (clearsOwnHeight == null && ascent.height >= kRocketHeightMeters) {
        clearsOwnHeight = t;
      }
    }
    return (clearsOwnHeight ?? double.infinity, t);
  }

  test('footage timed ascent clears its height at ~11 s, gone by ~30 s', () {
    final (clears, gone) = flyAt(30);
    expect(clears, inInclusiveRange(10.0, 12.5));
    expect(gone, inInclusiveRange(25.0, 35.0));
  });

  test('ascent does not depend on the frame rate', () {
    final (clears30, gone30) = flyAt(30);
    final (clears60, gone60) = flyAt(60);
    final (clears12, gone12) = flyAt(12);
    expect(clears60, closeTo(clears30, 0.1));
    expect(clears12, closeTo(clears30, 0.1));
    expect(gone60, closeTo(gone30, 0.1));
    expect(gone12, closeTo(gone30, 0.1));
  });

  test('ascent reset puts the rocket back on the pad', () {
    final ascent = SaturnAscent()..advance(0.25);
    expect(ascent.height, greaterThan(0));
    ascent.reset();
    expect(ascent.height, 0);
    expect(ascent.secondsSinceLiftoff, 0);
  });

  testWidgets('part detail sheet fits a landscape phone and offers watsonx', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.8125;
    addTearDown(tester.view.reset);

    final part = kRocketParts.firstWhere((p) => p.id == 'instrument_unit');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  constraints: const BoxConstraints(maxWidth: 520),
                  builder: (_) => PartDetailSheet(
                    part: part,
                    client: MeshyProxyClient(
                      baseUri: Uri.parse('http://127.0.0.1:9'),
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text(part.name.toUpperCase()), findsOneWidget);
    expect(find.text('ASK WATSONX FOR MORE'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
