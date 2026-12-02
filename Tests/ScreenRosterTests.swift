import Testing

@Suite struct ScreenRosterTests {
    @Test func unpluggedScreenIsRemoved() {
        let result = ScreenRoster.reconcile(existing: [1, 2, 3], online: [1, 3])
        #expect(result.keep == [1, 3])
        #expect(result.add.isEmpty)
        #expect(result.remove == [2])
    }

    @Test func newScreenIsAdded() {
        let result = ScreenRoster.reconcile(existing: [1], online: [4, 1, 5])
        #expect(result.keep == [1])
        #expect(result.add == [4, 5])
        #expect(result.remove.isEmpty)
    }

    @Test func unchangedScreensAreKeptInOrder() {
        // Kept screens stay in the existing order, whatever order the system lists them in.
        let result = ScreenRoster.reconcile(existing: [3, 1, 2], online: [1, 2, 3])
        #expect(result.keep == [3, 1, 2])
        #expect(result.add.isEmpty)
        #expect(result.remove.isEmpty)
    }
}
