import 'dart:async';
import 'dart:math' as math;

import 'package:ar_flutter_plugin_2/ar_flutter_plugin.dart';
import 'package:ar_flutter_plugin_2/datatypes/config_planedetection.dart';
import 'package:ar_flutter_plugin_2/datatypes/hittest_result_types.dart';
import 'package:ar_flutter_plugin_2/datatypes/node_types.dart';
import 'package:ar_flutter_plugin_2/managers/ar_anchor_manager.dart';
import 'package:ar_flutter_plugin_2/managers/ar_location_manager.dart';
import 'package:ar_flutter_plugin_2/managers/ar_object_manager.dart';
import 'package:ar_flutter_plugin_2/managers/ar_session_manager.dart';
import 'package:ar_flutter_plugin_2/models/ar_anchor.dart';
import 'package:ar_flutter_plugin_2/models/ar_hittest_result.dart';
import 'package:ar_flutter_plugin_2/models/ar_node.dart';
import 'package:ar_flutter_plugin_2/models/hand_gesture_frame.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:vector_math/vector_math_64.dart' hide Colors;

import 'fact_check.dart';
import 'hand_gesture_interpreter.dart';
import 'meshy_proxy_client.dart';
import 'model_cache.dart';
import 'model_gestures.dart';
import 'server_locator.dart';
import 'voxel_ui.dart';

const _jobPollInterval = Duration(seconds: 3);

/// How long the loading step runs before a hidden saved model appears.
const _savedModelDelay = Duration(seconds: 10);

/// Placed size of generated and saved models: the largest side of the model
/// in metres (about 42 cm, three times the earlier 14 cm).
const _generatedModelScale = 0.42;

/// Example prompts shown as one tap chips.
const kSuggestedPrompts = <String>[
  'a human heart anatomy model',
  'an ancient Egyptian pyramid',
  'a red panda sitting on a branch',
];

enum ARSessionState {
  checkingPermission,
  permissionRequired,
  permissionBlocked,
  checkingSupport,
  initializing,
  scanning,
  readyToPlace,
  placing,
  placed,
  unsupported,
  error,
}

enum MeshyGenerationStage {
  idle,
  missingProxyConfig,
  preparing,
  submitting,
  previewing,
  refining,
  ready,
  error,
}

/// Generation state that outlives the page, so you can start a model,
/// go show the Saturn V, and come back to it.
class GenerationSession {
  GenerationSession._();

  static MeshyGenerationJob? job;
  static String? modelUrl;
  static String? modelPrompt;
  static List<String> facts = const <String>[];
  static String? factsSource;

  static void clearModel() {
    modelUrl = null;
    modelPrompt = null;
    facts = const <String>[];
    factsSource = null;
  }
}

class ARMeshyPage extends StatefulWidget {
  const ARMeshyPage({super.key});

  @override
  State<ARMeshyPage> createState() => _ARMeshyPageState();
}

class _ARMeshyPageState extends State<ARMeshyPage> with WidgetsBindingObserver {
  final TextEditingController _promptController = TextEditingController();

  /// Finds the Voxel server and owns its address for the whole app.
  final ServerLocator _locator = ServerLocator.instance;

  ARSessionManager? _sessionManager;
  ARObjectManager? _objectManager;
  ARAnchorManager? _anchorManager;

  ARPlaneAnchor? _modelAnchor;
  ARNode? _modelNode;

  ARSessionState _sessionState = ARSessionState.checkingPermission;
  MeshyGenerationStage _generationStage = MeshyGenerationStage.idle;
  String? _sessionErrorMessage;
  String? _generationErrorMessage;
  MeshyGenerationJob? _currentJob;
  bool _isCameraPermissionGranted = false;
  bool _hasHorizontalPlane = false;
  bool _hasInitializedSession = false;
  bool _isConfiguringSession = false;
  int _generationToken = 0;

  /// Prompt panel open (true) or collapsed into the control bar (false).
  bool _panelOpen = true;
  bool _factsVisible = false;
  bool _factsLoading = false;
  String? _factsError;
  List<SavedModel> _savedModels = const <SavedModel>[];
  bool _libraryLoading = false;
  String? _libraryError;
  int _libraryToken = 0;

  /// Server the library list came from, to reload it when that changes.
  Uri? _libraryServer;

  /// Phone copies of the saved models, for when the server is down.
  final ModelCache _modelCache = ModelCache.instance;

  // Hand and touch gestures for the placed model.
  final HandGestureInterpreter _handInterpreter = HandGestureInterpreter();
  late final TwoFingerPinchTracker _touchPinch = TwoFingerPinchTracker(
    onStart: () => _manipulator?.touchScaleStart(),
    onUpdate: (ratio) => _manipulator?.touchScaleUpdate(ratio),
  );
  final ValueNotifier<List<HandIndicator>> _handIndicators =
      ValueNotifier<List<HandIndicator>>(const <HandIndicator>[]);
  final ValueNotifier<List<List<Offset>>> _handSkeletons =
      ValueNotifier<List<List<Offset>>>(const <List<Offset>>[]);
  ModelManipulator? _manipulator;

  /// The presenter's choice; tracking only runs while a model is placed.
  bool _handControlWanted = true;
  HandTrackingStatus _handStatus = HandTrackingStatus.off;
  int _handToken = 0;

  /// Follows the located server. Null only if MESHY_PROXY_BASE_URL is
  /// invalid.
  MeshyProxyClient? get _meshyClient => _locator.client;

  bool get _isGenerating =>
      _generationStage == MeshyGenerationStage.preparing ||
      _generationStage == MeshyGenerationStage.submitting ||
      _generationStage == MeshyGenerationStage.previewing ||
      _generationStage == MeshyGenerationStage.refining;

  String? get _modelUrl => GenerationSession.modelUrl;

  bool get _hasGeneratedModel => _modelUrl != null;

  // -------------------------------------------------------------------------
  // Lifecycle
  // -------------------------------------------------------------------------

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _promptController.addListener(_handlePromptChanged);
    _locator.server.addListener(_handleServerChanged);

    if (_meshyClient == null) {
      _generationStage = MeshyGenerationStage.missingProxyConfig;
      _generationErrorMessage = _locator.configurationError;
    } else {
      _restoreSession();
      _libraryLoading = true;
      unawaited(_loadSavedModels());
    }
    _ensureCameraPermission();
  }

  void _restoreSession() {
    final job = GenerationSession.job;
    if (_hasGeneratedModel) {
      _generationStage = MeshyGenerationStage.ready;
      _factsVisible = GenerationSession.facts.isNotEmpty;
      _panelOpen = false;
    }
    if (job != null && !job.isTerminal) {
      _currentJob = job;
      _generationStage = _mapJobStatusToGenerationStage(job.status);
      final token = ++_generationToken;
      unawaited(_pollGenerationJob(token, job.jobId));
    }
  }

  /// The server was found, changed or lost: refresh the status line and the
  /// library (from the server, or the phone copies when it is gone).
  void _handleServerChanged() {
    if (!mounted) return;
    setState(() {});
    final url = _locator.server.value;
    if (url == null || url != _libraryServer || _libraryError != null) {
      unawaited(_loadSavedModels());
    }
  }

  /// Fetches the saved model library. Returns the models, or null if the
  /// server could not be reached. Offline, the panel shows the models saved
  /// on this phone, or the error if there are none.
  Future<List<SavedModel>?> _loadSavedModels() async {
    final client = _meshyClient;
    if (client == null) return null;
    final token = ++_libraryToken;
    if (!_libraryLoading) setState(() => _libraryLoading = true);
    List<SavedModel> models;
    try {
      models = await client.listSavedModels();
    } catch (error) {
      final cached = await _modelCache.offlineModels();
      if (!mounted || token != _libraryToken) return null;
      setState(() {
        _libraryLoading = false;
        _libraryError = _normalizeGenerationError(error);
        _savedModels = cached;
      });
      return null;
    }
    final withCopies = await _modelCache.withLocalCopies(models);
    if (!mounted || token != _libraryToken) return models;
    _libraryServer = client.baseUri;
    setState(() {
      _savedModels = withCopies;
      _libraryError = null;
      _libraryLoading = false;
    });
    // Copy new models to the phone in the background.
    unawaited(_modelCache.sync(models, onCached: _handleModelCached));
    return models;
  }

  /// A background download finished: mark that model as saved on the phone.
  void _handleModelCached(SavedModel cached) {
    if (!mounted || _libraryError != null) return;
    final index = _savedModels.indexWhere((model) => model.id == cached.id);
    if (index < 0) return;
    setState(() {
      _savedModels = <SavedModel>[
        for (var i = 0; i < _savedModels.length; i++)
          i == index
              ? _savedModels[i].withLocalFile(cached.localFileUri)
              : _savedModels[i],
      ];
    });
  }

  /// The server saves a finished model to the library after downloading
  /// it, which can land a few seconds after the job reports completed.
  Future<void> _refreshLibraryUntilSaved(String jobId) async {
    for (var attempt = 0; attempt < 6; attempt++) {
      if (!mounted) return;
      final models = await _loadSavedModels();
      if (models != null && models.any((m) => m.id == jobId)) return;
      await Future<void>.delayed(const Duration(seconds: 4));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _ensureCameraPermission(requestIfNeeded: false);
      if (_libraryError != null) unawaited(_loadSavedModels());
      if (_modelNode != null) unawaited(_syncHandTracking());
    } else if (state == AppLifecycleState.paused) {
      // No point running the hand model while the camera is paused.
      unawaited(_stopHandTracking());
    }
  }

  void _handlePromptChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    // Stops this page's polling loop. The job keeps running on the server
    // and polling resumes from GenerationSession when the page reopens.
    _generationToken++;
    _handToken++;
    _sessionManager?.onHandGesture = null;
    _handIndicators.dispose();
    _handSkeletons.dispose();
    _locator.server.removeListener(_handleServerChanged);
    _promptController
      ..removeListener(_handlePromptChanged)
      ..dispose();
    WidgetsBinding.instance.removeObserver(this);
    _sessionManager?.dispose();
    super.dispose();
  }

  // -------------------------------------------------------------------------
  // Camera permission and AR session
  // -------------------------------------------------------------------------

  Future<void> _ensureCameraPermission({bool requestIfNeeded = true}) async {
    _setSessionState(ARSessionState.checkingPermission);

    try {
      var status = await Permission.camera.status;
      if (!mounted) return;

      if (!status.isGranted && requestIfNeeded) {
        status = await Permission.camera.request();
        if (!mounted) return;
      }

      if (status.isGranted) {
        setState(() {
          _isCameraPermissionGranted = true;
          _sessionErrorMessage = null;
          _sessionState = ARSessionState.checkingSupport;
        });
        _initializeSession();
        return;
      }

      setState(() {
        _isCameraPermissionGranted = false;
        _hasInitializedSession = false;
      });

      if (status.isPermanentlyDenied) {
        _setSessionState(ARSessionState.permissionBlocked);
        return;
      }

      if (status.isRestricted) {
        setState(() {
          _sessionState = ARSessionState.error;
          _sessionErrorMessage = 'Camera access is restricted on this device.';
        });
        return;
      }

      _setSessionState(ARSessionState.permissionRequired);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sessionState = ARSessionState.error;
        _sessionErrorMessage = 'Failed to check camera permission: $error';
      });
    }
  }

  void _onARViewCreated(
    ARSessionManager sessionManager,
    ARObjectManager objectManager,
    ARAnchorManager anchorManager,
    ARLocationManager locationManager,
  ) {
    _sessionManager = sessionManager;
    _objectManager = objectManager;
    _anchorManager = anchorManager;

    sessionManager.onError = _handleSessionError;
    sessionManager.onPlaneDetected = _handlePlaneDetected;
    sessionManager.onPlaneOrPointTap = _handlePlaneOrPointTap;
    sessionManager.onHandGesture = _handleHandGesture;

    if (_isCameraPermissionGranted) {
      _initializeSession();
    }
  }

  void _initializeSession() {
    final sessionManager = _sessionManager;
    final objectManager = _objectManager;
    if (_hasInitializedSession && _isCameraPermissionGranted) {
      // Coming back from the background: the session is already running,
      // so leave the "Starting AR" state the permission check put us in.
      _syncReadyState();
      return;
    }
    if (sessionManager == null ||
        objectManager == null ||
        !_isCameraPermissionGranted ||
        _isConfiguringSession) {
      return;
    }

    _isConfiguringSession = true;
    _setSessionState(ARSessionState.initializing);

    try {
      sessionManager.onInitialize(
        showAnimatedGuide: true,
        showFeaturePoints: false,
        showPlanes: true,
        showWorldOrigin: false,
        handleTaps: true,
        // Lets the presenter drag and rotate the generated model.
        handlePans: true,
        handleRotation: true,
      );
      objectManager.onInitialize();

      if (!mounted) return;

      setState(() {
        _hasInitializedSession = true;
        _isConfiguringSession = false;
        _sessionErrorMessage = null;
      });
      _syncReadyState();
    } catch (error) {
      _isConfiguringSession = false;
      _handleSessionError('Failed to start AR: $error');
    }
  }

  void _handlePlaneDetected(int planeCount) {
    if (!mounted) return;
    setState(() => _hasHorizontalPlane = planeCount > 0);
    _syncReadyState();
  }

  Future<void> _handlePlaneOrPointTap(
    List<ARHitTestResult> hitTestResults,
  ) async {
    final anchorManager = _anchorManager;
    final objectManager = _objectManager;
    final modelUrl = _modelUrl;
    if (anchorManager == null ||
        objectManager == null ||
        modelUrl == null ||
        !_hasInitializedSession ||
        !_hasHorizontalPlane ||
        _modelNode != null ||
        _sessionState == ARSessionState.placing) {
      return;
    }

    final hit = _firstPlaneHit(hitTestResults);
    if (hit == null) {
      _setSessionState(ARSessionState.readyToPlace);
      return;
    }

    _setSessionState(ARSessionState.placing);

    try {
      final anchor = ARPlaneAnchor(transformation: hit.worldTransform);
      final didAddAnchor = await anchorManager.addAnchor(anchor) ?? false;
      if (!mounted) return;

      if (!didAddAnchor) {
        setState(() {
          _sessionState = ARSessionState.error;
          _sessionErrorMessage =
              'Could not create an AR anchor at that position.';
        });
        return;
      }

      // Phone copies of saved models load from a file:// URI. On Android the
      // plugin passes the uri of both types straight to SceneView, which
      // reads file:// URIs from disk and downloads http(s) ones.
      final node = ARNode(
        type: modelUrl.startsWith('file://')
            ? NodeType.fileSystemAppFolderGLB
            : NodeType.webGLB,
        uri: modelUrl,
        scale: Vector3.all(_generatedModelScale),
        position: Vector3(0.0, 0.01, 0.0),
        rotation: Vector4(0.0, 1.0, 0.0, 0.0),
        // Rest the model on the surface: generated GLBs are centred on their
        // origin, so without this half of the model sinks below the plane.
        data: const <String, dynamic>{'alignBottom': true},
      );

      final didAddNode = await objectManager.addNode(node, planeAnchor: anchor);
      if (!mounted) return;

      if (!(didAddNode ?? false)) {
        anchorManager.removeAnchor(anchor);
        setState(() {
          _sessionState = ARSessionState.error;
          _sessionErrorMessage =
              'Could not attach the generated model to that anchor.';
        });
        return;
      }

      setState(() {
        _modelAnchor = anchor;
        _modelNode = node;
        _sessionState = ARSessionState.placed;
        _sessionErrorMessage = null;
        _panelOpen = false;
        _factsVisible = true;
      });
      _sessionManager?.showPlanes(false);
      _ensureFacts();
      _attachGestures(objectManager, node);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sessionState = ARSessionState.error;
        _sessionErrorMessage = 'Failed to place the generated model: $error';
      });
    }
  }

  ARHitTestResult? _firstPlaneHit(List<ARHitTestResult> hitTestResults) {
    for (final hitTestResult in hitTestResults) {
      if (hitTestResult.type == ARHitTestResultType.plane) {
        return hitTestResult;
      }
    }
    return null;
  }

  void _handleSessionError(String error) {
    if (!mounted) return;

    final normalizedError = error.toLowerCase();
    final nextState =
        normalizedError.contains('not supported') ||
            normalizedError.contains('unsupported') ||
            normalizedError.contains('arcore') ||
            normalizedError.contains('arkit')
        ? ARSessionState.unsupported
        : ARSessionState.error;

    setState(() {
      _isConfiguringSession = false;
      _sessionState = nextState;
      _sessionErrorMessage = error;
    });
  }

  // -------------------------------------------------------------------------
  // Generation
  // -------------------------------------------------------------------------

  Future<void> _handleGeneratePressed() async {
    final client = _meshyClient;
    if (client == null) {
      setState(() {
        _generationStage = MeshyGenerationStage.missingProxyConfig;
        _generationErrorMessage = _locator.configurationError;
      });
      return;
    }

    final prompt = _promptController.text.trim();
    if (prompt.isEmpty) return;

    FocusManager.instance.primaryFocus?.unfocus();

    // The model already on the table stays until the new one is ready.
    final generationToken = ++_generationToken;
    final saved =
        hiddenModelFor(prompt, _savedModels) ??
        hiddenModelFor(prompt, await _modelCache.offlineModels());
    if (!_isCurrentGeneration(generationToken)) return;
    if (saved != null) return _prepareSavedModel(generationToken, saved);

    setState(() {
      _generationStage = MeshyGenerationStage.submitting;
      _generationErrorMessage = null;
      _currentJob = null;
    });

    try {
      final createdJob = await client.createJob(prompt);
      if (!_isCurrentGeneration(generationToken)) return;

      GenerationSession.job = createdJob;
      setState(() => _currentJob = createdJob);
      await _pollGenerationJob(generationToken, createdJob.jobId);
    } catch (error) {
      _setGenerationError(generationToken, _normalizeGenerationError(error));
    }
  }

  /// Shows [model] after a short loading step. Nothing is generated, so the
  /// loading text only says the model is being prepared.
  Future<void> _prepareSavedModel(int generationToken, SavedModel model) async {
    GenerationSession.job = null;
    setState(() {
      _generationStage = MeshyGenerationStage.preparing;
      _generationErrorMessage = null;
      _currentJob = null;
    });
    await Future<void>.delayed(_savedModelDelay);
    if (!_isCurrentGeneration(generationToken)) return;
    setState(() => _generationStage = MeshyGenerationStage.ready);
    await _useSavedModel(model);
  }

  Future<void> _pollGenerationJob(int generationToken, String jobId) async {
    final client = _meshyClient;
    if (client == null) return;

    // Rides out short network drops (for example the server being found
    // again at a new address) instead of failing the generation at once.
    var connectionFailures = 0;
    while (_isCurrentGeneration(generationToken)) {
      try {
        final job = await client.getJob(jobId);
        if (!_isCurrentGeneration(generationToken)) return;
        connectionFailures = 0;

        GenerationSession.job = job;
        setState(() => _currentJob = job);

        if (job.status == MeshyJobStatus.error) {
          _setGenerationError(
            generationToken,
            job.error ?? 'The 3D model could not be generated.',
          );
          return;
        }

        if (job.status == MeshyJobStatus.completed) {
          final glbUrl = job.glbUrl;
          if (glbUrl == null || glbUrl.isEmpty) {
            _setGenerationError(
              generationToken,
              'The model finished without a downloadable file.',
            );
            return;
          }

          // Facts may still be on their way; keep polling briefly for them.
          if (!job.factsSettled) {
            unawaited(_pollFactsOnly(generationToken, jobId));
          }
          await _activateModel(
            url: glbUrl,
            prompt: job.prompt,
            facts: job.facts,
            factsSource: job.factsSource,
            factsError: switch (job.factsStatus) {
              'error' => job.factsError ?? 'The AI could not write facts.',
              'disabled' => 'Facts are not set up on the Voxel server.',
              _ => null,
            },
          );
          unawaited(_refreshLibraryUntilSaved(job.jobId));
          return;
        }

        setState(() {
          _generationStage = _mapJobStatusToGenerationStage(job.status);
          _generationErrorMessage = null;
        });
      } catch (error) {
        final unreachable =
            isConnectionError(error) || error is ServerNotFoundException;
        if (!unreachable || ++connectionFailures > 5) {
          _setGenerationError(
            generationToken,
            _normalizeGenerationError(error),
          );
          return;
        }
      }

      await Future<void>.delayed(_jobPollInterval);
    }
  }

  Future<void> _pollFactsOnly(int generationToken, String jobId) async {
    final client = _meshyClient;
    if (client == null) return;
    for (var attempt = 0; attempt < 20; attempt++) {
      await Future<void>.delayed(_jobPollInterval);
      if (!mounted || GenerationSession.job?.jobId != jobId) return;
      try {
        final job = await client.getJob(jobId);
        if (!mounted) return;
        if (job.factsSettled) {
          GenerationSession.job = job;
          GenerationSession.facts = job.facts;
          GenerationSession.factsSource = job.factsSource;
          setState(() {
            _factsLoading = false;
            _factsError = job.factsStatus == 'error' ? job.factsError : null;
          });
          return;
        }
      } catch (_) {
        break;
      }
    }
    if (!mounted || GenerationSession.job?.jobId != jobId) return;
    if (GenerationSession.facts.isEmpty) {
      setState(() {
        _factsLoading = false;
        _factsError ??= 'Lesson facts took too long. Tap try again.';
      });
    }
  }

  /// Makes [url] the active model, replacing anything already placed.
  Future<void> _activateModel({
    required String url,
    required String prompt,
    required List<String> facts,
    String? factsSource,
    String? factsError,
    bool fromGeneration = true,
  }) async {
    await _removePlacedModel();
    if (!mounted) return;

    GenerationSession.modelUrl = url;
    GenerationSession.modelPrompt = prompt;
    GenerationSession.facts = facts;
    GenerationSession.factsSource = factsSource;

    setState(() {
      _modelAnchor = null;
      _modelNode = null;
      // A saved model must not hide a generation that is still running.
      if (fromGeneration || !_isGenerating) {
        _generationStage = MeshyGenerationStage.ready;
        _generationErrorMessage = null;
      }
      _factsError = factsError;
      _factsLoading = facts.isEmpty && factsError == null;
      _factsVisible = false;
      _panelOpen = false;
    });
    _sessionManager?.showPlanes(true);
    _syncReadyState();
  }

  /// Shows a saved model right away. A generation already running keeps
  /// going and replaces it when it finishes.
  /// Loads the phone copy when there is one, so it works without the server.
  Future<void> _useSavedModel(SavedModel model) async {
    final localUri =
        model.localFileUri ?? await _modelCache.localFileUriFor(model.id);
    if (!mounted) return;
    if (localUri != null && model.localFileUri == null) {
      _handleModelCached(model.withLocalFile(localUri));
    }
    await _activateModel(
      url: localUri ?? model.glbUrl,
      prompt: model.prompt,
      facts: model.facts,
      factsSource: model.factsSource,
      fromGeneration: false,
    );
    if (model.facts.isEmpty) _ensureFacts(force: true);
  }

  /// Fetches facts for the active model if the job did not provide them.
  void _ensureFacts({bool force = false}) {
    final prompt = GenerationSession.modelPrompt;
    final client = _meshyClient;
    if (prompt == null || client == null) return;
    if (GenerationSession.facts.isNotEmpty) return;
    final job = GenerationSession.job;
    final jobStillWorking =
        job != null && job.prompt == prompt && !job.factsSettled;
    if (jobStillWorking && !force) return;
    unawaited(_fetchFacts(prompt));
  }

  Future<void> _fetchFacts(String prompt) async {
    final client = _meshyClient;
    if (client == null) return;
    setState(() {
      _factsLoading = true;
      _factsError = null;
    });
    try {
      final result = await client.getFacts(prompt);
      if (!mounted || GenerationSession.modelPrompt != prompt) return;
      GenerationSession.facts = result.facts;
      GenerationSession.factsSource = result.source;
      setState(() => _factsLoading = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _factsLoading = false;
        _factsError = _normalizeGenerationError(error);
      });
    }
  }

  Future<void> _resetPlacedModel() async {
    await _removePlacedModel();
    if (!mounted) return;

    setState(() {
      _modelAnchor = null;
      _modelNode = null;
      _sessionErrorMessage = null;
      if (_sessionState == ARSessionState.error) {
        _sessionState = ARSessionState.scanning;
      }
    });
    _sessionManager?.showPlanes(true);
    _syncReadyState();
  }

  Future<void> _removePlacedModel() async {
    _detachGestures();
    final objectManager = _objectManager;
    final anchorManager = _anchorManager;
    final modelNode = _modelNode;
    final modelAnchor = _modelAnchor;

    try {
      if (modelNode != null) objectManager?.removeNode(modelNode);
      if (modelAnchor != null) anchorManager?.removeAnchor(modelAnchor);
    } catch (_) {
      // Cleanup failures are non-fatal for the next placement attempt.
    }
  }

  Future<void> _handlePrimaryAction() async {
    if (_sessionState == ARSessionState.permissionBlocked) {
      await openAppSettings();
      return;
    }
    await _ensureCameraPermission();
  }

  void _syncReadyState() {
    if (!mounted ||
        !_isCameraPermissionGranted ||
        _sessionState == ARSessionState.permissionRequired ||
        _sessionState == ARSessionState.permissionBlocked ||
        _sessionState == ARSessionState.unsupported ||
        _sessionState == ARSessionState.placing ||
        _sessionState == ARSessionState.error) {
      return;
    }

    setState(() {
      if (_modelNode != null) {
        _sessionState = ARSessionState.placed;
      } else if (!_hasInitializedSession || _isConfiguringSession) {
        _sessionState = ARSessionState.initializing;
      } else if (_hasGeneratedModel && _hasHorizontalPlane) {
        _sessionState = ARSessionState.readyToPlace;
      } else {
        _sessionState = ARSessionState.scanning;
      }
    });
  }

  void _setGenerationError(int generationToken, String message) {
    if (!_isCurrentGeneration(generationToken)) return;

    setState(() {
      _generationStage = _meshyClient == null
          ? MeshyGenerationStage.missingProxyConfig
          : MeshyGenerationStage.error;
      _generationErrorMessage = message;
      _panelOpen = true;
    });
  }

  void _setSessionState(ARSessionState state) {
    if (!mounted) return;
    setState(() {
      _sessionState = state;
      if (state != ARSessionState.error &&
          state != ARSessionState.unsupported) {
        _sessionErrorMessage = null;
      }
    });
  }

  MeshyGenerationStage _mapJobStatusToGenerationStage(MeshyJobStatus status) {
    switch (status) {
      case MeshyJobStatus.submitting:
        return MeshyGenerationStage.submitting;
      case MeshyJobStatus.previewing:
        return MeshyGenerationStage.previewing;
      case MeshyJobStatus.refining:
        return MeshyGenerationStage.refining;
      case MeshyJobStatus.completed:
        return MeshyGenerationStage.ready;
      case MeshyJobStatus.error:
        return MeshyGenerationStage.error;
    }
  }

  String _normalizeGenerationError(Object error) {
    if (error is MeshyProxyException) return error.message;
    if (error is TimeoutException) {
      return 'The Voxel server did not answer. Check the connection.';
    }
    final text = error.toString();
    if (text.contains('SocketException') || text.contains('Connection')) {
      return 'Cannot reach the Voxel server at '
          '${_meshyClient?.baseUri ?? kDefaultProxyBaseUrl}.';
    }
    return text;
  }

  bool _isCurrentGeneration(int generationToken) {
    return mounted && generationToken == _generationToken;
  }

  // -------------------------------------------------------------------------
  // Hand and touch gestures on the placed model
  // -------------------------------------------------------------------------

  void _attachGestures(ARObjectManager objectManager, ARNode node) {
    _manipulator = ModelManipulator(
      drag: (from, to) => objectManager.dragNodeOnScreen(
        node,
        fromX: from.dx,
        fromY: from.dy,
        toX: to.dx,
        toY: to.dy,
      ),
      scale: (scale) => objectManager.setNodeRelativeScale(node, scale),
      rotate: (degrees) => objectManager.rotateNodeBy(node, degrees),
    );
    // Takes scale over from SceneView's own pinch, which only works when
    // both fingers start on the model and clamps to absolute sizes.
    unawaited(objectManager.setNodeRelativeScale(node, 1.0));
    unawaited(_syncHandTracking());
  }

  void _detachGestures() {
    _manipulator = null;
    unawaited(_stopHandTracking());
  }

  /// Starts or stops hand tracking to match the toggle and whether a model
  /// is placed. Tracking only runs while there is something to move, so the
  /// hand model costs nothing the rest of the time.
  Future<void> _syncHandTracking() async {
    final sessionManager = _sessionManager;
    if (sessionManager == null || !mounted) return;
    if (!_handControlWanted || _modelNode == null) {
      await _stopHandTracking();
      return;
    }
    if (_handStatus == HandTrackingStatus.on ||
        _handStatus == HandTrackingStatus.starting) {
      return;
    }
    final token = ++_handToken;
    setState(() => _handStatus = HandTrackingStatus.starting);
    final started = await sessionManager.setHandTracking(true);
    if (!mounted || token != _handToken) return;
    if (_modelNode == null || !_handControlWanted) {
      if (started) await sessionManager.setHandTracking(false);
      if (mounted) setState(() => _handStatus = HandTrackingStatus.off);
      return;
    }
    setState(
      () => _handStatus = started
          ? HandTrackingStatus.on
          : HandTrackingStatus.unavailable,
    );
  }

  Future<void> _stopHandTracking() async {
    _handToken++;
    _handInterpreter.reset();
    final wasRunning =
        _handStatus == HandTrackingStatus.on ||
        _handStatus == HandTrackingStatus.starting;
    if (!mounted) return;
    _handIndicators.value = const <HandIndicator>[];
    _handSkeletons.value = const <List<Offset>>[];
    if (_handStatus != HandTrackingStatus.off) {
      setState(() => _handStatus = HandTrackingStatus.off);
    }
    if (wasRunning) await _sessionManager?.setHandTracking(false);
  }

  void _handleHandGesture(HandGestureFrame frame) {
    if (!mounted || _handStatus != HandTrackingStatus.on) return;
    final commands = _handInterpreter.ingest(frame);
    _manipulator?.applyHandCommands(commands);
    _handIndicators.value = _handInterpreter.indicators;
    _handSkeletons.value = <List<Offset>>[
      for (final hand in frame.hands)
        if (hand.landmarks.length >= 21) hand.landmarks,
    ];
  }

  void _toggleHandControl() {
    setState(() => _handControlWanted = !_handControlWanted);
    unawaited(_syncHandTracking());
  }

  // -------------------------------------------------------------------------
  // Presentation
  // -------------------------------------------------------------------------

  double? get _progressFraction {
    final progress = _currentJob?.progress;
    if (progress == null) return null;
    // Preview is the first half of the bar, refine the second.
    final stageOffset = _generationStage == MeshyGenerationStage.refining
        ? 0.5
        : 0.0;
    return (stageOffset + (progress / 100.0) * 0.5).clamp(0.0, 1.0).toDouble();
  }

  String get _generationLabel {
    switch (_generationStage) {
      case MeshyGenerationStage.preparing:
        return 'Preparing your model';
      case MeshyGenerationStage.submitting:
        return 'Sending your idea...';
      case MeshyGenerationStage.previewing:
        return 'Sculpting the shape';
      case MeshyGenerationStage.refining:
        return 'Painting textures';
      case MeshyGenerationStage.ready:
        return 'Model ready';
      case MeshyGenerationStage.error:
        return 'Generation failed';
      case MeshyGenerationStage.missingProxyConfig:
        return 'Server not configured';
      case MeshyGenerationStage.idle:
        return 'Describe any object';
    }
  }

  ({IconData icon, String title, String? message, bool busy}) get _status {
    switch (_sessionState) {
      case ARSessionState.checkingPermission:
      case ARSessionState.checkingSupport:
      case ARSessionState.initializing:
        return (
          icon: Icons.view_in_ar_rounded,
          title: 'Starting AR',
          message: null,
          busy: true,
        );
      case ARSessionState.permissionRequired:
        return (
          icon: Icons.videocam_rounded,
          title: 'Camera needed',
          message: 'Allow camera access to use AR.',
          busy: false,
        );
      case ARSessionState.permissionBlocked:
        return (
          icon: Icons.videocam_off_rounded,
          title: 'Camera blocked',
          message: 'Enable the camera for Voxel in Settings.',
          busy: false,
        );
      case ARSessionState.unsupported:
      case ARSessionState.error:
        return (
          icon: Icons.warning_amber_rounded,
          title: 'AR problem',
          message: _sessionErrorMessage,
          busy: false,
        );
      case ARSessionState.placing:
        return (
          icon: Icons.touch_app_rounded,
          title: 'Placing model',
          message: null,
          busy: true,
        );
      case ARSessionState.placed:
        return (
          icon: Icons.pan_tool_alt_rounded,
          title: GenerationSession.modelPrompt ?? 'Model placed',
          message: _isGenerating
              ? '$_generationLabel in the background...'
              : _handStatus == HandTrackingStatus.on
              ? 'Pinch the air to grab it. Two hands zoom and turn.'
              : 'Drag to move. Pinch to zoom. Twist to turn.',
          busy: _isGenerating,
        );
      case ARSessionState.scanning:
      case ARSessionState.readyToPlace:
        if (_hasGeneratedModel) {
          return (
            icon: Icons.touch_app_rounded,
            title: _hasHorizontalPlane ? 'Tap to place' : 'Find a surface',
            message: _hasHorizontalPlane
                ? 'Tap the grid to place "${GenerationSession.modelPrompt}".'
                : 'Move the phone slowly over a table or the floor.',
            busy: false,
          );
        }
        return (
          icon: Icons.auto_awesome_rounded,
          title: _isGenerating ? _generationLabel : 'AI model generator',
          message: _hasHorizontalPlane
              ? 'Surface found.'
              : 'Move the phone slowly to find a surface.',
          busy: _isGenerating,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final primaryAction = switch (_sessionState) {
      ARSessionState.permissionRequired => 'Allow camera',
      ARSessionState.permissionBlocked => 'Open settings',
      _ => null,
    };
    final media = MediaQuery.of(context);
    if (media.size.height > 0) {
      _handInterpreter.viewAspect = media.size.width / media.size.height;
    }
    final keyboardOpen = media.viewInsets.bottom > 0;
    final hasPlacedModel = _modelNode != null;

    return Scaffold(
      backgroundColor: kVoxelBackground,
      resizeToAvoidBottomInset: true,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: kVoxelBackground),
          if (_isCameraPermissionGranted)
            // A Listener does not join the gesture arena, so the AR view
            // still gets every touch (tap to place, drag, twist) while a two
            // finger pinch anywhere on screen zooms the placed model.
            Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: _touchPinch.handleDown,
              onPointerMove: _touchPinch.handleMove,
              onPointerUp: _touchPinch.handleUp,
              onPointerCancel: _touchPinch.handleUp,
              child: ARView(
                onARViewCreated: _onARViewCreated,
                planeDetectionConfig: PlaneDetectionConfig.horizontal,
              ),
            ),
          if (hasPlacedModel)
            IgnorePointer(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ValueListenableBuilder<List<List<Offset>>>(
                    valueListenable: _handSkeletons,
                    builder: (context, skeletons, _) => CustomPaint(
                      painter: HandSkeletonPainter(skeletons),
                      size: Size.infinite,
                    ),
                  ),
                  ValueListenableBuilder<List<HandIndicator>>(
                    valueListenable: _handIndicators,
                    builder: (context, hands, _) => CustomPaint(
                      painter: HandOverlayPainter(hands),
                      size: Size.infinite,
                    ),
                  ),
                ],
              ),
            ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final sideWidth = (constraints.maxWidth * 0.31)
                      .clamp(220.0, 280.0)
                      .toDouble();
                  // The keyboard can shrink the height a lot in landscape.
                  final panelMaxHeight = (constraints.maxHeight - 52)
                      .clamp(72.0, double.infinity)
                      .toDouble();
                  final showLibrary = !keyboardOpen;
                  // Header, the server status or offline note, and the list.
                  const libraryReserve = 90.0;
                  // Room for the Back button, top right.
                  const backReserve = 108.0;
                  final factsShown =
                      _factsVisible && GenerationSession.modelPrompt != null;
                  // The facts already show the topic, so the status is only
                  // needed beside them when it says something else.
                  final showStatus =
                      !factsShown ||
                      _sessionState != ARSessionState.placed ||
                      _isGenerating;
                  // At most half the height, so the model stays in view.
                  final factsMaxHeight = math
                      .min(
                        constraints.maxHeight * 0.5,
                        constraints.maxHeight -
                            (showLibrary ? libraryReserve : 0),
                      )
                      .clamp(72.0, double.infinity)
                      .toDouble();
                  final libraryMaxWidth =
                      (constraints.maxWidth - sideWidth - 12)
                          .clamp(160.0, 420.0)
                          .toDouble();
                  return Stack(
                    children: [
                      // watsonx facts across the top, then the status.
                      Positioned(
                        top: 0,
                        left: 0,
                        right: backReserve,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (factsShown)
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: factsMaxHeight,
                                ),
                                child: CheckableFactsPanel(
                                  topic: GenerationSession.modelPrompt!,
                                  facts: GenerationSession.facts,
                                  source: GenerationSession.factsSource,
                                  loading: _factsLoading,
                                  error: _factsError,
                                  onRetry: () => _ensureFacts(force: true),
                                  onClose: () =>
                                      setState(() => _factsVisible = false),
                                  onPlan: _meshyClient?.planFactCheck,
                                  onCheck: _meshyClient?.checkFacts,
                                ),
                              ),
                            if (factsShown && showStatus)
                              const SizedBox(height: 8),
                            if (showStatus)
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: sideWidth,
                                ),
                                child: VoxelStatusPill(
                                  icon: status.icon,
                                  title: status.title,
                                  message: status.message,
                                  busy: status.busy,
                                ),
                              ),
                          ],
                        ),
                      ),
                      // Prompt panel or control bar, bottom left.
                      Positioned(
                        left: 0,
                        bottom: 0,
                        width: sideWidth,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: panelMaxHeight,
                          ),
                          child: primaryAction != null
                              ? FilledButton.icon(
                                  style: voxelButtonStyle(compact: true),
                                  onPressed: _handlePrimaryAction,
                                  icon: const Icon(
                                    Icons.videocam_rounded,
                                    size: 16,
                                  ),
                                  label: Text(primaryAction.toUpperCase()),
                                )
                              : _panelOpen
                              ? MeshyPromptPanel(
                                  promptController: _promptController,
                                  stageLabel: _generationLabel,
                                  isGenerating: _isGenerating,
                                  progress: _progressFraction,
                                  errorText:
                                      _generationStage ==
                                              MeshyGenerationStage.error ||
                                          _generationStage ==
                                              MeshyGenerationStage
                                                  .missingProxyConfig
                                      ? _generationErrorMessage
                                      : null,
                                  onGenerate:
                                      !_isGenerating &&
                                          _meshyClient != null &&
                                          _promptController.text
                                              .trim()
                                              .isNotEmpty
                                      ? _handleGeneratePressed
                                      : null,
                                  onSuggestion: (text) =>
                                      _promptController.text = text,
                                  onCollapse: _hasGeneratedModel
                                      ? () => setState(() => _panelOpen = false)
                                      : null,
                                )
                              : _ControlBar(
                                  hasPlacedModel: hasPlacedModel,
                                  factsVisible: _factsVisible,
                                  isGenerating: _isGenerating,
                                  progress: _progressFraction,
                                  handStatus: _handStatus,
                                  handControlWanted: _handControlWanted,
                                  onNewModel: () =>
                                      setState(() => _panelOpen = true),
                                  onMove: _resetPlacedModel,
                                  onToggleHand: _toggleHandControl,
                                  onToggleFacts: () {
                                    setState(
                                      () => _factsVisible = !_factsVisible,
                                    );
                                    if (_factsVisible) _ensureFacts();
                                  },
                                ),
                        ),
                      ),
                      // Saved model library, bottom right. Always shown
                      // (except while typing), even when empty or offline.
                      if (showLibrary)
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: libraryMaxWidth,
                            ),
                            child: ModelLibraryPanel(
                              models: _savedModels
                                  .where((model) => !model.hidden)
                                  .toList(growable: false),
                              loading: _libraryLoading,
                              error: _meshyClient == null
                                  ? 'The Voxel server address is not set.'
                                  : _libraryError,
                              serverStatus: _meshyClient == null
                                  ? null
                                  : _locator.statusText,
                              serverConnected: _locator.isConnected,
                              activeUrl: _modelUrl,
                              onSelect: _useSavedModel,
                              onRefresh: _meshyClient == null
                                  ? null
                                  : () => unawaited(_loadSavedModels()),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact controls shown once a model is ready, so the AR view stays clear.
class _ControlBar extends StatelessWidget {
  const _ControlBar({
    required this.hasPlacedModel,
    required this.factsVisible,
    required this.isGenerating,
    required this.progress,
    required this.handStatus,
    required this.handControlWanted,
    required this.onNewModel,
    required this.onMove,
    required this.onToggleHand,
    required this.onToggleFacts,
  });

  final bool hasPlacedModel;
  final bool factsVisible;
  final bool isGenerating;
  final double? progress;
  final HandTrackingStatus handStatus;
  final bool handControlWanted;
  final VoidCallback onNewModel;
  final VoidCallback onMove;
  final VoidCallback onToggleHand;
  final VoidCallback onToggleFacts;

  @override
  Widget build(BuildContext context) {
    final handLabel = switch (handStatus) {
      HandTrackingStatus.on => 'HAND ON',
      HandTrackingStatus.starting => 'HAND...',
      HandTrackingStatus.unavailable => 'NO HAND',
      HandTrackingStatus.off => handControlWanted ? 'HAND' : 'HAND OFF',
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isGenerating)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: SizedBox(
              width: 180,
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 3,
                color: kVoxelPrimary,
                backgroundColor: Colors.white12,
              ),
            ),
          ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            FilledButton.icon(
              style: voxelButtonStyle(compact: true),
              onPressed: onNewModel,
              icon: const Icon(Icons.auto_awesome_rounded, size: 14),
              label: const Text('NEW'),
            ),
            if (hasPlacedModel)
              FilledButton.icon(
                style: voxelButtonStyle(compact: true),
                onPressed: onMove,
                icon: const Icon(Icons.open_with_rounded, size: 14),
                label: const Text('RE-PLACE'),
              ),
            if (hasPlacedModel)
              FilledButton.icon(
                style: voxelButtonStyle(compact: true),
                onPressed: onToggleHand,
                icon: Icon(
                  handControlWanted
                      ? Icons.back_hand_rounded
                      : Icons.do_not_touch_rounded,
                  size: 14,
                ),
                label: Text(handLabel),
              ),
            FilledButton.icon(
              style: voxelButtonStyle(compact: true),
              onPressed: onToggleFacts,
              icon: Icon(
                factsVisible
                    ? Icons.visibility_off_rounded
                    : Icons.school_rounded,
                size: 14,
              ),
              label: Text(factsVisible ? 'HIDE FACTS' : 'LEARN'),
            ),
          ],
        ),
      ],
    );
  }
}

class MeshyPromptPanel extends StatelessWidget {
  const MeshyPromptPanel({
    super.key,
    required this.promptController,
    required this.stageLabel,
    required this.isGenerating,
    required this.onGenerate,
    this.progress,
    this.errorText,
    this.onSuggestion,
    this.onCollapse,
  });

  final TextEditingController promptController;
  final String stageLabel;
  final bool isGenerating;
  final double? progress;
  final String? errorText;
  final VoidCallback? onGenerate;
  final ValueChanged<String>? onSuggestion;
  final VoidCallback? onCollapse;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: voxelPanelDecoration(radius: 12),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 26,
              child: Row(
                children: [
                  const Icon(
                    Icons.auto_awesome_rounded,
                    color: kVoxelPrimary,
                    size: 14,
                  ),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      'CREATE A 3D MODEL',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                      ),
                    ),
                  ),
                  if (onCollapse != null)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 26,
                      ),
                      iconSize: 18,
                      tooltip: 'Hide',
                      onPressed: onCollapse,
                      icon: const Icon(
                        Icons.expand_more_rounded,
                        color: Colors.white54,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            TextField(
              controller: promptController,
              enabled: !isGenerating,
              minLines: 1,
              maxLines: 2,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => onGenerate?.call(),
              style: const TextStyle(color: Colors.white, fontSize: 12.5),
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 8,
                ),
                hintText: 'Describe an object, e.g. a carved jade fox',
                hintStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.4),
                  fontSize: 12,
                ),
                filled: true,
                fillColor: Colors.black.withValues(alpha: 0.3),
                border: const OutlineInputBorder(),
                enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(
                    color: kVoxelPrimary.withValues(alpha: 0.25),
                  ),
                ),
                focusedBorder: const OutlineInputBorder(
                  borderSide: BorderSide(color: kVoxelPrimary),
                ),
              ),
            ),
            if (!isGenerating && onSuggestion != null) ...[
              const SizedBox(height: 6),
              // One scrolling row keeps the panel short over the camera.
              SizedBox(
                height: 26,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: kSuggestedPrompts.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 4),
                  itemBuilder: (context, index) => Center(
                    child: _ChipButton(
                      label: kSuggestedPrompts[index],
                      onTap: () => onSuggestion!(kSuggestedPrompts[index]),
                    ),
                  ),
                ),
              ),
            ],
            if (isGenerating) ...[
              const SizedBox(height: 6),
              Text(
                stageLabel,
                style: const TextStyle(color: kVoxelLight, fontSize: 11),
              ),
              const SizedBox(height: 4),
              LinearProgressIndicator(
                value: progress,
                minHeight: 3,
                color: kVoxelPrimary,
                backgroundColor: Colors.white12,
              ),
              const SizedBox(height: 3),
              Text(
                'Takes a few minutes. You can switch screens; it keeps going.',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.5),
                  fontSize: 10,
                ),
              ),
            ],
            if (errorText != null) ...[
              const SizedBox(height: 6),
              Text(
                errorText!,
                style: const TextStyle(color: kVoxelError, fontSize: 11),
              ),
            ],
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: voxelButtonStyle(compact: true),
                onPressed: onGenerate,
                icon: const Icon(Icons.auto_awesome_rounded, size: 14),
                label: Text(isGenerating ? 'GENERATING...' : 'GENERATE'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown above the library list when the server is down and the models
/// come from the copies saved on this phone.
const kOfflineLibraryNote =
    'Server offline. Showing models saved on this phone.';

/// The saved model library. Always visible on the generator screen, with
/// loading, empty and offline states so it never silently disappears.
/// With an [error] and [models], the models are the phone copies.
class ModelLibraryPanel extends StatelessWidget {
  const ModelLibraryPanel({
    super.key,
    required this.models,
    this.loading = false,
    this.error,
    this.serverStatus,
    this.serverConnected = false,
    this.activeUrl,
    this.onSelect,
    this.onRefresh,
  });

  final List<SavedModel> models;
  final bool loading;

  /// One line about the server connection, such as "Connected to
  /// 10.19.34.86". Hidden while the offline note is shown.
  final String? serverStatus;
  final bool serverConnected;

  /// Why the library could not be fetched (for example the server is off).
  final String? error;

  /// GLB URL (server or phone copy) of the model on screen, highlighted in
  /// the list.
  final String? activeUrl;
  final ValueChanged<SavedModel>? onSelect;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: voxelPanelDecoration(radius: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 4, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 26,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.inventory_2_rounded,
                    color: kVoxelPrimary,
                    size: 14,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    models.isEmpty
                        ? 'MODEL LIBRARY'
                        : 'MODEL LIBRARY (${models.length})',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                    ),
                  ),
                  const SizedBox(width: 4),
                  if (loading)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: kVoxelPrimary,
                        ),
                      ),
                    )
                  else if (onRefresh != null)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 26,
                      ),
                      iconSize: 16,
                      tooltip: 'Refresh library',
                      onPressed: onRefresh,
                      icon: const Icon(
                        Icons.refresh_rounded,
                        color: Colors.white70,
                      ),
                    ),
                ],
              ),
            ),
            if (error != null && models.isNotEmpty)
              SizedBox(
                height: 14,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.cloud_off_rounded,
                      size: 11,
                      color: Colors.white54,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Tooltip(
                        message: error!,
                        child: Text(
                          kOfflineLibraryNote,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.7),
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                ),
              )
            else if (serverStatus != null)
              SizedBox(
                height: 14,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      serverConnected
                          ? Icons.wifi_rounded
                          : Icons.wifi_find_rounded,
                      size: 11,
                      color: serverConnected ? kVoxelPrimary : Colors.white54,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        serverStatus!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.7),
                          fontSize: 10,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                ),
              ),
            SizedBox(height: 30, child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (models.isNotEmpty) {
      return ListView.separated(
        scrollDirection: Axis.horizontal,
        shrinkWrap: true,
        padding: const EdgeInsets.only(right: 6),
        itemCount: models.length,
        separatorBuilder: (_, _) => const SizedBox(width: 4),
        itemBuilder: (context, index) {
          final model = models[index];
          return Center(
            child: _ChipButton(
              label: model.prompt,
              // A check once the model is saved on this phone.
              icon: model.localFileUri != null
                  ? Icons.offline_pin_rounded
                  : Icons.view_in_ar_rounded,
              selected:
                  activeUrl != null &&
                  (model.glbUrl == activeUrl ||
                      model.localFileUri == activeUrl),
              onTap: onSelect == null ? null : () => onSelect!(model),
            ),
          );
        },
      );
    }
    final String message;
    final IconData icon;
    if (error != null) {
      message = "Can't reach the Voxel server. Tap refresh to try again.";
      icon = Icons.cloud_off_rounded;
    } else if (loading) {
      message = 'Loading saved models...';
      icon = Icons.hourglass_empty_rounded;
    } else {
      message = 'No saved models yet. Generated models appear here.';
      icon = Icons.inbox_rounded;
    }
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: Colors.white54),
          const SizedBox(width: 6),
          Flexible(
            child: Tooltip(
              message: error ?? message,
              child: Text(
                message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: error != null
                      ? kVoxelError
                      : Colors.white.withValues(alpha: 0.65),
                  fontSize: 10.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChipButton extends StatelessWidget {
  const _ChipButton({
    required this.label,
    required this.onTap,
    this.icon,
    this.selected = false,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    // Its own Material, so the Ink decoration paints above the panel
    // instead of underneath it on the Scaffold.
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: kVoxelPrimary.withValues(alpha: selected ? 0.28 : 0.08),
            border: Border.all(
              color: kVoxelPrimary.withValues(alpha: selected ? 0.9 : 0.35),
            ),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 12, color: kVoxelLight),
                const SizedBox(width: 4),
              ],
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
