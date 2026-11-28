import 'dart:async';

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
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:vector_math/vector_math_64.dart' hide Colors;

import 'meshy_proxy_client.dart';
import 'voxel_ui.dart';

const _jobPollInterval = Duration(seconds: 3);
const _generatedModelScale = 0.14;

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
  late final MeshyProxyConfiguration _proxyConfiguration =
      MeshyProxyConfiguration.fromEnvironment();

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

  MeshyProxyClient? get _meshyClient => _proxyConfiguration.client;

  bool get _isGenerating =>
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

    if (_meshyClient == null) {
      _generationStage = MeshyGenerationStage.missingProxyConfig;
      _generationErrorMessage = _proxyConfiguration.error;
    } else {
      _restoreSession();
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

  Future<void> _loadSavedModels() async {
    final client = _meshyClient;
    if (client == null) return;
    try {
      final models = await client.listSavedModels();
      if (!mounted) return;
      setState(() => _savedModels = models);
    } catch (_) {
      // The gallery is optional; generation still works without it.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _ensureCameraPermission(requestIfNeeded: false);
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

    if (_isCameraPermissionGranted) {
      _initializeSession();
    }
  }

  void _initializeSession() {
    final sessionManager = _sessionManager;
    final objectManager = _objectManager;
    if (sessionManager == null ||
        objectManager == null ||
        !_isCameraPermissionGranted ||
        _hasInitializedSession ||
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

      final node = ARNode(
        type: NodeType.webGLB,
        uri: modelUrl,
        scale: Vector3.all(_generatedModelScale),
        position: Vector3(0.0, 0.01, 0.0),
        rotation: Vector4(0.0, 1.0, 0.0, 0.0),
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
        _generationErrorMessage = _proxyConfiguration.error;
      });
      return;
    }

    final prompt = _promptController.text.trim();
    if (prompt.isEmpty) return;

    FocusManager.instance.primaryFocus?.unfocus();

    // The model already on the table stays until the new one is ready.
    final generationToken = ++_generationToken;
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

  Future<void> _pollGenerationJob(int generationToken, String jobId) async {
    final client = _meshyClient;
    if (client == null) return;

    while (_isCurrentGeneration(generationToken)) {
      try {
        final job = await client.getJob(jobId);
        if (!_isCurrentGeneration(generationToken)) return;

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
              'error' => job.factsError ?? 'watsonx.ai could not answer.',
              'disabled' => 'watsonx.ai is not configured on the Voxel server.',
              _ => null,
            },
          );
          unawaited(_loadSavedModels());
          return;
        }

        setState(() {
          _generationStage = _mapJobStatusToGenerationStage(job.status);
          _generationErrorMessage = null;
        });
      } catch (error) {
        _setGenerationError(generationToken, _normalizeGenerationError(error));
        return;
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
  Future<void> _useSavedModel(SavedModel model) async {
    await _activateModel(
      url: model.glbUrl,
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
  // Presentation
  // -------------------------------------------------------------------------

  double? get _progressFraction {
    final progress = _currentJob?.progress;
    if (progress == null) return null;
    // Preview is the first half of the bar, refine the second.
    final stageOffset =
        _generationStage == MeshyGenerationStage.refining ? 0.5 : 0.0;
    return (stageOffset + (progress / 100.0) * 0.5).clamp(0.0, 1.0).toDouble();
  }

  String get _generationLabel {
    switch (_generationStage) {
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
              : 'Drag to move. Twist with two fingers to rotate.',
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

    return Scaffold(
      backgroundColor: kVoxelBackground,
      resizeToAvoidBottomInset: true,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: kVoxelBackground),
          if (_isCameraPermissionGranted)
            ARView(
              onARViewCreated: _onARViewCreated,
              planeDetectionConfig: PlaneDetectionConfig.horizontal,
            ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final sideWidth = (constraints.maxWidth * 0.42)
                      .clamp(260.0, 380.0)
                      .toDouble();
                  // The keyboard can shrink the height a lot in landscape.
                  final panelMaxHeight = (constraints.maxHeight - 72)
                      .clamp(80.0, double.infinity)
                      .toDouble();
                  final factsMaxHeight = (constraints.maxHeight - 60)
                      .clamp(80.0, double.infinity)
                      .toDouble();
                  final factsWidth = (constraints.maxWidth * 0.36)
                      .clamp(240.0, 340.0)
                      .toDouble();
                  return Stack(
                    children: [
                      // Status, top left.
                      Positioned(
                        top: 0,
                        left: 0,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: sideWidth),
                          child: VoxelStatusPill(
                            icon: status.icon,
                            title: status.title,
                            message: status.message,
                            busy: status.busy,
                          ),
                        ),
                      ),
                      // Prompt panel or control bar, bottom left.
                      Positioned(
                        left: 0,
                        bottom: 0,
                        width: sideWidth,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: panelMaxHeight),
                          child: primaryAction != null
                              ? FilledButton.icon(
                                  style: voxelButtonStyle(),
                                  onPressed: _handlePrimaryAction,
                                  icon: const Icon(Icons.videocam_rounded),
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
                                  savedModels: _savedModels,
                                  onGenerate:
                                      !_isGenerating &&
                                          _meshyClient != null &&
                                          _promptController.text
                                              .trim()
                                              .isNotEmpty
                                      ? _handleGeneratePressed
                                      : null,
                                  onUseSaved: _useSavedModel,
                                  onSuggestion: (text) =>
                                      _promptController.text = text,
                                  onCollapse: _hasGeneratedModel
                                      ? () => setState(() => _panelOpen = false)
                                      : null,
                                )
                              : _ControlBar(
                                  hasPlacedModel: _modelNode != null,
                                  factsVisible: _factsVisible,
                                  isGenerating: _isGenerating,
                                  progress: _progressFraction,
                                  onNewModel: () =>
                                      setState(() => _panelOpen = true),
                                  onMove: _resetPlacedModel,
                                  onToggleFacts: () {
                                    setState(
                                      () => _factsVisible = !_factsVisible,
                                    );
                                    if (_factsVisible) _ensureFacts();
                                  },
                                ),
                        ),
                      ),
                      // watsonx facts, right side under the Back button.
                      if (_factsVisible && GenerationSession.modelPrompt != null)
                        Positioned(
                          top: 60,
                          right: 0,
                          width: factsWidth,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxHeight: factsMaxHeight),
                            child: FactsPanel(
                              topic: GenerationSession.modelPrompt!,
                              facts: GenerationSession.facts,
                              source: GenerationSession.factsSource,
                              loading: _factsLoading,
                              error: _factsError,
                              onRetry: () => _ensureFacts(force: true),
                              onClose: () =>
                                  setState(() => _factsVisible = false),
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
    required this.onNewModel,
    required this.onMove,
    required this.onToggleFacts,
  });

  final bool hasPlacedModel;
  final bool factsVisible;
  final bool isGenerating;
  final double? progress;
  final VoidCallback onNewModel;
  final VoidCallback onMove;
  final VoidCallback onToggleFacts;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isGenerating)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: SizedBox(
              width: 220,
              child: LinearProgressIndicator(
                value: progress,
                color: kVoxelPrimary,
                backgroundColor: Colors.white12,
              ),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              style: voxelButtonStyle(compact: true),
              onPressed: onNewModel,
              icon: const Icon(Icons.auto_awesome_rounded, size: 16),
              label: const Text('NEW MODEL'),
            ),
            if (hasPlacedModel)
              FilledButton.icon(
                style: voxelButtonStyle(compact: true),
                onPressed: onMove,
                icon: const Icon(Icons.open_with_rounded, size: 16),
                label: const Text('RE-PLACE'),
              ),
            FilledButton.icon(
              style: voxelButtonStyle(compact: true),
              onPressed: onToggleFacts,
              icon: Icon(
                factsVisible ? Icons.visibility_off_rounded : Icons.school_rounded,
                size: 16,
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
    this.savedModels = const <SavedModel>[],
    this.onUseSaved,
    this.onSuggestion,
    this.onCollapse,
  });

  final TextEditingController promptController;
  final String stageLabel;
  final bool isGenerating;
  final double? progress;
  final String? errorText;
  final VoidCallback? onGenerate;
  final List<SavedModel> savedModels;
  final ValueChanged<SavedModel>? onUseSaved;
  final ValueChanged<String>? onSuggestion;
  final VoidCallback? onCollapse;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: voxelPanelDecoration(),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.auto_awesome_rounded,
                  color: kVoxelPrimary,
                  size: 18,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'CREATE A 3D MODEL',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
                if (onCollapse != null)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Hide',
                    onPressed: onCollapse,
                    icon: const Icon(
                      Icons.expand_more_rounded,
                      color: Colors.white54,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: promptController,
              enabled: !isGenerating,
              minLines: 1,
              maxLines: 2,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => onGenerate?.call(),
              style: const TextStyle(color: Colors.white, fontSize: 14),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Describe an object, e.g. a carved jade fox',
                hintStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.4),
                  fontSize: 13,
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
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final suggestion in kSuggestedPrompts)
                    _ChipButton(
                      label: suggestion,
                      onTap: () => onSuggestion!(suggestion),
                    ),
                ],
              ),
            ],
            if (isGenerating) ...[
              const SizedBox(height: 10),
              Text(
                stageLabel,
                style: const TextStyle(color: kVoxelLight, fontSize: 12),
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: progress,
                color: kVoxelPrimary,
                backgroundColor: Colors.white12,
              ),
              const SizedBox(height: 4),
              Text(
                'Takes a few minutes. You can switch screens; it keeps going.',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.5),
                  fontSize: 11,
                ),
              ),
            ],
            if (errorText != null) ...[
              const SizedBox(height: 8),
              Text(
                errorText!,
                style: const TextStyle(color: Color(0xFFFF8A80), fontSize: 12),
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: voxelButtonStyle(),
                onPressed: onGenerate,
                icon: const Icon(Icons.auto_awesome_rounded),
                label: Text(isGenerating ? 'GENERATING...' : 'GENERATE'),
              ),
            ),
            if (savedModels.isNotEmpty && onUseSaved != null) ...[
              const SizedBox(height: 12),
              Text(
                'SAVED MODELS',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final model in savedModels.take(8))
                    _ChipButton(
                      label: model.prompt,
                      icon: Icons.view_in_ar_rounded,
                      onTap: () => onUseSaved!(model),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ChipButton extends StatelessWidget {
  const _ChipButton({required this.label, required this.onTap, this.icon});

  final String label;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Ink(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: kVoxelPrimary.withValues(alpha: 0.08),
          border: Border.all(color: kVoxelPrimary.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 13, color: kVoxelLight),
              const SizedBox(width: 4),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
