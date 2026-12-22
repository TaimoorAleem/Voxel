package com.uhg0.ar_flutter_plugin_2

import com.google.ar.core.Pose
import org.junit.Assert.assertArrayEquals
import org.junit.Test
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

class TrackingHoldTest {
    private fun turn(x: Float, y: Float, z: Float, degrees: Double): Pose {
        val half = Math.toRadians(degrees / 2)
        val s = sin(half).toFloat()
        return Pose.makeRotation(x * s, y * s, z * s, cos(half).toFloat())
    }

    private val Pose.quaternion get() = rotationQuaternion

    /** A phone held in landscape: the screen is turned a quarter turn from the sensor's axes. */
    private val screen = turn(0f, 0f, 1f, -90.0)

    /** The rotation sensor's world has another heading and z up, unlike ARCore's y up. */
    private val sensorWorld = turn(0f, 0f, 1f, 37.0).compose(turn(1f, 0f, 0f, 90.0))

    private fun check(headTurn: Pose) {
        val position = Pose.makeTranslation(1f, 1.5f, 2f)
        val before = screen.inverse()
        val after = headTurn.compose(screen.inverse())
        val held = turnedCameraPose(
            sensor = position.compose(before),
            camera = position.compose(before).compose(screen),
            before = sensorWorld.compose(before).quaternion,
            now = sensorWorld.compose(after).quaternion,
        )
        val expected = position.compose(headTurn)
        assertArrayEquals(expected.zAxis, held.zAxis, 1e-4f)
        assertArrayEquals(expected.yAxis, held.yAxis, 1e-4f)
        assertArrayEquals(expected.translation, held.translation, 1e-4f)
    }

    @Test
    fun `looking up turns the camera up`() {
        check(turn(1f, 0f, 0f, 40.0))
        val up = turn(1f, 0f, 0f, 45.0).rotateVector(floatArrayOf(0f, 0f, -1f))
        assertArrayEquals(floatArrayOf(0f, sqrt(0.5f), -sqrt(0.5f)), up, 1e-4f)
    }

    @Test
    fun `looking sideways turns the camera sideways`() = check(turn(0f, 1f, 0f, -25.0))

    @Test
    fun `a still phone keeps the camera where it was`() = check(Pose.IDENTITY)
}
