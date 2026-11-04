import CoreGraphics
import Testing

@Suite struct ArrangementLayoutTests {
    let macBook = ScreenFrame(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982))
    let dell = ScreenFrame(id: 2, frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440))
    let msi = ScreenFrame(id: 3, frame: CGRect(x: 4072, y: 0, width: 3840, height: 2160))

    private func frame(_ id: UInt32, in screens: [ScreenFrame]) -> CGRect {
        screens.first { $0.id == id }!.frame
    }

    @Test func dropLeftOfMainSnapsToLeftEdge() {
        let result = ArrangementLayout.snapped(moving: 2, to: CGPoint(x: -2400, y: 100), in: [macBook, dell])
        #expect(frame(2, in: result).minX == -2560)
        #expect(frame(2, in: result).minY == 100)
        #expect(frame(1, in: result).origin == .zero)
        #expect(ArrangementLayout.isValid(result))
    }

    @Test func overlappingDropIsResolved() {
        let result = ArrangementLayout.snapped(moving: 2, to: CGPoint(x: 200, y: 50), in: [macBook, dell])
        #expect(frame(2, in: result).minX == 1512)
        #expect(ArrangementLayout.isValid(result))
    }

    @Test func gapIsClosed() {
        let result = ArrangementLayout.snapped(moving: 2, to: CGPoint(x: 3000, y: 0), in: [macBook, dell])
        #expect(frame(2, in: result).minX == 1512)
    }

    @Test func positionIsClampedToKeepEdgesTouching() {
        let result = ArrangementLayout.snapped(moving: 2, to: CGPoint(x: 1512, y: 5000), in: [macBook, dell])
        #expect(frame(2, in: result).minY == 982)
        #expect(frame(2, in: result).minX == 1511)
        #expect(ArrangementLayout.isValid(result))
    }

    @Test func swapPutsDellOnTheLeft() {
        let result = ArrangementLayout.swapped(1, 2, in: [macBook, dell])
        #expect(frame(2, in: result).minX == -2560)
        #expect(frame(2, in: result).minY == 0)
        #expect(frame(1, in: result).origin == .zero)
    }

    @Test func threeScreensRepackAfterDraggingOutTheMiddle() {
        let result = ArrangementLayout.snapped(moving: 2, to: CGPoint(x: -2600, y: 0), in: [macBook, dell, msi])
        #expect(frame(2, in: result).minX == -2560)
        #expect(frame(3, in: result).minX == 1512)
        #expect(frame(1, in: result).origin == .zero)
        #expect(ArrangementLayout.isValid(result))
    }

    @Test func bottomsAlign() {
        let raised = ScreenFrame(id: 2, frame: CGRect(x: 1512, y: -300, width: 2560, height: 1440))
        let result = ArrangementLayout.bottomsAligned([macBook, raised])
        #expect(frame(2, in: result).maxY == 982)
        #expect(frame(1, in: result).origin == .zero)
    }

    @Test func makeMainShiftsEverything() {
        let result = ArrangementLayout.withMain(2, in: [macBook, dell])
        #expect(frame(2, in: result).origin == .zero)
        #expect(frame(1, in: result).origin == CGPoint(x: -1512, y: 0))
    }

    @Test func neighborPicksRightThenLeft() {
        let row = [macBook, dell, msi]
        #expect(ArrangementLayout.neighbor(of: 1, in: row) == 2)
        #expect(ArrangementLayout.neighbor(of: 3, in: row) == 2)
    }
}
