package cattivole.spectra.core

/**
 * A board to buy as a sensor: what the shop calls it, about how much it costs, and what it is good for.
 * [gives] is an English key for `tr()`. The same table as SensorOffer.swift.
 */
data class SensorOffer(
    val board: SensorBoard,
    val name: String,
    /** US dollars without delivery, as of December 2026. Said as "about": shops differ. */
    val dollars: Int,
    val bands: List<Band>,
    val gives: String,
) {
    companion object {
        /** The one that hears most goes first. */
        val all = listOf(
            SensorOffer(
                SensorBoard.C5, "ESP32-C5-DevKitC-1 N4", 15, listOf(Band.TWO_FOUR, Band.FIVE),
                "Hears both 2.4 and 5 GHz, so it finds the most networks. No screen: you see everything on the phone.",
            ),
            SensorOffer(
                SensorBoard.CARDPUTER, "M5Stack Cardputer-Adv", 30, listOf(Band.TWO_FOUR),
                "Has a screen, a keyboard and a battery, and also works without the phone. Hears 2.4 GHz only.",
            ),
            SensorOffer(SensorBoard.S3, "ESP32-S3-DevKitC-1 N8", 15, listOf(Band.TWO_FOUR), "No screen or battery. Hears 2.4 GHz only."),
            SensorOffer(
                SensorBoard.WROOM32, "ESP32-WROOM-32 (CH340)", 10, listOf(Band.TWO_FOUR),
                "The cheapest one. No screen or battery. Hears 2.4 GHz only.",
            ),
        )
    }
}
