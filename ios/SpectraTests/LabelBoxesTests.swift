import CoreGraphics
import Testing
@testable import Spectra

/// The same cases as `LabelBoxesTest` on Android.
struct LabelBoxesTests {
    private func box(_ x: CGFloat, _ y: CGFloat, width: CGFloat = 60) -> CGRect { CGRect(x: x, y: y, width: width, height: 14) }

    @Test func labelsApartAllStay() {
        #expect(LabelBoxes.kept([box(0, 0), box(80, 0), box(0, 30)], limit: 6, gap: 4) == [0, 1, 2])
    }

    @Test func theLouderOfTwoThatTouchStays() {
        #expect(LabelBoxes.kept([box(0, 0), box(50, 4)], limit: 6, gap: 4) == [0])
        // Not overlapping, but closer than the gap.
        #expect(LabelBoxes.kept([box(0, 0), box(62, 0)], limit: 6, gap: 4) == [0])
    }

    /// Two long names four channels apart: far enough for short ones, and one over the other.
    @Test func aLongNameNeedsMoreRoom() {
        #expect(LabelBoxes.kept([box(0, 0, width: 120), box(90, 2, width: 80)], limit: 6, gap: 4) == [0])
        #expect(LabelBoxes.kept([box(0, 0, width: 60), box(90, 2, width: 80)], limit: 6, gap: 4) == [0, 1])
    }

    @Test func aDroppedLabelTakesNoRoom() {
        #expect(LabelBoxes.kept([box(0, 0), box(50, 0), box(100, 0)], limit: 6, gap: 4) == [0, 2])
        #expect(LabelBoxes.kept([box(0, 0), box(80, 0), box(160, 0)], limit: 2, gap: 4) == [0, 1])
    }
}
