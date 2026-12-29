package cattivole.spectra.core

/** Which labels of a chart have room. Mirrors the iOS `LabelBoxes`. */
object LabelBoxes {
    data class Box(val left: Float, val top: Float, val width: Float, val height: Float) {
        fun touches(other: Box, gap: Float): Boolean =
            left < other.left + other.width + gap && other.left < left + width + gap &&
                top < other.top + other.height + gap && other.top < top + height + gap
    }

    /**
     * The places of the labels that stay, going from the first: one that would touch a label already kept is left out.
     * [gap] is the least distance between two of them, sideways and up.
     */
    fun kept(boxes: List<Box>, limit: Int, gap: Float): List<Int> {
        val kept = mutableListOf<Int>()
        for ((index, box) in boxes.withIndex()) {
            if (kept.size >= limit) break
            if (kept.none { boxes[it].touches(box, gap) }) kept += index
        }
        return kept
    }
}
