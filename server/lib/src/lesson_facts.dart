import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Six short educational facts about a topic, plus where they came from.
class LessonFacts {
  const LessonFacts({
    required this.topic,
    required this.facts,
    required this.source,
  });

  final String topic;
  final List<String> facts;

  /// Human readable label, for example "IBM watsonx.ai (ibm/granite-4-h-small)"
  /// or "Langflow + IBM watsonx.ai (ibm/granite-4-h-small)".
  final String source;

  Map<String, Object?> toJson() => <String, Object?>{
    'topic': topic,
    'facts': facts,
    'source': source,
  };
}

abstract interface class FactsProvider {
  /// Short name used in logs and the health check.
  String get name;

  Future<LessonFacts> factsFor(String topic);
}

class FactsException implements Exception {
  const FactsException(this.message, {this.mayWorkAgain = false});

  final String message;

  /// True when the same question may get an answer a moment later.
  final bool mayWorkAgain;

  @override
  String toString() => 'FactsException: $message';
}

/// System prompt for Gemini and watsonx.ai. Adapted from the team's original Voxel
/// "six facts" prompt design.
const String kFactsSystemPrompt = '''
You are an educational research assistant for a classroom AR app.
The user gives you one topic. Write exactly six facts about it.

Rules:
- Every fact must be accurate. Do not invent information.
- Every fact must be different and cover a different aspect of the topic.
- Each fact is one or two short sentences a high school student understands.
- Include one surprising or memorable fact.

Return ONLY valid JSON, with no Markdown and no code fences, using exactly this schema:
{"topic": "", "fact1": "", "fact2": "", "fact3": "", "fact4": "", "fact5": "", "fact6": ""}
''';

/// Pulls a [LessonFacts] out of model text. Accepts the
/// `{topic, fact1..fact6}` schema or a `{topic, facts: [...]}` array, and
/// tolerates code fences or chatter around the JSON object.
LessonFacts parseLessonFacts(
  String rawText, {
  required String fallbackTopic,
  required String source,
}) {
  var text = rawText.trim();
  text = text.replaceAll(RegExp(r'```(?:json)?', caseSensitive: false), '');
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start < 0 || end <= start) {
    throw const FactsException(
      'The model did not return a JSON object.',
      mayWorkAgain: true,
    );
  }

  Object? decoded;
  try {
    decoded = jsonDecode(text.substring(start, end + 1));
  } on FormatException {
    throw const FactsException(
      'The model returned malformed JSON.',
      mayWorkAgain: true,
    );
  }
  if (decoded is! Map<String, dynamic>) {
    throw const FactsException('The model returned JSON that is not an object.');
  }

  final facts = <String>[];
  final listValue = decoded['facts'];
  if (listValue is List) {
    for (final item in listValue) {
      if (item is String && item.trim().isNotEmpty) facts.add(item.trim());
    }
  }
  if (facts.isEmpty) {
    final keys = decoded.keys
        .where((key) => RegExp(r'^fact_?\d+$').hasMatch(key))
        .toList()
      ..sort((a, b) => _factIndex(a).compareTo(_factIndex(b)));
    for (final key in keys) {
      final value = decoded[key];
      if (value is String && value.trim().isNotEmpty) facts.add(value.trim());
    }
  }
  if (facts.isEmpty) {
    throw const FactsException(
      'The model response contained no facts.',
      mayWorkAgain: true,
    );
  }

  final topicValue = decoded['topic'];
  final topic = topicValue is String && topicValue.trim().isNotEmpty
      ? topicValue.trim()
      : fallbackTopic;

  return LessonFacts(
    topic: topic,
    facts: facts.take(6).toList(growable: false),
    source: source,
  );
}

int _factIndex(String key) =>
    int.tryParse(key.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;

/// Runs the Voxel facts flow in Langflow (which calls watsonx.ai Granite)
/// through Langflow's `/api/v1/run/{flow}` endpoint.
class LangflowFactsProvider implements FactsProvider {
  LangflowFactsProvider({
    required Uri baseUri,
    required String flowId,
    String? apiKey,
    String sourceLabel = 'Langflow + IBM watsonx.ai',
    // All the timeouts together must stay under the app's 90 second request
    // timeout, so the server shortens this one when Gemini goes first.
    Duration timeout = const Duration(seconds: 40),
    HttpClient? httpClient,
  }) : _baseUri = baseUri,
       _flowId = flowId,
       _apiKey = apiKey,
       _sourceLabel = sourceLabel,
       _timeout = timeout,
       _httpClient = httpClient ?? HttpClient();

  final Uri _baseUri;
  final String _flowId;
  final String? _apiKey;
  final String _sourceLabel;
  final Duration _timeout;
  final HttpClient _httpClient;

  String get flowId => _flowId;

  @override
  String get name => 'langflow';

  @override
  Future<LessonFacts> factsFor(String topic) async {
    final uri = _baseUri.replace(
      pathSegments: <String>[
        ..._baseUri.pathSegments.where((s) => s.isNotEmpty),
        'api',
        'v1',
        'run',
        _flowId,
      ],
      queryParameters: const <String, String>{'stream': 'false'},
    );

    final apiKey = _apiKey;
    final body = await _postJson(
      _httpClient,
      uri,
      <String, Object?>{
        'input_value': topic,
        'input_type': 'chat',
        'output_type': 'chat',
      },
      headers: <String, String>{
        if (apiKey != null && apiKey.isNotEmpty) 'x-api-key': apiKey,
      },
      timeout: _timeout,
      serviceName: 'Langflow',
    );

    // The answer is usually at outputs[0].outputs[0].results.message.text,
    // but the nesting differs between Langflow versions, so search for any
    // message text that holds the JSON.
    final candidates = <String>[];
    _collectTexts(body, candidates);
    FactsException? lastError;
    for (final text in candidates.reversed) {
      try {
        return parseLessonFacts(
          text,
          fallbackTopic: topic,
          source: _sourceLabel,
        );
      } on FactsException catch (error) {
        lastError = error;
      }
    }
    throw lastError ??
        const FactsException('Langflow returned no chat message text.');
  }

  static void _collectTexts(Object? node, List<String> out) {
    if (node is Map) {
      final text = node['text'];
      if (text is String && text.contains('{')) out.add(text);
      for (final value in node.values) {
        _collectTexts(value, out);
      }
    } else if (node is List) {
      for (final value in node) {
        _collectTexts(value, out);
      }
    }
  }
}

/// Calls Google's Gemini API. It gets the same prompt as Granite.
class GeminiFactsProvider implements FactsProvider {
  GeminiFactsProvider({
    required String apiKey,
    String modelId = 'gemini-helium',
    Uri? baseUri,
    Duration timeout = const Duration(seconds: 25),
    Duration retryPause = const Duration(seconds: 1),
    HttpClient? httpClient,
  }) : _apiKey = apiKey,
       _modelId = modelId,
       _retryPause = retryPause,
       _baseUri =
           baseUri ?? Uri.parse('https://generativelanguage.googleapis.com'),
       _timeout = timeout,
       _httpClient = httpClient ?? HttpClient();

  final String _apiKey;
  final String _modelId;
  final Uri _baseUri;
  final Duration _timeout;
  final Duration _retryPause;
  final HttpClient _httpClient;

  @override
  String get name => 'gemini';

  /// Google often turns a free key away when it is busy, then answers the
  /// next request. All the tries together stay within [_timeout].
  @override
  Future<LessonFacts> factsFor(String topic) async {
    final clock = Stopwatch()..start();
    for (var triesLeft = 2; ; triesLeft--) {
      try {
        return await _ask(topic, _timeout - clock.elapsed);
      } on FactsException catch (error) {
        final hasTime = clock.elapsed + _retryPause < _timeout;
        if (!error.mayWorkAgain || triesLeft == 0 || !hasTime) rethrow;
        await Future<void>.delayed(_retryPause);
      }
    }
  }

  Future<LessonFacts> _ask(String topic, Duration timeout) async {
    final body = await _postJson(
      _httpClient,
      _baseUri.replace(path: '/v1beta/models/$_modelId:generateContent'),
      <String, Object?>{
        'systemInstruction': <String, Object?>{
          'parts': <Map<String, String>>[
            <String, String>{'text': kFactsSystemPrompt},
          ],
        },
        'contents': <Map<String, Object?>>[
          <String, Object?>{
            'role': 'user',
            'parts': <Map<String, String>>[
              <String, String>{'text': 'Topic: $topic'},
            ],
          },
        ],
        'generationConfig': <String, Object?>{
          'responseMimeType': 'application/json',
        },
      },
      headers: <String, String>{'x-goog-api-key': _apiKey},
      timeout: timeout,
      serviceName: 'Gemini',
    );

    final text = switch (body) {
      {'candidates': [{'content': {'parts': final List<Object?> parts}}, ...]} =>
        parts
            .whereType<Map<String, dynamic>>()
            .where((part) => part['thought'] != true)
            .map((part) => part['text'])
            .whereType<String>()
            .join(),
      _ => '',
    };
    if (text.trim().isEmpty) {
      throw const FactsException(
        'Gemini returned an empty message.',
        mayWorkAgain: true,
      );
    }
    return parseLessonFacts(
      text,
      fallbackTopic: topic,
      source: 'Google Gemini ($_modelId)',
    );
  }
}

/// Calls IBM watsonx.ai's chat API directly with a Granite model.
class WatsonxFactsProvider implements FactsProvider {
  WatsonxFactsProvider({
    required String apiKey,
    required String projectId,
    Uri? baseUri,
    String modelId = 'ibm/granite-4-h-small',
    Uri? iamUri,
    Duration timeout = const Duration(seconds: 45),
    HttpClient? httpClient,
  }) : _apiKey = apiKey,
       _projectId = projectId,
       _baseUri = baseUri ?? Uri.parse('https://us-south.ml.cloud.ibm.com'),
       _modelId = modelId,
       _iamUri = iamUri ?? Uri.parse('https://iam.cloud.ibm.com/identity/token'),
       _timeout = timeout,
       _httpClient = httpClient ?? HttpClient();

  final String _apiKey;
  final String _projectId;
  final Uri _baseUri;
  final String _modelId;
  final Uri _iamUri;
  final Duration _timeout;
  final HttpClient _httpClient;

  String? _accessToken;
  DateTime _tokenExpiresAt = DateTime.fromMillisecondsSinceEpoch(0);

  String get modelId => _modelId;

  @override
  String get name => 'watsonx';

  @override
  Future<LessonFacts> factsFor(String topic) async {
    final token = await _token();
    final uri = _baseUri.replace(
      path: '/ml/v1/text/chat',
      queryParameters: const <String, String>{'version': '2025-10-25'},
    );
    final body = await _postJson(
      _httpClient,
      uri,
      <String, Object?>{
        'model_id': _modelId,
        'project_id': _projectId,
        'temperature': 0.2,
        'messages': <Map<String, String>>[
          <String, String>{'role': 'system', 'content': kFactsSystemPrompt},
          <String, String>{'role': 'user', 'content': 'Topic: $topic'},
        ],
      },
      headers: <String, String>{'Authorization': 'Bearer $token'},
      timeout: _timeout,
      serviceName: 'watsonx.ai',
    );

    final choices = body['choices'];
    if (choices is! List || choices.isEmpty) {
      throw const FactsException('watsonx.ai returned no choices.');
    }
    final message = (choices.first as Map?)?['message'];
    final content = message is Map ? message['content'] : null;
    if (content is! String || content.trim().isEmpty) {
      throw const FactsException('watsonx.ai returned an empty message.');
    }
    return parseLessonFacts(
      content,
      fallbackTopic: topic,
      source: 'IBM watsonx.ai ($_modelId)',
    );
  }

  Future<String> _token() async {
    final cached = _accessToken;
    if (cached != null && DateTime.now().isBefore(_tokenExpiresAt)) {
      return cached;
    }

    final request = await _httpClient.postUrl(_iamUri).timeout(_timeout);
    request.headers.set(
      HttpHeaders.contentTypeHeader,
      'application/x-www-form-urlencoded',
    );
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.write(
      'grant_type=${Uri.encodeQueryComponent('urn:ibm:params:oauth:grant-type:apikey')}'
      '&apikey=${Uri.encodeQueryComponent(_apiKey)}',
    );
    final response = await request.close().timeout(_timeout);
    final text = await response.transform(utf8.decoder).join();
    if (response.statusCode >= 400) {
      throw FactsException(
        'IBM Cloud IAM rejected the watsonx API key (HTTP ${response.statusCode}).',
      );
    }
    final decoded = jsonDecode(text);
    final token = decoded is Map ? decoded['access_token'] : null;
    final expiresIn = decoded is Map ? decoded['expires_in'] : null;
    if (token is! String || token.isEmpty) {
      throw const FactsException('IBM Cloud IAM returned no access token.');
    }
    _accessToken = token;
    // Refresh five minutes early.
    final seconds = expiresIn is num ? expiresIn.toInt() : 3600;
    _tokenExpiresAt = DateTime.now().add(Duration(seconds: seconds - 300));
    return token;
  }
}

/// Tries each provider in order and returns the first success, so facts still
/// appear if Gemini has no internet or Langflow is closed.
class FallbackFactsProvider implements FactsProvider {
  FallbackFactsProvider(this._providers, {void Function(String)? log})
    : _log = log ?? stdout.writeln;

  final List<FactsProvider> _providers;
  final void Function(String) _log;

  @override
  String get name => _providers.map((p) => p.name).join('>');

  @override
  Future<LessonFacts> factsFor(String topic) async {
    if (_providers.isEmpty) {
      throw const FactsException('No facts provider is configured.');
    }
    Object? lastError;
    for (final provider in _providers) {
      try {
        return await provider.factsFor(topic);
      } catch (error) {
        lastError = error;
        _log('[facts] ${provider.name} failed for "$topic": $error');
      }
    }
    if (lastError is FactsException) throw lastError;
    throw FactsException('All facts providers failed: $lastError');
  }
}

/// Remembers answers per topic so repeat topics come back instantly.
class CachingFactsProvider implements FactsProvider {
  CachingFactsProvider(this._inner);

  final FactsProvider _inner;
  final Map<String, Future<LessonFacts>> _cache = <String, Future<LessonFacts>>{};

  @override
  String get name => _inner.name;

  @override
  Future<LessonFacts> factsFor(String topic) {
    final key = topic.trim().toLowerCase();
    final existing = _cache[key];
    if (existing != null) return existing;
    final future = _inner.factsFor(topic);
    _cache[key] = future;
    // Do not cache failures.
    future.catchError((Object _) {
      _cache.remove(key);
      return const LessonFacts(topic: '', facts: <String>[], source: '');
    });
    return future;
  }
}

Future<Map<String, dynamic>> _postJson(
  HttpClient client,
  Uri uri,
  Map<String, Object?> body, {
  required Map<String, String> headers,
  required Duration timeout,
  required String serviceName,
}) async {
  try {
    final request = await client.postUrl(uri).timeout(timeout);
    request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    headers.forEach(request.headers.set);
    request.write(jsonEncode(body));
    final response = await request.close().timeout(timeout);
    final text = await response.transform(utf8.decoder).join().timeout(timeout);
    if (response.statusCode >= 400) {
      final snippet = text.length > 300 ? '${text.substring(0, 300)}...' : text;
      throw FactsException(
        '$serviceName returned HTTP ${response.statusCode}: $snippet',
        mayWorkAgain: response.statusCode == 500 || response.statusCode == 503,
      );
    }
    final decoded = text.isEmpty ? null : jsonDecode(text);
    if (decoded is! Map<String, dynamic>) {
      throw FactsException('$serviceName returned an unexpected payload.');
    }
    return decoded;
  } on TimeoutException {
    throw FactsException(
      '$serviceName did not answer within ${timeout.inSeconds} seconds.',
    );
  } on SocketException catch (error) {
    throw FactsException('Could not reach $serviceName at $uri (${error.message}).');
  }
}
