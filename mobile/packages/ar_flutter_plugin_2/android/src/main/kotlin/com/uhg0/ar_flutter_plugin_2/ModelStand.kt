package com.uhg0.ar_flutter_plugin_2

import dev.romainguy.kotlin.math.Quaternion
import io.github.sceneview.collision.Box
import io.github.sceneview.collision.Vector3
import io.github.sceneview.math.Direction
import io.github.sceneview.math.Position
import io.github.sceneview.math.Transform
import io.github.sceneview.math.quaternion
import io.github.sceneview.node.ModelNode
import kotlin.math.cos
import kotlin.math.sin

/**
 * Where [position], a point in a model with this [center] and [halfExtent], goes so that the
 * model's origin is under its middle, [gap] times its largest side below its lowest point, after
 * the model turned [degrees] around its own upright axis.
 */
internal fun standingPosition(
    position: Position,
    center: Position,
    halfExtent: Position,
    gap: Float,
    degrees: Float,
): Position {
    val angle = Math.toRadians(degrees.toDouble())
    val c = cos(angle).toFloat()
    val s = sin(angle).toFloat()
    val x = position.x - center.x
    val z = position.z - center.z
    val lift = gap * 2f * maxOf(halfExtent.x, halfExtent.y, halfExtent.z)
    return Position(
        x * c + z * s,
        position.y - (center.y - halfExtent.y) + lift,
        z * c - x * s,
    )
}

/**
 * Stands [node] on its own origin by moving the parts inside it. The node's own position, scale
 * and rotation stay free for placing, pinching and turning, which would overwrite a move made on
 * the node itself. With [spin] (degrees per second) the parts also keep turning.
 */
internal fun standModel(node: ModelNode, gap: Float, spin: Float) {
    val center = node.center.let { Position(it.x, it.y, it.z) }
    val halfExtent = node.halfExtent.let { Position(it.x, it.y, it.z) }
    val parts = node.childNodes.map { it to it.transform }

    fun turnTo(degrees: Float) {
        val turn = Quaternion.fromAxisAngle(Direction(0f, 1f, 0f), degrees)
        for ((part, start) in parts) {
            part.transform = Transform(
                standingPosition(start.position, center, halfExtent, gap, degrees),
                turn * start.quaternion,
                start.scale,
            )
        }
    }

    turnTo(0f)
    // Touches find the model by this box, so it moves with the parts.
    val middle = standingPosition(center, center, halfExtent, gap, 0f)
    node.collisionShape = Box(
        Vector3(halfExtent.x * 2f, halfExtent.y * 2f, halfExtent.z * 2f),
        Vector3(middle.x, middle.y, middle.z),
    )
    if (spin == 0f) return

    var degrees = 0f
    var last = 0L
    node.onFrame = { now ->
        // A long pause, such as the app in the background, does not make it jump.
        val seconds = if (last == 0L) 0f else ((now - last) / 1e9f).coerceIn(0f, 0.1f)
        last = now
        degrees = (degrees + spin * seconds) % 360f
        turnTo(degrees)
    }
}
