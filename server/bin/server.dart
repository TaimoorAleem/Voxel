import 'dart:io';

import 'package:genai_server/src/discovery_beacon.dart';
import 'package:genai_server/src/lesson_facts.dart';
import 'package:genai_server/src/meshy_proxy_app.dart';
import 'package:genai_server/src/model_library.dart';
import 'package:genai_server/src/saved_facts.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

Future<void> main() async {
  final env = Platform.environment;
  String? read(String name) {
    final value = env[name]?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  // 3D generation: fal.ai when FAL_KEY is set, otherwise Meshy directly.
  final falKey = read('FAL_KEY');
  final meshyKey = read('MESHY_API_KEY');
  if (falKey == null && meshyKey == null) {
    stderr.writeln(
      'Set FAL_KEY (fal.ai) or MESHY_API_KEY before starting the Voxel server.',
    );
    exitCode = 64;
    return;
  }
  final FalApi? falApi = falKey == null
      ? null
      : FalHttpApi(apiKey: falKey, model: read('FAL_MODEL'));
  if (falApi != null) {
    stdout.writeln('3D generation: fal.ai (${falApi.model}).');
  } else {
    stdout.writeln('3D generation: Meshy API.');
  }

  // Lesson facts: Gemini first when it has a key. Then the Langflow flow (it
  // calls watsonx.ai), then watsonx.ai directly, so facts still appear if one
  // of them is down.
  final modelId = read('WATSONX_MODEL_ID') ?? 'ibm/granite-4-h-small';
  final providers = <FactsProvider>[];

  final geminiKey = read('GEMINI_API_KEY');
  if (geminiKey != null) {
    final geminiModel = read('GEMINI_MODEL') ?? 'gemini-helium';
    providers.add(
      GeminiFactsProvider(apiKey: geminiKey, modelId: geminiModel),
    );
    stdout.writeln('Gemini facts enabled (model $geminiModel).');
  } else {
    stdout.writeln('Gemini facts disabled: set GEMINI_API_KEY to enable.');
  }

  final langflowFlow = read('LANGFLOW_FLOW_ID');
  final langflowUrl = Uri.parse(
    read('LANGFLOW_URL') ?? 'http://127.0.0.1:7860',
  );
  if (langflowFlow != null) {
    providers.add(
      LangflowFactsProvider(
        baseUri: langflowUrl,
        flowId: langflowFlow,
        apiKey: read('LANGFLOW_API_KEY'),
        sourceLabel: 'Langflow + IBM watsonx.ai ($modelId)',
        timeout: Duration(seconds: geminiKey == null ? 40 : 18),
      ),
    );
    stdout.writeln('Langflow facts enabled: $langflowUrl flow $langflowFlow.');
    await _checkLangflow(langflowUrl);
  } else {
    stdout.writeln('Langflow facts disabled: set LANGFLOW_FLOW_ID to enable.');
  }

  final watsonxKey = read('WATSONX_API_KEY');
  final watsonxProject = read('WATSONX_PROJECT_ID');
  if (watsonxKey != null && watsonxProject != null) {
    providers.add(
      WatsonxFactsProvider(
        apiKey: watsonxKey,
        projectId: watsonxProject,
        baseUri: Uri.parse(
          read('WATSONX_URL') ?? 'https://us-south.ml.cloud.ibm.com',
        ),
        modelId: modelId,
      ),
    );
    stdout.writeln('watsonx.ai direct facts enabled (model $modelId).');
  } else {
    stdout.writeln(
      'watsonx.ai direct facts disabled: set WATSONX_API_KEY and '
      'WATSONX_PROJECT_ID to enable the fallback.',
    );
  }

  final savedFile = File('saved_facts.json');
  final savedFacts = savedFile.existsSync()
      ? SavedFactsProvider.read(savedFile)
      : const <LessonFacts>[];
  if (savedFacts.isNotEmpty) {
    stdout.writeln(
      'Saved facts: ${savedFacts.map((facts) => facts.topic).join(', ')}.',
    );
  }

  final FactsProvider? factsProvider = providers.isEmpty
      ? null
      : CachingFactsProvider(
          SavedFactsProvider(
            savedFacts,
            providers.length == 1
                ? providers.single
                : FallbackFactsProvider(providers),
          ),
        );

  final library = ModelLibrary(Directory(read('VOXEL_MODELS_DIR') ?? 'models'));
  await library.load();
  stdout.writeln(
    'Model library: ${library.directory.absolute.path} '
    '(${library.models.length} saved).',
  );

  final port = int.tryParse(read('PORT') ?? '8080') ?? 8080;
  final app = MeshyProxyApp(
    meshyApi: falApi == null ? MeshyHttpApi(apiKey: meshyKey!) : null,
    falApi: falApi,
    // Typical fal generation time; the app's progress bar is estimated from
    // it (Meshy 7.1 textured about 150 s, Tripo H3.1 about 95 s).
    falTypicalDuration: Duration(
      seconds: int.tryParse(read('FAL_TYPICAL_SECONDS') ?? '') ?? 150,
    ),
    factsProvider: factsProvider,
    library: library,
    factCheckUri: Uri.parse(read('FACT_CHECK_URL') ?? 'http://127.0.0.1:8090'),
  );

  final server = await shelf_io.serve(
    const Pipeline().addMiddleware(logRequests()).addHandler(app.handler),
    InternetAddress.anyIPv4,
    port,
  );

  stdout.writeln(
    'Voxel proxy listening on http://${server.address.address}:${server.port}',
  );

  // Lets the Voxel app find this server on the local network by itself.
  final beaconPort =
      int.tryParse(read('VOXEL_BEACON_PORT') ?? '') ?? kDefaultBeaconPort;
  if (beaconPort > 0 && beaconPort < 65536) {
    final beacon = DiscoveryBeacon(
      httpPort: server.port,
      beaconPort: beaconPort,
    );
    if (await beacon.start()) {
      stdout.writeln('Discovery beacon on UDP $beaconPort');
    }
  } else {
    stdout.writeln('Discovery beacon disabled (VOXEL_BEACON_PORT=0).');
  }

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

/// Logs whether Langflow Desktop is answering, so a closed Langflow is
/// obvious before the demo rather than during it.
Future<void> _checkLangflow(Uri baseUri) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
  try {
    final request = await client.getUrl(baseUri.resolve('/health'));
    final response = await request.close().timeout(const Duration(seconds: 3));
    await response.drain<void>();
    stdout.writeln(
      response.statusCode < 400
          ? 'Langflow is reachable at $baseUri.'
          : 'Langflow answered HTTP ${response.statusCode} at $baseUri.',
    );
  } catch (_) {
    stdout.writeln(
      'WARNING: Langflow is not reachable at $baseUri. Open Langflow Desktop. '
      'Facts will fall back to watsonx.ai directly.',
    );
  } finally {
    client.close(force: true);
  }
}
