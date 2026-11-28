import 'dart:io';

import 'package:genai_server/src/lesson_facts.dart';
import 'package:genai_server/src/meshy_proxy_app.dart';
import 'package:genai_server/src/model_library.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

Future<void> main() async {
  final env = Platform.environment;
  String? read(String name) {
    final value = env[name]?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  final apiKey = read('MESHY_API_KEY');
  if (apiKey == null) {
    stderr.writeln(
      'MESHY_API_KEY must be set before starting the Meshy proxy.',
    );
    exitCode = 64;
    return;
  }

  FactsProvider? factsProvider;
  final watsonxKey = read('WATSONX_API_KEY');
  final watsonxProject = read('WATSONX_PROJECT_ID');
  if (watsonxKey != null && watsonxProject != null) {
    final watsonx = WatsonxFactsProvider(
      apiKey: watsonxKey,
      projectId: watsonxProject,
      baseUri: Uri.parse(
        read('WATSONX_URL') ?? 'https://us-south.ml.cloud.ibm.com',
      ),
      modelId: read('WATSONX_MODEL_ID') ?? 'ibm/granite-4-h-small',
    );
    factsProvider = CachingFactsProvider(watsonx);
    stdout.writeln('watsonx.ai facts enabled (model ${watsonx.modelId}).');
  } else {
    stdout.writeln(
      'watsonx.ai facts disabled: set WATSONX_API_KEY and WATSONX_PROJECT_ID '
      'to enable them.',
    );
  }

  final library = ModelLibrary(Directory(read('VOXEL_MODELS_DIR') ?? 'models'));
  await library.load();
  stdout.writeln(
    'Model library: ${library.directory.absolute.path} '
    '(${library.models.length} saved).',
  );

  final port = int.tryParse(read('PORT') ?? '8080') ?? 8080;
  final app = MeshyProxyApp(
    meshyApi: MeshyHttpApi(apiKey: apiKey),
    factsProvider: factsProvider,
    library: library,
  );

  final server = await shelf_io.serve(
    const Pipeline().addMiddleware(logRequests()).addHandler(app.handler),
    InternetAddress.anyIPv4,
    port,
  );

  stdout.writeln(
    'Voxel proxy listening on http://${server.address.address}:${server.port}',
  );

  // Optional: warm the cache so demo topics answer instantly.
  final warm = read('WATSONX_WARM_TOPICS');
  if (factsProvider != null && warm != null) {
    for (final topic in warm.split('|').map((t) => t.trim())) {
      if (topic.isEmpty) continue;
      factsProvider
          .factsFor(topic)
          .then((_) => stdout.writeln('[facts] warmed "$topic"'))
          .catchError((Object error) {
            stdout.writeln('[facts] warm "$topic" failed: $error');
          });
    }
  }
}
