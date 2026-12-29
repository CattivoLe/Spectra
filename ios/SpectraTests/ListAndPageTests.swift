import SwiftUI
import Testing
@testable import Spectra

struct ListAndPageLayoutTests {
    @Test func endsAtTheFoldOfAnOpenDuo() {
        #expect(ListAndPageLayout.listWidth(in: 951) == 475.5)
        #expect(ListAndPageLayout.listWidth(in: 669) == 334.5)
    }

    @Test func leavesTheRestOfALargerScreenToThePage() {
        #expect(ListAndPageLayout.listWidth(in: 1194) == 480)
        #expect(ListAndPageLayout.listWidth(in: 0) == 320)
    }
}

struct CheckupColumnsTests {
    private let history = NavigationPath([CheckupRoute.history])
    private let result = NavigationPath([CheckupRoute.result])

    @Test func onAPhonePagesGoOverEachOther() {
        var both = history
        both.append(CheckupRoute.stay)
        #expect(CheckupColumns.path(opening: CheckupRoute.stay, over: history, sideBySide: false) == both)
        #expect(CheckupColumns.path(opening: CheckupRoute.result, over: NavigationPath(), sideBySide: false) == result)
    }

    @Test func sideBySideAPageTakesThePlaceOfTheOneBefore() {
        #expect(CheckupColumns.path(opening: CheckupRoute.stay, over: history, sideBySide: true) == NavigationPath([CheckupRoute.stay]))
        let summary = UUID()
        #expect(CheckupColumns.path(opening: summary, over: history, sideBySide: true)
            == CheckupColumns.path(opening: summary, over: NavigationPath(), sideBySide: false))
    }

    @Test func sideBySideTheResultIsNotOpenedOverItself() {
        #expect(CheckupColumns.path(opening: CheckupRoute.result, over: history, sideBySide: true).isEmpty)
        #expect(CheckupColumns.opened(result).isEmpty)
        #expect(CheckupColumns.opened(history) == history)
    }

    @Test func foldedItKeepsWhatThePersonHasOpened() {
        #expect(CheckupColumns.folded(NavigationPath(), readsResult: true) == result)
        #expect(CheckupColumns.folded(NavigationPath(), readsResult: false).isEmpty)
        #expect(CheckupColumns.folded(history, readsResult: true) == history)
    }
}
