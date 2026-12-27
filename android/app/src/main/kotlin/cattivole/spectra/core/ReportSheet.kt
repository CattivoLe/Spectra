package cattivole.spectra.core

/** Where things are on an A4 page of a report, from its upper left corner. In points, 72 to an inch. */
object ReportSheet {
    const val WIDTH = 595
    const val HEIGHT = 842
    const val MARGIN = 48f
    const val COLUMN = WIDTH - 2 * MARGIN

    const val INK = 0xFF1B1B1F.toInt()
    const val QUIET = 0xFF5B5E66.toInt()

    /** The line under the head of a page. */
    const val LINE = 1.5f
    const val LINE_START = 0xFF5B3FD6.toInt()
    const val LINE_END = 0xFF1FA3C4.toInt()

    /** The thin line under a heading and above the foot of a page. */
    const val RULE = 0.6f
    const val RULE_COLOR = 0xFFD5D8DE.toInt()

    /** The corners of the app's icon, as a part of its side. */
    const val ICON_CORNER = 0.225f
    const val ICON_GAP = 9f

    private const val TOP = 40f

    /** The head of a page: the app's icon and its name in [letters] of this size, a line [under] them and [over] the text. */
    enum class Head(val icon: Float, val letters: Float, under: Float, over: Float) {
        FIRST(icon = 30f, letters = 15f, under = 12f, over = 18f),
        NEXT(icon = 14f, letters = 10f, under = 8f, over = 14f);

        val top = TOP
        val line = TOP + icon + under

        /** Where the text of the page begins. */
        val text = line + LINE + over

        /** The room for it. */
        val room = END - text

        /** Without the icon the name takes its place. */
        fun nameAt(hasIcon: Boolean): Float = if (hasIcon) MARGIN + icon + ICON_GAP else MARGIN
    }

    fun head(page: Int): Head = if (page == 0) Head.FIRST else Head.NEXT

    const val FOOT_RULE = 786f

    /** Where the words of the foot stand. */
    const val FOOT = 801f

    /** Where the text of any page ends. */
    const val END = FOOT_RULE - 8f

    /** What a verdict stands on. The colour only repeats what the words say, and none is green: the report does not promise safety. */
    enum class Plate(val bar: Int, val back: Int) {
        ACT(0xFFBF1A1A.toInt(), 0xFFFBF1F0.toInt()),
        IMPROVE(0xFF945900.toInt(), 0xFFFBF5EA.toInt()),
        INCOMPLETE(0xFF5C5C66.toInt(), 0xFFF3F4F6.toInt()),
        CLEAR(0xFF0C6B84.toInt(), 0xFFEEF7FA.toInt());

        companion object {
            const val BAR = 3f
            const val SIDE = 14f
            const val ABOVE = 10f
            const val CORNER = 6f

            fun of(verdict: CheckupVerdict): Plate = when (verdict) {
                CheckupVerdict.ACT -> ACT
                CheckupVerdict.IMPROVE -> IMPROVE
                CheckupVerdict.INCOMPLETE -> INCOMPLETE
                CheckupVerdict.CLEAR -> CLEAR
            }
        }
    }
}
