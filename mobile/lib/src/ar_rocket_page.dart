import 'dart:async';
import 'dart:io' show Platform;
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
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:genai/rocket_parts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:vector_math/vector_math_64.dart' hide Colors;

import 'meshy_proxy_client.dart';
import 'server_locator.dart';
import 'voxel_ui.dart';

const _backgroundColor = kVoxelBackground;
const _primaryColor = kVoxelPrimary;
const _lightColor = kVoxelLight;

// ---------------------------------------------------------------------------
// Asset path
// ---------------------------------------------------------------------------
const _rocketModelAssetPath = 'assets/models/saturn_v_-_nasa/scene.gltf';
const _plumeModelAssetPath = 'assets/models/exhaust_plume.gltf';

/// The plugin's iOS side shrinks GLTF children by 0.01; Android does not.
const _iosPluginModelScaleCompensation = 100.0;

// Model sizing. All sizes on this page are worked out as "raw" multipliers
// of each glTF's own units (metres for these assets), then converted to what
// the plugin expects by [_pluginScale]:
//  * iOS applies the matrix natively with a 0.01 factor on GLTF children.
//  * Android with Patches 4 and 7 (see the plugin's PATCHES.md) normalises
//    every model to 1 m on its largest dimension at load and applies the full
//    matrix at spawn and on every update, so a scale value is the rendered
//    size in metres of the model's largest dimension.
//  * The unpatched Android plugin (0.0.3) ignores the spawn matrix except
//    matrix[0] (used as metres for the largest dimension), applies later
//    updates as raw glTF scale, and drops every update unless rotation or
//    pan handling is on.

/// True for the patched Android plugin (Patches 4 and 7). Set to false only
/// to run against the unpatched 0.0.3 plugin.
const _kAndroidPluginNormalizesScale = true;

/// Converts a raw multiplier of a model's glTF units into the scale value
/// the plugin expects. [modelExtent] is the model's largest dimension in
/// glTF units.
Vector3 _pluginScale(Vector3 raw, double modelExtent) {
  if (Platform.isIOS) return raw * _iosPluginModelScaleCompensation;
  if (_kAndroidPluginNormalizesScale) return raw * modelExtent;
  return raw;
}

/// The exhaust plume model (tool/build_exhaust_plume.py) holds all five F-1
/// plumes, in metres for the 1.8 m rocket, hanging below its origin, which
/// is the plane of the outer cone apexes on the rocket axis. Its largest
/// dimension is the plume length.
const kPlumeModelExtent = kPlumeLength;
const kPlumeLength = 0.9;

/// Saturn V scene.gltf height in its own units (metres). Its world space
/// bounds, after the Sketchfab node matrices, run from y = 0.069 (F-1 nozzle
/// exits) to y = 110.765 (escape tower tip): the real 110.6 m rocket.
const kSaturnModelHeight = 110.765;

/// Height of the placed rocket in the real world: about a person.
const kRocketHeightMeters = 1.8;

/// Raw scale applied to the Saturn V model (about 0.01625).
const kRocketModelScale = kRocketHeightMeters / kSaturnModelHeight;

/// Outer F-1 engines sit at (+/-3.50, +/-3.50) model units from the centre
/// engine; the nozzle exit plane is at y = 0.069. The plume model is built
/// from the same numbers.
const kEngineOffsetModel = 3.50;
const _kNozzleExitModelY = 0.069;

// ---------------------------------------------------------------------------
// Placement state machine
// ---------------------------------------------------------------------------

enum ARPlacementState {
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

// ---------------------------------------------------------------------------
// Launch animation constants
// ---------------------------------------------------------------------------

enum LaunchPhase { ready, countdown, lifting, gone }

const _kIdleBeforeCountdownSeconds = 1.0;

/// The plume apexes sit this far inside the engine bells, so the visible
/// plume starts nozzle wide and widens below the rocket.
const _kPlumeApexAboveNozzle = 0.3;

/// Height of the plume model origin (the cone apexes) above the anchor for a
/// rocket base at [rocketY] metres.
double plumeApexHeight(double rocketY) =>
    rocketY + _kNozzleExitModelY * kRocketModelScale + _kPlumeApexAboveNozzle;

/// Transform of the plume node for a rocket base at [rocketY] metres: the
/// apexes go inside the engine bells and the plume is stretched by
/// [lengthFactor] along y. While the plume is shorter than full length (it is
/// growing in after liftoff, or clipped near the pad) its width shrinks with
/// it, so it stays inside the bells rather than poking out beside the
/// boosters.
Matrix4 plumeTransform(double rocketY, double lengthFactor) {
  final width = math.min(1.0, lengthFactor / kPlumeFullLengthFactor);
  return _ARRocketPageState._nodeTransform(
    Vector3(0.0, plumeApexHeight(rocketY), 0.0),
    Vector3(width, lengthFactor, width),
  );
}

/// Length factor of a full plume before flicker (flicker adds up to 20%).
const kPlumeFullLengthFactor = 0.9;

/// Plume length factor at [rocketY]: the ignition [ramp] (0..1) with a little
/// random [flicker] (0..1). AR has no occlusion, so a plume longer than the
/// gap to the pad would show through the floor: on the pad it splashes short
/// and it stretches to full length as the rocket climbs.
double plumeLengthFactor(double rocketY, double ramp, double flicker) {
  final factor = ramp * (0.9 + 0.2 * flicker);
  return math.min(
    factor,
    math.max(plumeApexHeight(rocketY) / kPlumeLength, 0.02),
  );
}

/// Engines light with the countdown and build to full plume over this time.
const _kIgnitionRampSeconds = 1.5;

/// Scale used to park effect nodes until they are needed. On Android this is
/// also what the plugin's spawn time `scaleToUnits` sees, so they spawn
/// invisible.
const _kHiddenScale = 0.001;

/// Rocket is well out of view above this height (metres above the pad); the
/// launch ends there.
const _kGoneHeight = 15.0;

// ---------------------------------------------------------------------------
// Ascent physics
// ---------------------------------------------------------------------------

/// Saturn V first stage at liftoff: five F-1s at sea level, liftoff mass and
/// propellant flow. Thrust is constant and mass falls as propellant burns, so
/// thrust to weight starts near 1.16 (net 1.6 m/s^2 up) and the net
/// acceleration keeps rising: about 2.2 m/s^2 at T+11 s, 3.3 at T+30 s and
/// 5.6 at T+60 s.
const _kSaturnThrustN = 33.85e6;
const _kSaturnLiftoffMassKg = 2.97e6;
const _kSaturnMassFlowKgPerS = 12890.0;
const _kGravity = 9.81;

/// Height of the real Saturn V in metres.
const kSaturnRealHeight = 110.6;

/// Playback speed of the launch physics: 1.0 is real time.
const kAscentTimeScale = 1.0;

/// How the real climb maps onto the 1.8 m model.
///  * false (default): heights are measured in rocket lengths, so the model
///    moves the way launch footage of the real rocket looks on camera. It
///    clears its own height about 11 s after liftoff (as the real one
///    cleared its tower), visibly speeds up, and passes [_kGoneHeight]
///    about 30 s after liftoff.
///  * true: the real accelerations are applied directly in metres to the
///    1.8 m model, which then clears its own height in about 1.5 s and is
///    gone in about 4 s.
const kAscentInPhysicalMetres = false;

/// Net upward acceleration of the real Saturn V [t] seconds after liftoff.
@visibleForTesting
double saturnNetAcceleration(double t) {
  final mass = math.max(
    _kSaturnLiftoffMassKg - _kSaturnMassFlowKgPerS * t,
    _kSaturnLiftoffMassKg * 0.25,
  );
  return _kSaturnThrustN / mass - _kGravity;
}

/// Integrates the Saturn V climb from liftoff. Feed it wall clock time
/// deltas; it sub steps at a fixed rate, so the result does not depend on
/// the frame rate.
class SaturnAscent {
  static const _step = 1 / 240;

  /// Longest wall clock gap integrated at once (for example after the app
  /// was paused), in seconds.
  static const _maxDelta = 0.25;

  double _time = 0;
  double _velocity = 0;
  double _realHeight = 0;

  /// Physics time since liftoff, in seconds.
  double get secondsSinceLiftoff => _time;

  /// Height of the placed model above the pad, in metres.
  double get height => kAscentInPhysicalMetres
      ? _realHeight
      : _realHeight * kRocketHeightMeters / kSaturnRealHeight;

  /// True once the rocket is well out of view.
  bool get finished => height >= _kGoneHeight;

  void reset() {
    _time = 0;
    _velocity = 0;
    _realHeight = 0;
  }

  void advance(double wallSeconds) {
    var remaining =
        wallSeconds.clamp(0.0, _maxDelta).toDouble() * kAscentTimeScale;
    while (remaining > 1e-9) {
      final dt = math.min(_step, remaining);
      _velocity += saturnNetAcceleration(_time) * dt;
      _realHeight += _velocity * dt;
      _time += dt;
      remaining -= dt;
    }
  }
}

/// Liftoff starts this long after the countdown begins even if the audio
/// never reports completion (the countdown clip is about 2.8 s).
const _kCountdownFallbackSeconds = 4.0;

// ---------------------------------------------------------------------------
// Main AR page
// ---------------------------------------------------------------------------

class ARRocketPage extends StatefulWidget {
  const ARRocketPage({super.key});

  @override
  State<ARRocketPage> createState() => _ARRocketPageState();
}

class _ARRocketPageState extends State<ARRocketPage>
    with WidgetsBindingObserver {
  ARSessionManager? _sessionManager;
  ARObjectManager? _objectManager;
  ARAnchorManager? _anchorManager;

  ARPlaneAnchor? _rocketAnchor;
  ARNode? _rocketNode;

  ARPlacementState _state = ARPlacementState.checkingPermission;
  String _message = 'Checking camera permission...';
  bool _isCameraPermissionGranted = false;
  bool _hasHorizontalPlane = false;
  bool _hasInitializedSession = false;
  bool _isConfiguringSession = false;
  int _planeCount = 0;
  bool _showPlacementUi = true;

  // Launch animation state
  Timer? _launchTimer;
  final Stopwatch _launchClock = Stopwatch();
  LaunchPhase _launchPhase = LaunchPhase.ready;
  double _countdownStartedAt = 0.0;
  double _launchElapsed = 0.0;
  double _lastTickElapsed = 0.0;
  double _ignitionElapsed = -1.0;
  double _launchOffset = 0.0;
  final SaturnAscent _ascent = SaturnAscent();
  double _engineVolume = _engineBaseVolume;
  bool _countdownPlayed = false;
  bool _countdownCompleted = false;
  bool _liftoffTriggered = false;
  bool _engineStarted = false;

  /// All five exhaust plumes, one node, so they move as one with the rocket.
  ARNode? _plumeNode;
  bool _flamesVisible = false;
  final math.Random _flicker = math.Random();

  final AudioPlayer _countdownPlayer = AudioPlayer();
  final AudioPlayer _enginePlayer = AudioPlayer();
  StreamSubscription<void>? _countdownCompleteSub;
  StreamSubscription<PlayerState>? _engineStateSub;
  bool _engineAudioRunning = false;
  static const _engineBaseVolume = 1.0;

  /// Rocket scale as sent to the plugin: 1.8 m on patched Android.
  Vector3 get _rocketScale =>
      _pluginScale(Vector3.all(kRocketModelScale), kSaturnModelHeight);

  /// Builds a node transform with no rotation (the plugin's Android rotation
  /// conversion treats radians as degrees, so rotations are avoided). [raw]
  /// is a multiplier of the glTF units; positions are metres from the anchor.
  static Matrix4 _nodeTransform(
    Vector3 position,
    Vector3 raw, {
    double modelExtent = kPlumeModelExtent,
  }) => Matrix4.compose(
    position,
    Quaternion.identity(),
    _pluginScale(raw, modelExtent),
  );

  static Matrix4 get _hiddenTransform =>
      _nodeTransform(Vector3(0.0, 0.3, 0.0), Vector3.all(_kHiddenScale));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _enginePlayer.setReleaseMode(ReleaseMode.loop);
    _enginePlayer.setVolume(_engineBaseVolume);
    _engineStateSub = _enginePlayer.onPlayerStateChanged.listen((state) {
      if (state == PlayerState.stopped || state == PlayerState.disposed) {
        _engineAudioRunning = false;
      }
    });
    _countdownCompleteSub = _countdownPlayer.onPlayerComplete.listen((_) {
      _countdownCompleted = true;
      _triggerLiftoffIfReady();
    });
    _ensureCameraPermission();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _ensureCameraPermission(requestIfNeeded: false);
    }
  }

  // -------------------------------------------------------------------------
  // Permission helpers
  // -------------------------------------------------------------------------

  Future<void> _ensureCameraPermission({bool requestIfNeeded = true}) async {
    // A resume while the AR session is already running (a screenshot, the
    // notification shade, a call) only re-checks the permission quietly, so
    // the launch status card keeps its message unless access was revoked.
    final quiet =
        !requestIfNeeded &&
        _isCameraPermissionGranted &&
        _hasInitializedSession;
    if (!quiet) {
      _setOverlayState(
        ARPlacementState.checkingPermission,
        requestIfNeeded
            ? 'Checking camera permission...'
            : 'Refreshing camera permission...',
      );
    }

    try {
      var status = await Permission.camera.status;
      if (!mounted) return;

      if (!status.isGranted && requestIfNeeded) {
        _setOverlayState(
          ARPlacementState.checkingPermission,
          'Requesting camera permission...',
        );
        status = await Permission.camera.request();
        if (!mounted) return;
      }

      if (status.isGranted) {
        setState(() {
          _isCameraPermissionGranted = true;
          if (!_hasInitializedSession && !_isConfiguringSession) {
            _state = ARPlacementState.checkingSupport;
            _message = 'Opening the AR camera...';
          }
        });
        return;
      }

      setState(() {
        _isCameraPermissionGranted = false;
        _hasInitializedSession = false;
      });

      if (status.isPermanentlyDenied) {
        _setOverlayState(
          ARPlacementState.permissionBlocked,
          'Camera access is blocked. Open settings to allow the app to use AR.',
        );
        return;
      }

      if (status.isRestricted) {
        _setOverlayState(
          ARPlacementState.error,
          'Camera access is restricted on this device.',
        );
        return;
      }

      _setOverlayState(
        ARPlacementState.permissionRequired,
        'Camera access is required before the AR session can start.',
      );
    } catch (error) {
      if (!mounted) return;
      _setOverlayState(
        ARPlacementState.error,
        'Failed to check camera permission: $error',
      );
    }
  }

  // -------------------------------------------------------------------------
  // AR session callbacks
  // -------------------------------------------------------------------------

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
    _setOverlayState(
      ARPlacementState.initializing,
      'Initializing the AR session...',
    );

    try {
      sessionManager.onInitialize(
        showAnimatedGuide: true,
        showFeaturePoints: false,
        showPlanes: true,
        showWorldOrigin: false,
        handleTaps: true,
        handlePans: false,
        // The unpatched Android plugin drops every Dart node transform
        // update (ArView.kt handleTransformNode) unless pans or rotation
        // handling is on, which froze the rocket on the pad at liftoff.
        // Patch 4 removes that gate, so this is only needed without it.
        handleRotation: !_kAndroidPluginNormalizesScale,
      );
      objectManager.onInitialize();

      if (!mounted) return;

      setState(() {
        _hasInitializedSession = true;
        _isConfiguringSession = false;
        if (_rocketNode != null) {
          _state = ARPlacementState.placed;
          _message = 'Rocket on the pad. Press Launch when ready.';
        } else if (_hasHorizontalPlane) {
          _state = ARPlacementState.readyToPlace;
          _message = 'Tap a horizontal surface to place the rocket.';
        } else {
          _state = ARPlacementState.scanning;
          _message = 'Move your phone slowly to detect a flat surface.';
        }
      });
    } catch (error) {
      _isConfiguringSession = false;
      _handleSessionError('Failed to start AR: $error');
    }
  }

  void _handlePlaneDetected(int planeCount) {
    if (!mounted) return;

    setState(() {
      _planeCount = planeCount;
      _hasHorizontalPlane = planeCount > 0;

      if (_rocketNode != null ||
          _state == ARPlacementState.placing ||
          _state == ARPlacementState.permissionRequired ||
          _state == ARPlacementState.permissionBlocked ||
          _state == ARPlacementState.unsupported ||
          _state == ARPlacementState.error) {
        return;
      }

      if (_hasHorizontalPlane) {
        _state = ARPlacementState.readyToPlace;
        _message = 'Tap a horizontal surface to place the rocket.';
      } else if (_hasInitializedSession) {
        _state = ARPlacementState.scanning;
        _message = 'Move your phone slowly to detect a flat surface.';
      }
    });
  }

  Future<void> _handlePlaneOrPointTap(
    List<ARHitTestResult> hitTestResults,
  ) async {
    final anchorManager = _anchorManager;
    final objectManager = _objectManager;

    if (anchorManager == null ||
        objectManager == null ||
        !_hasInitializedSession ||
        !_hasHorizontalPlane ||
        _rocketNode != null ||
        _state == ARPlacementState.placing) {
      return;
    }

    final hit = _firstPlaneHit(hitTestResults);
    if (hit == null) {
      _setOverlayState(
        ARPlacementState.readyToPlace,
        'Tap directly on a horizontal surface to place the rocket.',
      );
      return;
    }

    _setOverlayState(ARPlacementState.placing, 'Placing the rocket...');

    try {
      final anchor = ARPlaneAnchor(transformation: hit.worldTransform);
      final didAddAnchor = await anchorManager.addAnchor(anchor) ?? false;
      if (!mounted) return;

      if (!didAddAnchor) {
        _setOverlayState(
          ARPlacementState.error,
          'Could not create an AR anchor at that position.',
        );
        return;
      }

      // Spawn at the target height. On Android both plugin versions read the
      // spawn scale as metres for the model's largest dimension (its height).
      final node = ARNode(
        type: NodeType.localGLTF2,
        uri: _rocketModelAssetPath,
        scale: Platform.isIOS ? _rocketScale : Vector3.all(kRocketHeightMeters),
        position: Vector3(0.0, 0.0, 0.0),
      );

      final didAddNode = await objectManager.addNode(node, planeAnchor: anchor);
      if (!mounted) return;

      if (!(didAddNode ?? false)) {
        anchorManager.removeAnchor(anchor);
        _setOverlayState(
          ARPlacementState.error,
          'Could not attach the rocket model to that anchor.',
        );
        return;
      }
      // Pin the scale the launch updates will send. With the patched plugin
      // this equals the spawn transform and is a no op; the unpatched one
      // applies raw scale on updates and needs it.
      _setRocketHeight(node, 0.0);

      setState(() {
        _rocketAnchor = anchor;
        _rocketNode = node;
        _state = ARPlacementState.placed;
        _showPlacementUi = false;
        _launchPhase = LaunchPhase.ready;
        _message = 'Rocket on the pad. Press Launch when ready.';
      });
      _sessionManager?.showPlanes(false);

      // Exhaust nodes, parked invisible until liftoff.
      await _addEffectNodes(anchor);
    } catch (error) {
      if (!mounted) return;
      _setOverlayState(
        ARPlacementState.error,
        'Failed to place the rocket: $error',
      );
    }
  }

  // -------------------------------------------------------------------------
  // Parts explorer sheets
  // -------------------------------------------------------------------------

  /// Shows a scrollable bottom sheet listing all rocket parts.
  void _showPartsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black26,
      // Narrow sheet so the camera feed stays visible on both sides.
      constraints: const BoxConstraints(maxWidth: 460),
      builder: (_) => RocketPartsSheet(
        parts: kRocketParts,
        onPartSelected: (part) {
          // Pop the list sheet first, then push the detail sheet.
          Navigator.of(context).pop();
          _showPartDetailSheet(part);
        },
      ),
    );
  }

  /// Shows a detail bottom sheet for a single [RocketPart].
  void _showPartDetailSheet(RocketPart part) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black26,
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (_) =>
          PartDetailSheet(part: part, client: ServerLocator.instance.client),
    );
  }

  // -------------------------------------------------------------------------
  // Helpers
  // -------------------------------------------------------------------------

  ARHitTestResult? _firstPlaneHit(List<ARHitTestResult> hitTestResults) {
    for (final hit in hitTestResults) {
      if (hit.type == ARHitTestResultType.plane) return hit;
    }
    return null;
  }

  void _handleSessionError(String error) {
    if (!mounted) return;

    final normalised = error.toLowerCase();
    final nextState =
        normalised.contains('not supported') ||
            normalised.contains('unsupported') ||
            normalised.contains('arcore') ||
            normalised.contains('arkit')
        ? ARPlacementState.unsupported
        : ARPlacementState.error;

    setState(() {
      _isConfiguringSession = false;
      _state = nextState;
      _message = error;
    });
  }

  Future<void> _resetRocket() async {
    _stopLaunchTimer();
    _ascent.reset();
    _engineVolume = _engineBaseVolume;
    final objectManager = _objectManager;
    final anchorManager = _anchorManager;
    final rocketNode = _rocketNode;
    final rocketAnchor = _rocketAnchor;
    if (objectManager == null && anchorManager == null) return;

    try {
      if (rocketNode != null) objectManager?.removeNode(rocketNode);
      final plume = _plumeNode;
      if (plume != null) objectManager?.removeNode(plume);
      if (rocketAnchor != null) anchorManager?.removeAnchor(rocketAnchor);
    } catch (_) {
      // Ignore cleanup errors and return the UI to placement mode anyway.
    }
    _plumeNode = null;

    await _countdownPlayer.stop();
    await _enginePlayer.stop();
    _engineAudioRunning = false;
    await _enginePlayer.setVolume(_engineBaseVolume);

    if (!mounted) return;

    setState(() {
      _rocketNode = null;
      _rocketAnchor = null;
      _showPlacementUi = true;
      _flamesVisible = false;
      _launchPhase = LaunchPhase.ready;
      _launchElapsed = 0.0;
      _lastTickElapsed = 0.0;
      _ignitionElapsed = -1.0;
      _launchOffset = 0.0;
      _countdownPlayed = false;
      _countdownCompleted = false;
      _liftoffTriggered = false;
      _engineStarted = false;
      _engineAudioRunning = false;
      if (_hasHorizontalPlane) {
        _state = ARPlacementState.readyToPlace;
        _message = 'Tap a horizontal surface to place the rocket.';
      } else {
        _state = ARPlacementState.scanning;
        _message = 'Move your phone slowly to detect a flat surface.';
      }
    });
    _sessionManager?.showPlanes(true);
  }

  // -------------------------------------------------------------------------
  // Launch animation
  // -------------------------------------------------------------------------

  void _stopLaunchTimer() {
    _launchTimer?.cancel();
    _launchTimer = null;
    _launchClock
      ..stop()
      ..reset();
  }

  /// Puts the rocket back on the pad and launches again.
  Future<void> _relaunch() async {
    _stopLaunchTimer();
    await _countdownPlayer.stop();
    await _enginePlayer.stop();
    _engineAudioRunning = false;
    _engineVolume = _engineBaseVolume;
    await _enginePlayer.setVolume(_engineBaseVolume);
    _ascent.reset();
    final rocket = _rocketNode;
    if (rocket != null) _setRocketHeight(rocket, 0.0);
    _hideEffects();
    if (!mounted) return;
    _startLaunchSequence();
  }

  void _startLaunchSequence() {
    _stopLaunchTimer();
    _ascent.reset();
    setState(() {
      _launchPhase = LaunchPhase.countdown;
      _launchElapsed = 0.0;
      _lastTickElapsed = 0.0;
      _ignitionElapsed = -1.0;
      _launchOffset = 0.0;
      _countdownPlayed = false;
      _countdownCompleted = false;
      _liftoffTriggered = false;
      _engineStarted = false;
      _engineAudioRunning = false;
      _message = 'Countdown starting...';
    });
    _launchClock.start();
    _launchTimer = Timer.periodic(
      const Duration(milliseconds: 33),
      (_) => _tickLaunch(),
    );
  }

  /// One animation step. Everything is driven by the wall clock (the
  /// [_launchClock] stopwatch), so dropped or late timer ticks do not change
  /// the launch's speed.
  void _tickLaunch() {
    if (!mounted) return;
    _launchElapsed = _launchClock.elapsedMicroseconds / 1e6;
    final dt = _launchElapsed - _lastTickElapsed;
    _lastTickElapsed = _launchElapsed;

    if (!_countdownPlayed && _launchElapsed >= _kIdleBeforeCountdownSeconds) {
      _countdownPlayed = true;
      _countdownStartedAt = _launchElapsed;
      setState(() {
        _message = '3... 2... 1... Ignition.';
      });
      unawaited(_playCountdownAudio());
    }

    if (_launchPhase == LaunchPhase.countdown) {
      if (_flamesVisible) _updateFlameTransforms(_launchOffset);
      // Do not depend on the audio callback alone: lift off anyway.
      if (_countdownPlayed &&
          !_countdownCompleted &&
          _launchElapsed - _countdownStartedAt >= _kCountdownFallbackSeconds) {
        _countdownCompleted = true;
      }
      _triggerLiftoffIfReady();
      return;
    }

    if (_launchPhase != LaunchPhase.lifting) return;

    _ascent.advance(dt);
    _launchOffset = _ascent.height;

    // Rocket and flames are moved from the same height in the same tick, so
    // the exhaust stays fixed to the engines for the whole climb.
    final rocket = _rocketNode;
    if (rocket != null) _setRocketHeight(rocket, _launchOffset);
    if (_flamesVisible) _updateFlameTransforms(_launchOffset);
    _updateEngineVolume(_launchOffset);

    if (_ascent.finished) {
      _stopLaunchTimer();
      _hideFlames();
      unawaited(_enginePlayer.stop());
      _engineAudioRunning = false;
      setState(() {
        _launchPhase = LaunchPhase.gone;
        _message = 'Saturn V is out of sight. Press Relaunch to go again.';
      });
    }
  }

  void _triggerLiftoffIfReady() {
    if (!mounted || _liftoffTriggered) return;
    if (!_countdownPlayed || !_countdownCompleted) return;

    _liftoffTriggered = true;
    _ascent.reset();

    setState(() {
      _launchPhase = LaunchPhase.lifting;
      _message = 'Liftoff! Five F-1 engines at full thrust.';
    });

    if (!_engineStarted) {
      _engineStarted = true;
      // Flames appear at liftoff and grow in over the ignition ramp.
      _ignitionElapsed = _launchElapsed;
      _flamesVisible = true;
      unawaited(_startEngineAudio());
    }
  }

  void _setRocketHeight(ARNode rocket, double height) {
    rocket.transform = Matrix4.compose(
      Vector3(0.0, height, 0.0),
      Quaternion.identity(),
      _rocketScale,
    );
  }

  /// Adds the exhaust plume node (all five F-1 plumes in one model), parked
  /// invisible at the pad. One node rather than one per cone: the vendored
  /// plugin renders only the first of several nodes loaded from the same
  /// glTF file, and a single node also cannot drift apart from the engines.
  Future<void> _addEffectNodes(ARPlaneAnchor anchor) async {
    final om = _objectManager;
    if (om == null) return;

    _plumeNode = null;
    final node = ARNode(
      type: NodeType.localGLTF2,
      uri: _plumeModelAssetPath,
      transformation: _hiddenTransform,
    );
    final added = await om.addNode(node, planeAnchor: anchor) ?? false;
    if (!mounted || _rocketAnchor != anchor) return;
    if (added) _plumeNode = node;
    // A launch that started while this was loading picks it up on its next
    // tick.
  }

  void _hideEffects() {
    _hideFlames();
  }

  void _hideFlames() {
    _flamesVisible = false;
    _plumeNode?.transform = _hiddenTransform;
  }

  /// Plume length factor while the engines build up thrust after ignition.
  double get _ignitionRamp {
    if (_ignitionElapsed < 0) return 1.0;
    final t = (_launchElapsed - _ignitionElapsed) / _kIgnitionRampSeconds;
    return (0.25 + 0.75 * t).clamp(0.25, 1.0).toDouble();
  }

  void _updateFlameTransforms(double rocketY) {
    _plumeNode?.transform = plumeTransform(
      rocketY,
      plumeLengthFactor(rocketY, _ignitionRamp, _flicker.nextDouble()),
    );
  }

  /// The roar fades as the rocket climbs away from the camera.
  void _updateEngineVolume(double rocketY) {
    final target =
        _engineBaseVolume *
        (1 - 0.7 * (rocketY / _kGoneHeight).clamp(0.0, 1.0));
    if ((target - _engineVolume).abs() < 0.03) return;
    _engineVolume = target;
    if (_engineAudioRunning) unawaited(_enginePlayer.setVolume(target));
  }

  Future<void> _playCountdownAudio() async {
    try {
      await _countdownPlayer.stop();
      _countdownCompleted = false;
      await _countdownPlayer.play(
        AssetSource('audio/countdown_liftoff.wav'),
        volume: 1.0,
      );
    } catch (_) {
      // No sound is better than no launch; the fallback timer lifts off.
    }
  }

  Future<void> _startEngineAudio() async {
    if (_engineAudioRunning) {
      return;
    }
    _engineAudioRunning = true;
    _engineVolume = _engineBaseVolume;
    try {
      // The clip is a few seconds long; looping keeps the roar going for
      // the whole climb.
      await _enginePlayer.setReleaseMode(ReleaseMode.loop);
      await _enginePlayer.setVolume(_engineBaseVolume);
      await _enginePlayer.play(
        AssetSource('audio/rocket_engine_loop.wav'),
        volume: _engineBaseVolume,
      );
    } catch (_) {
      _engineAudioRunning = false;
    }
  }

  Future<void> _handlePrimaryAction() async {
    if (_state == ARPlacementState.permissionBlocked) {
      await openAppSettings();
      return;
    }
    await _ensureCameraPermission();
  }

  void _setOverlayState(ARPlacementState state, String message) {
    if (!mounted) return;
    setState(() {
      _state = state;
      _message = message;
    });
  }

  String? get _primaryActionLabel {
    switch (_state) {
      case ARPlacementState.permissionRequired:
        return 'Grant camera access';
      case ARPlacementState.permissionBlocked:
        return 'Open settings';
      case ARPlacementState.error:
        return _isCameraPermissionGranted ? null : 'Try again';
      default:
        return null;
    }
  }

  @override
  void dispose() {
    _launchTimer?.cancel();
    _countdownCompleteSub?.cancel();
    _engineStateSub?.cancel();
    unawaited(_countdownPlayer.dispose());
    unawaited(_enginePlayer.dispose());
    WidgetsBinding.instance.removeObserver(this);
    _sessionManager?.dispose();
    super.dispose();
  }

  // -------------------------------------------------------------------------
  // Build
  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withClampedTextScaling(
      // Overlays stay compact over the camera feed even with large system fonts.
      maxScaleFactor: 1.0,
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          backgroundColor: Colors.transparent,
          elevation: 0,
          iconTheme: const IconThemeData(color: Colors.white),
        ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: _backgroundColor),
            if (_isCameraPermissionGranted)
              ARView(
                onARViewCreated: _onARViewCreated,
                planeDetectionConfig: PlaneDetectionConfig.horizontal,
              ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
                child: _showPlacementUi
                    ? Align(
                        alignment: Alignment.topLeft,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 300),
                          child: SingleChildScrollView(
                            child: ARStatusOverlay(
                              state: _state,
                              message: _message,
                              isHorizontalPlaneAvailable: _hasHorizontalPlane,
                              primaryActionLabel: _primaryActionLabel,
                              onPrimaryAction: _primaryActionLabel == null
                                  ? null
                                  : _handlePrimaryAction,
                              showReset: _rocketNode != null,
                              onReset: _resetRocket,
                              planeCount: _planeCount,
                              launchPhase: _launchPhase,
                            ),
                          ),
                        ),
                      )
                    : Stack(
                        children: [
                          Positioned(
                            top: 0,
                            left: 0,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 280),
                              child: VoxelStatusPill(
                                icon: Icons.rocket_launch_rounded,
                                title: switch (_launchPhase) {
                                  LaunchPhase.ready => 'On the pad',
                                  LaunchPhase.countdown => 'Countdown',
                                  LaunchPhase.lifting => 'Liftoff',
                                  LaunchPhase.gone => 'Mission away',
                                },
                                message: _message,
                              ),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            bottom: 0,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _CompactActionButton(
                                  onPressed: switch (_launchPhase) {
                                    LaunchPhase.ready => _startLaunchSequence,
                                    LaunchPhase.countdown => null,
                                    LaunchPhase.lifting || LaunchPhase.gone =>
                                      () => unawaited(_relaunch()),
                                  },
                                  icon: Icons.rocket_launch_rounded,
                                  label:
                                      _launchPhase == LaunchPhase.ready ||
                                          _launchPhase == LaunchPhase.countdown
                                      ? 'LAUNCH'
                                      : 'RELAUNCH',
                                ),
                                const SizedBox(width: 6),
                                _CompactActionButton(
                                  onPressed: _showPartsSheet,
                                  icon: Icons.list_alt_rounded,
                                  label: 'PARTS',
                                ),
                                const SizedBox(width: 6),
                                _CompactActionButton(
                                  onPressed: _resetRocket,
                                  icon: Icons.open_with_rounded,
                                  label: 'MOVE',
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Bottom sheet: scrollable list of all parts
// ---------------------------------------------------------------------------

class RocketPartsSheet extends StatelessWidget {
  const RocketPartsSheet({
    super.key,
    required this.parts,
    required this.onPartSelected,
  });

  final List<RocketPart> parts;
  final ValueChanged<RocketPart> onPartSelected;

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withClampedTextScaling(
      // Overlays stay compact over the camera feed even with large system fonts.
      maxScaleFactor: 1.0,
      child: DraggableScrollableSheet(
        initialChildSize: 0.6,
        minChildSize: 0.35,
        maxChildSize: 0.9,
        builder: (_, scrollController) {
          return DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xFF262626),
              border: Border(
                top: BorderSide(
                  color: _primaryColor.withValues(alpha: 0.4),
                  width: 2,
                ),
              ),
            ),
            child: Column(
              children: [
                // Header row
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.rocket_launch_rounded,
                        color: _primaryColor,
                        size: 18,
                        shadows: [
                          BoxShadow(
                            color: _primaryColor.withValues(alpha: 0.5),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'ROCKET SUBSYSTEMS',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                          ),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          Icons.close_rounded,
                          color: Colors.white54,
                          size: 18,
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                const Divider(color: _primaryColor, height: 1),
                // Parts list
                Expanded(
                  child: ListView.separated(
                    controller: scrollController,
                    padding: const EdgeInsets.symmetric(
                      vertical: 12,
                      horizontal: 14,
                    ),
                    itemCount: parts.length,
                    separatorBuilder: (_, s) => const SizedBox(height: 10),
                    itemBuilder: (_, index) {
                      final part = parts[index];
                      return _PartListTile(
                        part: part,
                        onTap: () => onPartSelected(part),
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PartListTile extends StatelessWidget {
  const _PartListTile({required this.part, required this.onTap});

  final RocketPart part;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      splashColor: _primaryColor.withValues(alpha: 0.2),
      highlightColor: _primaryColor.withValues(alpha: 0.1),
      child: Ink(
        decoration: BoxDecoration(
          color: part.highlight ? kIbmBlue.withValues(alpha: 0.18) : null,
          border: Border(
            left: BorderSide(
              color: part.highlight
                  ? kIbmBlue
                  : _primaryColor.withValues(alpha: 0.5),
              width: part.highlight ? 4 : 2,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Text(part.emoji, style: const TextStyle(fontSize: 22)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      part.name.toUpperCase(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 14.5,
                        letterSpacing: 0.6,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      part.shortDescription,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _lightColor.withValues(alpha: 0.9),
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: _primaryColor,
                size: 18,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Bottom sheet: single part detail
// ---------------------------------------------------------------------------

class PartDetailSheet extends StatefulWidget {
  const PartDetailSheet({super.key, required this.part, this.client});

  final RocketPart part;

  /// Voxel server client, used to ask watsonx.ai for more facts.
  final MeshyProxyClient? client;

  @override
  State<PartDetailSheet> createState() => _PartDetailSheetState();
}

class _PartDetailSheetState extends State<PartDetailSheet> {
  bool _loading = false;
  String? _error;
  LessonFacts? _facts;

  Future<void> _askWatsonx() async {
    final client = widget.client;
    if (client == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final name = widget.part.name.replaceAll(' (built by IBM)', '');
      final facts = await client.getFacts('Saturn V rocket $name');
      if (!mounted) return;
      setState(() {
        _facts = facts;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error is MeshyProxyException
            ? error.message
            : 'Could not reach the Voxel server.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final part = widget.part;
    final bottomPadding = MediaQuery.of(context).padding.bottom;

    return MediaQuery.withClampedTextScaling(
      // Overlays stay compact over the camera feed even with large system fonts.
      maxScaleFactor: 1.0,
      child: DraggableScrollableSheet(
        initialChildSize: 0.92,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        builder: (_, scrollController) {
          return DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xFF262626),
              border: Border(
                top: BorderSide(
                  color: _primaryColor.withValues(alpha: 0.4),
                  width: 2,
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: ListView(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
                    children: [
                      Row(
                        children: [
                          Text(
                            part.emoji,
                            style: const TextStyle(fontSize: 26),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  part.name.toUpperCase(),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 17,
                                    letterSpacing: 0.8,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  part.shortDescription,
                                  style: const TextStyle(
                                    color: _primaryColor,
                                    fontWeight: FontWeight.w500,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(
                              Icons.close_rounded,
                              color: Colors.white54,
                              size: 18,
                            ),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                      const Divider(
                        color: _primaryColor,
                        height: 18,
                        thickness: 1,
                      ),
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Text(
                          part.details,
                          style: const TextStyle(
                            color: Color(0xFFF4F4F4),
                            fontSize: 15,
                            height: 1.45,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (_error != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _error!,
                          style: const TextStyle(
                            color: kVoxelError,
                            fontSize: 14,
                          ),
                        ),
                      ],
                      if (_facts != null)
                        // FactsPanel uses Flexible, so it needs a bounded height.
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 360),
                          child: FactsPanel(
                            topic: _facts!.topic,
                            facts: _facts!.facts,
                            source: _facts!.source,
                          ),
                        ),
                    ],
                  ),
                ),
                // Fixed below the text, so it is always in view.
                if (_facts == null && widget.client != null)
                  Padding(
                    padding: EdgeInsets.fromLTRB(20, 8, 12, 10 + bottomPadding),
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: kIbmBlue,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        minimumSize: const Size(0, 34),
                        iconSize: 16,
                        textStyle: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                        ),
                        shape: const BeveledRectangleBorder(
                          borderRadius: BorderRadius.only(
                            topLeft: Radius.circular(10),
                            bottomRight: Radius.circular(10),
                          ),
                        ),
                      ),
                      onPressed: _loading ? null : _askWatsonx,
                      icon: _loading
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.auto_awesome),
                      label: Text(
                        _loading ? 'ASKING GRANITE...' : 'ASK WATSONX FOR MORE',
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Status overlay
// ---------------------------------------------------------------------------

class ARStatusOverlay extends StatelessWidget {
  const ARStatusOverlay({
    super.key,
    required this.state,
    required this.message,
    required this.isHorizontalPlaneAvailable,
    required this.primaryActionLabel,
    required this.onPrimaryAction,
    required this.showReset,
    required this.onReset,
    required this.planeCount,
    this.launchPhase = LaunchPhase.ready,
  });

  final ARPlacementState state;
  final String message;
  final bool isHorizontalPlaneAvailable;
  final String? primaryActionLabel;
  final VoidCallback? onPrimaryAction;
  final bool showReset;
  final VoidCallback onReset;
  final int planeCount;
  final LaunchPhase launchPhase;

  @override
  Widget build(BuildContext context) {
    final icon = switch (state) {
      ARPlacementState.permissionRequired ||
      ARPlacementState.permissionBlocked => Icons.videocam_rounded,
      ARPlacementState.readyToPlace => Icons.touch_app_rounded,
      ARPlacementState.placed => Icons.rocket_launch_rounded,
      ARPlacementState.unsupported ||
      ARPlacementState.error => Icons.warning_amber_rounded,
      _ => Icons.view_in_ar_rounded,
    };

    return DecoratedBox(
      decoration: BoxDecoration(
        color: _backgroundColor.withValues(alpha: 0.8),
        border: Border.all(color: _primaryColor.withValues(alpha: 0.5)),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(14),
          bottomRight: Radius.circular(14),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  icon,
                  color: _primaryColor,
                  size: 18,
                  shadows: [
                    BoxShadow(
                      color: _primaryColor.withValues(alpha: 0.5),
                      blurRadius: 8,
                    ),
                  ],
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _titleForState(state).toUpperCase(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              message,
              style: const TextStyle(color: _lightColor, fontSize: 12),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _OverlayChip(label: _planeChipLabel, icon: _planeChipIcon),
                _OverlayChip(
                  label: planeCount == 0
                      ? 'No planes yet'
                      : '$planeCount plane${planeCount == 1 ? '' : 's'} tracked',
                  icon: Icons.layers_outlined,
                ),
                if (launchPhase == LaunchPhase.lifting ||
                    launchPhase == LaunchPhase.gone)
                  _OverlayChip(
                    label: launchPhase == LaunchPhase.lifting
                        ? '🚀 Launching…'
                        : '🌤 Cleared atmosphere',
                    icon: launchPhase == LaunchPhase.lifting
                        ? Icons.rocket_launch_rounded
                        : Icons.cloud_rounded,
                  ),
              ],
            ),
            if (primaryActionLabel != null) ...[
              const SizedBox(height: 8),
              FilledButton.icon(
                style: _buttonStyle,
                onPressed: onPrimaryAction,
                icon: Icon(
                  state == ARPlacementState.permissionBlocked
                      ? Icons.settings_rounded
                      : Icons.videocam_rounded,
                ),
                label: Text(primaryActionLabel!),
              ),
            ],
            if (showReset) ...[
              const SizedBox(height: 8),
              FilledButton.icon(
                style: _buttonStyle,
                onPressed: onReset,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('RESET ROCKET'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String get _planeChipLabel {
    switch (state) {
      case ARPlacementState.checkingPermission:
      case ARPlacementState.permissionRequired:
      case ARPlacementState.permissionBlocked:
        return 'Camera permission pending';
      case ARPlacementState.checkingSupport:
        return 'Opening AR camera';
      case ARPlacementState.initializing:
        return 'Preparing AR session';
      case ARPlacementState.unsupported:
      case ARPlacementState.error:
        return 'AR unavailable';
      case ARPlacementState.scanning:
      case ARPlacementState.readyToPlace:
      case ARPlacementState.placing:
      case ARPlacementState.placed:
        return isHorizontalPlaneAvailable
            ? 'Horizontal plane detected'
            : 'Scanning for horizontal plane';
    }
  }

  IconData get _planeChipIcon {
    switch (state) {
      case ARPlacementState.checkingPermission:
      case ARPlacementState.permissionRequired:
      case ARPlacementState.permissionBlocked:
        return Icons.videocam_outlined;
      case ARPlacementState.checkingSupport:
      case ARPlacementState.initializing:
        return Icons.view_in_ar_outlined;
      case ARPlacementState.unsupported:
      case ARPlacementState.error:
        return Icons.warning_amber_rounded;
      case ARPlacementState.scanning:
      case ARPlacementState.readyToPlace:
      case ARPlacementState.placing:
      case ARPlacementState.placed:
        return isHorizontalPlaneAvailable
            ? Icons.check_circle_outline_rounded
            : Icons.camera_alt_outlined;
    }
  }

  static String _titleForState(ARPlacementState state) {
    switch (state) {
      case ARPlacementState.checkingPermission:
        return 'Checking camera';
      case ARPlacementState.permissionRequired:
        return 'Camera required';
      case ARPlacementState.permissionBlocked:
        return 'Camera blocked';
      case ARPlacementState.checkingSupport:
        return 'Opening AR view';
      case ARPlacementState.initializing:
        return 'Initializing AR';
      case ARPlacementState.scanning:
        return 'Scanning surfaces';
      case ARPlacementState.readyToPlace:
        return 'Tap to place';
      case ARPlacementState.placing:
        return 'Placing rocket';
      case ARPlacementState.placed:
        return 'Rocket anchored';
      case ARPlacementState.unsupported:
        return 'AR unsupported';
      case ARPlacementState.error:
        return 'AR error';
    }
  }

  ButtonStyle get _buttonStyle => FilledButton.styleFrom(
    backgroundColor: kIbmBlue,
    foregroundColor: Colors.white,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    minimumSize: const Size(0, 34),
    iconSize: 16,
    textStyle: const TextStyle(
      fontSize: 11.5,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.0,
    ),
    shape: const BeveledRectangleBorder(
      borderRadius: BorderRadius.only(
        topLeft: Radius.circular(12),
        bottomRight: Radius.circular(12),
      ),
    ),
  );
}

class _OverlayChip extends StatelessWidget {
  const _OverlayChip({required this.label, required this.icon});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _primaryColor.withValues(alpha: 0.1),
        border: Border.all(color: _primaryColor.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: _lightColor),
            const SizedBox(width: 5),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
                letterSpacing: 0.6,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Small cyan action button used over the camera feed.
class _CompactActionButton extends StatelessWidget {
  const _CompactActionButton({
    required this.onPressed,
    required this.icon,
    required this.label,
  });

  final VoidCallback? onPressed;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      style: voxelButtonStyle(compact: true).copyWith(
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        ),
        minimumSize: const WidgetStatePropertyAll(Size(0, 34)),
        iconSize: const WidgetStatePropertyAll(16),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.8,
          ),
        ),
      ),
      onPressed: onPressed,
      icon: Icon(icon),
      label: Text(label),
    );
  }
}
