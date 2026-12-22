import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Works over USB with `adb reverse tcp:8080 tcp:8080`. Override with
/// `--dart-define=MESHY_PROXY_BASE_URL=http://<laptop>:8080`.
const String kDefaultProxyBaseUrl = 'http://localhost:8080';

class MeshyProxyConfiguration {
  const MeshyProxyConfiguration._({required this.client, required this.error});

  final MeshyProxyClient? client;
  final String? error;

  static MeshyProxyConfiguration fromEnvironment() {
    const rawValue = String.fromEnvironment('MESHY_PROXY_BASE_URL');
    return fromRawValue(rawValue);
  }

  static MeshyProxyConfiguration fromRawValue(String? rawValue) {
    final trimmed = rawValue?.trim() ?? '';
    if (trimmed.isEmpty) {
      return MeshyProxyConfiguration._(
        client: MeshyProxyClient(baseUri: Uri.parse(kDefaultProxyBaseUrl)),
        error: null,
      );
    }

    final uri = Uri.tryParse(trimmed);
    final isValid =
        uri != null &&
        uri.hasScheme &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
    if (!isValid) {
      return const MeshyProxyConfiguration._(
        client: null,
        error:
            'MESHY_PROXY_BASE_URL must be an absolute http(s) URL such as '
            '$kDefaultProxyBaseUrl.',
      );
    }

    return MeshyProxyConfiguration._(
      client: MeshyProxyClient(baseUri: uri),
      error: null,
    );
  }
}

class MeshyProxyClient {
  /// With [resolveBaseUri], every request first asks it for the server
  /// address (the [ServerLocator] uses this to follow the discovered
  /// server); otherwise all requests go to [baseUri].
  /// [onConnectionError] hears about requests that could not reach the
  /// server (refused, unreachable, timed out).
  MeshyProxyClient({
    required Uri baseUri,
    HttpClient? httpClient,
    Future<Uri> Function()? resolveBaseUri,
    void Function(Uri baseUri, Object error)? onConnectionError,
  }) : _baseUri = baseUri,
       _resolveBaseUri = resolveBaseUri,
       _onConnectionError = onConnectionError,
       _httpClient = httpClient ?? HttpClient();

  Uri _baseUri;
  final Future<Uri> Function()? _resolveBaseUri;
  final void Function(Uri baseUri, Object error)? _onConnectionError;
  final HttpClient _httpClient;

  /// The server address used by the latest request.
  Uri get baseUri => _baseUri;

  Future<MeshyGenerationJob> createJob(String prompt) async {
    final response = await _sendJsonRequest(
      method: 'POST',
      pathSegments: const <String>['api', 'meshy', 'generate'],
      body: <String, Object?>{'prompt': prompt},
    );
    return MeshyGenerationJob.fromJson(response);
  }

  /// Asks the proxy for six watsonx.ai facts about [topic].
  Future<LessonFacts> getFacts(String topic) async {
    final response = await _sendJsonRequest(
      method: 'POST',
      pathSegments: const <String>['api', 'facts'],
      body: <String, Object?>{'topic': topic},
    );
    return LessonFacts.fromJson(response, fallbackTopic: topic);
  }

  /// What [checkFacts] is about to do: the facts and sources it will use.
  Future<FactCheckPlan> planFactCheck() async => FactCheckPlan.fromJson(
    await _sendJsonRequest(
      method: 'GET',
      pathSegments: const <String>['api', 'fact-check'],
    ),
  );

  /// Asks the server to check saved facts against trusted sources.
  Future<FactCheckResult> checkFacts() async => FactCheckResult.fromJson(
    await _sendJsonRequest(
      method: 'POST',
      pathSegments: const <String>['api', 'fact-check'],
    ),
  );

  /// Models saved on the proxy from earlier generations, newest first.
  Future<List<SavedModel>> listSavedModels() async {
    final base = await _currentBaseUri();
    final response = await _sendJsonRequest(
      method: 'GET',
      pathSegments: const <String>['api', 'models'],
      base: base,
    );
    final models = response['models'];
    if (models is! List) return const <SavedModel>[];
    return models
        .whereType<Map<String, dynamic>>()
        .map((json) => SavedModel.fromJson(json, baseUri: base))
        .whereType<SavedModel>()
        .toList(growable: false);
  }

  Future<MeshyGenerationJob> getJob(String jobId) async {
    final response = await _sendJsonRequest(
      method: 'GET',
      pathSegments: <String>['api', 'meshy', 'generate', jobId],
    );
    return MeshyGenerationJob.fromJson(response);
  }

  Future<Uri> _currentBaseUri() async {
    final resolve = _resolveBaseUri;
    if (resolve != null) _baseUri = await resolve();
    return _baseUri;
  }

  Future<Map<String, dynamic>> _sendJsonRequest({
    required String method,
    required List<String> pathSegments,
    Map<String, Object?>? body,
    Uri? base,
  }) async {
    final baseUri = base ?? await _currentBaseUri();
    final HttpClientResponse response;
    final String responseBody;
    try {
      final request = await _httpClient
          .openUrl(method, _buildUri(baseUri, pathSegments))
          .timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');

      if (body != null) {
        request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
        request.write(jsonEncode(body));
      }

      response = await request.close().timeout(const Duration(seconds: 90));
      responseBody = await response.transform(utf8.decoder).join();
    } on Object catch (error) {
      if (isConnectionError(error)) _onConnectionError?.call(baseUri, error);
      rethrow;
    }
    Object? decodedBody;
    try {
      decodedBody = responseBody.isEmpty ? null : jsonDecode(responseBody);
    } on FormatException {
      decodedBody = null;
    }
    if (response.statusCode >= HttpStatus.badRequest) {
      throw MeshyProxyException(_extractErrorMessage(decodedBody, response));
    }

    if (decodedBody is! Map<String, dynamic>) {
      throw const MeshyProxyException(
        'The Voxel server returned an unexpected response.',
      );
    }

    return decodedBody;
  }

  Uri _buildUri(Uri baseUri, List<String> extraSegments) {
    final joinedSegments = <String>[
      ...baseUri.pathSegments.where((segment) => segment.isNotEmpty),
      ...extraSegments,
    ];

    return baseUri.replace(pathSegments: joinedSegments);
  }

  String _extractErrorMessage(
    Object? decodedBody,
    HttpClientResponse response,
  ) {
    if (decodedBody is Map<String, dynamic>) {
      final error = decodedBody['error'];
      if (error is String && error.trim().isNotEmpty) {
        return error.trim();
      }
    }

    return 'The Voxel server returned HTTP ${response.statusCode}.';
  }
}

/// True for errors that mean the server could not be reached at all
/// (refused, unreachable, dropped or timed out), as opposed to an error
/// answer from a server that is up.
bool isConnectionError(Object error) =>
    error is SocketException ||
    error is TimeoutException ||
    error is HttpException ||
    error is HandshakeException;

enum MeshyJobStatus { submitting, previewing, refining, completed, error }

class MeshyGenerationJob {
  const MeshyGenerationJob({
    required this.jobId,
    required this.status,
    required this.prompt,
    this.stage,
    this.previewTaskId,
    this.refineTaskId,
    this.glbUrl,
    this.activeTaskId,
    this.meshyStatus,
    this.progress,
    this.meshyError,
    this.thumbnailUrl,
    this.error,
    this.createdAt,
    this.updatedAt,
    this.factsStatus = 'disabled',
    this.facts = const <String>[],
    this.factsSource,
    this.factsError,
  });

  final String jobId;
  final MeshyJobStatus status;
  final String prompt;
  final String? stage;
  final String? previewTaskId;
  final String? refineTaskId;
  final String? glbUrl;
  final String? activeTaskId;
  final double? progress;
  final String? meshyStatus;
  final String? meshyError;
  final String? thumbnailUrl;
  final String? error;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// One of disabled, pending, ready, error.
  final String factsStatus;
  final List<String> facts;
  final String? factsSource;
  final String? factsError;

  bool get factsReady => factsStatus == 'ready' && facts.isNotEmpty;

  bool get factsSettled => factsStatus != 'pending';

  bool get isTerminal =>
      status == MeshyJobStatus.completed || status == MeshyJobStatus.error;

  factory MeshyGenerationJob.fromJson(Map<String, dynamic> json) {
    final statusName = json['status'] as String?;
    final prompt = json['prompt'] as String?;
    final jobId = json['jobId'] as String?;
    if (statusName == null || prompt == null || jobId == null) {
      throw const MeshyProxyException(
        'The local Meshy proxy response was missing job metadata.',
      );
    }

    final status = MeshyJobStatus.values.asNameMap()[statusName];
    if (status == null) {
      throw MeshyProxyException('Unknown job status "$statusName".');
    }
    final rawFacts = json['facts'];
    return MeshyGenerationJob(
      jobId: jobId,
      status: status,
      prompt: prompt,
      stage: json['stage'] as String?,
      previewTaskId: json['previewTaskId'] as String?,
      refineTaskId: json['refineTaskId'] as String?,
      glbUrl: json['glbUrl'] as String?,
      activeTaskId: json['activeTaskId'] as String?,
      progress: (json['progress'] as num?)?.toDouble(),
      meshyStatus: json['meshyStatus'] as String?,
      meshyError: json['meshyError'] as String?,
      thumbnailUrl: json['thumbnailUrl'] as String?,
      error: json['error'] as String?,
      createdAt: _tryParseDateTime(json['createdAt']),
      updatedAt: _tryParseDateTime(json['updatedAt']),
      factsStatus: json['factsStatus'] as String? ?? 'disabled',
      facts: rawFacts is List
          ? rawFacts.whereType<String>().toList(growable: false)
          : const <String>[],
      factsSource: json['factsSource'] as String?,
      factsError: json['factsError'] as String?,
    );
  }

  static DateTime? _tryParseDateTime(Object? value) {
    if (value is! String || value.trim().isEmpty) {
      return null;
    }

    return DateTime.tryParse(value)?.toUtc();
  }
}

class MeshyProxyException implements Exception {
  const MeshyProxyException(this.message);

  final String message;

  @override
  String toString() => 'MeshyProxyException: $message';
}

/// Six facts about a topic from IBM watsonx.ai, via the Voxel server.
class LessonFacts {
  const LessonFacts({required this.topic, required this.facts, this.source});

  final String topic;
  final List<String> facts;
  final String? source;

  factory LessonFacts.fromJson(
    Map<String, dynamic> json, {
    required String fallbackTopic,
  }) {
    final facts = json['facts'];
    return LessonFacts(
      topic: (json['topic'] as String?)?.trim().isNotEmpty == true
          ? (json['topic'] as String).trim()
          : fallbackTopic,
      facts: facts is List
          ? facts.whereType<String>().toList(growable: false)
          : const <String>[],
      source: json['source'] as String?,
    );
  }
}

/// How well a trusted source supports one fact.
class FactScore {
  const FactScore({
    required this.score,
    required this.sourceTitle,
    this.review,
  });

  /// Faithfulness from 0 to 1, or null if this fact could not be scored.
  final double? score;
  final String sourceTitle;

  /// Set for a fact below the pass mark, when one was written.
  final FactReview? review;
}

/// Why a fact needs review and what the curriculum says instead.
class FactReview {
  const FactReview({required this.why, required this.curriculumSays});

  final String why;
  final String curriculumSays;

  static FactReview? fromJson(Object? json) => switch (json) {
    {'why': final String why, 'curriculum_says': final String says} =>
      FactReview(why: why, curriculumSays: says),
    _ => null,
  };
}

/// What a fact check will do, read from the scoring server before it scores.
class FactCheckPlan {
  const FactCheckPlan({
    required this.isDummy,
    required this.service,
    required this.passMark,
    required this.sources,
    this.savedRunAt,
  });

  /// True unless the server clearly says the scores are real.
  final bool isDummy;
  final String service;
  final double passMark;

  /// Source titles by the exact text of the fact they will be used for.
  final Map<String, String> sources;

  /// When the real scores were made, if the server will reuse a saved run.
  final DateTime? savedRunAt;

  /// True if the curriculum covers at least one of [facts].
  bool covers(List<String> facts) => facts.any(sources.containsKey);

  factory FactCheckPlan.fromJson(Map<String, dynamic> json) {
    final facts = json['facts'];
    final passMark = json['pass_mark'];
    if (facts is! List || passMark is! num) {
      throw const MeshyProxyException(
        'The Voxel server returned an unexpected response.',
      );
    }
    return FactCheckPlan(
      isDummy: json['dummy'] != false,
      service: json['service'] as String? ?? '',
      passMark: passMark.toDouble(),
      savedRunAt: DateTime.tryParse(
        json['saved_run_at'] as String? ?? '',
      )?.toLocal(),
      sources: <String, String>{
        for (final item in facts.whereType<Map<String, dynamic>>())
          if (item['fact'] is String)
            item['fact'] as String: item['source_title'] as String? ?? '',
      },
    );
  }
}

class FactCheckResult {
  const FactCheckResult({
    required this.isDummy,
    required this.service,
    required this.passMark,
    required this.scores,
  });

  /// True unless the server clearly says the scores are real.
  final bool isDummy;
  final String service;
  final double passMark;

  /// Scores by the exact fact text that was scored.
  final Map<String, FactScore> scores;

  factory FactCheckResult.fromJson(Map<String, dynamic> json) {
    final facts = json['facts'];
    final passMark = json['pass_mark'];
    if (facts is! List || passMark is! num) {
      throw const MeshyProxyException(
        'The Voxel server returned an unexpected response.',
      );
    }
    return FactCheckResult(
      isDummy: json['dummy'] != false,
      service: json['service'] as String? ?? '',
      passMark: passMark.toDouble(),
      scores: <String, FactScore>{
        for (final item in facts.whereType<Map<String, dynamic>>())
          if (item['fact'] is String)
            item['fact'] as String: FactScore(
              score: (item['score'] as num?)?.toDouble(),
              sourceTitle: item['source_title'] as String? ?? '',
              review: FactReview.fromJson(item['review']),
            ),
      },
    );
  }
}

/// A model generated earlier and saved on the Voxel server.
class SavedModel {
  const SavedModel({
    required this.id,
    required this.prompt,
    required this.glbUrl,
    this.facts = const <String>[],
    this.factsSource,
    this.createdAt,
    this.localFileUri,
    this.hidden = false,
  });

  final String id;
  final String prompt;

  /// Absolute URL of the GLB on the Voxel server.
  final String glbUrl;
  final List<String> facts;
  final String? factsSource;

  /// ISO 8601 time the server saved the model, if known.
  final String? createdAt;

  /// `file://` URI of the copy saved on this phone, if there is one.
  final String? localFileUri;

  /// Left out of the library list. Typing its name still shows it.
  final bool hidden;

  /// What the AR view should load: the phone copy when there is one,
  /// otherwise the server URL.
  String get placementUrl => localFileUri ?? glbUrl;

  SavedModel withLocalFile(String? fileUri) => SavedModel(
    id: id,
    prompt: prompt,
    glbUrl: glbUrl,
    facts: facts,
    factsSource: factsSource,
    createdAt: createdAt,
    localFileUri: fileUri,
    hidden: hidden,
  );

  static SavedModel? fromJson(
    Map<String, dynamic> json, {
    required Uri baseUri,
  }) {
    final id = json['id'];
    final prompt = json['prompt'];
    final glbPath = json['glbPath'];
    if (id is! String || prompt is! String || glbPath is! String) {
      return null;
    }
    final facts = json['facts'];
    final createdAt = json['createdAt'];
    return SavedModel(
      id: id,
      prompt: prompt,
      glbUrl: baseUri.resolve(glbPath).toString(),
      facts: facts is List
          ? facts.whereType<String>().toList(growable: false)
          : const <String>[],
      factsSource: json['factsSource'] as String?,
      createdAt: createdAt is String ? createdAt : null,
      hidden: json['hidden'] == true,
    );
  }
}

/// Words that do not change which model a prompt asks for.
const _plainWords = <String>{
  'a', 'an', 'the', 'of', 'planet', 'dwarf', 'model', '3d', //
};

/// [prompt] in lower case without its plain words: "the planet Mars" is
/// "mars", but "Mars rover" stays "mars rover".
String _nameIn(String prompt) => prompt
    .toLowerCase()
    .split(RegExp('[^a-z0-9]+'))
    .where((word) => word.isNotEmpty && !_plainWords.contains(word))
    .join(' ');

/// Which way each planet turns, seen from above: 1 is west to east, like
/// Earth. Venus, Uranus and Pluto turn the other way.
const _planetTurns = <String, int>{
  'mercury': 1, 'venus': -1, 'earth': 1, 'mars': 1, 'jupiter': 1, //
  'saturn': 1, 'uranus': -1, 'neptune': 1, 'pluto': -1,
};

/// How the AR view places a generated model. Every model stands on the
/// surface. A planet floats above it and turns slowly: `gap` is a share of
/// the model's largest side and `spin` is in degrees per second.
Map<String, Object> placementDataFor(String prompt) {
  final turn = _planetTurns[_nameIn(prompt)];
  return <String, Object>{
    'alignBottom': true,
    if (turn != null) ...<String, Object>{'gap': 0.25, 'spin': 10.0 * turn},
  };
}

/// The hidden model whose name [prompt] is, or null. "Mars rover" is not
/// "Mars", so it is left for the generator.
SavedModel? hiddenModelFor(String prompt, Iterable<SavedModel> models) {
  final name = _nameIn(prompt);
  for (final model in models) {
    if (model.hidden && model.prompt.toLowerCase() == name) return model;
  }
  return null;
}
