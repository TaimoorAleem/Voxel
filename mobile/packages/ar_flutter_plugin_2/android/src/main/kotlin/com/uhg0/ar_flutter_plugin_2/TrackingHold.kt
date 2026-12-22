package com.uhg0.ar_flutter_plugin_2

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.util.Log
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import com.google.ar.core.Frame
import com.google.ar.core.Pose
import com.google.ar.core.TrackingState
import io.github.sceneview.ar.arcore.transform
import io.github.sceneview.ar.node.ARCameraNode
import io.github.sceneview.ar.node.AnchorNode

private const val TAG = "TrackingHold"

/** Tracking states in which a placed model stays on screen. */
private val VISIBLE_STATES = setOf(TrackingState.TRACKING, TrackingState.PAUSED)

/**
 * Keeps placed models in view while ARCore has lost tracking.
 *
 * ARCore needs about 20 visual features. A plain ceiling or wall has fewer, so looking up at the
 * tip of a tall model drops tracking for a second or two at a time. SceneView hides every anchored
 * node in that state, and the camera pose stops being useful. So nodes passed to [keepVisible] stay
 * visible, and until tracking returns the camera turns with the phone's rotation sensor from the
 * last pose ARCore was sure of. Walking is not followed during that time.
 */
internal class TrackingHold(context: Context) : SensorEventListener, DefaultLifecycleObserver {
    private class Tracked(val sensor: Pose, val camera: Pose, val rotation: FloatArray)

    private val sensorManager = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager

    /** Phone rotation as x, y, z, w, or null until the sensor reports. */
    private var rotation: FloatArray? = null
    private var lastTracked: Tracked? = null
    private var wasTracking = false

    fun keepVisible(node: AnchorNode) {
        node.visibleTrackingStates = VISIBLE_STATES
        node.visibleCameraTrackingStates = VISIBLE_STATES
    }

    /** Call for every frame, after SceneView has moved [cameraNode] to ARCore's pose. */
    fun onFrame(frame: Frame, cameraNode: ARCameraNode) {
        val camera = frame.camera
        val tracking = camera.trackingState == TrackingState.TRACKING
        val now = rotation
        if (tracking != wasTracking) {
            Log.i(TAG, if (tracking) "tracking" else "holding: ${camera.trackingFailureReason}")
            wasTracking = tracking
            // SceneView skips a pose equal to its last one, which would leave the held pose.
            if (tracking) cameraNode.worldTransform = camera.displayOrientedPose.transform
        }
        if (tracking) {
            lastTracked = now?.let {
                Tracked(frame.androidSensorPose, camera.displayOrientedPose, it)
            }
            return
        }
        val last = lastTracked ?: return
        if (now == null) return
        cameraNode.worldTransform =
            turnedCameraPose(last.sensor, last.camera, last.rotation, now).transform
    }

    override fun onResume(owner: LifecycleOwner) {
        val sensor = sensorManager.getDefaultSensor(Sensor.TYPE_GAME_ROTATION_VECTOR) ?: return
        sensorManager.registerListener(this, sensor, SensorManager.SENSOR_DELAY_GAME)
    }

    override fun onPause(owner: LifecycleOwner) = stop()

    fun stop() {
        sensorManager.unregisterListener(this)
        // The sensor may start from a new heading, so old readings cannot be compared.
        rotation = null
        lastTracked = null
    }

    override fun onSensorChanged(event: SensorEvent) {
        val wxyz = FloatArray(4)
        SensorManager.getQuaternionFromVector(wxyz, event.values)
        rotation = floatArrayOf(wxyz[1], wxyz[2], wxyz[3], wxyz[0])
    }

    override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) {}
}

/**
 * The camera pose after the phone turned from rotation [before] to [now], both x, y, z, w from the
 * rotation sensor. [sensor] and [camera] are ARCore's poses at [before].
 */
internal fun turnedCameraPose(
    sensor: Pose,
    camera: Pose,
    before: FloatArray,
    now: FloatArray,
): Pose {
    val turn = Pose.makeRotation(before).inverse().compose(Pose.makeRotation(now))
    return sensor.compose(turn).compose(sensor.inverse()).compose(camera)
}
