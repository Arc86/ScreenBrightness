import CoreGraphics
import Testing

@Suite struct ArrangementMapSpaceTests {
    private let size = CGSize(width: 288, height: 120)

    @Test func wideLayoutFitsTheWidthAndIsCentredVertically() {
        // Two 1440x900 screens side by side: 2880x900 -> scale 0.1, so 288x90 in a 288x120 box.
        let space = ArrangementMapSpace(
            frames: [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 1440, y: 0, width: 1440, height: 900)],
            size: size)
        #expect(space.scale == 0.1)
        #expect(space.mapRect(for: CGRect(x: 0, y: 0, width: 1440, height: 900)) == CGRect(x: 0, y: 15, width: 144, height: 90))
        #expect(space.mapRect(for: CGRect(x: 1440, y: 0, width: 1440, height: 900)) == CGRect(x: 144, y: 15, width: 144, height: 90))
    }

    @Test func tallLayoutFitsTheHeightAndIsCentredHorizontally() {
        // Stacked: 1000x2400 -> scale 0.05 (height-bound), 50x120 centred in 288 wide.
        let space = ArrangementMapSpace(
            frames: [CGRect(x: 0, y: 0, width: 1000, height: 1200), CGRect(x: 0, y: -1200, width: 1000, height: 1200)],
            size: size)
        #expect(space.scale == 0.05)
        #expect(space.mapRect(for: CGRect(x: 0, y: -1200, width: 1000, height: 1200)) == CGRect(x: 119, y: 0, width: 50, height: 60))
    }

    @Test func negativeOriginsMapIntoTheBox() {
        let space = ArrangementMapSpace(
            frames: [CGRect(x: -1000, y: 0, width: 1000, height: 500), CGRect(x: 0, y: 0, width: 1000, height: 500)],
            size: size)
        #expect(space.mapRect(for: CGRect(x: -1000, y: 0, width: 1000, height: 500)).minX == 0)
    }

    @Test func proposedOriginAddsTheScaledDragToTheFrameOrigin() {
        // Scale 0.1 and a frame left of main: a 10 pt drag right and 5 pt up is 100 pt right and 50 pt up.
        let space = ArrangementMapSpace(
            frames: [CGRect(x: -1440, y: -200, width: 1440, height: 900), CGRect(x: 0, y: 0, width: 1440, height: 900)],
            size: size)
        let origin = space.proposedOrigin(for: CGRect(x: -1440, y: -200, width: 1440, height: 900),
                                          mapTranslation: CGSize(width: 10, height: -5))
        #expect(origin == CGPoint(x: -1340, y: -250))
    }

    @Test func translationConvertsByScaleOnly() {
        let space = ArrangementMapSpace(frames: [CGRect(x: 0, y: 0, width: 2880, height: 900)], size: size)
        #expect(space.globalDelta(forMapDelta: CGSize(width: 10, height: -5)) == CGSize(width: 100, height: -50))
    }

    @Test func emptyOrDegenerateFramesDoNotCrash() {
        #expect(ArrangementMapSpace(frames: [], size: size).scale == 1)
        #expect(ArrangementMapSpace(frames: [.zero], size: size).scale == 1)
    }
}

@Suite struct ScreenShortNameTests {
    @Test func usesTheFirstWord() {
        #expect(ScreenShortName.make("DELL U2723QE") == "DELL")
        #expect(ScreenShortName.make("Built-in Retina Display") == "Built-in")
    }

    @Test func keepsTwoWordsWhenTheFirstIsAShortBrand() {
        #expect(ScreenShortName.make("LG UltraFine") == "LG UltraFine")
    }

    @Test func truncatesLongWords() {
        #expect(ScreenShortName.make("Supercalifragilistic Monitor") == "Supercalifr…")
    }

    @Test func emptyNameFallsBack() {
        #expect(ScreenShortName.make("  ") == "Display")
    }
}
