import CoreGraphics
import Testing
@testable import BBApp

/// Те же случаи, что в Web/tables.test.mjs.
struct TableColumnsTests {
    private func widths(_ natural: [CGFloat], words: [CGFloat]? = nil, available: CGFloat = 330, unit: CGFloat = 1) -> [CGFloat] {
        TableColumns.widths(natural: natural, words: words ?? natural.map { _ in 90 }, available: available, unit: unit)
    }

    @Test func fittingTableStaysAsIs() {
        #expect(widths([80, 120]) == [80, 120])
    }

    @Test func shortColumnAndDescriptionFit() {
        let result = widths([110, 3000])
        #expect(result[0] == 110)
        #expect(abs(result.reduce(0, +) - 330) < 0.01)
    }

    @Test func longTextScrollsInsteadOfSqueezing() {
        #expect(widths([90, 900, 700, 1200]) == [90, 204, 175, 240])
    }

    @Test func nextColumnPeeksFromTheEdge() {
        #expect(widths([112, 1200, 900], available: 328) == [112, 180, 225])
    }

    @Test func wordsStayWholeButAddressesDoNotStretch() {
        let result = widths([400, 2000, 500], words: [170, 2000, 90])
        #expect(result[0] == 170)
        #expect(result[1] == 240)
    }

    @Test func largerTextGetsWiderColumns() {
        #expect(widths([4000, 4000], unit: 1.5) == [276, 360])
    }
}
