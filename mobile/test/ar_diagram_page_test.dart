import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:genai/src/ar_diagram_page.dart';
import 'package:vector_math/vector_math_64.dart';

Map<String, dynamic> _readJson(String assetPath) =>
    jsonDecode(File(assetPath).readAsStringSync()) as Map<String, dynamic>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every Saturn V fact has exactly one source to check against', () async {
    final facts = await loadSaturnFacts();
    expect(facts.source, contains('granite'));
    final setup = _readJson('../governance/check_setup.json');
    final numbers = <Object?>[
      for (final check in (setup['checks'] as List).cast<Map>())
        if (check['facts_file'] == 'mobile/assets/saturn_v_facts.json')
          ...check['fact_numbers'] as List,
    ];
    expect(numbers, unorderedEquals([1, 2, 3, 4, 5, 6]));
    expect(facts.facts, hasLength(6));
  });

  group('Saturn V diagram assets', () {
    for (var variant = 0; variant < kSaturnDiagramYawVariants; variant++) {
      test('variant $variant matches the page constants', () {
        final path = saturnDiagramAsset(variant);
        final gltf = _readJson(path);
        final dir = File(path).parent.path;

        // Size: the page renders the asset with this largest dimension.
        final lo = List.filled(3, double.infinity);
        final hi = List.filled(3, -double.infinity);
        final accessors = gltf['accessors'] as List;
        final primitives =
            ((gltf['meshes'] as List).single as Map)['primitives'] as List;
        for (final primitive in primitives) {
          final attributes = (primitive as Map)['attributes'] as Map;
          final position = accessors[attributes['POSITION'] as int] as Map;
          for (var i = 0; i < 3; i++) {
            lo[i] = math.min(lo[i], (position['min'][i] as num).toDouble());
            hi[i] = math.max(hi[i], (position['max'][i] as num).toDouble());
          }
        }
        final extent = [
          for (var i = 0; i < 3; i++) hi[i] - lo[i],
        ].reduce(math.max);
        expect(extent, closeTo(kSaturnDiagramExtentMeters, 1e-4));

        final extras = ((gltf['nodes'] as List).single as Map)['extras'] as Map;
        expect(extras['rocketHeightMeters'], kSaturnRocketHeightMeters);

        // Every referenced file ships next to the glTF.
        final buffer = (gltf['buffers'] as List).single as Map;
        final bin = File('$dir/${buffer['uri']}');
        expect(bin.lengthSync(), buffer['byteLength']);
        for (final image in gltf['images'] as List) {
          expect(File('$dir/${(image as Map)['uri']}').existsSync(), isTrue);
        }

        // Orientation: the first card faces the direction the page expects
        // for this variant.
        final normal =
            accessors[((primitives.first as Map)['attributes'] as Map)['NORMAL']
                    as int]
                as Map;
        final view =
            (gltf['bufferViews'] as List)[normal['bufferView'] as int] as Map;
        final data = ByteData.sublistView(bin.readAsBytesSync());
        final offset = view['byteOffset'] as int;
        final n = Vector3(
          data.getFloat32(offset, Endian.little),
          data.getFloat32(offset + 4, Endian.little),
          data.getFloat32(offset + 8, Endian.little),
        );
        final camera = n * 3.0;
        expect(saturnDiagramVariantFacing(Vector3.zero(), camera), variant);
      });
    }
  });

  group('saturnDiagramVariantFacing', () {
    final base = Vector3(1, 0, 1);
    int facing(double dx, double dz) =>
        saturnDiagramVariantFacing(base, base + Vector3(dx, 1.4, dz));

    test('maps the camera direction to the nearest 45 degree copy', () {
      expect(facing(0, 2), 0);
      expect(facing(2, 2), 1);
      expect(facing(2, 0), 2);
      expect(facing(0, -2), 4);
      expect(facing(-2, 0), 6);
      expect(facing(-2, 2), 7);
      expect(facing(-0.3, 2), 0);
    });

    test('falls back to the first copy when the camera is overhead', () {
      expect(facing(0, 0), 0);
    });
  });

  group('cameraPositionFromPoseReply', () {
    test('reads the Android map reply', () {
      final p = cameraPositionFromPoseReply({
        'position': {'x': 1.0, 'y': 2.5, 'z': -3},
        'rotation': {'x': 0.0, 'y': 0.0, 'z': 0.0, 'w': 1.0},
      });
      expect(p, Vector3(1, 2.5, -3));
    });

    test('reads a column major matrix reply', () {
      final m = Matrix4.translationValues(4, 5, 6);
      expect(cameraPositionFromPoseReply(m.storage.toList()), Vector3(4, 5, 6));
    });

    test('returns null for anything else', () {
      expect(cameraPositionFromPoseReply(null), isNull);
      expect(cameraPositionFromPoseReply({'position': 'x'}), isNull);
      expect(cameraPositionFromPoseReply([1.0, 2.0]), isNull);
    });
  });
}
