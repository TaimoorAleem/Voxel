import 'dart:convert';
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
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:vector_math/vector_math_64.dart' hide Colors;

import 'package:genai/rocket_parts.dart';
import 'ar_rocket_page.dart' show PartDetailSheet, RocketPartsSheet;
import 'fact_check.dart';
import 'meshy_proxy_client.dart';
import 'server_locator.dart';
import 'voxel_ui.dart';

// ---------------------------------------------------------------------------
// Assets and sizes
// ---------------------------------------------------------------------------

const _rocketModelAssetPath = 'assets/models/saturn_v_-_nasa/scene.gltf';

/// Height of the placed Saturn V, about the height of a person.
const double kSaturnRocketHeightMeters = 1.8;

/// Largest dimension of scene.gltf (its height) in model units.
const double _rocketModelExtent = 110.69;

/// Number of prebuilt diagram copies, each turned [360 / n] degrees further
/// about the vertical axis. See `tool/build_saturn_diagram.py`.
const int kSaturnDiagramYawVariants = 8;

/// Largest dimension, in metres, of every `saturn_diagram_N.gltf`. The
/// diagram (all part cards, their pointers and the Instrument Unit highlight)
/// is modelled in metres around a [kSaturnRocketHeightMeters] rocket whose
/// base is the model origin, so it renders 1:1 when its largest dimension is
/// this many metres.
const double kSaturnDiagramExtentMeters = 1.46;

/// Asset path of the diagram copy whose cards face [variant] * 45 degrees
/// round from +Z towards +X.
String saturnDiagramAsset(int variant) =>
    'assets/models/flashcards/saturn_diagram_$variant.gltf';

/// Facts IBM Granite wrote about the Saturn V, saved so they can be checked
/// against the curriculum. `governance/check_setup.json` scores this same file, so
/// the text must not change.
Future<LessonFacts> loadSaturnFacts() async {
  final json =
      jsonDecode(await rootBundle.loadString('assets/saturn_v_facts.json'))
          as Map<String, dynamic>;
  return LessonFacts(
    topic: json['topic'] as String,
    facts: (json['facts'] as List).cast<String>(),
    source: json['source'] as String,
  );
}

/// Picks the diagram copy whose cards face the camera.
///
/// The cards can only be turned by choosing a prebuilt copy, because the
/// Android plugin ignores node rotations (see [_ARDiagramPageState]).
int saturnDiagramVariantFacing(Vector3 rocketBase, Vector3 camera) {
  final dx = camera.x - rocketBase.x;
  final dz = camera.z - rocketBase.z;
  if (dx * dx + dz * dz < 1e-6) return 0;
  final step = 2 * math.pi / kSaturnDiagramYawVariants;
  return (math.atan2(dx, dz) / step).round() % kSaturnDiagramYawVariants;
}

/// Reads the camera position out of a raw `getCameraPose` reply. The Android
/// plugin replies `{position: {x, y, z}, rotation: {...}}`; iOS (and a
/// patched Android plugin) reply a 16 value column major matrix.
Vector3? cameraPositionFromPoseReply(Object? reply) {
  if (reply is List && reply.length == 16) {
    return Vector3(
      (reply[12] as num).toDouble(),
      (reply[13] as num).toDouble(),
      (reply[14] as num).toDouble(),
    );
  }
  if (reply is Map && reply['position'] is Map) {
    final p = reply['position'] as Map;
    final x = p['x'], y = p['y'], z = p['z'];
    if (x is num && y is num && z is num) {
      return Vector3(x.toDouble(), y.toDouble(), z.toDouble());
    }
  }
  return null;
}

/// The plugin's iOS side applies a 0.01 multiplier to every child node loaded
/// from a GLTF asset. Multiply the app-level scale by 100 on iOS to
/// compensate.
const _iosPluginModelScaleCompensation = 100.0;

const _backgroundColor = kVoxelBackground;

/// Highest platform view id probed when looking for the AR session channel.
const _maxProbedViewId = 64;

// ---------------------------------------------------------------------------
// Placement state
// ---------------------------------------------------------------------------

enum _PlacementState {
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
// Main page widget
// ---------------------------------------------------------------------------

class ARDiagramPage extends StatefulWidget {
  const ARDiagramPage({super.key});

  @override
  State<ARDiagramPage> createState() => _ARDiagramPageState();
}

/// How the diagram is built, and why.
///
/// On Android the vendored ar_flutter_plugin_2 builds every node with
/// `ModelNode(scaleToUnits = transformation[0])`: it ignores the node's
/// position and rotation and only fits the model's largest dimension to
/// `scale.x` metres. Node transform updates are dropped too, and
/// `getCameraPose`/`getPose` cannot be parsed on the Dart side. So the cards
/// cannot be separate nodes floating around the rocket, nor billboards.
///
/// Instead the cards, pointers and the Instrument Unit highlight are one
/// prebuilt model ([saturnDiagramAsset]) laid out around a rocket of
/// [kSaturnRocketHeightMeters], added to the rocket's own anchor at its real
/// size. The copy whose cards face the camera is picked at placement time.
class _ARDiagramPageState extends State<ARDiagramPage>
    with WidgetsBindingObserver {
  // AR managers
  ARSessionManager? _sessionManager;
  ARObjectManager? _objectManager;
  ARAnchorManager? _anchorManager;

  // Placed objects
  ARPlaneAnchor? _rocketAnchor;
  ARNode? _rocketNode;
  ARNode? _diagramNode;
  int? _sessionChannelId;

  // State
  _PlacementState _state = _PlacementState.checkingPermission;
  String _message = 'Checking camera permission…';
  bool _isCameraPermissionGranted = false;
  bool _hasHorizontalPlane = false;
  bool _hasInitializedSession = false;
  bool _isConfiguringSession = false;
  int _planeCount = 0;
  bool _showPlacementUi = true;
  LessonFacts? _facts;
  bool _factsVisible = false;

  // -------------------------------------------------------------------
  // Scale helpers
  // -------------------------------------------------------------------

  /// Node scale that renders a model whose largest dimension is
  /// [assetExtent] model units at [sizeMeters]. Android reads `scale.x` as
  /// the rendered size of the largest dimension in metres; iOS applies the
  /// raw scale times 0.01.
  Vector3 _nodeScale(double sizeMeters, double assetExtent) {
    if (Platform.isIOS) {
      return Vector3.all(
        sizeMeters / assetExtent * _iosPluginModelScaleCompensation,
      );
    }
    return Vector3.all(sizeMeters);
  }

  // -------------------------------------------------------------------
  // Lifecycle
  // -------------------------------------------------------------------

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ensureCameraPermission();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _ensureCameraPermission(requestIfNeeded: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sessionManager?.dispose();
    super.dispose();
  }

  // -------------------------------------------------------------------
  // Permission
  // -------------------------------------------------------------------

  Future<void> _ensureCameraPermission({bool requestIfNeeded = true}) async {
    // Coming back to a placed diagram: keep its status message.
    if (_rocketNode != null && !requestIfNeeded) return;
    _setOverlay(
      _PlacementState.checkingPermission,
      requestIfNeeded
          ? 'Checking camera permission…'
          : 'Refreshing camera permission…',
    );

    try {
      var status = await Permission.camera.status;
      if (!mounted) return;

      if (!status.isGranted && requestIfNeeded) {
        _setOverlay(
          _PlacementState.checkingPermission,
          'Requesting camera permission…',
        );
        status = await Permission.camera.request();
        if (!mounted) return;
      }

      if (status.isGranted) {
        setState(() {
          _isCameraPermissionGranted = true;
          if (!_hasInitializedSession && !_isConfiguringSession) {
            _state = _PlacementState.checkingSupport;
            _message = 'Opening the AR camera…';
          }
        });
        return;
      }

      setState(() {
        _isCameraPermissionGranted = false;
        _hasInitializedSession = false;
      });

      if (status.isPermanentlyDenied) {
        _setOverlay(
          _PlacementState.permissionBlocked,
          'Camera access is blocked. Open settings to allow the app to use AR.',
        );
        return;
      }

      _setOverlay(
        _PlacementState.permissionRequired,
        'Camera access is required before the AR session can start.',
      );
    } catch (e) {
      if (!mounted) return;
      _setOverlay(
        _PlacementState.error,
        'Failed to check camera permission: $e',
      );
    }
  }

  // -------------------------------------------------------------------
  // AR callbacks
  // -------------------------------------------------------------------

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
    sessionManager.onPlaneOrPointTap = _handleTap;

    if (_isCameraPermissionGranted) {
      _initializeSession();
    }
  }

  void _initializeSession() {
    final sm = _sessionManager;
    final om = _objectManager;
    if (sm == null ||
        om == null ||
        !_isCameraPermissionGranted ||
        _hasInitializedSession ||
        _isConfiguringSession) {
      return;
    }

    _isConfiguringSession = true;
    _setOverlay(_PlacementState.initializing, 'Initializing the AR session…');

    try {
      sm.onInitialize(
        showAnimatedGuide: true,
        showFeaturePoints: false,
        showPlanes: true,
        showWorldOrigin: false,
        handleTaps: true,
        handlePans: false,
        handleRotation: false,
      );
      om.onInitialize();

      if (!mounted) return;

      setState(() {
        _hasInitializedSession = true;
        _isConfiguringSession = false;
        if (_rocketNode != null) {
          _state = _PlacementState.placed;
          _message = 'Walk up to the rocket to read the labels.';
        } else if (_hasHorizontalPlane) {
          _state = _PlacementState.readyToPlace;
          _message = 'Tap a surface to place the Saturn V diagram.';
        } else {
          _state = _PlacementState.scanning;
          _message = 'Move your phone slowly to detect a flat surface.';
        }
      });
    } catch (e) {
      _isConfiguringSession = false;
      _handleSessionError('Failed to start AR: $e');
    }
  }

  void _handlePlaneDetected(int count) {
    if (!mounted) return;
    setState(() {
      _planeCount = count;
      _hasHorizontalPlane = count > 0;
      if (_rocketNode != null ||
          _state == _PlacementState.placing ||
          _state == _PlacementState.permissionRequired ||
          _state == _PlacementState.permissionBlocked ||
          _state == _PlacementState.unsupported ||
          _state == _PlacementState.error) {
        return;
      }
      if (_hasHorizontalPlane) {
        _state = _PlacementState.readyToPlace;
        _message = 'Tap a surface to place the Saturn V diagram.';
      } else if (_hasInitializedSession) {
        _state = _PlacementState.scanning;
        _message = 'Move your phone slowly to detect a flat surface.';
      }
    });
  }

  Future<void> _handleTap(List<ARHitTestResult> hits) async {
    // Once placed, ignore taps.
    if (_rocketNode != null) return;

    final am = _anchorManager;
    final om = _objectManager;
    if (am == null ||
        om == null ||
        !_hasInitializedSession ||
        !_hasHorizontalPlane ||
        _state == _PlacementState.placing) {
      return;
    }

    final hit = _firstPlaneHit(hits);
    if (hit == null) {
      _setOverlay(
        _PlacementState.readyToPlace,
        'Tap directly on a horizontal surface.',
      );
      return;
    }

    _setOverlay(_PlacementState.placing, 'Placing the rocket diagram…');

    try {
      // The hit transform carries only a position, so the anchor (and
      // everything on it) is aligned with the world axes.
      final anchor = ARPlaneAnchor(transformation: hit.worldTransform);
      final didAddAnchor = await am.addAnchor(anchor) ?? false;
      if (!mounted) return;

      if (!didAddAnchor) {
        _setOverlay(
          _PlacementState.error,
          'Could not create an AR anchor at that position.',
        );
        return;
      }

      final node = ARNode(
        type: NodeType.localGLTF2,
        uri: _rocketModelAssetPath,
        scale: _nodeScale(kSaturnRocketHeightMeters, _rocketModelExtent),
      );

      final didAdd = await om.addNode(node, planeAnchor: anchor);
      if (!mounted) return;

      if (!(didAdd ?? false)) {
        am.removeAnchor(anchor);
        _setOverlay(
          _PlacementState.error,
          'Could not attach the rocket model to that anchor.',
        );
        return;
      }

      setState(() {
        _rocketAnchor = anchor;
        _rocketNode = node;
        _state = _PlacementState.placed;
        _showPlacementUi = false;
        _message = 'Loading the part labels…';
      });
      _sessionManager?.showPlanes(false);

      final rocketBase = hit.worldTransform.getTranslation();
      final camera = await _cameraPosition();
      if (!mounted || _rocketAnchor != anchor) return;
      final variant = camera == null
          ? 0
          : saturnDiagramVariantFacing(rocketBase, camera);

      final diagram = ARNode(
        type: NodeType.localGLTF2,
        uri: saturnDiagramAsset(variant),
        scale: _nodeScale(kSaturnDiagramExtentMeters, 1.0),
      );
      final didAddDiagram = await om.addNode(diagram, planeAnchor: anchor);
      if (!mounted || _rocketAnchor != anchor) return;

      if (!(didAddDiagram ?? false)) {
        _setOverlay(
          _PlacementState.placed,
          'Labels failed to load. Tap Move to try again.',
        );
        return;
      }
      _diagramNode = diagram;
      _setOverlay(
        _PlacementState.placed,
        'Walk up to the rocket to read the labels.',
      );
    } catch (e) {
      if (!mounted) return;
      _setOverlay(_PlacementState.error, 'Failed to place the rocket: $e');
    }
  }

  /// World position of the AR camera, or null if it cannot be read.
  ///
  /// [ARSessionManager.getCameraPose] always returns null on Android (the
  /// plugin replies with a map, the manager expects a matrix list) and the
  /// manager keeps its channel private, so this asks the session channel
  /// directly and accepts either reply shape.
  Future<Vector3?> _cameraPosition() async {
    final id = _sessionChannelId ??= await _findSessionChannelId();
    if (id == null) return null;
    try {
      final reply = await MethodChannel(
        'arsession_$id',
      ).invokeMethod<Object?>('getCameraPose');
      return cameraPositionFromPoseReply(reply);
    } catch (_) {
      return null;
    }
  }

  /// Finds the id of this page's AR view. Platform view ids grow by one per
  /// view created and a disposed AR view unregisters its channels, so the
  /// highest id that still answers belongs to the newest live AR view.
  Future<int?> _findSessionChannelId() async {
    Future<int?> probe(int id) async {
      try {
        await MethodChannel(
          'arsession_$id',
        ).invokeMethod<Object?>('getCameraPose');
        return id;
      } on MissingPluginException {
        return null;
      } on PlatformException {
        // The channel exists; it just had no pose to give.
        return id;
      } catch (_) {
        return null;
      }
    }

    final found = (await Future.wait([
      for (var id = 0; id < _maxProbedViewId; id++) probe(id),
    ])).whereType<int>();
    return found.isEmpty ? null : found.reduce(math.max);
  }

  MeshyProxyClient? get _client => ServerLocator.instance.client;

  Future<void> _toggleFacts() async {
    final facts = _facts ?? await loadSaturnFacts();
    if (!mounted) return;
    setState(() {
      _facts = facts;
      _factsVisible = !_factsVisible;
    });
  }

  void _showInstrumentUnit() {
    final part = kRocketParts.firstWhere((p) => p.id == 'instrument_unit');
    _showPartDetail(part);
  }

  void _showPartDetail(RocketPart part) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PartDetailSheet(part: part, client: _client),
    );
  }

  void _showPartsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => RocketPartsSheet(
        parts: kRocketParts,
        onPartSelected: (part) {
          Navigator.of(sheetContext).pop();
          _showPartDetail(part);
        },
      ),
    );
  }

  // -------------------------------------------------------------------
  // Reset
  // -------------------------------------------------------------------

  Future<void> _reset() async {
    final om = _objectManager;
    final am = _anchorManager;
    final nodes = [_diagramNode, _rocketNode].whereType<ARNode>();
    final anchor = _rocketAnchor;

    try {
      for (final node in nodes) {
        om?.removeNode(node);
      }
      if (anchor != null) am?.removeAnchor(anchor);
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _diagramNode = null;
      _rocketNode = null;
      _rocketAnchor = null;
      _showPlacementUi = true;
      _state = _hasHorizontalPlane
          ? _PlacementState.readyToPlace
          : _PlacementState.scanning;
      _message = _hasHorizontalPlane
          ? 'Tap a surface to place the Saturn V diagram.'
          : 'Move your phone slowly to detect a flat surface.';
    });
    _sessionManager?.showPlanes(true);
  }

  // -------------------------------------------------------------------
  // Helpers
  // -------------------------------------------------------------------

  ARHitTestResult? _firstPlaneHit(List<ARHitTestResult> hits) {
    for (final h in hits) {
      if (h.type == ARHitTestResultType.plane) return h;
    }
    return null;
  }

  void _handleSessionError(String error) {
    if (!mounted) return;
    final lower = error.toLowerCase();
    final next =
        lower.contains('not supported') ||
            lower.contains('unsupported') ||
            lower.contains('arcore') ||
            lower.contains('arkit')
        ? _PlacementState.unsupported
        : _PlacementState.error;
    setState(() {
      _isConfiguringSession = false;
      _state = next;
      _message = error;
    });
  }

  Future<void> _handlePrimaryAction() async {
    if (_state == _PlacementState.permissionBlocked) {
      await openAppSettings();
      return;
    }
    await _ensureCameraPermission();
  }

  void _setOverlay(_PlacementState s, String msg) {
    if (!mounted) return;
    setState(() {
      _state = s;
      _message = msg;
    });
  }

  String? get _primaryActionLabel {
    switch (_state) {
      case _PlacementState.permissionRequired:
        return 'Grant camera access';
      case _PlacementState.permissionBlocked:
        return 'Open settings';
      case _PlacementState.error:
        return _isCameraPermissionGranted ? null : 'Try again';
      default:
        return null;
    }
  }

  // -------------------------------------------------------------------
  // Build
  // -------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Background colour (shown while AR isn't ready)
          const ColoredBox(color: _backgroundColor),

          // AR scene
          if (_isCameraPermissionGranted)
            ARView(
              onARViewCreated: _onARViewCreated,
              planeDetectionConfig: PlaneDetectionConfig.horizontal,
            ),

          // HUD after placement: a status pill and one row of small buttons,
          // so the camera feed keeps the screen.
          if (!_showPlacementUi)
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
                child: Stack(
                  children: [
                    if (_facts case final facts? when _factsVisible)
                      Positioned(
                        top: 0,
                        left: 0,
                        // Clear of the Back button.
                        right: 108,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: MediaQuery.sizeOf(context).height / 2,
                          ),
                          child: CheckableFactsPanel(
                            topic: facts.topic,
                            facts: facts.facts,
                            source: facts.source,
                            onClose: _toggleFacts,
                            onPlan: _client?.planFactCheck,
                            onCheck: _client?.checkFacts,
                          ),
                        ),
                      )
                    else
                      Positioned(
                        top: 0,
                        left: 0,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 300),
                          child: VoxelStatusPill(
                            icon: Icons.schema_rounded,
                            title: 'Saturn V diagram',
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
                          _HudButton(
                            icon: Icons.memory_rounded,
                            label: 'IBM BRAIN',
                            background: kIbmBlue,
                            foreground: Colors.white,
                            onPressed: _showInstrumentUnit,
                          ),
                          const SizedBox(width: 6),
                          _HudButton(
                            icon: Icons.school_rounded,
                            label: _factsVisible ? 'HIDE FACTS' : 'LEARN',
                            onPressed: _toggleFacts,
                          ),
                          const SizedBox(width: 6),
                          _HudButton(
                            icon: Icons.list_alt_rounded,
                            label: 'ALL PARTS',
                            onPressed: _showPartsSheet,
                          ),
                          const SizedBox(width: 6),
                          _HudButton(
                            icon: Icons.refresh_rounded,
                            label: 'MOVE',
                            onPressed: _reset,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // HUD before placement
          if (_showPlacementUi)
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: _StatusCard(
                    state: _state,
                    message: _message,
                    planeCount: _planeCount,
                    showReset: _rocketNode != null,
                    primaryActionLabel: _primaryActionLabel,
                    onPrimaryAction: _primaryActionLabel == null
                        ? null
                        : _handlePrimaryAction,
                    onReset: _reset,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Small button for the camera HUD.
class _HudButton extends StatelessWidget {
  const _HudButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.background,
    this.foreground,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? background;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final bg = background;
    final fg = foreground;
    return FilledButton.icon(
      style: voxelButtonStyle(compact: true).copyWith(
        backgroundColor: bg == null ? null : WidgetStatePropertyAll(bg),
        foregroundColor: fg == null ? null : WidgetStatePropertyAll(fg),
        iconColor: fg == null ? null : WidgetStatePropertyAll(fg),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        ),
        minimumSize: const WidgetStatePropertyAll(Size(0, 32)),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        textStyle: const WidgetStatePropertyAll(
          TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
          ),
        ),
        iconSize: const WidgetStatePropertyAll(15),
      ),
      onPressed: onPressed,
      icon: Icon(icon),
      label: Text(label),
    );
  }
}

// ---------------------------------------------------------------------------
// Status HUD card (simplified version for the diagram page)
// ---------------------------------------------------------------------------

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.state,
    required this.message,
    required this.planeCount,
    required this.showReset,
    required this.primaryActionLabel,
    required this.onPrimaryAction,
    required this.onReset,
  });

  final _PlacementState state;
  final String message;
  final int planeCount;
  final bool showReset;
  final String? primaryActionLabel;
  final VoidCallback? onPrimaryAction;
  final VoidCallback onReset;

  static String _title(_PlacementState s) => switch (s) {
    _PlacementState.checkingPermission => 'Checking camera',
    _PlacementState.permissionRequired => 'Camera required',
    _PlacementState.permissionBlocked => 'Camera blocked',
    _PlacementState.checkingSupport => 'Opening AR view',
    _PlacementState.initializing => 'Initializing AR',
    _PlacementState.scanning => 'Scanning surfaces',
    _PlacementState.readyToPlace => 'Tap to place',
    _PlacementState.placing => 'Placing diagram',
    _PlacementState.placed => 'Diagram anchored',
    _PlacementState.unsupported => 'AR unsupported',
    _PlacementState.error => 'AR error',
  };

  static IconData _icon(_PlacementState s) => switch (s) {
    _PlacementState.permissionRequired ||
    _PlacementState.permissionBlocked => Icons.videocam_rounded,
    _PlacementState.readyToPlace => Icons.touch_app_rounded,
    _PlacementState.placed => Icons.schema_rounded,
    _PlacementState.unsupported ||
    _PlacementState.error => Icons.warning_amber_rounded,
    _ => Icons.view_in_ar_rounded,
  };

  String get _surfaceLabel {
    if (planeCount == 0) return 'No surface yet';
    return planeCount == 1 ? '1 surface' : '$planeCount surfaces';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 300),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(_icon(state), color: cs.primary, size: 18),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      _title(state),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                message,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.9),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 6),
              _Chip(
                label: _surfaceLabel,
                icon: planeCount > 0
                    ? Icons.check_circle_outline_rounded
                    : Icons.camera_alt_outlined,
              ),
              if (primaryActionLabel != null) ...[
                const SizedBox(height: 8),
                _HudButton(
                  icon: Icons.videocam_rounded,
                  label: primaryActionLabel!,
                  onPressed: onPrimaryAction,
                ),
              ],
              if (showReset) ...[
                const SizedBox(height: 8),
                _HudButton(
                  icon: Icons.refresh_rounded,
                  label: 'Reset diagram',
                  onPressed: onReset,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.icon});
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: Colors.white70),
            const SizedBox(width: 4),
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 10.5),
            ),
          ],
        ),
      ),
    );
  }
}
