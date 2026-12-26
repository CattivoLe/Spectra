package cattivole.spectra.core

/**
 * What the checkup's scene shows, apart from the drawing: which things stand where and what each line says. Pure, for
 * tests; the same points and scales as in the iOS `CheckupSceneLayout`.
 */
data class CheckupSceneLayout(
    /** One for each of [THINGS]. */
    val lines: List<Line>,
    /** Something about the phone itself asks for a fix. */
    val phoneNeedsAttention: Boolean,
) {
    enum class Line {
        /** Fix it now. */
        NOW,

        /** Fix it soon. */
        SOON,
        RUNNING,

        /** Not checked, or not all of it. */
        UNCHECKED,

        /** Checked, and nothing to fix. */
        CLEAN,
    }

    class Thing(val art: DeviceArt, val x: Float, val y: Float, val scale: Float, val blocks: List<CheckupBlock>)

    companion object {
        /** The scene is laid out in this space and scaled to the width it gets. */
        const val WIDTH = 390f
        const val HEIGHT = 200f
        const val FLOOR_X = 195f
        const val FLOOR_Y = 104f
        const val PHONE_Y = 112f
        const val PHONE_SCALE = 1.2f

        val THINGS = listOf(
            Thing(DeviceArt.ROUTER, 64f, 84f, 0.95f, listOf(CheckupBlock.WIFI, CheckupBlock.FORWARDING)),
            Thing(DeviceArt.GLOBE, 326f, 84f, 1.1f, listOf(CheckupBlock.CONNECTION, CheckupBlock.DNS)),
            Thing(DeviceArt.LAPTOP, 96f, 150f, 0.95f, listOf(CheckupBlock.DEVICES)),
            Thing(DeviceArt.TAG, 294f, 150f, 0.95f, listOf(CheckupBlock.TRACKERS)),
        )

        /**
         * Hidden actions leave no trace here. While [running], [record] is the run so far, which has no state for the
         * blocks that are still ahead.
         */
        fun of(record: CheckupRecord?, running: Boolean): CheckupSceneLayout {
            val actions = record?.let(CheckupRules::visible).orEmpty()
            // Sorted by urgency, so the first one is the worst.
            fun worst(blocks: List<CheckupBlock>) = actions.firstOrNull { CheckupRule.of(it.rule)?.block in blocks }?.let { CheckupWeight.of(it.weight) }
            val lines = THINGS.map { thing ->
                when (worst(thing.blocks)) {
                    CheckupWeight.NOW -> Line.NOW
                    CheckupWeight.SOON -> Line.SOON
                    else -> when {
                        running && thing.blocks.any { record?.blocks?.get(it.code) == null } -> Line.RUNNING
                        record != null && thing.blocks.all(record::isDone) -> Line.CLEAN
                        else -> Line.UNCHECKED
                    }
                }
            }
            val phone = worst(listOf(CheckupBlock.PHONE))
            return CheckupSceneLayout(lines, phone == CheckupWeight.NOW || phone == CheckupWeight.SOON)
        }
    }
}
