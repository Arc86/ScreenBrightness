import Testing

@Suite struct DisplayModeSelectionTests {
    private var nextID: Int32 = 0

    private static func mode(_ id: Int32, width: Int, height: Int, hiDPI: Bool = true,
                             hz: Double = 60, usable: Bool = true) -> DisplayModeInfo {
        DisplayModeInfo(id: id, width: width, height: height,
                        pixelWidth: hiDPI ? width * 2 : width, pixelHeight: hiDPI ? height * 2 : height,
                        refreshRate: hz, isUsableForDesktop: usable)
    }

    private static func macBookMode(_ id: Int32, width: Int, hz: Double = 60) -> DisplayModeInfo {
        mode(id, width: width, height: Int((Double(width) * 1964 / 3024).rounded()), hz: hz)
    }

    @Test func macBookShowsFiveHiDPIStepsIncludingCurrent() {
        let widths = [1024, 1147, 1312, 1512, 1636, 1800, 2056]
        var modes = widths.enumerated().map { Self.macBookMode(Int32($0.offset), width: $0.element) }
        modes.append(Self.mode(100, width: 1600, height: 900))
        modes += widths.enumerated().map { Self.macBookMode(Int32(200 + $0.offset), width: $0.element, hz: 120) }
        let current = modes[3]
        let steps = DisplayModeSelection.steps(from: modes, current: current, nativeWidth: 3024, nativeHeight: 1964)
        #expect(steps.count == 5)
        #expect(steps.map(\.width) == steps.map(\.width).sorted())
        #expect(steps.first?.width == 1024)
        #expect(steps.last?.width == 2056)
        #expect(steps.contains(current))
        #expect(steps.allSatisfy { $0.refreshRate == 60 })
    }

    @Test func wrongAspectAndNonDesktopModesAreDropped() {
        let current = Self.mode(1, width: 1920, height: 1080)
        let hidden = Self.mode(2, width: 1280, height: 720, usable: false)
        let modes = [current, hidden, Self.mode(3, width: 2560, height: 1440)]
        let steps = DisplayModeSelection.steps(from: modes, current: current, nativeWidth: 2560, nativeHeight: 1440)
        #expect(!steps.contains(hidden))
        #expect(steps.map(\.width) == [1920, 2560])
    }

    @Test func nonHiDPIFallsBackToPlainModes() {
        let modes = [
            Self.mode(1, width: 1280, height: 720, hiDPI: false),
            Self.mode(2, width: 1920, height: 1080, hiDPI: false),
            Self.mode(3, width: 2560, height: 1440, hiDPI: false),
            Self.mode(4, width: 1024, height: 768, hiDPI: false),
        ]
        let steps = DisplayModeSelection.steps(from: modes, current: modes[2], nativeWidth: 2560, nativeHeight: 1440)
        #expect(steps.map(\.width) == [1280, 1920, 2560])
    }

    @Test func duplicateWidthsCollapse() {
        let plain = Self.mode(1, width: 1512, height: 982, hiDPI: false)
        let sharp = Self.mode(2, width: 1512, height: 982)
        let steps = DisplayModeSelection.steps(from: [plain, sharp], current: sharp, nativeWidth: 3024, nativeHeight: 1964)
        #expect(steps == [sharp])
    }

    @Test func fewerThanMaxReturnsAll() {
        let modes = [1280, 1512, 1800].enumerated().map { Self.macBookMode(Int32($0.offset), width: $0.element) }
        let steps = DisplayModeSelection.steps(from: modes, current: modes[1], nativeWidth: 3024, nativeHeight: 1964)
        #expect(steps.map(\.width) == [1280, 1512, 1800])
    }
}
