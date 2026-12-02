import Testing

@Suite struct DDCServiceMatcherTests {
    private func identity(_ vendor: UInt32, _ product: UInt32, serial: UInt32 = 0, name: String = "Monitor") -> DisplayIdentity {
        DisplayIdentity(vendorID: vendor, productID: product, serial: serial, name: name)
    }

    @Test func singleMonitorMatches() {
        let monitor = identity(0x10AC, 0xA0C5)
        let result = DDCServiceMatcher.match(services: [monitor], displays: [(id: 7, identity: monitor)])
        #expect(result == [0: 7])
    }

    @Test func twoDifferentModelsMatch() {
        let dell = identity(0x10AC, 0xA0C5)
        let msi = identity(0x3699, 0x0D01)
        let result = DDCServiceMatcher.match(
            services: [msi, dell],
            displays: [(id: 7, identity: dell), (id: 9, identity: msi)])
        #expect(result == [0: 9, 1: 7])
    }

    @Test func identicalMonitorsWithoutSerialAreUnmatched() {
        let monitor = identity(0x10AC, 0xA0C5)
        let result = DDCServiceMatcher.match(
            services: [monitor, monitor],
            displays: [(id: 7, identity: monitor), (id: 9, identity: monitor)])
        #expect(result.isEmpty)
    }

    @Test func identicalMonitorsWithDistinctSerialsMatch() {
        let first = identity(0x10AC, 0xA0C5, serial: 111)
        let second = identity(0x10AC, 0xA0C5, serial: 222)
        let result = DDCServiceMatcher.match(
            services: [second, first],
            displays: [(id: 7, identity: first), (id: 9, identity: second)])
        #expect(result == [0: 9, 1: 7])
    }

    @Test func serviceWithoutDisplayIsOmitted() {
        let dell = identity(0x10AC, 0xA0C5)
        let msi = identity(0x3699, 0x0D01)
        let result = DDCServiceMatcher.match(services: [dell, msi], displays: [(id: 7, identity: dell)])
        #expect(result == [0: 7])
    }

    @Test func serialMismatchDoesNotMatch() {
        let result = DDCServiceMatcher.match(
            services: [identity(0x10AC, 0xA0C5, serial: 111)],
            displays: [(id: 7, identity: identity(0x10AC, 0xA0C5, serial: 222))])
        #expect(result.isEmpty)
    }

    @Test func zeroSerialOnOneSideMatchesWhenUnique() {
        let result = DDCServiceMatcher.match(
            services: [identity(0x10AC, 0xA0C5)],
            displays: [(id: 7, identity: identity(0x10AC, 0xA0C5, serial: 222))])
        #expect(result == [0: 7])
    }

    @Test func zeroSerialOnOneSideIsRefusedWhenItFitsTwoDisplays() {
        let result = DDCServiceMatcher.match(
            services: [identity(0x10AC, 0xA0C5)],
            displays: [(id: 7, identity: identity(0x10AC, 0xA0C5, serial: 111)),
                       (id: 9, identity: identity(0x10AC, 0xA0C5, serial: 222))])
        #expect(result.isEmpty)
    }

    @Test func partialAmbiguityKeepsOnlyTheUniquePair() {
        let a = identity(0x10AC, 0xA0C5)
        let b = identity(0x3699, 0x0D01)
        let result = DDCServiceMatcher.match(
            services: [a, a, b],
            displays: [(id: 7, identity: a), (id: 8, identity: a), (id: 9, identity: b)])
        #expect(result == [2: 9])
    }
}
