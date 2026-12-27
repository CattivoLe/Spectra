package cattivole.spectra

import cattivole.spectra.core.CheckupVerdict
import cattivole.spectra.core.PageRow
import cattivole.spectra.core.ReportSheet
import cattivole.spectra.core.aroundPart
import cattivole.spectra.core.pages
import cattivole.spectra.core.together
import cattivole.spectra.core.withEndHeld
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.pow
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

    @Test
    fun theFirstPageHasLessRoom() {
        fun laid(vararg blocks: List<PageRow<String>>) = pages(blocks.toList(), 50f, first = 30f).map { page -> page.map { it.content } }
        assertEquals(listOf(listOf("a", "b", "c"), listOf("d", "e", "f", "g", "h"), listOf("i")), laid(rows("a", "b", "c", "d", "e", "f", "g", "h", "i")))
        // Too long for what the first page has left, but not for the next one.
        assertEquals(listOf(listOf("a"), listOf("1", "2", "3", "4", "5")), laid(rows("a"), rows("1", "2", "3", "4", "5")))
        // The first page is not left empty.
        assertEquals(listOf(listOf("1", "2", "3"), listOf("4", "5")), laid(rows("1", "2", "3", "4", "5")))
    }

    /** The spec's sizes: 30 + 12 + 1.5 + 18 under the top of the first page, 14 + 8 + 1.5 + 14 under that of the others. */
    @Test
    fun theHeadAndTheFootHaveTheirOwnRoom() {
        val (first, next) = ReportSheet.Head.entries
        assertEquals(listOf(first, next, next), (0..2).map(ReportSheet::head))
        assertEquals(listOf(42f, 61.5f), listOf(first.line - first.top, first.text - first.top))
        assertEquals(listOf(22f, 37.5f), listOf(next.line - next.top, next.text - next.top))
        val random = Random(11)
        repeat(200) { round ->
            val blocks = List(random.nextInt(1, 30)) { block ->
                val size = random.nextInt(1, 40)
                List(size) { PageRow("$block.$it", random.nextInt(8, 90).toFloat(), random.nextInt(0, 22).toFloat(), leads = it < size - 1 && random.nextInt(4) == 0) }
            }
            val heights = blocks.flatten().associate { it.content to it.height }
            pages(blocks, next.room, first = first.room).forEachIndexed { index, page ->
                val head = ReportSheet.head(index)
                for (row in page) {
                    assertTrue("$round", head.text + row.top >= head.line + ReportSheet.LINE)
                    assertTrue("$round", head.text + row.top + heights.getValue(row.content) <= ReportSheet.FOOT_RULE)
                }
            }
        }
        assertTrue(ReportSheet.FOOT > ReportSheet.FOOT_RULE + ReportSheet.RULE && ReportSheet.FOOT < ReportSheet.HEIGHT)
    }

    @Test
    fun withoutTheIconTheNameTakesItsPlace() {
        for (head in ReportSheet.Head.entries) {
            assertEquals(ReportSheet.MARGIN + head.icon + 9f, head.nameAt(hasIcon = true))
            assertEquals(ReportSheet.MARGIN, head.nameAt(hasIcon = false))
        }
    }

    /** A verdict on its plate, a heading over its line. */
    @Test
    fun whatIsDrawnAsOneIsNotTorn() {
        val plate = together(rows("Verdict", height = 20f, gap = 16f) + rows("Checked", gap = 3f), above = 10f, below = 10f)
        assertEquals(listOf("Verdict" to 10f, "Checked" to 33f), plate.content.map { it.content to it.top })
        assertEquals(PageRow(plate.content, 53f, 16f), plate)
        val ruled = together(listOf(heading("Two", gap = 22f), heading("rows")), below = 6f)
        assertEquals(PageRow(ruled.content, 26f, 22f, leads = true), ruled)

        val texts = List(9) { together(rows("t$it")) }
        for (before in 0..8) {
            val pages = pages(listOf(texts.take(before), listOf(plate), listOf(ruled) + texts.takeLast(1)).filter { it.isNotEmpty() }, 80f)
                .map { page -> page.flatMap { it.content }.map { it.content } }
            assertEquals("$before", 1, pages.count { "Verdict" in it || "Checked" in it })
            // Nor is the line left without what is under it.
            assertEquals("$before", 1, pages.count { page -> listOf("Two", "rows", "t8").any { it in page } })
        }
    }

    @Test
    fun aVerdictIsReadOnItsPlate() {
        val colors = CheckupVerdict.entries.associateWith { verdict -> ReportSheet.Plate.of(verdict).let { "%06X %06X".format(it.bar and 0xFFFFFF, it.back and 0xFFFFFF) } }
        assertEquals(
            mapOf(
                CheckupVerdict.ACT to "BF1A1A FBF1F0", CheckupVerdict.IMPROVE to "945900 FBF5EA",
                CheckupVerdict.INCOMPLETE to "5C5C66 F3F4F6", CheckupVerdict.CLEAR to "0C6B84 EEF7FA",
            ),
            colors,
        )
        for (plate in ReportSheet.Plate.entries) {
            assertTrue("$plate", contrast(ReportSheet.INK, plate.back) >= 4.5)
            // The two that colour a word as well: on the page.
            assertTrue("$plate", contrast(plate.bar, WHITE) >= 4.5)
        }
        assertTrue(contrast(ReportSheet.QUIET, WHITE) >= 4.5)
    }

    /** As WCAG counts it. */
    private fun contrast(one: Int, other: Int): Double {
        fun light(color: Int) = listOf(16 to 0.2126, 8 to 0.7152, 0 to 0.0722).sumOf { (shift, part) ->
            val value = (color shr shift and 0xFF) / 255.0
            part * if (value <= 0.04045) value / 12.92 else ((value + 0.055) / 1.055).pow(2.4)
        }
        val (dark, bright) = listOf(light(one), light(other)).sorted()
        return (bright + 0.05) / (dark + 0.05)
    }

    private companion object {
        const val WHITE = 0xFFFFFFFF.toInt()
    }
}
