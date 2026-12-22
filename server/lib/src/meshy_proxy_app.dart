import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:shelf/shelf.dart';

import 'fal_api.dart';
import 'lesson_facts.dart';
import 'model_library.dart';

export 'fal_api.dart';

/// Estimated share of a fal.ai generation that is done after [elapsed]
/// running time. Eases toward 1 and reaches about 0.9 at [typical]; capped
/// below 1 so the bar only fills when the model is actually ready.
double falProgressFraction(Duration elapsed, Duration typical) {
  if (elapsed <= Duration.zero || typical <= Duration.zero) return 0;
  final t = elapsed.inMilliseconds / typical.inMilliseconds;
  return min(0.97, 1 - exp(-2.3 * t));
}

class MeshyProxyApp {
  /// Generates models with fal.ai when [falApi] is given, otherwise with
  /// Meshy's own API. The job JSON the app sees is the same either way.
  MeshyProxyApp({
    MeshyApi? meshyApi,
    FalApi? falApi,
    FactsProvider? factsProvider,
    ModelLibrary? library,
    Duration? pollInterval,
    Duration? stageTimeout,
    Duration? falTypicalDuration,
    Uri? factCheckUri,
    Duration factCheckTimeout = const Duration(seconds: 85),
  }) : assert(meshyApi != null || falApi != null),
       _meshyApi = meshyApi,
       _falApi = falApi,
       _factsProvider = factsProvider,
       _library = library,
       _factCheckUri = factCheckUri,
       _factCheckTimeout = factCheckTimeout,
       _pollInterval = pollInterval ?? const Duration(seconds: 5),
       _stageTimeout = stageTimeout ?? const Duration(minutes: 12),
       _falTypicalDuration =
           falTypicalDuration ?? const Duration(seconds: 150);

  final MeshyApi? _meshyApi;
  final FalApi? _falApi;
  final Duration _falTypicalDuration;
  final FactsProvider? _factsProvider;
  final ModelLibrary? _library;

  /// The scoring server in `governance/`. Its timeout stays under the app's
  /// 90 second request timeout.
  final Uri? _factCheckUri;
  final Duration _factCheckTimeout;
  final Duration _pollInterval;
  final Duration _stageTimeout;
  final Map<String, MeshyJob> _jobs = <String, MeshyJob>{};
  final Map<String, Future<void>> _runningJobs = <String, Future<void>>{};
  final Random _random = Random.secure();

  Handler get handler => (Request request) async {
    final pathSegments = request.url.pathSegments;

    if (request.method == 'GET' && request.url.path == 'healthz') {
      return _jsonResponse(HttpStatus.ok, <String, Object?>{
        'ok': true,
        'generator': _falApi != null ? 'fal:${_falApi.model}' : 'meshy',
        'facts': _factsProvider?.name,
      });
    }

    if (request.method == 'POST' && request.url.path == 'api/facts') {
      return _createFacts(request);
    }

    if (request.url.path == 'api/fact-check') {
      if (request.method == 'GET') return _askScorer('GET', '/api/plan');
      if (request.method == 'POST') return _askScorer('POST', '/api/score');
    }

    if (request.method == 'GET' && request.url.path == 'api/models') {
      return _jsonResponse(HttpStatus.ok, <String, Object?>{
        'models': (_library?.models ?? const <SavedModel>[])
            .map((m) => m.toJson())
            .toList(),
      });
    }

    if (request.method == 'GET' &&
        pathSegments.length == 2 &&
        pathSegments[0] == 'models') {
      final file = _library?.fileFor(pathSegments[1]);
      if (file == null || !await file.exists()) {
        return _jsonResponse(HttpStatus.notFound, <String, Object?>{
          'error': 'Model not found.',
        });
      }
      return Response.ok(
        file.openRead(),
        headers: <String, String>{
          HttpHeaders.contentTypeHeader: 'model/gltf-binary',
          HttpHeaders.contentLengthHeader: '${await file.length()}',
        },
      );
    }

    if (request.method == 'POST' &&
        pathSegments.length == 3 &&
        pathSegments[0] == 'api' &&
        pathSegments[1] == 'meshy' &&
        pathSegments[2] == 'generate') {
      return _createGenerationJob(request);
    }

    if (request.method == 'GET' &&
        pathSegments.length == 4 &&
        pathSegments[0] == 'api' &&
        pathSegments[1] == 'meshy' &&
        pathSegments[2] == 'generate') {
      return _getGenerationJob(pathSegments[3]);
    }

    return _jsonResponse(HttpStatus.notFound, <String, Object?>{
      'error': 'Route not found.',
    });
  };

  Future<void> waitForJob(String jobId) async {
    final future = _runningJobs[jobId];
    if (future != null) {
      await future;
    }
  }

  Future<Response> _createGenerationJob(Request request) async {
    Map<String, dynamic> payload;
    try {
      final rawBody = await request.readAsString();
      final decoded = rawBody.isEmpty
          ? const <String, dynamic>{}
          : jsonDecode(rawBody);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Request body must be a JSON object.');
      }
      payload = decoded;
    } on FormatException catch (error) {
      return _jsonResponse(HttpStatus.badRequest, <String, Object?>{
        'error': 'Invalid JSON body: ${error.message}',
      });
    }

    final prompt = (payload['prompt'] as String?)?.trim() ?? '';
    if (prompt.isEmpty) {
      return _jsonResponse(HttpStatus.badRequest, <String, Object?>{
        'error': 'The "prompt" field must be a non-empty string.',
      });
    }

    final jobId = _nextJobId();
    final now = DateTime.now().toUtc();
    final job = MeshyJob(
      jobId: jobId,
      prompt: prompt,
      createdAt: now,
      updatedAt: now,
      factsStatus: _factsProvider == null
          ? FactsStatus.disabled
          : FactsStatus.pending,
    );
    _jobs[jobId] = job;

    final factsFuture = _runFacts(jobId, prompt);
    final future = Future.wait<void>(<Future<void>>[
      _runJob(jobId),
      factsFuture,
    ]).then((_) => _saveToLibrary(jobId)).whenComplete(() {
      _runningJobs.remove(jobId);
    });
    _runningJobs[jobId] = future;
    unawaited(future);

    return _jsonResponse(HttpStatus.accepted, job.toJson());
  }

  Response _getGenerationJob(String jobId) {
    final job = _jobs[jobId];
    if (job == null) {
      return _jsonResponse(HttpStatus.notFound, <String, Object?>{
        'error': 'Generation job "$jobId" was not found.',
      });
    }

    return _jsonResponse(HttpStatus.ok, job.toJson());
  }

  Future<Response> _createFacts(Request request) async {
    final provider = _factsProvider;
    if (provider == null) {
      return _jsonResponse(HttpStatus.serviceUnavailable, <String, Object?>{
        'error': 'watsonx.ai is not configured on the proxy.',
      });
    }

    String topic;
    try {
      final rawBody = await request.readAsString();
      final decoded = rawBody.isEmpty ? null : jsonDecode(rawBody);
      topic = decoded is Map<String, dynamic>
          ? ((decoded['topic'] as String?)?.trim() ?? '')
          : '';
    } on FormatException catch (error) {
      return _jsonResponse(HttpStatus.badRequest, <String, Object?>{
        'error': 'Invalid JSON body: ${error.message}',
      });
    }
    if (topic.isEmpty) {
      return _jsonResponse(HttpStatus.badRequest, <String, Object?>{
        'error': 'The "topic" field must be a non-empty string.',
      });
    }

    try {
      final facts = await provider.factsFor(topic);
      stdout.writeln('[facts] topic="$topic" source=${facts.source}');
      return _jsonResponse(HttpStatus.ok, facts.toJson());
    } catch (error) {
      stdout.writeln('[facts] topic="$topic" error=$error');
      return _jsonResponse(HttpStatus.badGateway, <String, Object?>{
        'error': error is FactsException ? error.message : error.toString(),
      });
    }
  }

  /// Passes the check to the scoring server and returns its reply as it is,
  /// including whether the scores are dummy or real.
  Future<Response> _askScorer(String method, String path) async {
    final uri = _factCheckUri;
    if (uri == null) {
      return _jsonResponse(HttpStatus.serviceUnavailable, <String, Object?>{
        'error': 'Fact checking is not set up on the Voxel server.',
      });
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client.openUrl(method, uri.replace(path: path));
      request.contentLength = 0;
      final response = await request.close().timeout(_factCheckTimeout);
      final body = jsonDecode(await response.transform(utf8.decoder).join());
      if (body is! Map<String, dynamic>) {
        throw const FormatException('not a JSON object');
      }
      stdout.writeln('[fact-check] $path HTTP ${response.statusCode}');
      return _jsonResponse(response.statusCode, body);
    } on Exception catch (error) {
      stdout.writeln('[fact-check] error=$error');
      return _jsonResponse(HttpStatus.badGateway, <String, Object?>{
        'error': switch (error) {
          SocketException() => 'The scoring server is not running.',
          TimeoutException() => 'The scoring server took too long.',
          _ => 'The scoring server sent an unknown reply.',
        },
      });
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _saveToLibrary(String jobId) async {
    final library = _library;
    final job = _jobs[jobId];
    if (library == null ||
        job == null ||
        job.status != MeshyJobStatus.completed ||
        job.glbUrl == null) {
      return;
    }
    try {
      final saved = await library.save(
        id: job.jobId,
        prompt: job.prompt,
        glbUrl: job.glbUrl!,
        facts: job.facts,
        factsSource: job.factsSource,
        thumbnailUrl: job.thumbnailUrl,
      );
      stdout.writeln('[library] saved "${job.prompt}" as ${saved.glbPath}');
    } catch (error) {
      stdout.writeln('[library] could not save "${job.prompt}": $error');
    }
  }

  Future<void> _runFacts(String jobId, String prompt) async {
    final provider = _factsProvider;
    if (provider == null) return;
    try {
      final facts = await provider.factsFor(prompt);
      _updateFacts(
        jobId,
        status: FactsStatus.ready,
        facts: facts.facts,
        source: facts.source,
      );
    } catch (error) {
      _updateFacts(
        jobId,
        status: FactsStatus.error,
        error: error is FactsException ? error.message : error.toString(),
      );
    }
  }

  Future<void> _runJob(String jobId) async {
    final falApi = _falApi;
    if (falApi != null) {
      return _runFalJob(jobId, falApi);
    }
    final meshyApi = _meshyApi!;
    try {
      final job = _requireJob(jobId);
      final previewTask = await meshyApi.createPreviewTask(job.prompt);

      _updateJob(
        jobId,
        status: MeshyJobStatus.previewing,
        stage: 'preview',
        previewTaskId: previewTask.taskId,
        activeTaskId: previewTask.taskId,
        thumbnailUrl: previewTask.thumbnailUrl,
      );

      final completedPreviewTask = await _pollTask(
        jobId,
        previewTask.taskId,
        stageLabel: 'preview',
      );

      final refineTask = await meshyApi.createRefineTask(
        previewTaskId: completedPreviewTask.id,
        prompt: job.prompt,
      );

      _updateJob(
        jobId,
        status: MeshyJobStatus.refining,
        stage: 'refine',
        previewTaskId: completedPreviewTask.id,
        refineTaskId: refineTask.taskId,
        activeTaskId: refineTask.taskId,
        thumbnailUrl:
            completedPreviewTask.thumbnailUrl ?? refineTask.thumbnailUrl,
      );

      final completedRefineTask = await _pollTask(
        jobId,
        refineTask.taskId,
        stageLabel: 'refine',
      );

      final glbUrl = completedRefineTask.glbUrl;
      if (glbUrl == null || glbUrl.isEmpty) {
        throw MeshyTaskException(
          'Meshy completed the refine task but did not return a GLB model URL.',
        );
      }

      _updateJob(
        jobId,
        status: MeshyJobStatus.completed,
        stage: 'refine',
        previewTaskId: completedPreviewTask.id,
        refineTaskId: completedRefineTask.id,
        glbUrl: glbUrl,
        activeTaskId: completedRefineTask.id,
        meshyStatus: completedRefineTask.status,
        progress: completedRefineTask.progress,
        meshyError: completedRefineTask.errorMessage,
        thumbnailUrl:
            completedRefineTask.thumbnailUrl ??
            completedPreviewTask.thumbnailUrl,
        error: null,
      );
    } catch (error) {
      _updateJob(
        jobId,
        status: MeshyJobStatus.error,
        error: _normalizeErrorMessage(error),
      );
    }
  }

  /// One fal.ai request does preview and texturing together and reports no
  /// percentage, so progress is estimated from elapsed time and shown as the
  /// app's two stages: shape for the first half, textures for the second.
  Future<void> _runFalJob(String jobId, FalApi falApi) async {
    try {
      final job = _requireJob(jobId);
      final request = await falApi.submit(job.prompt);
      _updateJob(
        jobId,
        status: MeshyJobStatus.previewing,
        stage: 'preview',
        previewTaskId: request.requestId,
        activeTaskId: request.requestId,
        meshyStatus: 'IN_QUEUE',
        progress: 0,
      );

      final deadline = DateTime.now().add(_stageTimeout);
      DateTime? startedAt;
      while (true) {
        final status = await falApi.status(request);
        if (status.isCompleted) {
          if (status.error != null) {
            throw FalException(status.error!);
          }
          break;
        }
        if (!status.isQueued) {
          startedAt ??= DateTime.now();
        }
        final elapsed = startedAt == null
            ? Duration.zero
            : DateTime.now().difference(startedAt);
        final fraction = falProgressFraction(elapsed, _falTypicalDuration);
        final refining = fraction >= 0.5;
        _updateJob(
          jobId,
          status: refining ? MeshyJobStatus.refining : MeshyJobStatus.previewing,
          stage: refining ? 'refine' : 'preview',
          refineTaskId: refining ? request.requestId : null,
          meshyStatus: status.status,
          progress: _roundProgress(
            (refining ? fraction - 0.5 : fraction) * 200,
          ),
        );

        if (DateTime.now().isAfter(deadline)) {
          throw FalException(
            'fal.ai generation timed out after ${_stageTimeout.inMinutes} '
            'minutes.',
          );
        }
        await Future<void>.delayed(_pollInterval);
      }

      final result = await falApi.result(request);
      _updateJob(
        jobId,
        status: MeshyJobStatus.completed,
        stage: 'refine',
        refineTaskId: request.requestId,
        activeTaskId: request.requestId,
        glbUrl: result.glbUrl,
        thumbnailUrl: result.thumbnailUrl,
        meshyStatus: 'COMPLETED',
        progress: 100,
        error: null,
      );
    } catch (error) {
      _updateJob(
        jobId,
        status: MeshyJobStatus.error,
        error: _normalizeErrorMessage(error),
      );
    }
  }

  double _roundProgress(double value) =>
      (value.clamp(0.0, 99.0) * 10).roundToDouble() / 10;

  Future<MeshyTask> _pollTask(
    String jobId,
    String taskId, {
    required String stageLabel,
  }) async {
    final deadline = DateTime.now().add(_stageTimeout);

    while (true) {
      final task = await _meshyApi!.getTask(taskId);
      _updateJob(
        jobId,
        status: stageLabel == 'preview'
            ? MeshyJobStatus.previewing
            : MeshyJobStatus.refining,
        stage: stageLabel,
        activeTaskId: task.id,
        meshyStatus: task.status,
        progress: task.progress,
        meshyError: task.errorMessage,
        thumbnailUrl: task.thumbnailUrl,
      );
      if (task.isCompleted) {
        return task;
      }
      if (task.isFailed) {
        throw MeshyTaskException(
          task.errorMessage ??
              'Meshy reported that the $stageLabel task failed.',
        );
      }

      if (DateTime.now().isAfter(deadline)) {
        throw MeshyTaskException(
          'Meshy $stageLabel generation timed out after '
          '${_stageTimeout.inMinutes} minutes.',
        );
      }

      await Future<void>.delayed(_pollInterval);
    }
  }

  MeshyJob _requireJob(String jobId) {
    final job = _jobs[jobId];
    if (job == null) {
      throw StateError('Generation job "$jobId" does not exist.');
    }
    return job;
  }

  void _updateJob(
    String jobId, {
    MeshyJobStatus? status,
    String? stage,
    String? previewTaskId,
    String? refineTaskId,
    String? glbUrl,
    String? activeTaskId,
    String? meshyStatus,
    double? progress,
    String? meshyError,
    String? thumbnailUrl,
    String? error,
  }) {
    final current = _requireJob(jobId);
    final next = current.copyWith(
      status: status,
      stage: stage,
      previewTaskId: previewTaskId,
      refineTaskId: refineTaskId,
      glbUrl: glbUrl,
      activeTaskId: activeTaskId,
      meshyStatus: meshyStatus,
      progress: progress,
      meshyError: meshyError,
      thumbnailUrl: thumbnailUrl,
      error: error,
    );
    _storeJob(current, next);
  }

  /// Updates only the facts fields, leaving the Meshy fields untouched.
  void _updateFacts(
    String jobId, {
    required FactsStatus status,
    List<String>? facts,
    String? source,
    String? error,
  }) {
    final current = _requireJob(jobId);
    final next = current.copyWith(
      factsStatus: status,
      facts: facts,
      factsSource: source,
      factsError: error,
    );
    _storeJob(current, next);
  }

  void _storeJob(MeshyJob current, MeshyJob next) {
    if (!_hasMeaningfulJobChange(current, next)) {
      return;
    }

    final stamped = next.copyWith(updatedAt: DateTime.now().toUtc());
    _jobs[stamped.jobId] = stamped;
    _logJobUpdate(current, stamped);
  }

  Response _jsonResponse(int statusCode, Map<String, Object?> body) {
    return Response(
      statusCode,
      body: jsonEncode(body),
      headers: const <String, String>{
        HttpHeaders.contentTypeHeader: 'application/json; charset=utf-8',
      },
    );
  }

  String _nextJobId() {
    final timestamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final entropy = _random.nextInt(1 << 32).toRadixString(36).padLeft(7, '0');
    return '$timestamp$entropy';
  }

  String _normalizeErrorMessage(Object error) {
    if (error is MeshyHttpException) {
      return error.message;
    }
    if (error is MeshyTaskException) {
      return error.message;
    }
    if (error is FalException) {
      return error.message;
    }
    return error.toString();
  }

  bool _hasMeaningfulJobChange(MeshyJob current, MeshyJob next) {
    return current.status != next.status ||
        current.stage != next.stage ||
        current.previewTaskId != next.previewTaskId ||
        current.refineTaskId != next.refineTaskId ||
        current.glbUrl != next.glbUrl ||
        current.activeTaskId != next.activeTaskId ||
        current.meshyStatus != next.meshyStatus ||
        current.progress != next.progress ||
        current.meshyError != next.meshyError ||
        current.thumbnailUrl != next.thumbnailUrl ||
        current.error != next.error ||
        current.factsStatus != next.factsStatus ||
        current.factsSource != next.factsSource ||
        current.factsError != next.factsError ||
        !identical(current.facts, next.facts);
  }

  void _logJobUpdate(MeshyJob previous, MeshyJob current) {
    final progressLabel = current.progress == null
        ? null
        : '${_formatProgress(current.progress!)}%';
    final fields = <String>[
      '[meshy]',
      'job=${current.jobId}',
      'status=${current.status.name}',
      if (current.stage != null) 'stage=${current.stage}',
      if (current.meshyStatus != null) 'meshy=${current.meshyStatus}',
      if (progressLabel != null) 'progress=$progressLabel',
      if (current.activeTaskId != null) 'task=${current.activeTaskId}',
      if (current.error != null && current.error != previous.error)
        'error=${current.error}',
      if (current.factsStatus != previous.factsStatus)
        'facts=${current.factsStatus.name}',
    ];
    stdout.writeln(fields.join(' '));
  }

  String _formatProgress(double progress) {
    if (progress == progress.roundToDouble()) {
      return progress.toStringAsFixed(0);
    }
    return progress.toStringAsFixed(1);
  }
}

enum MeshyJobStatus { submitting, previewing, refining, completed, error }

enum FactsStatus { disabled, pending, ready, error }

class MeshyJob {
  const MeshyJob({
    required this.jobId,
    required this.prompt,
    required this.createdAt,
    required this.updatedAt,
    this.status = MeshyJobStatus.submitting,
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
    this.factsStatus = FactsStatus.disabled,
    this.facts = const <String>[],
    this.factsSource,
    this.factsError,
  });

  final String jobId;
  final String prompt;
  final DateTime createdAt;
  final DateTime updatedAt;
  final MeshyJobStatus status;
  final String? stage;
  final String? previewTaskId;
  final String? refineTaskId;
  final String? glbUrl;
  final String? activeTaskId;
  final String? meshyStatus;
  final double? progress;
  final String? meshyError;
  final String? thumbnailUrl;
  final String? error;
  final FactsStatus factsStatus;
  final List<String> facts;
  final String? factsSource;
  final String? factsError;

  MeshyJob copyWith({
    FactsStatus? factsStatus,
    List<String>? facts,
    Object? factsSource = _unset,
    Object? factsError = _unset,
    MeshyJobStatus? status,
    DateTime? updatedAt,
    Object? stage = _unset,
    Object? previewTaskId = _unset,
    Object? refineTaskId = _unset,
    Object? glbUrl = _unset,
    Object? activeTaskId = _unset,
    Object? meshyStatus = _unset,
    Object? progress = _unset,
    Object? meshyError = _unset,
    Object? thumbnailUrl = _unset,
    Object? error = _unset,
  }) {
    return MeshyJob(
      jobId: jobId,
      prompt: prompt,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      status: status ?? this.status,
      stage: identical(stage, _unset) ? this.stage : stage as String?,
      previewTaskId: identical(previewTaskId, _unset)
          ? this.previewTaskId
          : previewTaskId as String?,
      refineTaskId: identical(refineTaskId, _unset)
          ? this.refineTaskId
          : refineTaskId as String?,
      glbUrl: identical(glbUrl, _unset) ? this.glbUrl : glbUrl as String?,
      activeTaskId: identical(activeTaskId, _unset)
          ? this.activeTaskId
          : activeTaskId as String?,
      meshyStatus: identical(meshyStatus, _unset)
          ? this.meshyStatus
          : meshyStatus as String?,
      progress: identical(progress, _unset)
          ? this.progress
          : progress as double?,
      meshyError: identical(meshyError, _unset)
          ? this.meshyError
          : meshyError as String?,
      thumbnailUrl: identical(thumbnailUrl, _unset)
          ? this.thumbnailUrl
          : thumbnailUrl as String?,
      error: identical(error, _unset) ? this.error : error as String?,
      factsStatus: factsStatus ?? this.factsStatus,
      facts: facts ?? this.facts,
      factsSource: identical(factsSource, _unset)
          ? this.factsSource
          : factsSource as String?,
      factsError: identical(factsError, _unset)
          ? this.factsError
          : factsError as String?,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'jobId': jobId,
      'status': status.name,
      'prompt': prompt,
      'stage': stage,
      'previewTaskId': previewTaskId,
      'refineTaskId': refineTaskId,
      'glbUrl': glbUrl,
      'activeTaskId': activeTaskId,
      'meshyStatus': meshyStatus,
      'progress': progress,
      'meshyError': meshyError,
      'thumbnailUrl': thumbnailUrl,
      'error': error,
      'factsStatus': factsStatus.name,
      'facts': facts,
      'factsSource': factsSource,
      'factsError': factsError,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }
}

abstract interface class MeshyApi {
  Future<MeshyCreatedTask> createPreviewTask(String prompt);

  Future<MeshyCreatedTask> createRefineTask({
    required String previewTaskId,
    required String prompt,
  });

  Future<MeshyTask> getTask(String taskId);
}

class MeshyHttpApi implements MeshyApi {
  MeshyHttpApi({required String apiKey, HttpClient? httpClient, Uri? baseUri})
    : _apiKey = apiKey,
      _httpClient = httpClient ?? HttpClient(),
      _baseUri = baseUri ?? Uri.parse('https://api.meshy.ai');

  final String _apiKey;
  final HttpClient _httpClient;
  final Uri _baseUri;

  @override
  Future<MeshyCreatedTask> createPreviewTask(String prompt) async {
    return _requestCreatedTask(
      'POST',
      '/openapi/v2/text-to-3d',
      body: <String, Object?>{
        'mode': 'preview',
        'prompt': prompt,
        'ai_model': 'latest',
        'art_style': 'realistic',
        'should_remesh': true,
        'moderation': true,
      },
    );
  }

  @override
  Future<MeshyCreatedTask> createRefineTask({
    required String previewTaskId,
    required String prompt,
  }) async {
    return _requestCreatedTask(
      'POST',
      '/openapi/v2/text-to-3d',
      body: <String, Object?>{
        'mode': 'refine',
        'preview_task_id': previewTaskId,
        'ai_model': 'latest',
        'enable_pbr': true,
        'remove_lighting': true,
        'texture_prompt': prompt,
        'moderation': true,
      },
    );
  }

  @override
  Future<MeshyTask> getTask(String taskId) async {
    return _requestTask('GET', '/openapi/v2/text-to-3d/$taskId');
  }

  Future<MeshyCreatedTask> _requestCreatedTask(
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final jsonBody = await _requestJson(method, path, body: body);
    return MeshyCreatedTask.fromJson(jsonBody);
  }

  Future<MeshyTask> _requestTask(
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final jsonBody = await _requestJson(method, path, body: body);
    return MeshyTask.fromJson(jsonBody);
  }

  Future<Map<String, dynamic>> _requestJson(
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final uri = _baseUri.resolve(path);
    final request = await _httpClient.openUrl(method, uri);
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_apiKey');
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');

    if (body != null) {
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      request.write(jsonEncode(body));
    }

    final response = await request.close();
    final responseBody = await response.transform(utf8.decoder).join();
    final jsonBody = responseBody.isEmpty ? null : jsonDecode(responseBody);

    if (response.statusCode >= HttpStatus.badRequest) {
      throw MeshyHttpException(
        statusCode: response.statusCode,
        message:
            _extractApiErrorMessage(jsonBody) ??
            'Meshy request failed with HTTP ${response.statusCode}.',
      );
    }

    if (jsonBody is! Map<String, dynamic>) {
      throw const MeshyHttpException(
        statusCode: HttpStatus.internalServerError,
        message: 'Meshy returned an unexpected response payload.',
      );
    }

    return jsonBody;
  }

  String? _extractApiErrorMessage(Object? body) {
    if (body is Map<String, dynamic>) {
      final directMessage = body['message'];
      if (directMessage is String && directMessage.trim().isNotEmpty) {
        return directMessage.trim();
      }

      final error = body['error'];
      if (error is Map<String, dynamic>) {
        final nestedMessage = error['message'];
        if (nestedMessage is String && nestedMessage.trim().isNotEmpty) {
          return nestedMessage.trim();
        }
      }
    }

    return null;
  }
}

class MeshyCreatedTask {
  const MeshyCreatedTask({required this.taskId, this.thumbnailUrl});

  final String taskId;
  final String? thumbnailUrl;

  factory MeshyCreatedTask.fromJson(Map<String, dynamic> json) {
    final result = json['result'];
    if (result is String && result.trim().isNotEmpty) {
      return MeshyCreatedTask(
        taskId: result.trim(),
        thumbnailUrl: json['thumbnail_url'] as String?,
      );
    }

    throw MeshyHttpException(
      statusCode: HttpStatus.internalServerError,
      message:
          'Meshy create response was missing the required "result" task ID. '
          'Received: ${jsonEncode(json)}',
    );
  }
}

class MeshyTask {
  const MeshyTask({
    required this.id,
    required this.status,
    this.progress,
    this.thumbnailUrl,
    this.glbUrl,
    this.errorMessage,
  });

  final String id;
  final String status;
  final double? progress;
  final String? thumbnailUrl;
  final String? glbUrl;
  final String? errorMessage;

  bool get isCompleted => _normalizedStatus == 'succeeded';
  bool get isFailed => const <String>{
    'failed',
    'cancelled',
    'canceled',
    'expired',
  }.contains(_normalizedStatus);

  String get _normalizedStatus => status.trim().toLowerCase();

  factory MeshyTask.fromJson(Map<String, dynamic> json) {
    final modelUrls = json['model_urls'];
    final taskError = json['task_error'];

    String? errorMessage;
    if (taskError is Map<String, dynamic>) {
      final message = taskError['message'];
      if (message is String && message.trim().isNotEmpty) {
        errorMessage = message.trim();
      }
    } else if (taskError is String && taskError.trim().isNotEmpty) {
      errorMessage = taskError.trim();
    }

    String? glbUrl;
    if (modelUrls is Map<String, dynamic>) {
      final candidate = modelUrls['glb'];
      if (candidate is String && candidate.trim().isNotEmpty) {
        glbUrl = candidate.trim();
      }
    }

    final thumbnailUrl = json['thumbnail_url'] as String?;
    final progressValue = json['progress'];
    final progress = progressValue is num ? progressValue.toDouble() : null;
    final id = json['id'] as String?;
    final status = json['status'] as String?;
    if (id == null || status == null) {
      throw const MeshyHttpException(
        statusCode: HttpStatus.internalServerError,
        message: 'Meshy response was missing required task fields.',
      );
    }

    return MeshyTask(
      id: id,
      status: status,
      progress: progress,
      thumbnailUrl: thumbnailUrl,
      glbUrl: glbUrl,
      errorMessage: errorMessage,
    );
  }
}

class MeshyHttpException implements Exception {
  const MeshyHttpException({required this.statusCode, required this.message});

  final int statusCode;
  final String message;

  @override
  String toString() => 'MeshyHttpException($statusCode): $message';
}

class MeshyTaskException implements Exception {
  const MeshyTaskException(this.message);

  final String message;

  @override
  String toString() => 'MeshyTaskException: $message';
}

const Object _unset = Object();
