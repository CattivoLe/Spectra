package cattivole.spectra.core

/** A row of a report: text already wrapped to the width of the page. */
data class PageRow<T>(
    val content: T,
    val height: Float,
    /** The space above, except at the top of a page. */
    val gap: Float = 0f,
    /** Not left at the foot of a page without the row after it. */
    val leads: Boolean = false,
)

data class PlacedRow<T>(val content: T, val top: Float)

/** [rows] as one, which is never torn: with room [above] and [below] them for what is drawn around. */
fun <T> together(rows: List<PageRow<T>>, above: Float = 0f, below: Float = 0f): PageRow<List<PlacedRow<T>>> {
    var bottom = above
    val placed = rows.mapIndexed { index, row ->
        val top = bottom + if (index == 0) 0f else row.gap
        bottom = top + row.height
        PlacedRow(row.content, top)
    }
    return PageRow(placed, bottom + below, rows.firstOrNull()?.gap ?: 0f, rows.lastOrNull()?.leads == true)
}

/**
 * Lays rows out on pages of [height]; the [first] one may have less room. A block stays on one page when a page has room for it. A longer one goes on to the
 * next page between rows; a row is never cut, and none is lost.
 */
fun <T> pages(blocks: List<List<PageRow<T>>>, height: Float, first: Float = height): List<List<PlacedRow<T>>> {
    val pages = mutableListOf(mutableListOf<PlacedRow<T>>())
    var bottom = 0f

    fun end(rows: List<PageRow<T>>, from: Float): Float =
        rows.fold(from) { at, row -> at + (if (at == 0f) 0f else row.gap) + row.height }

    fun fits(rows: List<PageRow<T>>, from: Float = bottom, room: Float = if (pages.size == 1) first else height) = end(rows, from) <= room

    fun turn() {
        if (pages.last().isNotEmpty()) pages.add(mutableListOf())
        bottom = 0f
    }

    for (block in blocks) {
        if (!fits(block) && fits(block, from = 0f, room = height)) turn()
        for (piece in block.pieces()) {
            if (!fits(piece)) turn()
            // One row at a time: a heading may be longer than a page.
            for (row in piece) {
                if (!fits(listOf(row))) turn()
                val next = end(listOf(row), bottom)
                pages.last().add(PlacedRow(row.content, next - row.height))
                bottom = next
            }
        }
    }
    return pages.filter { it.isNotEmpty() }
}

/**
 * What to put before and after the part of [text] from [start] to [end], when it is drawn by itself. A name kept apart
 * from what is around it may be cut there: it has to be so in both parts, or the order of all the rest of the row changes.
 */
fun aroundPart(text: CharSequence, start: Int, end: Int): Pair<String, String> {
    fun isInside(at: Int) = text.subSequence(0, at).let { it.lastIndexOf(ReportName.APART) > it.lastIndexOf(ReportName.APART_END) }
    return (if (isInside(start)) "${ReportName.APART}" else "") to (if (isInside(end)) "${ReportName.APART_END}" else "")
}

/** With the last block joined to the one before it, so that it is not alone on the last page. */
fun <T> withEndHeld(blocks: List<List<PageRow<T>>>): List<List<PageRow<T>>> =
    if (blocks.size < 2) blocks else blocks.dropLast(2) + listOf(blocks[blocks.size - 2] + blocks.last())

/** The rows that go together: each heading with the first row under it. */
private fun <T> List<PageRow<T>>.pieces(): List<List<PageRow<T>>> {
    val pieces = mutableListOf(mutableListOf<PageRow<T>>())
    for (row in this) {
        pieces.last().add(row)
        if (!row.leads) pieces.add(mutableListOf())
    }
    return pieces.filter { it.isNotEmpty() }
}
