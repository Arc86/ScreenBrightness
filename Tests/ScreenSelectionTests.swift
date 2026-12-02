import CoreGraphics
import Testing

@Suite struct ScreenSelectionTests {
    // MARK: Shared screens

    @Test func notReadyScreensAreLeftOut() {
        let screens = [(isBuiltIn: false, isReady: true), (isBuiltIn: false, isReady: false)]
        #expect(ScreenSelection.shared(screens, autoBrightness: { false }) == [0])
    }

    @Test func builtInJoinsOnlyWhenAutoBrightnessIsOff() {
        let screens = [(isBuiltIn: true, isReady: true), (isBuiltIn: false, isReady: true)]
        #expect(ScreenSelection.shared(screens, autoBrightness: { false }) == [0, 1])
        #expect(ScreenSelection.shared(screens, autoBrightness: { true }) == [1])
    }

    @Test func unreadableAutoBrightnessCountsAsOn() {
        let screens = [(isBuiltIn: true, isReady: true)]
        #expect(ScreenSelection.shared(screens, autoBrightness: { nil }).isEmpty)
    }

    @Test func autoBrightnessIsOnlyReadWhenABuiltInScreenIsReady() {
        var reads = 0
        let read: () -> Bool? = { reads += 1; return false }
        _ = ScreenSelection.shared([(isBuiltIn: false, isReady: true)], autoBrightness: read)
        _ = ScreenSelection.shared([(isBuiltIn: true, isReady: false)], autoBrightness: read)
        #expect(reads == 0)
        _ = ScreenSelection.shared([(isBuiltIn: true, isReady: true), (isBuiltIn: true, isReady: true)], autoBrightness: read)
        #expect(reads == 1)
    }

    // MARK: Screen under the pointer

    // Two screens side by side, AppKit coordinates (origin bottom-left of the main screen).
    private let frames = [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 1512, y: -200, width: 2560, height: 1440)]

    @Test func pointInsideAScreenFindsIt() {
        #expect(ScreenSelection.index(containing: CGPoint(x: 100, y: 100), in: frames) == 0)
        #expect(ScreenSelection.index(containing: CGPoint(x: 2000, y: 1000), in: frames) == 1)
    }

    @Test func topEdgeBelongsToTheScreen() {
        // NSEvent.mouseLocation reports y == maxY with the pointer in the top row (the menu bar).
        #expect(ScreenSelection.index(containing: CGPoint(x: 100, y: 982), in: frames) == 0)
        #expect(ScreenSelection.index(containing: CGPoint(x: 100, y: 0), in: frames) == nil)
    }

    @Test func sharedVerticalEdgeBelongsToTheRightScreen() {
        #expect(ScreenSelection.index(containing: CGPoint(x: 1512, y: 500), in: frames) == 1)
    }

    @Test func pointOutsideEveryScreenFindsNothing() {
        #expect(ScreenSelection.index(containing: CGPoint(x: 100, y: 1100), in: frames) == nil)
    }

    // MARK: Idle restore

    @Test func idleRestoreSkipsScreensThatWentAway() {
        let restores = ScreenSelection.idleRestores(saved: [1: 60, 2: 40], online: [2, 3], except: [])
        #expect(restores.map(\.id) == [2])
        #expect(restores.map(\.level) == [40])
    }

    @Test func idleRestoreSkipsExcludedScreens() {
        let restores = ScreenSelection.idleRestores(saved: [1: 60, 2: 40], online: [1, 2], except: [1])
        #expect(restores.map(\.id) == [2])
    }

    @Test func idleRestoreFollowsOnlineOrder() {
        let restores = ScreenSelection.idleRestores(saved: [1: 60, 2: 40, 3: 20], online: [3, 1, 2], except: [])
        #expect(restores.map(\.id) == [3, 1, 2])
        #expect(restores.map(\.level) == [20, 60, 40])
    }
}
