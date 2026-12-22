# Voxel patches to `ar_flutter_plugin_2`

Vendored from pub.dev `ar_flutter_plugin_2` 0.0.3 (wired in with
`dependency_overrides` in `mobile/pubspec.yaml`). Android only unless noted;
iOS is upstream code. Patch numbers follow the fork in GenAIGenesis2026
(`mobile/third_party/ar_flutter_plugin_2/PATCHES.md`). Patches 1 and 3 from
that fork (hybrid composition, activity context) are deliberately not used:
the rotation fix below replaces them.

## Rotation fix: camera feed rotated 90 degrees in landscape

`ArView.kt`. Flutter hosts the view in a VirtualDisplay, which always reports
rotation 0, so ARCore got the wrong display rotation in the landscape locked
activity. `activityDisplay()` / `activityDisplayRotation()` read the
activity's real display, `applyDisplayGeometry()` calls
`Session.setDisplayGeometry` with it from the `ARSceneView.onLayout` override,
from `onSessionCreated`, and from a `DisplayManager.DisplayListener`
(registered in `init`, unregistered in `dispose`) for 180 degree flips. Keep
all of it: it also makes ARCore's projection and `transformCoordinates2d`
correct, which the hand tracking and `dragNodeOnScreen` rely on.

## Patch 2: `init` on the object channel

`ARObjectManager.onInitialize()` sends `init` on `arobjects_<id>`, which was
unhandled and threw `MissingPluginException` on every AR session start. Now
answered with `null`.

## Patch 4: Dart side node transforms were dropped

`handleTransformNode` only ran when `handlePans || handleRotation`, so every
`node.position` / `scale` / `rotation` / `transform` setter was ignored (and
its Result never completed) on pages that leave both false. It now always
applies, like iOS.

## Patch 5: `getCameraPose` / `getPose(anchor)`

Both returned a `{position, rotation}` map the Dart side cannot parse, so
they always returned null. They now return a 16 element column major matrix
(`Pose.toMatrix`). Anchors resolve by the local name Dart sends
(`anchorNodesMap`), falling back to cloud anchor ids. The camera pose is
cached from the frame loop rather than calling `session.update()` again.

## Patch 6: hand tracking and relative node manipulation

- `HandTracker.kt` plus `android/src/main/assets/hand_landmarker.task`
  (MediaPipe Hand Landmarker, `com.google.mediapipe:tasks-vision:0.10.14`,
  float16 model from the MediaPipe model zoo). Consumer R8 rules in
  `android/proguard-rules.pro`.
- Session channel: `setHandTracking {enabled} -> bool` (false if the model
  cannot load). While on, about 12 times a second (one frame in flight,
  image downscaled on a worker thread) native sends `onHandGesture
  {timestampMs, hands: [{pinchRatio, cx, cy, confidence, landmarks}]}`;
  `cx`/`cy` are the thumb and index midpoint in view normalized coordinates
  (0..1, origin top left), `pinchRatio` is about 0.2 pinched and 1.0 open.
  Dart: `ARSessionManager.setHandTracking`, `onHandGesture`,
  `models/hand_gesture_frame.dart`.
- Object channel, relative so they compose with SceneView's touch drag and
  twist: `dragNodeOnScreen {name, fromX, fromY, toX, toY}` (moves the node on
  its own horizontal plane by the world distance between two view normalized
  points, via a ray through ARCore's projection), `setNodeRelativeScale
  {name, scale}` (multiple of the node's scale when it was added) and
  `rotateNodeBy {name, degrees}` (about the vertical axis). Dart:
  `ARObjectManager.dragNodeOnScreen`, `setNodeRelativeScale`,
  `rotateNodeBy`.

## Patch 7: transform and scale semantics

Upstream built every `ModelNode` with `scaleToUnits = matrix[0]` and ignored
the node's position and rotation at creation, then applied raw matrix scale
(raw asset units) on later updates, so sizes jumped after the first update.

Now every model is normalized to 1 m at load, that factor is stored per node,
and the full matrix is applied at creation and on every update:

- **Scale:** a Dart scale of `s` renders the model `s` metres across its
  largest dimension (per axis for non uniform scale), the same at spawn and
  after any update. Example: Saturn V with scale 1.8 is 1.8 m tall.
- **Position:** the matrix translation is the node's position in metres,
  local to its parent (the plane anchor for `addNode(node, planeAnchor:)`,
  otherwise world space). Applied at creation too.
- **Rotation:** the matrix rotation (scale divided out) is applied as a
  quaternion, local to the parent. Applied at creation too.

`setNodeRelativeScale` is relative to the size at creation (and turns off
SceneView's own pinch scaling for that node, which is otherwise on by
default). A later Dart `transform` update sets the absolute values above and
overrides it.

## Re-syncing with upstream

Diff against a pristine copy from the pub cache
(`%LOCALAPPDATA%\Pub\Cache\hosted\pub.dev\ar_flutter_plugin_2-<version>\`) and
re-apply the patches above by hand.

## Voxel: alignBottom node data

**Files:** `android/.../ArView.kt`, `buildModelNode`, and `ModelStand.kt`

A node created with `data: {'alignBottom': true}` has the parts inside it moved so
its origin is at the bottom centre of its bounding box. (SceneView's `centerOrigin`
does not do this: it only sets the node's position, which patch 7 then overwrites.)
`'gap'` floats the model by that share of its largest side and `'spin'` keeps it
turning, in degrees per second. Voxel's generated models use it so they rest on the
detected plane; nodes without the flag keep their own origin (the Saturn V, its
exhaust plume and the diagram cards rely on theirs).
