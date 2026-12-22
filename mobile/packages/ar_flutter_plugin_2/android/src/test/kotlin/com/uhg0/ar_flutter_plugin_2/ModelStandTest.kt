package com.uhg0.ar_flutter_plugin_2

import io.github.sceneview.math.Position
import org.junit.Assert.assertEquals
import org.junit.Test

class ModelStandTest {
    private val center = Position(0.1f, 0.2f, -0.3f)
    private val halfExtent = Position(0.5f, 0.4f, 0.5f)

    private fun check(expected: Position, actual: Position) {
        assertEquals(expected.x, actual.x, 1e-5f)
        assertEquals(expected.y, actual.y, 1e-5f)
        assertEquals(expected.z, actual.z, 1e-5f)
    }

    @Test
    fun `the lowest point of the model touches the surface`() {
        val lowest = Position(center.x, center.y - halfExtent.y, center.z)
        check(Position(0f, 0f, 0f), standingPosition(lowest, center, halfExtent, 0f, 0f))
    }

    @Test
    fun `a gap lifts the model by a share of its largest side`() {
        val lowest = Position(center.x, center.y - halfExtent.y, center.z)
        check(Position(0f, 0.25f, 0f), standingPosition(lowest, center, halfExtent, 0.25f, 0f))
    }

    @Test
    fun `a turn keeps the middle of the model in place`() {
        check(Position(0f, 0.4f, 0f), standingPosition(center, center, halfExtent, 0f, 70f))
        val side = Position(center.x + 0.5f, center.y, center.z)
        check(Position(0f, 0.4f, -0.5f), standingPosition(side, center, halfExtent, 0f, 90f))
    }
}
