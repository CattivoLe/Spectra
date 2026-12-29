package cattivole.spectra

import cattivole.spectra.core.LabelBoxes
import org.junit.Assert.assertEquals
import org.junit.Test

/** The same cases as `LabelBoxesTests` on iOS. */
class LabelBoxesTest {
    private fun box(x: Int, y: Int, width: Int = 60) = LabelBoxes.Box(x.toFloat(), y.toFloat(), width.toFloat(), 14f)
    private fun kept(vararg boxes: LabelBoxes.Box, limit: Int = 6) = LabelBoxes.kept(boxes.toList(), limit, 4f)

    @Test
    fun labelsApartAllStay() = assertEquals(listOf(0, 1, 2), kept(box(0, 0), box(80, 0), box(0, 30)))

    @Test
    fun theLouderOfTwoThatTouchStays() {
        assertEquals(listOf(0), kept(box(0, 0), box(50, 4)))
        // Not overlapping, but closer than the gap.
        assertEquals(listOf(0), kept(box(0, 0), box(62, 0)))
    }

    /** Two long names four channels apart: far enough for short ones, and one over the other. */
    @Test
    fun aLongNameNeedsMoreRoom() {
        assertEquals(listOf(0), kept(box(0, 0, 120), box(90, 2, 80)))
        assertEquals(listOf(0, 1), kept(box(0, 0, 60), box(90, 2, 80)))
    }

    @Test
    fun aDroppedLabelTakesNoRoom() {
        assertEquals(listOf(0, 2), kept(box(0, 0), box(50, 0), box(100, 0)))
        assertEquals(listOf(0, 1), kept(box(0, 0), box(80, 0), box(160, 0), limit = 2))
    }
}
