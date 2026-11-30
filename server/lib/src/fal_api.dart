import 'dart:convert';
import 'dart:io';

/// Default fal.ai text to 3D endpoint: Meshy 7.1 hosted on fal, textured
/// ("full" mode runs preview and refine in one request) and returns a GLB.
const String kDefaultFalModel = 'meshy/v7.1/text-to-3d';

/// fal.ai queue API used for text to 3D generation.
abstract interface class FalApi {
  /// The fal endpoint id, for logs and /healthz.
  String get model;

  Future<FalQueuedRequest> submit(String prompt);

  Future<FalQueueStatus> status(FalQueuedRequest request);

  /// Fetches the finished result and pulls out the model URLs.
  Future<FalModelResult> result(FalQueuedRequest request);
}

class FalQueuedRequest {
  const FalQueuedRequest({
    required this.requestId,
    required this.statusUrl,
    required this.responseUrl,
  });

  final String requestId;
  final Uri statusUrl;
  final Uri responseUrl;

  factory FalQueuedRequest.fromJson(Map<String, dynamic> json) {
    final id = json['request_id'];
    final statusUrl = json['status_url'];
    final responseUrl = json['response_url'];
    if (id is! String || statusUrl is! String || responseUrl is! String) {
      throw FalException(
        'fal.ai submit response was missing request_id, status_url or '
        'response_url. Received: ${jsonEncode(json)}',
      );
    }
    return FalQueuedRequest(
      requestId: id,
      statusUrl: Uri.parse(statusUrl),
      responseUrl: Uri.parse(responseUrl),
    );
  }
}

class FalQueueStatus {
  const FalQueueStatus({required this.status, this.queuePosition, this.error});

  /// IN_QUEUE, IN_PROGRESS or COMPLETED.
  final String status;
  final int? queuePosition;

  /// Set when a COMPLETED request failed.
  final String? error;

  bool get isCompleted => status == 'COMPLETED';
  bool get isQueued => status == 'IN_QUEUE';

  factory FalQueueStatus.fromJson(Map<String, dynamic> json) {
    final status = json['status'];
    if (status is! String) {
      throw FalException(
        'fal.ai status response had no status. Received: ${jsonEncode(json)}',
      );
    }
    final error = json['error'];
    final position = json['queue_position'];
    return FalQueueStatus(
      status: status,
      queuePosition: position is num ? position.toInt() : null,
      error: error is String && error.trim().isNotEmpty ? error.trim() : null,
    );
  }
}

class FalModelResult {
  const FalModelResult({required this.glbUrl, this.thumbnailUrl});

  final String glbUrl;
  final String? thumbnailUrl;

  /// Reads the GLB and thumbnail from a fal text to 3D result. Meshy on fal
  /// returns `model_glb.url`; other 3D endpoints use `model_urls.glb.url`, so
  /// both are checked, then any URL ending in .glb.
  factory FalModelResult.fromJson(Map<String, dynamic> json) {
    final glb =
        _fileUrl(json['model_glb']) ??
        _fileUrl(_mapOrNull(json['model_urls'])?['glb']) ??
        _fileUrl(json['model_mesh']) ??
        _findGlbUrl(json);
    if (glb == null) {
      throw FalException(
        'fal.ai finished but returned no GLB model. Fields: '
        '${json.keys.join(', ')}',
      );
    }
    return FalModelResult(
      glbUrl: glb,
      // Meshy and Hunyuan call the preview `thumbnail`, Tripo `rendered_image`.
      thumbnailUrl:
          _fileUrl(json['thumbnail']) ?? _fileUrl(json['rendered_image']),
    );
  }

  static Map<String, dynamic>? _mapOrNull(Object? value) =>
      value is Map<String, dynamic> ? value : null;

  static String? _fileUrl(Object? file) {
    final url = _mapOrNull(file)?['url'];
    return url is String && url.trim().isNotEmpty ? url.trim() : null;
  }

  static String? _findGlbUrl(Object? node) {
    if (node is Map<String, dynamic>) {
      final url = node['url'];
      if (url is String && Uri.tryParse(url)?.path.endsWith('.glb') == true) {
        return url;
      }
      for (final value in node.values) {
        final found = _findGlbUrl(value);
        if (found != null) return found;
      }
    } else if (node is List) {
      for (final value in node) {
        final found = _findGlbUrl(value);
        if (found != null) return found;
      }
    }
    return null;
  }
}

class FalHttpApi implements FalApi {
  FalHttpApi({
    required String apiKey,
    String? model,
    HttpClient? httpClient,
    Uri? queueBaseUri,
  }) : _apiKey = apiKey,
       model = model ?? kDefaultFalModel,
       _httpClient = httpClient ?? HttpClient(),
       _queueBaseUri = queueBaseUri ?? Uri.parse('https://queue.fal.run/');

  final String _apiKey;
  @override
  final String model;
  final HttpClient _httpClient;
  final Uri _queueBaseUri;

  /// Request body for [model]. Model specific options are only sent to the
  /// endpoints that accept them so another FAL_MODEL does not fail validation.
  Map<String, Object?> inputFor(String prompt) {
    final isMeshy = model.startsWith('meshy/');
    final isTripo = model.startsWith('tripo3d/');
    final maxPrompt = isMeshy ? 600 : 1000;
    final trimmed = prompt.length > maxPrompt
        ? prompt.substring(0, maxPrompt)
        : prompt;
    return <String, Object?>{
      'prompt': trimmed,
      if (isMeshy) ...<String, Object?>{
        'mode': 'full',
        'enable_pbr': true,
        'should_remesh': true,
        'enable_safety_checker': true,
      },
      // Tripo picks its own face count otherwise; 30k (Meshy's default) keeps
      // models light enough for smooth AR on the phone.
      if (isTripo) 'face_limit': 30000,
    };
  }

  @override
  Future<FalQueuedRequest> submit(String prompt) async {
    final json = await _requestJson(
      'POST',
      _queueBaseUri.resolve(model),
      body: inputFor(prompt),
    );
    return FalQueuedRequest.fromJson(json);
  }

  @override
  Future<FalQueueStatus> status(FalQueuedRequest request) async {
    return FalQueueStatus.fromJson(
      await _requestJson('GET', request.statusUrl),
    );
  }

  @override
  Future<FalModelResult> result(FalQueuedRequest request) async {
    return FalModelResult.fromJson(
      await _requestJson('GET', request.responseUrl),
    );
  }

  Future<Map<String, dynamic>> _requestJson(
    String method,
    Uri uri, {
    Map<String, Object?>? body,
  }) async {
    final request = await _httpClient
        .openUrl(method, uri)
        .timeout(const Duration(seconds: 30));
    request.headers.set(HttpHeaders.authorizationHeader, 'Key $_apiKey');
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (body != null) {
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      request.write(jsonEncode(body));
    }
    final response = await request.close().timeout(const Duration(seconds: 60));
    final text = await response.transform(utf8.decoder).join();
    Object? decoded;
    try {
      decoded = text.isEmpty ? null : jsonDecode(text);
    } on FormatException {
      decoded = null;
    }

    if (response.statusCode >= HttpStatus.badRequest) {
      final detail = errorMessageFrom(decoded);
      final prefix = switch (response.statusCode) {
        HttpStatus.unauthorized || HttpStatus.forbidden =>
          'fal.ai rejected the API key (check FAL_KEY)',
        _ => 'fal.ai request failed with HTTP ${response.statusCode}',
      };
      throw FalException(detail == null ? '$prefix.' : '$prefix: $detail');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FalException('fal.ai returned an unexpected response.');
    }
    return decoded;
  }

  /// fal errors come as {"detail": "..."} or {"detail": [{"msg": "..."}]}.
  static String? errorMessageFrom(Object? body) {
    if (body is! Map<String, dynamic>) return null;
    final detail = body['detail'] ?? body['error'] ?? body['message'];
    if (detail is String && detail.trim().isNotEmpty) return detail.trim();
    if (detail is List) {
      final messages = detail
          .map((d) => d is Map<String, dynamic> ? d['msg'] : d)
          .whereType<String>()
          .where((m) => m.trim().isNotEmpty);
      if (messages.isNotEmpty) return messages.join('; ');
    }
    return null;
  }
}

class FalException implements Exception {
  const FalException(this.message);

  final String message;

  @override
  String toString() => 'FalException: $message';
}
