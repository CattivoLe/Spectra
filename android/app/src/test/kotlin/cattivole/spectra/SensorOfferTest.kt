package cattivole.spectra

import cattivole.spectra.core.Band
import cattivole.spectra.core.SensorBoard
import cattivole.spectra.core.SensorOffer
import org.junit.Assert.assertEquals
import org.junit.Test

/** The boards the app tells to buy are those it has firmware for. The same cases as SensorOfferTests.swift. */
class SensorOfferTest {
    @Test
    fun everyBoardWithFirmwareIsOfferedOnce() {
        assertEquals(SensorBoard.entries.sorted(), SensorOffer.all.map { it.board }.sorted())
        assertEquals(SensorOffer.all.size, SensorOffer.all.map { it.name }.toSet().size)
    }

    @Test
    fun theFirstOneHearsMost() {
        val one = listOf(Band.TWO_FOUR)
        assertEquals(listOf(listOf(Band.TWO_FOUR, Band.FIVE), one, one, one), SensorOffer.all.map { it.bands })
        assertEquals(SensorBoard.C5, SensorOffer.all.first().board)
    }

    @Test
    fun eachHasItsPriceAndItsOwnWords() {
        assertEquals(listOf(15, 30, 15, 10), SensorOffer.all.map { it.dollars })
        assertEquals(SensorOffer.all.size, SensorOffer.all.map { it.gives }.toSet().size)
        // "The cheapest one" is said of one board only.
        assertEquals(SensorBoard.WROOM32, SensorOffer.all.minBy { it.dollars }.board)
    }
}
