package cattivole.spectra

import cattivole.spectra.core.PageRow
import cattivole.spectra.core.aroundPart
import cattivole.spectra.core.pages
import cattivole.spectra.core.withEndHeld
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.random.Random

/** How a report goes on from page to page. The rows have made-up heights: nothing is drawn. */
class ReportPagesTest {
    private fun rows(vararg names: String, height: Float = 10f, gap: Float = 0f) = names.map { PageRow(it, height, gap) }

    private fun heading(name: String, gap: Float = 0f) = PageRow(name, 10f, gap, leads = true)

    private fun List<List<PageRow<String>>>.laid(height: Float = 50f) = pages(this, height).map { page -> page.map { it.content } }

    @Test
    fun anActionIsNotTornWhenItFits() {
        val blocks = listOf(rows("a1", "a2", "a3"), rows("b1", "b2", "b3"), rows("c1", "c2"))
        assertEquals(listOf(listOf("a1", "a2", "a3"), listOf("b1", "b2", "b3", "c1", "c2")), blocks.laid())
    }

    @Test
    fun aHeadingIsNotLeftAtTheFoot() {
        // Three rows, then a heading that would be the last one but for the block under it.
        val blocks = listOf(rows("a", "b", "c", "d"), listOf(heading("Heading")) + rows("e", "f"))
        assertEquals(listOf(listOf("a", "b", "c", "d"), listOf("Heading", "e", "f")), blocks.laid())
        // The same inside a block that is longer than a page.
        val long = listOf(heading("Title")) + rows("1", "2", "3") + heading("How") + rows("4", "5", "6")
        assertEquals(listOf(listOf("Title", "1", "2", "3"), listOf("How", "4", "5", "6")), listOf(long).laid())
        // Two headings, one under the other.
        val two = listOf(rows("a", "b", "c"), listOf(heading("Section"), heading("Action")) + rows("1", "2", "3", "4", "5"))
        assertEquals(listOf(listOf("a", "b", "c"), listOf("Section", "Action", "1", "2", "3"), listOf("4", "5")), two.laid())
    }

    @Test
    fun aLongActionIsTornBetweenRows() {
        val long = rows("1", "2", "3", "4", "5", "6", "7")
        // It begins where the last one ended.
        assertEquals(listOf(listOf("a", "1", "2", "3", "4"), listOf("5", "6", "7")), listOf(rows("a"), long).laid())
    }

    @Test
    fun gapsAreBetweenRowsOnly() {
        val pages = pages(listOf(rows("a", "b", height = 20f, gap = 10f), rows("c", height = 20f, gap = 10f)), 50f)
        assertEquals(listOf(listOf("a" to 0f, "b" to 30f), listOf("c" to 0f)), pages.map { page -> page.map { it.content to it.top } })
    }

    @Test
    fun theEndIsNotAloneOnAPage() {
        val blocks = listOf(rows("a", "b", "c"), listOf(heading("Not checked")) + rows("d"), rows("footer"))
        assertEquals(listOf(listOf("a", "b", "c", "Not checked", "d"), listOf("footer")), blocks.laid())
        assertEquals(listOf(listOf("a", "b", "c"), listOf("Not checked", "d", "footer")), withEndHeld(blocks).laid())
        // Whatever comes before it.
        for (count in 1..30) {
            val laid = withEndHeld(List(count) { rows("$it") } + listOf(rows("footer"))).laid()
            assertEquals(count + 1, laid.sumOf { it.size })
            assertTrue("$count", laid.last().size > 1)
        }
        assertEquals(listOf(listOf("footer")), withEndHeld(listOf(rows("footer"))).laid())
        assertEquals(emptyList<List<String>>(), withEndHeld(emptyList<List<PageRow<String>>>()).laid())
    }

    @Test
    fun aRowTallerThanAPageIsStillThere() {
        val blocks = listOf(rows("a"), rows("tall", height = 80f), rows("b"), List(9) { heading("h$it") })
        val laid = blocks.laid()
        assertEquals(blocks.flatten().map { it.content }, laid.flatten())
        assertEquals(listOf("a"), laid[0])
        assertEquals(listOf("tall"), laid[1])
        assertEquals(emptyList<List<String>>(), pages(emptyList<List<PageRow<String>>>(), 50f))
    }

    @Test
    fun noRowIsLostWhateverTheHeights() {
        val random = Random(7)
        repeat(300) { round ->
            val blocks = List(random.nextInt(1, 12)) { block ->
                val size = random.nextInt(1, 14)
                List(size) { PageRow("$block.$it", random.nextInt(5, 30).toFloat(), random.nextInt(0, 9).toFloat(), leads = it < size - 1 && random.nextInt(4) == 0) }
            }
            val height = 120f
            val pages = pages(blocks, height)
            val rows = blocks.flatten().associateBy { it.content }
            assertEquals("$round", blocks.flatten().map { it.content }, pages.flatten().map { it.content })
            for (page in pages) {
                assertTrue(page.isNotEmpty())
                page.zipWithNext { above, below -> assertTrue("$round", below.top >= above.top + rows.getValue(above.content).height) }
                assertTrue("$round", page.last().let { it.top + rows.getValue(it.content).height } <= height)
            }
            // A block is on one page unless it is longer than one.
            for (block in blocks) {
                val whole = block.drop(1).fold(block[0].height) { sum, row -> sum + row.gap + row.height }
                val on = pages.count { page -> page.any { row -> block.any { it.content == row.content } } }
                if (whole <= height) assertEquals("$round", 1, on)
            }
            // A heading has the row after it below, unless both together are longer than a page.
            for (page in pages.dropLast(1)) assertTrue("$round", !rows.getValue(page.last().content).leads || page.all { rows.getValue(it.content).leads })
        }
    }

    /** Each row is drawn by itself: a name cut between two is kept apart in both. */
    @Test
    fun aCutNameIsKeptApartInEveryRow() {
        val text = "A (1), \u2068one two\u2069 (2), \u2068three\u2069 (3)"
        fun rows(vararg cuts: String): List<String> {
            val at = listOf(0) + cuts.map { text.indexOf(it) } + text.length
            return at.zipWithNext { start, end -> aroundPart(text, start, end).let { (before, after) -> before + text.substring(start, end) + after } }
        }
        assertEquals(listOf(text), rows())
        assertEquals(listOf("A (1), \u2068one \u2069", "\u2068two\u2069 (2), \u2068three\u2069 (3)"), rows("two"))
        assertEquals(listOf("A (1), \u2068o\u2069", "\u2068ne tw\u2069", "\u2068o\u2069 (2), \u2068three\u2069 (3)"), rows("ne two", "o\u2069"))
        assertEquals(listOf("A (1), \u2068one two\u2069 ", "(2), ", "\u2068three\u2069 (3)"), rows("(2)", "\u2068three"))
        assertEquals("" to "", aroundPart("Hall (1)", 0, 4))
    }
}
