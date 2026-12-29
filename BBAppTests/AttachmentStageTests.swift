import Foundation
import Testing
import UIKit
@testable import BBApp

@MainActor struct StageLayoutTests {
    private let layout = StageLayout(width: 362, bottomInset: 34, screenHeight: 874)

    @Test func rowFitsAnyPhone() {
        for width in [280.0, 335, 362, 400] {
            let layout = StageLayout(width: width)
            #expect(layout.row(0).minX >= 0)
            #expect(layout.row(3).maxX <= width + 0.01)
        }
    }

    @Test func fingerPicksThePhotoAboveIt() {
        for index in 0..<4 {
            let photo = layout.row(index)
            #expect(layout.aimed(at: CGPoint(x: photo.midX, y: photo.midY), count: 4) == index)
            // Палец закрывает снимок, поэтому обычно стоит чуть ниже него.
            #expect(layout.aimed(at: CGPoint(x: photo.midX, y: photo.maxY + 8), count: 4) == index)
        }
    }

    @Test func plusAndEmptyPlacesPickNothing() {
        #expect(layout.aimed(at: CGPoint(x: layout.plus.midX, y: layout.plus.midY), count: 4) == nil)
        #expect(layout.aimed(at: CGPoint(x: 100, y: layout.row(0).minY - 200), count: 4) == nil)
        #expect(layout.aimed(at: CGPoint(x: layout.row(3).midX, y: layout.row(3).midY), count: 2) == nil)
        #expect(layout.aimed(at: CGPoint(x: 100, y: layout.row(0).midY), count: 0) == nil)
    }

    @Test func gridStandsTenPointsFromTheScreenEdge() {
        // Поле на 6 выше безопасной зоны, она 34.
        #expect(StageLayout.height + 6 + 34 - layout.photos.maxY == 10)
        #expect(layout.photos.width == 382)
    }
}
