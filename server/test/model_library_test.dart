import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:genai_server/src/model_library.dart';

void main() {
  test('a hidden model stays hidden when the index is read and sent', () async {
    final folder = await Directory.systemTemp.createTemp('voxel_library_test');
    addTearDown(() => folder.delete(recursive: true));
    await File('${folder.path}/index.json').writeAsString(
      jsonEncode(<Object?>[
        <String, Object?>{
          'id': 'j1',
          'prompt': 'Jupiter',
          'fileName': 'j1.glb',
          'hidden': true,
        },
        <String, Object?>{'id': 'l1', 'prompt': 'a lock', 'fileName': 'l1.glb'},
      ]),
    );
    for (final name in <String>['j1.glb', 'l1.glb']) {
      await File('${folder.path}/$name').writeAsString('glTF');
    }

    final library = ModelLibrary(folder);
    await library.load();

    final sent = library.models.map((model) => model.toJson()).toList();
    expect(sent.first['hidden'], isTrue);
    expect(sent.last.containsKey('hidden'), isFalse);
    expect(library.fileFor('j1.glb'), isNotNull);
  });
}
