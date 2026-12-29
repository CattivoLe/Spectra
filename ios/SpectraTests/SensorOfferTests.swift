import Testing
@testable import Spectra

/// The boards the app tells to buy are those it has firmware for. The same cases as SensorOfferTest.kt.
struct SensorOfferTests {
    @Test func everyBoardWithFirmwareIsOfferedOnce() {
        #expect(SensorOffer.all.map(\.board.rawValue).sorted() == SensorFirmware.Board.allCases.map(\.rawValue).sorted())
        #expect(Set(SensorOffer.all.map(\.name)).count == SensorOffer.all.count)
    }

    @Test func theFirstOneHearsMost() {
        #expect(SensorOffer.all.map(\.bands) == [[2.4, 5], [2.4], [2.4], [2.4]])
        #expect(SensorOffer.all.first?.board == .c5)
    }

    @Test func eachHasItsPriceAndItsOwnWords() {
        #expect(SensorOffer.all.map(\.dollars) == [15, 30, 15, 10])
        #expect(Set(SensorOffer.all.map(\.gives)).count == SensorOffer.all.count)
        // "The cheapest one" is said of one board only.
        #expect(SensorOffer.all.min { $0.dollars < $1.dollars }?.board == .wroom32)
    }
}
