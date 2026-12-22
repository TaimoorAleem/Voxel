import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:genai/src/meshy_proxy_client.dart';
import 'package:genai/src/model_cache.dart';

SavedModel _model(String prompt, {bool hidden = true}) => SavedModel(
  id: prompt.toLowerCase(),
  prompt: prompt,
  glbUrl: 'http://localhost:8080/models/${prompt.toLowerCase()}.glb',
  hidden: hidden,
);

void main() {
  final models = <SavedModel>[
    _model('inside of a door lock', hidden: false),
    _model('Mars'),
    _model('Jupiter'),
  ];

  test('typing the name of a hidden model finds it', () {
    for (final typed in <String>[
      'Jupiter',
      ' jupiter ',
      'JUPITER.',
      'planet Jupiter',
      'the planet jupiter',
      'a 3D model of Jupiter',
    ]) {
      expect(hiddenModelFor(typed, models)?.prompt, 'Jupiter', reason: typed);
    }
  });

  test('other prompts are left for the generator', () {
    for (final typed in <String>[
      '',
      'planet',
      'Mars rover',
      'Jupiter and Mars',
      'a red panda',
      'inside of a door lock',
    ]) {
      expect(hiddenModelFor(typed, models), isNull, reason: typed);
    }
  });

  test('planets float and spin the way they really turn', () {
    for (final prompt in <String>[
      'Jupiter',
      'planet Mars',
      'the dwarf planet Pluto',
    ]) {
      expect(placementDataFor(prompt)['gap'], greaterThan(0), reason: prompt);
    }
    expect(placementDataFor('Earth')['spin'], greaterThan(0));
    // Venus, Uranus and Pluto turn the other way.
    for (final prompt in <String>['Venus', 'Uranus', 'Pluto']) {
      expect(placementDataFor(prompt)['spin'], lessThan(0), reason: prompt);
    }
  });

  test('every other model stands still on the surface', () {
    for (final prompt in <String>[
      'inside of a door lock',
      'Mars rover',
      'a mug',
      '',
    ]) {
      expect(placementDataFor(prompt), <String, Object>{
        'alignBottom': true,
      }, reason: prompt);
    }
  });

  test('the server says which models are hidden', () {
    SavedModel? read(Map<String, dynamic> extra) =>
        SavedModel.fromJson(<String, dynamic>{
          'id': 'j1',
          'prompt': 'Jupiter',
          'glbPath': '/models/j1.glb',
          ...extra,
        }, baseUri: Uri.parse('http://localhost:8080'));
    expect(read(<String, dynamic>{'hidden': true})!.hidden, isTrue);
    expect(read(const <String, dynamic>{})!.hidden, isFalse);
    expect(
      read(<String, dynamic>{
        'hidden': true,
      })!.withLocalFile('file:///a').hidden,
      isTrue,
    );
  });

  test(
    'a model already on the phone becomes hidden and stays hidden',
    () async {
      final root = await Directory.systemTemp.createTemp('voxel_hidden_test');
      addTearDown(() => root.delete(recursive: true));
      final cache = ModelCache(directory: () async => root);
      await File('${root.path}/jupiter.glb').writeAsString('glTF');
      await cache.writeIndex(<CachedModel>[
        CachedModel.fromSaved(_model('Jupiter', hidden: false)),
      ]);

      await cache.sync(<SavedModel>[_model('Jupiter')]);

      expect((await cache.offlineModels()).single.hidden, isTrue);
    },
  );
}
